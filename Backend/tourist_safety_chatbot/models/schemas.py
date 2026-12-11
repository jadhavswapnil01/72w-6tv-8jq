"""
Pydantic models for request/response schemas
"""
from typing import List, Optional, Dict, Any, Union
from pydantic import BaseModel, Field, validator
from datetime import datetime
from enum import Enum



class LocationCard(BaseModel):
    """Location information for places like hospitals, police stations"""
    place_id: str
    name: str
    address: str
    latitude: float
    longitude: float
    distance_km: Optional[float] = None
    place_type: str  # 'hospital', 'police', 'restaurant', etc.
    rating: Optional[float] = None
    phone: Optional[str] = None
    is_open: Optional[bool] = None
    photo_url: Optional[str] = None

class WeatherCard(BaseModel):
    """Weather information card"""
    location: str
    temperature: float
    feels_like: float
    description: str
    icon_code: str
    humidity: int
    wind_speed: float
    alerts: List[str] = Field(default_factory=list)

class NewsCard(BaseModel):
    """News article card"""
    title: str
    description: str
    url: str
    image_url: Optional[str] = None
    published_at: str
    source: str
    category: str

class ActionButton(BaseModel):
    """Interactive action button"""
    label: str
    action_type: str  # 'sos', 'navigate', 'call', 'share_location', etc.
    action_data: Dict[str, Any] = Field(default_factory=dict)
    color: str = 'primary'  # 'primary', 'error', 'warning', 'success'
    icon: str = 'action'

class QuickReply(BaseModel):
    """Quick reply suggestion"""
    text: str
    action: Optional[str] = None

class RichChatResponse(BaseModel):
    """Enhanced response with visual components"""
    message: str
    
    # Visual components
    location_cards: List[LocationCard] = Field(default_factory=list)
    weather_card: Optional[WeatherCard] = None
    news_cards: List[NewsCard] = Field(default_factory=list)
    action_buttons: List[ActionButton] = Field(default_factory=list)
    quick_replies: List[QuickReply] = Field(default_factory=list)
    
    # Media
    image_url: Optional[str] = None
    map_url: Optional[str] = None
    
    # Metadata
    query_type: str
    confidence: float = 1.0
    tools_used: List[str] = Field(default_factory=list)
    processing_time: float = 0.0

class LanguagePreference(str, Enum):
    ENGLISH = "en"
    HINDI = "hi"
    SPANISH = "es"
    FRENCH = "fr"
    GERMAN = "de"
    ITALIAN = "it"
    PORTUGUESE = "pt"
    RUSSIAN = "ru"
    JAPANESE = "ja"
    KOREAN = "ko"
    CHINESE = "zh"
    ARABIC = "ar"

class QueryType(str, Enum):
    ITINERARY = "itinerary"
    SAFETY = "safety"
    EMERGENCY = "emergency"
    CULTURE = "culture"
    WEATHER = "weather"
    TRANSLATION = "translation"
    NAVIGATION = "navigation"
    NEWS = "news"
    GENERAL = "general"

class HealthProblem(BaseModel):
    condition: str
    severity: str = Field(default="mild", description="mild, moderate, severe")
    medications: List[str] = Field(default_factory=list)
    allergies: List[str] = Field(default_factory=list)

class EmergencyContact(BaseModel):
    name: str
    phone: str
    relationship: str
    country_code: Optional[str] = "+91"

class Location(BaseModel):
    latitude: float
    longitude: float
    address: Optional[str] = None
    city: Optional[str] = None
    state: Optional[str] = None
    country: Optional[str] = None
    country_code: Optional[str] = "IN"

class ItineraryItem(BaseModel):
    date: str
    location: str
    activities: List[str] = Field(default_factory=list)
    accommodation: Optional[str] = None
    transportation: Optional[str] = None
    notes: Optional[str] = None

# Around line 77 in UserProfile class
class UserProfile(BaseModel):
    user_id: str
    name: Optional[str] = None
    # None when the app has no recent position; agents then answer without one.
    location: Optional[Location] = None
    itinerary: List[ItineraryItem] = Field(default_factory=list)
    emergency_contacts: List[EmergencyContact] = Field(default_factory=list)
    health_problems: List[HealthProblem] = Field(default_factory=list)
    language_preference: LanguagePreference = LanguagePreference.ENGLISH
    dietary_restrictions: List[str] = Field(default_factory=list)
    accessibility_needs: List[str] = Field(default_factory=list)
    
    # ✅ ADD THIS VALIDATOR
    @validator('language_preference', pre=True)
    def normalize_language_preference(cls, v):
        """Accept both enum names and values"""
        if isinstance(v, str):
            # Try to match by value first (e.g., "en" -> ENGLISH)
            for member in LanguagePreference:
                if member.value == v.lower():
                    return member
            # Try to match by name (e.g., "ENGLISH" -> ENGLISH)
            try:
                return LanguagePreference[v.upper()]
            except KeyError:
                pass
        return v

