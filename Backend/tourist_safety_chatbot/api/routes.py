"""
FastAPI routes for Tourist Safety Chatbot
"""
import logging
from typing import Dict, Any, Optional
from datetime import datetime
import uuid

from fastapi import APIRouter, HTTPException, Depends, Request
from fastapi.responses import JSONResponse, StreamingResponse
from pydantic import ValidationError

from tourist_safety_chatbot.models.schemas import (
    ChatRequest, ChatResponse, HealthCheck, ErrorResponse,
    UserProfile, Location
)
from tourist_safety_chatbot.models.schemas import Location, EmergencyContact, HealthProblem, ItineraryItem, LanguagePreference
# import uuid
from tourist_safety_chatbot.core.graph import chatbot
from tourist_safety_chatbot.config.settings import settings, validate_api_keys
from tourist_safety_chatbot.utils.llm_client import gemini_client

import sys

logger = logging.getLogger(__name__)
logging.basicConfig(stream=sys.stdout, encoding='utf-8', level=logging.INFO)

# Create router
router = APIRouter()

# Rate limiting (simple in-memory implementation)
request_counts = {}

import logging
import sys
from typing import Dict, Any, Optional
from datetime import datetime
import uuid

from fastapi import APIRouter, HTTPException, Depends, Request
from fastapi.responses import JSONResponse, StreamingResponse
from pydantic import ValidationError
from server.routers.auth import get_current_user

# ... other imports ...

logger = logging.getLogger(__name__)

# Ensure stdout/stderr are UTF-8 on Windows terminals so emojis/log messages don't crash.
try:
    # Available in Python 3.7+ for TextIOWrapper
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
except Exception:
    # Fallback: set environment IO encoding for sub-processes / future prints
    import os
    os.environ.setdefault("PYTHONIOENCODING", "utf-8")

# Configure logging to write to sys.stdout (UTF-8 ensured above)
handler = logging.StreamHandler(sys.stdout)
formatter = logging.Formatter(
    "%(asctime)s - %(name)s - %(levelname)s - %(message)s"
)
handler.setFormatter(formatter)
logger.addHandler(handler)
logger.setLevel(logging.INFO)


def rate_limit_check(request: Request):
    """Simple rate limiting"""
    client_ip = request.client.host
    current_time = datetime.now().timestamp()
    
    if client_ip not in request_counts:
        request_counts[client_ip] = []
    
    # Remove requests older than 1 minute
    request_counts[client_ip] = [
        req_time for req_time in request_counts[client_ip]
        if current_time - req_time < 60
    ]
    
    # Check rate limit
    if len(request_counts[client_ip]) >= settings.max_requests_per_minute:
        raise HTTPException(
            status_code=429,
            detail="Rate limit exceeded. Please try again later."
        )
    
    # Add current request
    request_counts[client_ip].append(current_time)
    

