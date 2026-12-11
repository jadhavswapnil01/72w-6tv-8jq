# server/routers/tracking.py

import logging
import time
from typing import Dict, List
from fastapi import APIRouter, WebSocket, WebSocketDisconnect, Depends, HTTPException, status, Query
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select

from ..db import (
    SessionStatus,
    LocationSample,
    LiveShareSession,
    GroupMember,
)
from .auth import verify_access_token, get_current_user, Tourist
from ..async_db import get_async_db
from ..redis_client import redis_pubsub

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/tracking", tags=["Live Location Tracking"])

# key = (session_id, tourist_id)
LAST_SAVE_TIMESTAMPS: Dict[tuple, int] = {}
SAVE_INTERVAL_MS = 15_000


# ============================================================
# WebSocket Connection Manager
# ============================================================

class ConnectionManager:
    def __init__(self):
        self.active_connections: Dict[str, List[WebSocket]] = {}

    async def connect(self, websocket: WebSocket, session_id: str):
        await websocket.accept()
        self.active_connections.setdefault(session_id, []).append(websocket)
        logger.info(f"WS connected to session {session_id}")

    def disconnect(self, websocket: WebSocket, session_id: str):
        conns = self.active_connections.get(session_id)
        if not conns:
            return
        if websocket in conns:
            conns.remove(websocket)
        if not conns:
            self.active_connections.pop(session_id, None)
        logger.info(f"WS disconnected from session {session_id}")

    async def broadcast(self, message: dict, session_id: str):
        for ws in self.active_connections.get(session_id, []):
            await ws.send_json(message)


manager = ConnectionManager()


# ============================================================
# WebSocket Endpoint
# ============================================================

@router.websocket("/ws/{session_id}")
async def websocket_endpoint(
    websocket: WebSocket,
    session_id: str,
    token: str = Query(...)
):
    user_id = None
    db: AsyncSession | None = None

    try:
        payload = verify_access_token(token)
        user_id = payload.get("sub")
        token_type = payload.get("type", "tourist")

        db = await anext(get_async_db())

        result = await db.execute(
            select(LiveShareSession).where(
                LiveShareSession.id == session_id,
                LiveShareSession.status == SessionStatus.ACTIVE
            )
        )
        session = result.scalars().first()

        if not session:
            await websocket.close(code=status.WS_1008_POLICY_VIOLATION, reason="Session inactive")
            return

        authorized = False
        role = None

        if token_type == "authority":
            role_name = payload.get("role")
            if role_name and role_name in session.shared_with.get("authorities", []):
                authorized = True
                role = f"authority:{role_name}"

        else:
            if session.tourist_id == user_id:
                authorized = True
                role = "owner"
            else:
                shared_groups = session.shared_with.get("groups", [])
                if shared_groups:
                    res = await db.execute(
                        select(GroupMember).where(
                            GroupMember.tourist_id == user_id,
                            GroupMember.group_id.in_(shared_groups)
                        )
                    )
                    if res.scalars().first():
                        authorized = True
                        role = "group_member"

        if not authorized:
            await websocket.close(code=status.WS_1008_POLICY_VIOLATION, reason="Not authorized")
            return

        await manager.connect(websocket, session_id)

        await websocket.send_json({
            "type": "connection_established",
            "session_id": session_id,
            "role": role,
            "timestamp": int(time.time() * 1000),
        })

        while True:
            await websocket.receive_text()

    except WebSocketDisconnect:
        pass
    except Exception as e:
        logger.error(f"WS error: {e}", exc_info=True)
        try:
            await websocket.close(code=status.WS_1011_INTERNAL_ERROR)
        except:
            pass
    finally:
        manager.disconnect(websocket, session_id)
        if db:
            await db.close()


# ============================================================
# HTTP Location Update Endpoint
# ============================================================

@router.post("/location/update")
async def update_location(
    location_data: dict,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    session_id = location_data.get("session_id")
    lat = location_data.get("lat")
    lon = location_data.get("lon")

    if not session_id or lat is None or lon is None:
        raise HTTPException(status_code=400, detail="session_id, lat and lon are required")

    if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)):
        raise HTTPException(status_code=400, detail="lat/lon must be numeric")

    session_row = (
        await db.execute(
            select(LiveShareSession).where(LiveShareSession.id == session_id)
        )
    ).scalar_one_or_none()
    if session_row is None:
        raise HTTPException(status_code=404, detail="Live share session not found")
    if session_row.status != SessionStatus.ACTIVE:
        raise HTTPException(status_code=410, detail="Live share session has ended")

    now_ms = int(time.time() * 1000)

    payload = {
        "tourist_id": current_user.id,
        "lat": lat,
        "lon": lon,
        "accuracy": location_data.get("accuracy"),
        "battery_level": location_data.get("battery_level"),
        "timestamp": now_ms,
    }
    await manager.broadcast(payload, session_id)

    shared_groups = (session_row.shared_with or {}).get("groups") or []
    for gid in shared_groups:
        try:
            await redis_pubsub.publish(
                f"group:{gid}",
                {"event": "location_update", "data": {**payload, "group_id": gid}},
            )
        except Exception as e:
            logger.warning(f"Failed to publish location_update to group:{gid}: {e}")

    key = (session_id, current_user.id)
    last_saved = LAST_SAVE_TIMESTAMPS.get(key, 0)

    if now_ms - last_saved >= SAVE_INTERVAL_MS:
        db.add(
            LocationSample(
                tourist_id=current_user.id,
                live_session_id=session_id,
                lat=lat,
                lon=lon,
                accuracy=location_data.get("accuracy"),
                battery_level=location_data.get("battery_level"),
                timestamp=now_ms,
                created_at=now_ms,
            )
        )
        await db.commit()
        LAST_SAVE_TIMESTAMPS[key] = now_ms
        return {"status": "broadcasted_and_saved"}

    return {"status": "broadcasted_only"}
