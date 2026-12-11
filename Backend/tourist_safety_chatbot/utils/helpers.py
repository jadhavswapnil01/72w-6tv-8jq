"""
Utility functions for the Tourist Safety Chatbot
"""
import re
import hashlib
import json
import asyncio
from typing import Dict, Any, List, Optional, Union
from datetime import datetime, timedelta
import logging

logger = logging.getLogger(__name__)

def extract_location_from_text(text: str) -> Optional[str]:
    """Extract location mentions from text using simple patterns"""
    location_patterns = [
        r'\bin\s+([A-Z][a-zA-Z\s]+(?:,\s*[A-Z][a-zA-Z\s]+)*)',
        r'\bat\s+([A-Z][a-zA-Z\s]+(?:,\s*[A-Z][a-zA-Z\s]+)*)',
        r'\bnear\s+([A-Z][a-zA-Z\s]+(?:,\s*[A-Z][a-zA-Z\s]+)*)',
        r'\bfrom\s+([A-Z][a-zA-Z\s]+(?:,\s*[A-Z][a-zA-Z\s]+)*)',
        r'\bto\s+([A-Z][a-zA-Z\s]+(?:,\s*[A-Z][a-zA-Z\s]+)*)',
    ]
    
    for pattern in location_patterns:
        matches = re.findall(pattern, text)
        if matches:
            location = matches[0].strip()
            # Filter out common non-location words
            non_locations = ['Help', 'Please', 'Thanks', 'Hello', 'Yes', 'No', 'Can', 'Will', 'Should']
            if location not in non_locations and len(location) > 2:
                return location
    
    return None

def detect_emergency_keywords(text: str) -> Dict[str, Any]:
    """Detect emergency-related keywords in text"""
    emergency_keywords = {
        'critical': ['emergency', 'urgent', 'crisis', 'danger', 'life threatening'],
        'medical': ['injured', 'hurt', 'pain', 'sick', 'hospital', 'doctor', 'ambulance', 'medical'],
        'security': ['help', 'attacked', 'robbed', 'stolen', 'police', 'crime', 'assault'],
        'disaster': ['earthquake', 'flood', 'fire', 'storm', 'tsunami', 'disaster', 'evacuation']
    }
    
    text_lower = text.lower()
    detected_categories = []
    urgency_level = 'low'
    
    for category, keywords in emergency_keywords.items():
        if any(keyword in text_lower for keyword in keywords):
            detected_categories.append(category)
            if category == 'critical':
                urgency_level = 'critical'
            elif category in ['medical', 'security'] and urgency_level != 'critical':
                urgency_level = 'high'
            elif urgency_level == 'low':
                urgency_level = 'medium'
    
    return {
        'is_emergency': len(detected_categories) > 0,
        'categories': detected_categories,
        'urgency_level': urgency_level,
        'keywords_found': [kw for cat, keywords in emergency_keywords.items() 
                          for kw in keywords if kw in text_lower]
    }

def clean_and_validate_input(text: str, max_length: int = 1000) -> str:
    """Clean and validate user input"""
    if not isinstance(text, str):
        return ""
    
    # Remove excessive whitespace
    text = re.sub(r'\s+', ' ', text.strip())
    
    # Remove potentially harmful characters
    text = re.sub(r'[<>]', '', text)
    
    # Truncate if too long
    if len(text) > max_length:
        text = text[:max_length].strip()
        # Try to end at a word boundary
        last_space = text.rfind(' ')
        if last_space > max_length * 0.8:
            text = text[:last_space]
        text += "..."
    
    return text

def format_emergency_contacts(contacts: List[Dict[str, Any]]) -> str:
    """Format emergency contacts for display"""
    if not contacts:
        return "No emergency contacts available"
    
    formatted = "Emergency Contacts:\n"
    for contact in contacts:
        name = contact.get('name', 'Unknown')
        phone = contact.get('phone', 'No phone')
        relationship = contact.get('relationship', '')
        formatted += f"• {name}"
        if relationship:
            formatted += f" ({relationship})"
        formatted += f": {phone}\n"
    
    return formatted.strip()