@router.post("/chat", response_model=ChatResponse)
async def chat_endpoint(
    request: ChatRequest,
    http_request: Request,
    current_user=Depends(get_current_user),
    _: None = Depends(rate_limit_check)
):
    """
    Main chat endpoint - NOW WITH REAL AUTHENTICATION, LOGGING & BACKEND INTEGRATION
    """
    import json, binascii, os, uuid
    from server.db import get_db
    from server.crypto_utils import unwrap_dek, decrypt_json

    logger.info(f"🔹 Chat request received | user_id={getattr(current_user, 'id', 'unknown')} | "
                f"conversation_id={request.conversation_id or 'new'}")

    try:
        # Extract JWT token
        auth_header = http_request.headers.get("Authorization", "")
        access_token = (
            auth_header.replace("Bearer ", "")
            if auth_header.startswith("Bearer ")
            else ""
        )

        if not access_token:
            logger.warning("⚠️ Missing or invalid Authorization header.")
            raise HTTPException(status_code=401, detail="Authentication required")

        # ✅ FIX: Validate message first
        if not request.message or not request.message.strip():
            logger.warning("⚠️ Empty message received in chat request.")
            raise HTTPException(status_code=400, detail="Message cannot be empty")

        # ✅ FIX: Validate user_profile structure
        if not request.user_profile:
            logger.warning("⚠️ Missing user_profile in request.")
            raise HTTPException(status_code=400, detail="User profile is required")

        # No position (the app sends none without a recent fix): answer without one
        # rather than inventing a city.
        if not request.user_profile.location:
            logger.info("No location in user_profile; answering without one.")

        # Generate conversation ID if missing
        if not request.conversation_id:
            request.conversation_id = str(uuid.uuid4())
            logger.debug(f"Generated new conversation_id: {request.conversation_id}")
            
            
                # ========================================
        # 🔧 ENHANCED DEBUG LOGGING
        # ========================================
        logger.info(f"[Chat Endpoint] Request Details:")
        logger.info(f"   - User ID: {getattr(current_user, 'id', 'unknown')}")
        logger.info(f"   - Message: {request.message}")
        logger.info(f"   - Location: {request.user_profile.location.city if request.user_profile.location else 'N/A'}")
        logger.info(f"   - Access Token Present: {bool(access_token)}")
        req_ctx = request.context or {}
        if req_ctx.get("client_shared"):
            logger.info(f"   - Client Shared: {req_ctx.get('client_shared')}")
        if req_ctx.get("reply_language"):
            logger.info(f"   - Reply Language: {req_ctx.get('reply_language')}")
        
        # Check for emergency keywords
        emergency_keywords = ['emergency', 'sos', 'help', 'danger', 'turn on sos']
        has_emergency_keyword = any(kw in request.message.lower() for kw in emergency_keywords)
        if has_emergency_keyword:
            logger.critical(f"🚨 [Chat Endpoint] EMERGENCY KEYWORD DETECTED in message")

        # ---------------------------------------------------------------------
        # STEP 1: Retrieve & decrypt real user profile (optional enhancement)
        # ---------------------------------------------------------------------
        db = next(get_db())
        profile_data = {}

        try:
            logger.info(f"🔐 Attempting profile decryption for user_id={current_user.id}")

            master_key = binascii.unhexlify(os.getenv("MASTER_KEY"))
            wrapped_dek = json.loads(current_user.profile_dek_wrapped)
            dek = unwrap_dek(wrapped_dek, master_key)
            encrypted_profile = json.loads(current_user.encrypted_profile)
            profile_data = decrypt_json(encrypted_profile, dek)

            logger.info(f"✅ Decryption successful for user_id={current_user.id}")

        except Exception as e:
            logger.warning(f"⚠️ Profile decryption failed: {e}. Using default profile.")
            # Continue with default profile instead of failing

        # ---------------------------------------------------------------------
        # STEP 2: Process chat
        # ---------------------------------------------------------------------
        try:
            logger.info(f"💬 Processing chat for user_id={current_user.id} | conversation_id={request.conversation_id}")
            response = await chatbot.process_chat(request, access_token=access_token)
            logger.info(f"✅ Chat processed successfully | user_id={current_user.id}")
            return response

        except Exception as e:
            logger.error(f"❌ Chatbot processing failed: {e}", exc_info=True)
            raise HTTPException(status_code=500, detail="Chatbot processing failed")

    # -------------------------------------------------------------------------
    # Global Error Handling
    # -------------------------------------------------------------------------
    except HTTPException:
        raise
    except ValidationError as e:
        logger.error(f"⚠️ Validation error: {str(e)}", exc_info=True)
        raise HTTPException(status_code=422, detail=f"Invalid request data: {str(e)}")
    except Exception as e:
        logger.error(f"🔥 Internal server error: {str(e)}", exc_info=True)
        raise HTTPException(status_code=500, detail="Internal server error")


