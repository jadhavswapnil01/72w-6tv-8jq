# Backend/server/routers/sse_stream.py
"""
Server-Sent Events (SSE) Streaming Endpoints

PROBLEM SOLVED:
Your current dashboard polls GET /dashboard/overview every 3 seconds.
With 100 users, that's 33 requests/second of mostly "no change" responses.

SOLUTION:
SSE keeps ONE connection open per user. The server PUSHES updates only when
something actually changes. This reduces server load by 90%+ and provides
instant updates to the frontend.

HOW IT WORKS:
1. Frontend opens connection to /api/stream/dashboard
2. Backend holds connection open (doesn't close)
3. When an alert is created → Backend publishes to Redis
4. Redis notifies all connected SSE endpoints
5. SSE pushes update to frontend INSTANTLY
6. Frontend updates UI without polling

FRONTEND USAGE (JavaScript):
```javascript
const eventSource = new EventSource('/api/stream/dashboard', {
  headers: { 'Authorization': `Bearer ${token}` }
});

eventSource.addEventListener('new_alert', (event) => {
  const alert = JSON.parse(event.data);
  addAlertToUI(alert);
});

eventSource.addEventListener('alert_updated', (event) => {
  const update = JSON.parse(event.data);
  updateAlertInUI(update);
});

eventSource.onerror = () => {
  // Reconnect on error
  setTimeout(() => connectSSE(), 5000);
};
```

FLUTTER USAGE:
```dart
import 'package:flutter_client_sse/flutter_client_sse.dart';

SSEClient.subscribeToSSE(
  url: '$baseUrl/api/stream/dashboard',
  header: {'Authorization': 'Bearer $token'},
).listen((event) {
  if (event.event == 'new_alert') {
    final alert = jsonDecode(event.data);
    // Update state
  }
});
```
"""

import asyncio
import json
import logging
import time
from typing import AsyncGenerator, Callable, Optional

from fastapi import APIRouter, Depends, Request, HTTPException, status
from fastapi.responses import StreamingResponse
from sse_starlette.sse import EventSourceResponse

from ..redis_client import redis_pool, RedisPubSub
from .auth import get_current_user, get_current_authority
from ..db import Tourist, Authority
from fastapi.responses import StreamingResponse, Response
logger = logging.getLogger(__name__)


# Events a tourist may receive from the dashboard channel, which also carries every SOS.
_TOURIST_DASHBOARD_EVENTS = {"new_geofence", "authority_alert_created", "authority_alert_deleted"}


def _tourist_may_see(channel, event: str) -> bool:
    return channel != RedisPubSub.CHANNEL_DASHBOARD or event in _TOURIST_DASHBOARD_EVENTS


async def pubsub_events(
    request,
    pubsub,
    ping_interval: float,
    wait_s: float = 1.0,
    accept: Optional[Callable[[object, str], bool]] = None,
) -> AsyncGenerator[dict, None]:
    """Relays Redis pub/sub messages as SSE events until the client goes away, pinging when quiet.

    get_message waits on the socket only when given a timeout; with none it returns at once, and
    the old loops spun a CPU core for every open stream.
    """
    last_ping = time.monotonic()
    while not await request.is_disconnected():
        message = await pubsub.get_message(ignore_subscribe_messages=True, timeout=wait_s)
        if message and message.get("type") == "message":
            data = json.loads(message["data"])
            event = data.get("event", "update")
            if accept is None or accept(message.get("channel"), event):
                yield {"event": event, "data": json.dumps(data.get("data", data))}
        if time.monotonic() - last_ping >= ping_interval:
            yield {"event": "ping", "data": json.dumps({"timestamp": int(time.time() * 1000)})}
            last_ping = time.monotonic()

router = APIRouter(prefix="/stream", tags=["Real-time Streaming"])


# ============================================
# Dashboard Stream (For Authority Dashboard)
# ============================================

