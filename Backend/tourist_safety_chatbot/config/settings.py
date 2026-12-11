"""
Unified Configuration settings for the Tourist Safety Chatbot
READS FROM PARENT server/.env FILE ONLY
"""
import os
from typing import Optional
from pydantic_settings import BaseSettings

# NO load_dotenv() here - parent server/main.py already loaded it

class Settings(BaseSettings):
    # API Keys (from parent .env)
    google_api_key: str = os.getenv("GOOGLE_API_KEY", "")
    google_maps_api_key: str = os.getenv("GOOGLE_MAPS_API_KEY", "")
    google_translate_api_key: str = os.getenv("GOOGLE_TRANSLATE_API_KEY", "")
    openweather_api_key: str = os.getenv("OPENWEATHER_API_KEY", "")
    newsapi_key: str = os.getenv("NEWSAPI_KEY", "")
    newsdata_api_key: str = os.getenv("NEWSDATA_API_KEY", "")
    google_search_api_key: str = os.getenv("GOOGLE_SEARCH_API_KEY", "")
    google_search_engine_id: str = os.getenv("GOOGLE_SEARCH_ENGINE_ID", "")
    
    # Backend Integration (NEW)
    backend_base_url: str = os.getenv("BACKEND_BASE_URL", "http://127.0.0.1:8000")
    internal_api_secret: str = os.getenv("INTERNAL_API_SECRET", "")
    
    # FastAPI Settings
    debug: bool = os.getenv("DEBUG", "True").lower() == "true"
    host: str = os.getenv("HOST", "127.0.0.1")
    port: int = int(os.getenv("PORT", "8000"))
    
    # LLM Settings
    gemini_model: str = "gemini-2.0-flash-001"
    max_tokens: int = 4000
    temperature: float = 0.7
    
    # Chatbot Settings
    max_conversation_history: int = 20
    default_language: str = "en"
    
    # Tool Timeouts (in seconds)
    api_timeout: int = 30
    search_timeout: int = 15
    translate_timeout: int = 10
    internal_api_timeout: int = 10  # NEW
    
    # Rate Limiting
    max_requests_per_minute: int = 60
    
    # Proactive Features (NEW)
    proactive_monitoring_enabled: bool = True
    anomaly_check_interval: int = 60  # seconds
    group_safety_check_interval: int = 300  # 5 minutes
    
    class Config:
        case_sensitive = False

# Global settings instance
settings = Settings()

def validate_api_keys():
    """Validate that required API keys are present"""
    required_keys = {
        "GOOGLE_API_KEY": settings.google_api_key,
        "GOOGLE_MAPS_API_KEY": settings.google_maps_api_key,
    }
    
    missing_keys = [key for key, value in required_keys.items() if not value]
    
    if missing_keys:
        print(f"Warning: Missing required API keys: {', '.join(missing_keys)}")
        print("Some features may not work properly without these keys.")
    
    optional_keys = {
        "GOOGLE_SEARCH_API_KEY": settings.google_search_api_key,
    }
    
    missing_optional = [key for key, value in optional_keys.items() if not value]
    if missing_optional:
        print(f"Info: Optional API keys not set: {', '.join(missing_optional)}")
        print("Fallback services will be used where available.")

# Emergency contacts & settings tuned for India
EMERGENCY_CONTACTS = {
    "IN": {
        "emergency": "112",            # National emergency (ERSS / 112)
        "police": "100",
        "fire": "101",
        "ambulance": "102",            # Emergency ambulance number
        "medical_helpline": "104",     # Health helpline (state / centre variations exist)
        "disaster_management": "108",  # Disaster response / emergency response vehicle services
        "tourist_helpline": "1363",    # short code
        "tourist_helpline_tollfree": "1800-11-1363"
    },
    "default": {
        "emergency": "112",
        "police": "112",
        "fire": "101",
        "medical": "102",
        "tourist_helpline": "Contact local embassy"
    }
}

# Language codes relevant to India (ISO 639-1 where available; ISO-639-2/3 used where 2-letter not defined)
LANGUAGE_CODES = {
    "english": "en",
    "hindi": "hi",
    "bengali": "bn",
    "telugu": "te",
    "marathi": "mr",
    "tamil": "ta",
    "gujarati": "gu",
    "kannada": "kn",
    "malayalam": "ml",
    "odia": "or",
    "punjabi": "pa",
    "assamese": "as",
    "urdu": "ur",
    "nepali": "ne",
    # Some scheduled languages use 3-letter codes (ISO-639-2/3) — include if you need them:
    "santali": "sat",   # 3-letter
    "dogri": "doi",     # 3-letter
    "bodo": "brx",      # 3-letter
    "konkani": "kok"    # 3-letter
}

# News categories tuned for Indian usage (keeps your originals + weather/disaster/politics)
NEWS_CATEGORIES = [
    "general", "politics", "business", "technology",
    "sports", "entertainment", "health", "science",
    "tourism", "safety", "weather", "disaster"
]