class ChatRequest(BaseModel):
    message: str = Field(..., min_length=1, max_length=1000)
    user_profile: UserProfile
    conversation_id: Optional[str] = None
    context: Optional[Dict[str, Any]] = Field(default_factory=dict)

class SafetyAlert(BaseModel):
    level: str = Field(..., description="low, medium, high, critical")
    title: str
    description: str
    actions: List[str] = Field(default_factory=list)
    expires_at: Optional[datetime] = None

class WeatherInfo(BaseModel):
    location: str
    current_temp: float
    feels_like: float
    humidity: int
    description: str
    wind_speed: float
    alerts: List[SafetyAlert] = Field(default_factory=list)
    recommendations: List[str] = Field(default_factory=list)

class TranslationResult(BaseModel):
    original_text: str
    translated_text: str
    source_language: str
    target_language: str
    pronunciation: Optional[str] = None
    confidence: float = Field(default=1.0, ge=0.0, le=1.0)

class NewsItem(BaseModel):
    title: str
    description: Optional[str] = None
    url: str
    published_at: datetime
    source: str
    category: Optional[str] = None
    relevance_score: float = Field(default=0.0, ge=0.0, le=1.0)

class SearchResult(BaseModel):
    title: str
    description: str
    url: str
    source: str
    relevance_score: float = Field(default=0.0, ge=0.0, le=1.0)

class MapLocation(BaseModel):
    name: str
    address: str
    location: Location
    place_type: str
    rating: Optional[float] = None
    distance: Optional[float] = None  # in kilometers
    travel_time: Optional[int] = None  # in minutes
    phone: Optional[str] = None
    website: Optional[str] = None

class CulturalTip(BaseModel):
    category: str  # etiquette, customs, language, dress_code, etc.
    title: str
    description: str
    importance: str = Field(default="medium", description="low, medium, high")
    region: Optional[str] = None

class ChatResponse(BaseModel):
    response_id: str
    query_type: QueryType
    message: str
    confidence: float = Field(default=1.0, ge=0.0, le=1.0)
    
    # Context-specific data
    location_mentioned: Optional[str] = None
    safety_alerts: List[SafetyAlert] = Field(default_factory=list)
    weather_info: Optional[WeatherInfo] = None
    translations: List[TranslationResult] = Field(default_factory=list)
    news_items: List[NewsItem] = Field(default_factory=list)
    search_results: List[SearchResult] = Field(default_factory=list)
    map_locations: List[MapLocation] = Field(default_factory=list)
    cultural_tips: List[CulturalTip] = Field(default_factory=list)
    
    # Emergency information
    emergency_contacts: Optional[Dict[str, str]] = None
    
    # Follow-up suggestions
    suggestions: List[str] = Field(default_factory=list)
    
    # Tools used for transparency
    tools_used: List[str] = Field(default_factory=list)
    
    # Processing metadata
    processing_time: float = Field(default=0.0)
    timestamp: datetime = Field(default_factory=datetime.now)
    conversation_id: Optional[str] = None
    
    rich_response: Optional[RichChatResponse] = None
    response_format: str = "text"  # 'text', 'rich', 'emergency'

class ToolExecutionResult(BaseModel):
    tool_name: str
    success: bool
    result: Optional[Dict[str, Any]] = None
    error: Optional[str] = None
    execution_time: float = Field(default=0.0)

class ConversationHistory(BaseModel):
    conversation_id: str
    messages: List[Dict[str, Any]] = Field(default_factory=list)
    created_at: datetime = Field(default_factory=datetime.now)
    updated_at: datetime = Field(default_factory=datetime.now)
    user_id: str
    total_messages: int = Field(default=0)

# Error Models
class ErrorDetail(BaseModel):
    field: Optional[str] = None
    message: str
    code: Optional[str] = None

class ErrorResponse(BaseModel):
    error: str
    details: List[ErrorDetail] = Field(default_factory=list)
    request_id: Optional[str] = None
    timestamp: datetime = Field(default_factory=datetime.now)

# Health check model
class HealthCheck(BaseModel):
    status: str = "healthy"
    timestamp: datetime = Field(default_factory=datetime.now)
    version: str = "1.0.0"
    services: Dict[str, bool] = Field(default_factory=dict)

# API Rate limit model
class RateLimitInfo(BaseModel):
    requests_per_minute: int
    remaining_requests: int
    reset_time: datetime