@router.options("/dashboard")
async def dashboard_stream_options(request: Request):
    """
    OPTIONS preflight for the dashboard SSE endpoint.
    Return Access-Control headers echoing the Origin to support credentialed requests.
    """
    origin = request.headers.get("origin")
    headers = {}
    if origin:
        headers = {
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Methods": "GET, OPTIONS",
            "Access-Control-Allow-Headers": "Authorization, Content-Type, ngrok-skip-browser-warning",
            "Access-Control-Max-Age": "3600"
        }
    else:
        # no origin -> let other middleware handle CORS
        headers = {"Access-Control-Allow-Methods": "GET, OPTIONS"}
    return Response(status_code=200, headers=headers)

@router.get("/dashboard")
async def dashboard_stream(
    request: Request,
    current_authority: Authority = Depends(get_current_authority)
):
    """
    SSE stream for authority dashboard real-time updates.
    
    Events pushed:
    - new_alert: New alert created
    - alert_updated: Alert status changed
    - sos_triggered: SOS activated
    - tourist_located: Tourist location update (during active SOS)
    
    Usage:
    ```
    const sse = new EventSource('/api/stream/dashboard');
    sse.addEventListener('new_alert', (e) => { ... });
    ```
    """
    logger.info("=== SSE CONNECT ATTEMPT ===")
    logger.info("Remote addr: %s", request.client)
    logger.info("Headers: %s", dict(request.headers))
    logger.info("Query params: %s", dict(request.query_params))

    async def event_generator() -> AsyncGenerator[dict, None]:
        """Generate SSE events from Redis pub/sub"""
        import redis.asyncio as aioredis
        
        client = aioredis.Redis(connection_pool=redis_pool)
        pubsub = client.pubsub()
        
        # Subscribe to multiple channels
        await pubsub.subscribe(
            RedisPubSub.CHANNEL_DASHBOARD,
            RedisPubSub.CHANNEL_SOS,
        )
        
        logger.info(f"Dashboard SSE connected: {current_authority.eth_address}")
        # inside dashboard_stream()
        logger.info("SSE incoming headers: %s", dict(request.headers))
        logger.info("SSE query params: %s", dict(request.query_params))

        try:
            # Send initial connection event
            yield {
                "event": "connected",
                "data": json.dumps({
                    "message": "Dashboard stream connected",
                    "authority": current_authority.name,
                })
            }
            
            async for event in pubsub_events(request, pubsub, ping_interval=30):
                yield event

        except Exception as e:
            logger.error(f"Dashboard SSE error: {e}")
            yield {
                "event": "error",
                "data": json.dumps({"error": str(e)})
            }
        finally:
            await pubsub.unsubscribe(
                RedisPubSub.CHANNEL_DASHBOARD,
                RedisPubSub.CHANNEL_SOS,
            )
            await pubsub.aclose()
            await client.aclose()
    
    origin = request.headers.get("origin")
    cors_headers = {}
    if origin:
        cors_headers = {
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Methods": "GET, OPTIONS",
            "Access-Control-Allow-Headers": "Authorization, Content-Type, ngrok-skip-browser-warning",
        }

    # Pass headers into EventSourceResponse so SSE responses include the correct CORS headers.
    return EventSourceResponse(event_generator(), headers=cors_headers)


# ============================================
# Tourist Stream (For Mobile App)
# ============================================

@router.options("/tourist")
async def tourist_stream_options(request: Request):
    """
    OPTIONS preflight for the dashboard SSE endpoint.
    Return Access-Control headers echoing the Origin to support credentialed requests.
    """
    origin = request.headers.get("origin")
    headers = {}
    if origin:
        headers = {
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Methods": "GET, OPTIONS",
            "Access-Control-Allow-Headers": "Authorization, Content-Type, ngrok-skip-browser-warning",
            "Access-Control-Max-Age": "3600"
        }
    else:
        # no origin -> let other middleware handle CORS
        headers = {"Access-Control-Allow-Methods": "GET, OPTIONS"}
    return Response(status_code=200, headers=headers)