def calculate_distance(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Calculate distance between two points using Haversine formula (in kilometers)"""
    import math
    
    # Convert to radians
    lat1, lon1, lat2, lon2 = map(math.radians, [lat1, lon1, lat2, lon2])
    
    # Haversine formula
    dlat = lat2 - lat1
    dlon = lon2 - lon1
    a = math.sin(dlat/2)**2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon/2)**2
    c = 2 * math.asin(math.sqrt(a))
    
    # Radius of earth in kilometers
    r = 6371
    
    return c * r

def parse_coordinates(coord_str: str) -> Optional[Dict[str, float]]:
    """Parse coordinate string to lat/lon dictionary"""
    # Pattern for decimal degrees
    decimal_pattern = r'(-?\d+\.?\d*),\s*(-?\d+\.?\d*)'
    match = re.search(decimal_pattern, coord_str)
    
    if match:
        try:
            lat, lon = float(match.group(1)), float(match.group(2))
            if -90 <= lat <= 90 and -180 <= lon <= 180:
                return {'latitude': lat, 'longitude': lon}
        except ValueError:
            pass
    
    return None

def format_weather_alert(alert: Dict[str, Any]) -> str:
    """Format weather alert for display"""
    level_icons = {
        'low': '🟡',
        'medium': '🟠', 
        'high': '🔴',
        'critical': '🚨'
    }
    
    level = alert.get('level', 'low')
    title = alert.get('title', 'Weather Alert')
    description = alert.get('description', '')
    actions = alert.get('actions', [])
    
    formatted = f"{level_icons.get(level, '⚠️')} {title.upper()}\n"
    if description:
        formatted += f"{description}\n"
    
    if actions:
        formatted += "Actions to take:\n"
        for action in actions:
            formatted += f"• {action}\n"
    
    return formatted.strip()

def sanitize_url(url: str) -> str:
    """Sanitize URL for safety"""
    if not isinstance(url, str):
        return ""
    
    # Remove potentially harmful protocols
    dangerous_protocols = ['javascript:', 'data:', 'vbscript:', 'file:']
    url_lower = url.lower().strip()
    
    for protocol in dangerous_protocols:
        if url_lower.startswith(protocol):
            return ""
    
    # Ensure it starts with http or https
    if not url_lower.startswith(('http://', 'https://')):
        if url.startswith('//'):
            url = 'https:' + url
        elif not url.startswith('/'):
            url = 'https://' + url
    
    return url

def extract_phone_numbers(text: str) -> List[str]:
    """Extract phone numbers from text"""
    # Pattern for international phone numbers
    phone_patterns = [
        r'\+\d{1,3}[-.\s]?\d{1,4}[-.\s]?\d{1,4}[-.\s]?\d{1,9}',  # International
        r'\b\d{3}[-.\s]?\d{3}[-.\s]?\d{4}\b',  # US format
        r'\b\d{10}\b',  # 10 digits
    ]
    
    phones = []
    for pattern in phone_patterns:
        matches = re.findall(pattern, text)
        phones.extend(matches)
    
    # Clean and deduplicate
    cleaned_phones = []
    for phone in phones:
        cleaned = re.sub(r'[-.\s]', '', phone)
        if len(cleaned) >= 10 and cleaned not in cleaned_phones:
            cleaned_phones.append(cleaned)
    
    return cleaned_phones

def create_cache_key(*args) -> str:
    """Create a cache key from arguments"""
    key_str = '|'.join(str(arg) for arg in args)
    return hashlib.md5(key_str.encode()).hexdigest()

def is_valid_email(email: str) -> bool:
    """Validate email address"""
    pattern = r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$'
    return re.match(pattern, email) is not None

def format_duration(seconds: float) -> str:
    """Format duration in human-readable format"""
    if seconds < 60:
        return f"{seconds:.1f} seconds"
    elif seconds < 3600:
        minutes = seconds / 60
        return f"{minutes:.1f} minutes"
    else:
        hours = seconds / 3600
        return f"{hours:.1f} hours"

def truncate_text(text: str, max_length: int = 200, suffix: str = "...") -> str:
    """Truncate text to specified length"""
    if len(text) <= max_length:
        return text
    
    truncated = text[:max_length - len(suffix)]
    # Try to end at word boundary
    last_space = truncated.rfind(' ')
    if last_space > max_length * 0.7:
        truncated = truncated[:last_space]
    
    return truncated + suffix

def validate_coordinates(lat: float, lon: float) -> bool:
    """Validate latitude and longitude values"""
    return -90 <= lat <= 90 and -180 <= lon <= 180

def extract_language_from_text(text: str) -> Optional[str]:
    """Simple language detection based on common patterns"""
    language_patterns = {
        'hi': ['नमस्ते', 'धन्यवाद', 'कैसे', 'क्या', 'है'],
        'es': ['hola', 'gracias', 'por favor', 'sí', 'no'],
        'fr': ['bonjour', 'merci', 's\'il vous plaît', 'oui', 'non'],
        'de': ['hallo', 'danke', 'bitte', 'ja', 'nein'],
        'ja': ['こんにちは', 'ありがとう', 'すみません'],
        'ar': ['مرحبا', 'شكرا', 'من فضلك'],
        'zh': ['你好', '谢谢', '请'],
        'ru': ['привет', 'спасибо', 'пожалуйста']
    }
    
    text_lower = text.lower()
    
    for lang, patterns in language_patterns.items():
        if any(pattern in text_lower for pattern in patterns):
            return lang
    
    return 'en'  # Default to English

def format_cultural_tip(tip: Dict[str, Any]) -> str:
    """Format cultural tip for display"""
    category = tip.get('category', 'General').title()
    title = tip.get('title', '')
    description = tip.get('description', '')
    importance = tip.get('importance', 'medium')
    
    importance_icons = {
        'low': 'ℹ️',
        'medium': '⚠️',
        'high': '🚨'
    }
    
    formatted = f"{importance_icons.get(importance, 'ℹ️')} {category}"
    if title:
        formatted += f": {title}"
    formatted += "\n"
    
    if description:
        formatted += f"{description}\n"
    
    return formatted.strip()

def parse_query_for_tools(query: str) -> List[str]:
    """Parse query to determine which tools might be needed"""
    tools_needed = []
    query_lower = query.lower()
    
    # Weather-related
    weather_keywords = ['weather', 'temperature', 'rain', 'storm', 'forecast', 'climate']
    if any(keyword in query_lower for keyword in weather_keywords):
        tools_needed.append('weather')
    
    # Translation-related
    translate_keywords = ['translate', 'language', 'speak', 'say', 'how do you say']
    if any(keyword in query_lower for keyword in translate_keywords):
        tools_needed.append('translator')
    
    # Maps/navigation-related
    maps_keywords = ['where', 'direction', 'route', 'navigate', 'location', 'address', 'nearby']
    if any(keyword in query_lower for keyword in maps_keywords):
        tools_needed.append('maps')
    
    # News-related
    news_keywords = ['news', 'latest', 'current', 'happening', 'events']
    if any(keyword in query_lower for keyword in news_keywords):
        tools_needed.append('news')
    
    # Safety-related
    safety_keywords = ['safe', 'safety', 'dangerous', 'crime', 'security', 'warning']
    if any(keyword in query_lower for keyword in safety_keywords):
        tools_needed.extend(['news', 'search'])
    
    # Wikipedia-related
    wiki_keywords = ['tell me about', 'what is', 'history', 'culture', 'information about']
    if any(keyword in query_lower for keyword in wiki_keywords):
        tools_needed.append('wiki')
    
    # Always include search as fallback
    if not tools_needed or 'search' not in tools_needed:
        tools_needed.append('search')
    
    return list(set(tools_needed))  # Remove duplicates

class AsyncCache:
    """Simple async cache implementation"""
    
    def __init__(self, ttl_seconds: int = 300):  # 5 minutes default
        self.cache = {}
        self.ttl_seconds = ttl_seconds
    
    async def get(self, key: str) -> Optional[Any]:
        """Get value from cache"""
        if key in self.cache:
            value, timestamp = self.cache[key]
            if datetime.now().timestamp() - timestamp < self.ttl_seconds:
                return value
            else:
                del self.cache[key]
        return None
    
    async def set(self, key: str, value: Any) -> None:
        """Set value in cache"""
        self.cache[key] = (value, datetime.now().timestamp())
    
    async def clear_expired(self) -> None:
        """Clear expired entries"""
        current_time = datetime.now().timestamp()
        expired_keys = [
            key for key, (_, timestamp) in self.cache.items()
            if current_time - timestamp >= self.ttl_seconds
        ]
        for key in expired_keys:
            del self.cache[key]

# Global cache instance
cache = AsyncCache(ttl_seconds=300)

def get_country_code_from_location(location_str: str) -> str:
    """Extract country code from location string"""
    country_mappings = {
        'india': 'IN', 'usa': 'US', 'united states': 'US',
        'uk': 'GB', 'united kingdom': 'GB', 'britain': 'GB',
        'canada': 'CA', 'australia': 'AU', 'germany': 'DE',
        'france': 'FR', 'spain': 'ES', 'italy': 'IT',
        'japan': 'JP', 'china': 'CN', 'russia': 'RU',
        'brazil': 'BR', 'mexico': 'MX'
    }
    
    location_lower = location_str.lower()
    for country, code in country_mappings.items():
        if country in location_lower:
            return code
    
    return 'default'

def format_response_for_json(data: Any) -> Any:
    """Format data to be JSON serializable"""
    if isinstance(data, datetime):
        return data.isoformat()
    elif isinstance(data, (set, frozenset)):
        return list(data)
    elif isinstance(data, dict):
        return {k: format_response_for_json(v) for k, v in data.items()}
    elif isinstance(data, (list, tuple)):
        return [format_response_for_json(item) for item in data]
    else:
        return data