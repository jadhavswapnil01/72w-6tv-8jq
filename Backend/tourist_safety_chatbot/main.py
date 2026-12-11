"""
Main FastAPI application for Tourist Safety Chatbot
"""
import logging
import sys
import uvicorn
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse
from fastapi.exceptions import RequestValidationError

from api.routes import router
from config.settings import settings
from models.schemas import ErrorResponse

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s',
    handlers=[
        logging.StreamHandler(sys.stdout),
        logging.FileHandler('tourist_safety_chatbot.log')
    ]
)

logger = logging.getLogger(__name__)

@asynccontextmanager
async def lifespan(app: FastAPI):
    """Application lifespan management"""
    logger.info("🚀 Tourist Safety Chatbot is starting up...")
    
    # Startup
    try:
        # Validate configuration
        from config.settings import validate_api_keys
        validate_api_keys()
        
        # Test LLM connection
        from utils.llm_client import gemini_client
        if gemini_client.health_check():
            logger.info("✅ LLM service is healthy")
        else:
            logger.warning("⚠️  LLM service health check failed")
        
        logger.info("✅ Startup completed successfully")
        
    except Exception as e:
        logger.error(f"❌ Startup failed: {str(e)}")
        # Continue anyway to allow health checks
    
    yield
    
    # Shutdown
    logger.info("👋 Tourist Safety Chatbot is shutting down...")

# Create FastAPI app
app = FastAPI(
    title="Tourist Safety Chatbot API",
    description="""
    A comprehensive AI-powered chatbot for tourist safety and assistance.
    
    ## Features
    
    * **Real-time Chat**: Intelligent conversations with context awareness
    * **Multi-language Support**: Translation services for global tourists
    * **Safety Alerts**: Weather warnings and local safety information
    * **Emergency Assistance**: Immediate help and emergency contacts
    * **Local Information**: Maps, attractions, and cultural guidance
    * **News Updates**: Tourism and safety-related news
    
    ## Tools Integrated
    
    * Google Translate API for language support
    * Google Maps API for location services
    * OpenWeatherMap for weather information
    * NewsAPI and NewsData for current events
    * Wikipedia for educational content
    * Google Custom Search for web information
    
    ## Usage
    
    Send a POST request to `/chat` with your message and user profile.
    The chatbot will analyze your query and provide comprehensive assistance
    using appropriate tools and AI reasoning.
    
    For emergencies, use the `/emergency` endpoint for immediate assistance.
    """,
    version="1.0.0",
    contact={
        "name": "Tourist Safety Chatbot Support",
        "email": "support@touristsafety.ai"
    },
    license_info={
        "name": "MIT",
        "url": "https://opensource.org/licenses/MIT"
    },
    lifespan=lifespan,
    docs_url="/docs" if settings.debug else None,
    redoc_url="/redoc" if settings.debug else None
)

# Middleware
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"] if settings.debug else ["https://yourdomain.com"],
    allow_credentials=True,
    allow_methods=["GET", "POST", "PUT", "DELETE"],
    allow_headers=["*"],
)

app.add_middleware(GZipMiddleware, minimum_size=1000)

# Custom middleware for request logging
@app.middleware("http")
async def log_requests(request: Request, call_next):
    """Log all requests"""
    start_time = time.time()
    
    # Skip logging for health checks
    if request.url.path not in ["/health", "/docs", "/redoc", "/openapi.json"]:
        logger.info(f"📥 {request.method} {request.url.path} - {request.client.host}")
    
    response = await call_next(request)
    
    process_time = time.time() - start_time
    
    if request.url.path not in ["/health", "/docs", "/redoc", "/openapi.json"]:
        logger.info(f"📤 {request.method} {request.url.path} - {response.status_code} - {process_time:.2f}s")
    
    response.headers["X-Process-Time"] = str(process_time)
    return response

# Include routes
app.include_router(router, prefix="/api/v1", tags=["chatbot"])

# Root endpoint
@app.get("/")
async def root():
    """Root endpoint with API information"""
    return {
        "message": "Welcome to Tourist Safety Chatbot API",
        "version": "1.0.0",
        "status": "operational",
        "documentation": "/docs",
        "health_check": "/api/v1/health",
        "chat_endpoint": "/api/v1/chat",
        "emergency_endpoint": "/api/v1/emergency"
    }

# Global exception handlers
@app.exception_handler(RequestValidationError)
async def validation_exception_handler(request: Request, exc: RequestValidationError):
    """Handle request validation errors"""
    return JSONResponse(
        status_code=422,
        content=ErrorResponse(
            error="Invalid request data",
            details=[
                {
                    "field": ".".join(str(x) for x in error["loc"]),
                    "message": error["msg"],
                    "code": error["type"]
                }
                for error in exc.errors()
            ]
        ).dict()
    )

@app.exception_handler(500)
async def internal_server_error_handler(request: Request, exc: Exception):
    """Handle internal server errors"""
    logger.error(f"Internal server error: {str(exc)}")
    return JSONResponse(
        status_code=500,
        content=ErrorResponse(
            error="Internal server error",
            details=[{"message": "An unexpected error occurred"}]
        ).dict()
    )

# Add time import for middleware
import time

if __name__ == "__main__":
    # Run the application
    uvicorn.run(
        "main:app",
        host=settings.host,
        port=settings.port,
        reload=settings.debug,
        log_level="info" if not settings.debug else "debug"
    )