@router.get("/tourist")
async def tourist_stream(
    request: Request,
    current_user: Tourist = Depends(get_current_user)
):
    """
    SSE stream for tourist mobile app real-time updates.
    
    Events pushed:
    - group_alert: Someone in your group triggered SOS
    - proximity_alert: Group member too far away
    - geofence_alert: Entered dangerous area
    - weather_alert: Severe weather warning
    - medical_complete: Medical analysis finished
    """
    
    async def event_generator() -> AsyncGenerator[dict, None]:
        import redis.asyncio as aioredis
        
        client = aioredis.Redis(connection_pool=redis_pool)
        pubsub = client.pubsub()
        
        # Subscribe to tourist-specific channel
        tourist_channel = f"tourist:{current_user.id}"
        
        await pubsub.subscribe(
            tourist_channel,
            RedisPubSub.CHANNEL_GROUP,
            RedisPubSub.CHANNEL_DASHBOARD, 
            "medical_analysis",
        )
        
        logger.info(f"Tourist SSE connected: {current_user.id}")
        
        try:
            yield {
                "event": "connected",
                "data": json.dumps({
                    "message": "Stream connected",
                    "tourist_id": current_user.id,
                })
            }
            
            async for event in pubsub_events(request, pubsub, ping_interval=30, accept=_tourist_may_see):
                yield event

        except Exception as e:
            logger.error(f"Tourist SSE error: {e}")
        finally:
            await pubsub.unsubscribe(tourist_channel, RedisPubSub.CHANNEL_GROUP, "medical_analysis")
            await pubsub.aclose()
            await client.aclose()
    
    origin = request.headers.get("origin")
    cors_headers = {}
    if origin:
        cors_headers = {
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Methods": "GET, OPTIONS",
            "Access-Control-Allow-Headers": "Authorization, Content-Type, ngrok-skip-browser-warning",
        }

    # Pass headers into EventSourceResponse so SSE responses include the correct CORS headers.
    return EventSourceResponse(event_generator(), headers=cors_headers)


# ============================================
# Task Status Stream (For Background Tasks)
# ============================================

@router.options("/task/{task_id}")
async def task_status_options(request: Request):
    """
    OPTIONS preflight for the dashboard SSE endpoint.
    Return Access-Control headers echoing the Origin to support credentialed requests.
    """
    origin = request.headers.get("origin")
    headers = {}
    if origin:
        headers = {
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Methods": "GET, OPTIONS",
            "Access-Control-Allow-Headers": "Authorization, Content-Type, ngrok-skip-browser-warning",
            "Access-Control-Max-Age": "3600"
        }
    else:
        # no origin -> let other middleware handle CORS
        headers = {"Access-Control-Allow-Methods": "GET, OPTIONS"}
    return Response(status_code=200, headers=headers)


@router.get("/task/{task_id}")
async def task_status_stream(
    task_id: str,
    request: Request,
    current_user: Tourist = Depends(get_current_user)
):
    """
    SSE stream for monitoring background task progress.
    
    Events pushed:
    - progress: Task progress update (0-100%)
    - completed: Task finished successfully
    - failed: Task failed
    
    Usage (after uploading medical document):
    ```javascript
    const sse = new EventSource(`/api/stream/task/${taskId}`);
    
    sse.addEventListener('progress', (e) => {
      const { progress, message } = JSON.parse(e.data);
      updateProgressBar(progress);
    });
    
    sse.addEventListener('completed', (e) => {
      const result = JSON.parse(e.data);
      showAnalysisResults(result);
      sse.close();
    });
    ```
    """
    
    async def event_generator() -> AsyncGenerator[dict, None]:
        from server.worker import get_task_status, TaskStatus
        
        logger.info(f"Task stream started: {task_id}")
        
        last_status = None
        poll_interval = 1.0  # Check every second
        max_duration = 600   # 10 minute max
        elapsed = 0
        
        try:
            yield {
                "event": "connected",
                "data": json.dumps({"task_id": task_id})
            }
            
            while elapsed < max_duration:
                if await request.is_disconnected():
                    break
                
                status = get_task_status(task_id)
                
                # Only send if status changed
                if status != last_status:
                    last_status = status
                    
                    if status["status"] == TaskStatus.PROGRESS:
                        yield {
                            "event": "progress",
                            "data": json.dumps({
                                "progress": status["progress"],
                                "message": status["message"],
                            })
                        }
                    
                    elif status["status"] == TaskStatus.SUCCESS:
                        yield {
                            "event": "completed",
                            "data": json.dumps(status["result"])
                        }
                        break
                    
                    elif status["status"] == TaskStatus.FAILURE:
                        yield {
                            "event": "failed",
                            "data": json.dumps({"error": status["message"]})
                        }
                        break
                
                await asyncio.sleep(poll_interval)
                elapsed += poll_interval
                
        except Exception as e:
            logger.error(f"Task stream error: {e}")
            yield {
                "event": "error",
                "data": json.dumps({"error": str(e)})
            }
    
    origin = request.headers.get("origin")
    cors_headers = {}
    if origin:
        cors_headers = {
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Methods": "GET, OPTIONS",
            "Access-Control-Allow-Headers": "Authorization, Content-Type, ngrok-skip-browser-warning",
        }

    # Pass headers into EventSourceResponse so SSE responses include the correct CORS headers.
    return EventSourceResponse(event_generator(), headers=cors_headers)