# Weather thresholds adapted to Indian (IMD/NDMA/RSMC) guidance and units (Celsius, mm, kmph)
WEATHER_THRESHOLDS = {
    # IMD: heat wave criteria commonly uses >= 45°C (severe) and thresholds vary by region.
    "extreme_heat": 45,        # °C — IMD marks heat wave when max temp reaches/above ~45°C in many plains regions.
    "severe_heat": 47,         # °C — IMD uses >=47°C as severe heat wave in station-based criteria.
    # Cold wave definitions vary by region; for plains IMD uses <=4°C to declare a cold wave.
    "extreme_cold": 4,         # °C — IMD criterion (plain-stations) for cold-wave trigger (severe <=2°C)
    # High relative humidity (useful for heat-stress calculation)
    "high_humidity": 80,       # % relative humidity
    # IMD/RSMC: 'gale' / cyclonic thresholds often cited at ~62 kmph (34 knots)
    "high_wind": 62,           # km/h — threshold for gale/very strong winds (useful as 'high wind' cutoff)
    # IMD: heavy rainfall threshold for 'heavy rain' (24-hr) ~ 64.5 mm
    "heavy_rain": 64.5         # mm / 24 hours — IMD definition for heavy rainfall
}



# """
# Configuration settings for the Tourist Safety Chatbot
# """
# import os
# from typing import Optional
# from pydantic_settings import BaseSettings
# from dotenv import load_dotenv

# load_dotenv()

# class Settings(BaseSettings):
#     # API Keys
#     google_api_key: str = os.getenv("GOOGLE_API_KEY", "")
#     google_maps_api_key: str = os.getenv("GOOGLE_MAPS_API_KEY", "")
#     google_translate_api_key: str = os.getenv("GOOGLE_TRANSLATE_API_KEY", "")
#     openweather_api_key: str = os.getenv("OPENWEATHER_API_KEY", "")
#     newsapi_key: str = os.getenv("NEWSAPI_KEY", "")
#     newsdata_api_key: str = os.getenv("NEWSDATA_API_KEY", "")
#     google_search_api_key: str = os.getenv("GOOGLE_SEARCH_API_KEY", "")
#     google_search_engine_id: str = os.getenv("GOOGLE_SEARCH_ENGINE_ID", "")
#     streetmapview_api_key: str = os.getenv("STREETMAPVIEW_API_KEY", "")
    
#     # FastAPI Settings
#     debug: bool = os.getenv("DEBUG", "True").lower() == "true"
#     host: str = os.getenv("HOST", "127.0.0.1")
#     port: int = int(os.getenv("PORT", "8000"))
    
#     # LLM Settings
#     gemini_model: str = "gemini-2.0-flash-001"
#     max_tokens: int = 4000
#     temperature: float = 0.7
    
#     # Chatbot Settings
#     max_conversation_history: int = 20
#     default_language: str = "en"
    
#     # Tool Timeouts (in seconds)
#     api_timeout: int = 30
#     search_timeout: int = 15
#     translate_timeout: int = 10
    
#     # Rate Limiting
#     max_requests_per_minute: int = 60
    
#     class Config:
#         case_sensitive = False

# # Global settings instance
# settings = Settings()

# # Validate required API keys
# def validate_api_keys():
#     """Validate that required API keys are present"""
#     required_keys = {
#         "GOOGLE_API_KEY": settings.google_api_key,
#         "GOOGLE_MAPS_API_KEY": settings.google_maps_api_key,
#     }
    
#     missing_keys = [key for key, value in required_keys.items() if not value]
    
#     if missing_keys:
#         print(f"Warning: Missing required API keys: {', '.join(missing_keys)}")
#         print("Some features may not work properly without these keys.")
    
#     # Optional keys with fallbacks
#     optional_keys = {
#         "GOOGLE_SEARCH_API_KEY": settings.google_search_api_key,
#         "STREETMAPVIEW_API_KEY": settings.streetmapview_api_key,
#     }
    
#     missing_optional = [key for key, value in optional_keys.items() if not value]
#     if missing_optional:
#         print(f"Info: Optional API keys not set: {', '.join(missing_optional)}")
#         print("Fallback services will be used where available.")

# # Emergency contacts by country (fallback data)
# EMERGENCY_CONTACTS = {
#     "IN": {  # India
#         "emergency": "112",
#         "police": "100",
#         "fire": "101",
#         "medical": "108",
#         "tourist_helpline": "1363"
#     },
#     "US": {  # United States
#         "emergency": "911",
#         "police": "911",
#         "fire": "911",
#         "medical": "911",
#         "tourist_helpline": "1-800-USA-1234"
#     },
#     "GB": {  # United Kingdom
#         "emergency": "999",
#         "police": "999",
#         "fire": "999",
#         "medical": "999",
#         "tourist_helpline": "44-20-7008-1500"
#     },
#     "default": {
#         "emergency": "112",  # International emergency number
#         "police": "112",
#         "fire": "112",
#         "medical": "112",
#         "tourist_helpline": "Contact local embassy"
#     }
# }

# # Language mappings for translation
# LANGUAGE_CODES = {
#     "english": "en",
#     "hindi": "hi",
#     "spanish": "es",
#     "french": "fr",
#     "german": "de",
#     "italian": "it",
#     "portuguese": "pt",
#     "russian": "ru",
#     "japanese": "ja",
#     "korean": "ko",
#     "chinese": "zh",
#     "arabic": "ar"
# }

# # Supported news categories
# NEWS_CATEGORIES = [
#     "general", "business", "entertainment", "health",
#     "science", "sports", "technology", "tourism", "safety"
# ]

# # Weather alert thresholds
# WEATHER_THRESHOLDS = {
#     "extreme_heat": 40,  # Celsius
#     "extreme_cold": 0,   # Celsius
#     "high_humidity": 80,  # Percentage
#     "high_wind": 10,     # m/s
#     "heavy_rain": 50     # mm/h
# }