@router.post("/chat/stream")
async def chat_stream_endpoint(
    request: ChatRequest,
    http_request: Request,
    current_user=Depends(get_current_user),
    _: None = Depends(rate_limit_check)
):
    """
    SSE streaming chat endpoint: emits `data: {"delta": "..."}` chunks followed by `data: [DONE]`.
    """
    import asyncio
    import json

    auth_header = http_request.headers.get("Authorization", "")
    access_token = (
        auth_header.replace("Bearer ", "")
        if auth_header.startswith("Bearer ")
        else ""
    )
    if not access_token:
        raise HTTPException(status_code=401, detail="Authentication required")
    if not request.message or not request.message.strip():
        raise HTTPException(status_code=400, detail="Message cannot be empty")
    if not request.user_profile:
        raise HTTPException(status_code=400, detail="User profile is required")
    if not request.conversation_id:
        request.conversation_id = str(uuid.uuid4())

    req_ctx = request.context or {}
    logger.info(
        f"🔹 Chat stream request | user_id={getattr(current_user, 'id', 'unknown')} | "
        f"shared={req_ctx.get('client_shared', 'unspecified')} | "
        f"lang={req_ctx.get('reply_language', 'en')}"
    )

    async def event_generator():
        try:
            response = await chatbot.process_chat(request, access_token=access_token)
            text = (response.message or "").strip()
            if not text:
                yield f"event: error\ndata: {json.dumps({'error': 'empty response'})}\n\n"
                return

            # Stream in natural word-boundary chunks so the UI updates progressively.
            pos = 0
            chunk_size = 32
            n = len(text)
            while pos < n:
                end = min(pos + chunk_size, n)
                if end < n:
                    space = text.rfind(" ", pos, end + 1)
                    if space > pos:
                        end = space + 1
                delta = text[pos:end]
                pos = end
                yield f"data: {json.dumps({'delta': delta})}\n\n"
                await asyncio.sleep(0)

            yield "data: [DONE]\n\n"
        except Exception as e:
            logger.error(f"❌ Chat stream failed: {e}", exc_info=True)
            yield f"event: error\ndata: {json.dumps({'error': str(e)})}\n\n"

    return StreamingResponse(
        event_generator(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )

@router.get("/health", response_model=HealthCheck)
async def health_check():
    """
    Health check endpoint to verify service status
    """
    try:
        services_status = {}
        
        # Check LLM service
        try:
            llm_healthy = gemini_client.health_check()
            services_status["llm"] = llm_healthy
        except Exception:
            services_status["llm"] = False
        
        # Check API keys
        api_keys_configured = bool(settings.google_api_key)
        services_status["api_keys"] = api_keys_configured
        
        # Overall status
        overall_healthy = all(services_status.values())
        status = "healthy" if overall_healthy else "degraded"
        
        return HealthCheck(
            status=status,
            services=services_status
        )
        
    except Exception as e:
        logger.error(f"Health check error: {str(e)}")
        return HealthCheck(
            status="unhealthy",
            services={"error": str(e)}
        )

@router.post("/emergency")
async def emergency_endpoint(
    location: Dict[str, Any],
    _: None = Depends(rate_limit_check)
):
    """
    Emergency endpoint for immediate assistance
    """
    try:
        # Create minimal user profile for emergency
        emergency_profile = UserProfile(
            user_id=f"emergency_{datetime.now().timestamp()}",
            location=Location(**location) if location else Location(latitude=0, longitude=0),
            emergency_contacts=[],
            health_problems=[],
            itinerary=[]
        )
        
        # Create emergency request
        emergency_request = ChatRequest(
            message="This is an emergency. I need immediate help.",
            user_profile=emergency_profile
        )
        
        # Process emergency
        response = await chatbot.process_chat(emergency_request)
        
        return {
            "status": "emergency_processed",
            "response": response,
            "emergency_contacts": response.emergency_contacts,
            "timestamp": datetime.now().isoformat()
        }
        
    except Exception as e:
        logger.error(f"Emergency endpoint error: {str(e)}")
        raise HTTPException(
            status_code=500,
            detail="Emergency service error. Please call local emergency services directly."
        )

@router.get("/suggest-questions")
async def suggest_questions(
    location: Optional[str] = None,
    category: Optional[str] = None
):
    """
    Get suggested questions for the chatbot
    """
    try:
        base_suggestions = [
            "What's the weather like today?",
            "Are there any safety concerns in this area?",
            "Help me find nearby restaurants",
            "What are some cultural etiquette tips?",
            "How do I get to the nearest hospital?",
            "Translate 'Where is the bathroom?' to local language",
            "What are the local emergency contact numbers?",
            "Tell me about local attractions"
        ]
        
        location_suggestions = []
        if location:
            location_suggestions = [
                f"What should I know about visiting {location}?",
                f"What's the current weather in {location}?",
                f"Are there any cultural customs I should follow in {location}?",
                f"What are some must-see attractions in {location}?"
            ]
        
        category_suggestions = {
            "safety": [
                "What are the crime rates in this area?",
                "Are there any travel advisories?",
                "What safety precautions should I take?"
            ],
            "culture": [
                "What are local customs and traditions?",
                "How should I dress appropriately?",
                "What are common greetings?"
            ],
            "food": [
                "What are must-try local dishes?",
                "Are there any food safety concerns?",
                "Where can I find good restaurants?"
            ]
        }
        
        suggestions = base_suggestions
        if location_suggestions:
            suggestions = location_suggestions + suggestions[:4]
        if category and category in category_suggestions:
            suggestions = category_suggestions[category] + suggestions[:5]
        
        return {
            "suggestions": suggestions[:8],  # Limit to 8 suggestions
            "location": location,
            "category": category
        }
        
    except Exception as e:
        logger.error(f"Suggestions endpoint error: {str(e)}")
        return {
            "suggestions": base_suggestions[:5],
            "error": "Could not generate personalized suggestions"
        }

@router.get("/conversation/{conversation_id}/history")
async def get_conversation_history(conversation_id: str):
    """
    Get conversation history for a specific conversation
    """
    try:
        history = chatbot.conversation_history.get(conversation_id, [])
        
        return {
            "conversation_id": conversation_id,
            "messages": history,
            "total_messages": len(history),
            "last_updated": datetime.now().isoformat()
        }
        
    except Exception as e:
        logger.error(f"Conversation history error: {str(e)}")
        raise HTTPException(
            status_code=500,
            detail="Could not retrieve conversation history"
        )

@router.delete("/conversation/{conversation_id}")
async def delete_conversation(conversation_id: str):
    """
    Delete a conversation and its history
    """
    try:
        if conversation_id in chatbot.conversation_history:
            del chatbot.conversation_history[conversation_id]
            return {
                "status": "deleted",
                "conversation_id": conversation_id,
                "timestamp": datetime.now().isoformat()
            }
        else:
            raise HTTPException(
                status_code=404,
                detail="Conversation not found"
            )
            
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Delete conversation error: {str(e)}")
        raise HTTPException(
            status_code=500,
            detail="Could not delete conversation"
        )

@router.post("/validate-profile")
async def validate_user_profile(profile: UserProfile):
    """
    Validate user profile data
    """
    try:
        # Profile is automatically validated by Pydantic
        return {
            "valid": True,
            "user_id": profile.user_id,
            "message": "Profile is valid"
        }
        
    except ValidationError as e:
        return {
            "valid": False,
            "errors": e.errors(),
            "message": "Profile validation failed"
        }

@router.get("/system-status")
async def system_status():
    """
    Get detailed system status information
    """
    try:
        # Check various system components
        status = {
            "timestamp": datetime.now().isoformat(),
            "version": "1.0.0",
            "environment": "production" if not settings.debug else "development",
            "components": {}
        }
        
        # LLM status
        try:
            status["components"]["llm"] = {
                "healthy": gemini_client.health_check(),
                "model": settings.gemini_model
            }
        except Exception as e:
            status["components"]["llm"] = {
                "healthy": False,
                "error": str(e)
            }
        
        # API keys status (without exposing the keys)
        status["components"]["api_keys"] = {
            "google_api_configured": bool(settings.google_api_key),
            "google_maps_configured": bool(settings.google_maps_api_key),
            "weather_api_configured": bool(settings.openweather_api_key),
            "news_api_configured": bool(settings.newsapi_key)
        }
        
        # Memory status
        import psutil
        process = psutil.Process()
        memory_info = process.memory_info()
        
        status["components"]["system"] = {
            "memory_usage_mb": memory_info.rss / 1024 / 1024,
            "cpu_percent": process.cpu_percent(),
            "active_conversations": len(chatbot.conversation_history)
        }
        
        return status
        
    except Exception as e:
        logger.error(f"System status error: {str(e)}")
        return {
            "timestamp": datetime.now().isoformat(),
            "error": "Could not retrieve system status",
            "details": str(e)
        }

# Error handlers
# Error handlers
async def http_exception_handler(request: Request, exc: HTTPException):
    """Handle HTTP exceptions.

    Installed app-wide (server/main.py), so it keeps FastAPI's own shape too: "detail" is what the
    mobile app shows the user, and headers such as Retry-After or WWW-Authenticate pass through.
    "error" stays for older readers.
    """
    return JSONResponse(
        status_code=exc.status_code,
        content={
            "detail": exc.detail,
            "error": exc.detail,
            "request_id": str(uuid.uuid4()),
            "timestamp": datetime.now().isoformat()  # Convert to ISO string
        },
        headers=getattr(exc, "headers", None),
    )

async def validation_exception_handler(request: Request, exc: ValidationError):
    """Handle validation errors"""
    return JSONResponse(
        status_code=422,
        content={
            "error": "Validation Error",
            "timestamp": datetime.now().isoformat(),  # Convert to ISO string
            "details": [
                {
                    "field": error.get("loc", ["unknown"])[-1],
                    "message": error.get("msg", "Invalid value"),
                    "code": error.get("type", "validation_error")
                }
                for error in exc.errors()
            ]
        }
    )
    
# Initialize API keys validation on startup
@router.on_event("startup")
async def startup_event():
    """Startup event to validate configuration"""
    logger.info("Tourist Safety Chatbot API starting up...")
    validate_api_keys()
    logger.info("Startup completed successfully")