# ============================================
# Group Location Stream (For Group Features)
# ============================================

@router.options("/group/{group_id}/locations")
async def group_location_stream_options(request: Request):
    """
    OPTIONS preflight for the dashboard SSE endpoint.
    Return Access-Control headers echoing the Origin to support credentialed requests.
    """
    origin = request.headers.get("origin")
    headers = {}
    if origin:
        headers = {
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Methods": "GET, OPTIONS",
            "Access-Control-Allow-Headers": "Authorization, Content-Type, ngrok-skip-browser-warning",
            "Access-Control-Max-Age": "3600"
        }
    else:
        # no origin -> let other middleware handle CORS
        headers = {"Access-Control-Allow-Methods": "GET, OPTIONS"}
    return Response(status_code=200, headers=headers)

@router.get("/group/{group_id}/locations")
async def group_location_stream(
    group_id: str,
    request: Request,
    current_user: Tourist = Depends(get_current_user)
):
    """
    SSE stream for real-time group member locations.
    
    Events pushed:
    - location_update: Member location changed
    - member_joined: New member joined group
    - member_left: Member left group
    - sos_triggered: Member triggered SOS
    """
    
    # Members only: this stream carries members' live positions.
    from ..db import GroupMember
    from ..async_db import get_db_session
    from sqlalchemy import select

    async with get_db_session() as db:
        member = (
            await db.execute(
                select(GroupMember.tourist_id).where(
                    GroupMember.group_id == group_id, GroupMember.tourist_id == current_user.id
                )
            )
        ).first()
    if member is None:
        raise HTTPException(status_code=403, detail="You are not a member of this group")

    async def event_generator() -> AsyncGenerator[dict, None]:
        import redis.asyncio as aioredis
        
        client = aioredis.Redis(connection_pool=redis_pool)
        pubsub = client.pubsub()
        
        group_channel = f"group:{group_id}"
        await pubsub.subscribe(group_channel)
        
        logger.info(f"Group location stream started: {group_id} by {current_user.id}")
        
        try:
            yield {
                "event": "connected",
                "data": json.dumps({"group_id": group_id})
            }
            
            async for event in pubsub_events(request, pubsub, ping_interval=15):
                yield event

        except Exception as e:
            logger.error(f"Group location stream error: {e}")
        finally:
            await pubsub.unsubscribe(group_channel)
            await pubsub.aclose()
            await client.aclose()
    
    origin = request.headers.get("origin")
    cors_headers = {}
    if origin:
        cors_headers = {
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Methods": "GET, OPTIONS",
            "Access-Control-Allow-Headers": "Authorization, Content-Type, ngrok-skip-browser-warning",
        }

    # Pass headers into EventSourceResponse so SSE responses include the correct CORS headers.
    return EventSourceResponse(event_generator(), headers=cors_headers)


# ============================================
# Health Check for SSE
# ============================================

@router.get("/health")
async def stream_health():
    """Check if SSE streaming is working"""
    import redis.asyncio as aioredis
    
    try:
        client = aioredis.Redis(connection_pool=redis_pool)
        await client.ping()
        await client.aclose()
        return {"status": "healthy", "sse_available": True}
    except Exception as e:
        return {"status": "unhealthy", "error": str(e)}
