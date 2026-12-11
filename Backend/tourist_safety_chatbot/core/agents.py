"""
Complete Agents implementation for Tourist Safety Chatbot
Handles different types of tourist assistance scenarios
"""
import asyncio
import logging
import re
from typing import Dict, Any, List, Optional, Tuple
from datetime import datetime
import json

from models.schemas import QueryType, ChatRequest, UserProfile, SafetyAlert, WeatherInfo
from utils.llm_client import gemini_client
from tools.translator import create_translation_tool
from tools.search import create_search_tool
from tools.maps import create_maps_tool
from tools.news import create_news_tool
from tools.wiki import create_wiki_tool
from tools.weather import create_weather_tool
from config.settings import EMERGENCY_CONTACTS, LANGUAGE_CODES

logger = logging.getLogger(__name__)

class EmergencyAgent:
    """Specialized agent for handling emergency situations"""
    
    def __init__(self):
        self.priority_level = "critical"
        
    async def handle_emergency(
        self, 
        user_message: str, 
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle emergency situations with immediate response"""
        try:
            logger.critical(f"EMERGENCY DETECTED: {user_message[:100]}...")
            
            location = user_profile.location
            country_code = location.country_code if location else "default"
            
            # Get emergency contacts for the country
            emergency_contacts = EMERGENCY_CONTACTS.get(country_code, EMERGENCY_CONTACTS["default"])
            
            # Extract emergency type from message
            emergency_type = self._classify_emergency_type(user_message)
            
            # Get specific emergency guidance
            emergency_guidance = self._get_emergency_guidance(emergency_type, location)
            
            # Try to get nearby emergency services
            nearby_services = {}
            if location and location.latitude and location.longitude:
                try:
                    async with await create_maps_tool() as maps_tool:
                        services_result = await maps_tool.get_emergency_services(
                            (location.latitude, location.longitude),
                            radius=5000
                        )
                        nearby_services = services_result.get("emergency_services", {})
                except Exception as e:
                    logger.error(f"Error getting emergency services: {str(e)}")
            
            # Build comprehensive emergency response
            emergency_response = {
                "type": "emergency",
                "emergency_type": emergency_type,
                "priority": "CRITICAL",
                "local_emergency_numbers": emergency_contacts,
                "user_emergency_contacts": user_profile.emergency_contacts,
                "current_location": {
                    "city": location.city if location else "Unknown",
                    "country": location.country if location else "Unknown",
                    "coordinates": f"{location.latitude}, {location.longitude}" if location else "Not available"
                },
                "immediate_actions": self._get_immediate_actions(emergency_type),
                "nearby_services": nearby_services,
                "emergency_guidance": emergency_guidance,
                "user_profile_summary": {
                    "name": user_profile.name,
                    "health_issues": [hp.condition for hp in user_profile.health_problems],
                    "emergency_contact": user_profile.emergency_contacts[0].dict() if user_profile.emergency_contacts else None
                }
            }
            
            # Generate personalized emergency message
            emergency_message = self._generate_emergency_message(emergency_response, user_profile)
            
            return {
                "success": True,
                "message": emergency_message,
                "emergency_data": emergency_response,
                "requires_immediate_action": True,
                "tools_used": ["emergency_handler", "maps"]
            }
            
        except Exception as e:
            logger.error(f"Emergency handling error: {str(e)}")
            # Even in error, provide basic emergency info
            return {
                "success": False,
                "message": "🚨 EMERGENCY DETECTED 🚨\n\nCall local emergency services immediately:\n• International: 112\n• Your location emergency number varies by country\n\nStay calm and get to safety first.",
                "error": str(e),
                "requires_immediate_action": True,
                "tools_used": ["emergency_handler"]
            }
    
    def _classify_emergency_type(self, message: str) -> str:
        """Classify the type of emergency from the message"""
        message_lower = message.lower()
        
        medical_keywords = ["injured", "hurt", "pain", "sick", "medical", "hospital", "doctor", "ambulance", "heart", "breathing"]
        if any(keyword in message_lower for keyword in medical_keywords):
            return "medical"
        
        security_keywords = ["robbed", "attacked", "stolen", "crime", "police", "assault", "threatened"]
        if any(keyword in message_lower for keyword in security_keywords):
            return "security"
        
        disaster_keywords = ["fire", "earthquake", "flood", "disaster", "evacuation", "tsunami"]
        if any(keyword in message_lower for keyword in disaster_keywords):
            return "natural_disaster"
        
        lost_keywords = ["lost", "missing", "can't find", "stranded", "stuck"]
        if any(keyword in message_lower for keyword in lost_keywords):
            return "lost"
        
        return "general"
    
    def _get_emergency_guidance(self, emergency_type: str, location: Optional[object] = None) -> List[str]:
        """Get specific guidance based on emergency type"""
        guidance = {
            "medical": [
                "Call emergency medical services immediately",
                "Do not move if you suspect spinal injury",
                "Apply pressure to bleeding wounds with clean cloth",
                "Stay calm and breathe slowly",
                "If conscious, stay awake and alert"
            ],
            "security": [
                "Get to a safe location immediately",
                "Call police as soon as you're safe",
                "Do not pursue attackers or try to recover stolen items",
                "Note descriptions of perpetrators if safe to do so",
                "Contact your embassy if you're a foreign tourist"
            ],
            "natural_disaster": [
                "Follow local evacuation orders immediately",
                "Get to higher ground if flooding",
                "Take cover under sturdy furniture if earthquake",
                "Stay away from windows and glass",
                "Listen to local emergency broadcasts"
            ],
            "lost": [
                "Stay calm and stay where you are if safe",
                "Call for help using emergency numbers",
                "Use your phone GPS or ask locals for directions",
                "Head to nearest police station or tourist information",
                "Contact your hotel or accommodation"
            ]
        }
        
        return guidance.get(emergency_type, [
            "Stay calm and assess your situation",
            "Call appropriate emergency services",
            "Get to a safe location if possible",
            "Contact local authorities for assistance"
        ])
    
    def _get_immediate_actions(self, emergency_type: str) -> List[str]:
        """Get immediate action items"""
        base_actions = [
            "🚨 Call emergency services if in immediate danger",
            "📍 Share your location with emergency services",
            "📞 Contact your emergency contact when safe",
            "🆔 Have your ID and tourist information ready"
        ]
        
        type_specific = {
            "medical": ["🏥 Get medical attention immediately", "💊 Mention any medications you're taking"],
            "security": ["🏃 Get to safety first", "👮 Report to police when safe"],
            "natural_disaster": ["📻 Listen to emergency broadcasts", "🏃 Follow evacuation instructions"],
            "lost": ["📱 Use GPS or maps app", "🏨 Contact your accommodation"]
        }
        
        return base_actions + type_specific.get(emergency_type, [])
    
    def _generate_emergency_message(self, emergency_data: Dict[str, Any], user_profile: UserProfile) -> str:
        """Generate personalized emergency response message"""
        emergency_type = emergency_data["emergency_type"]
        contacts = emergency_data["local_emergency_numbers"]
        
        message = f"🚨 EMERGENCY RESPONSE ACTIVATED 🚨\n\n"
        message += f"Emergency Type: {emergency_type.title()}\n"
        message += f"Location: {emergency_data['current_location']['city']}\n\n"
        
        message += "📞 EMERGENCY CONTACTS:\n"
        for service, number in contacts.items():
            message += f"• {service.title()}: {number}\n"
        
        message += f"\n⚡ IMMEDIATE ACTIONS:\n"
        for action in emergency_data["immediate_actions"][:4]:
            message += f"{action}\n"
        
        if user_profile.emergency_contacts:
            contact = user_profile.emergency_contacts[0]
            message += f"\n👥 Your Emergency Contact:\n{contact.name} ({contact.relationship}): {contact.phone}"
        
        message += f"\n\n🆔 Your Tourist ID: {user_profile.name}\n"
        
        if emergency_data["nearby_services"]:
            message += "\n🏥 Nearby Emergency Services found - check detailed response for locations"
        
        return message

class SafetyAgent:
    """Agent specialized in safety and security information"""
    
    async def handle_safety_query(
        self, 
        user_message: str, 
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle safety-related queries"""
        try:
            location = user_profile.location
            location_name = location.city if location else "general area"
            
            # Gather safety information from multiple sources
            safety_data = {}
            tools_used = []
            
            # Get news about safety issues
            try:
                async with await create_news_tool() as news_tool:
                    safety_news = await news_tool.get_safety_news(location_name, 3)
                    safety_data["news"] = safety_news
                    tools_used.append("news")
            except Exception as e:
                logger.error(f"Error getting safety news: {str(e)}")
            
            # Get search results for safety information
            try:
                async with await create_search_tool() as search_tool:
                    safety_search = await search_tool.search_safety_info(location_name, "general")
                    safety_data["search"] = safety_search
                    tools_used.append("search")
            except Exception as e:
                logger.error(f"Error getting safety search results: {str(e)}")
            
            # Generate safety assessment using LLM
            safety_context = {
                "user_profile": user_profile.dict(),
                "location": location_name,
                "safety_data": safety_data,
                "query": user_message
            }
            
            safety_prompt = self._build_safety_prompt(user_message, safety_context)
            safety_response = await gemini_client.agenerate_response(safety_prompt)
            
            # Parse and structure the response
            safety_alerts = self._extract_safety_alerts(safety_data)
            recommendations = self._generate_safety_recommendations(location_name, user_profile)
            
            return {
                "success": True,
                "message": safety_response,
                "safety_alerts": safety_alerts,
                "recommendations": recommendations,
                "safety_data": safety_data,
                "location_assessed": location_name,
                "tools_used": tools_used
            }
            
        except Exception as e:
            logger.error(f"Safety query handling error: {str(e)}")
            return {
                "success": False,
                "message": "I couldn't retrieve current safety information, but here are general safety tips: Stay aware of your surroundings, keep important documents secure, avoid displaying valuables, and trust your instincts.",
                "error": str(e),
                "tools_used": ["safety_fallback"]
            }
    
    def _build_safety_prompt(self, query: str, context: Dict[str, Any]) -> str:
        """Build safety-focused prompt"""
        return f"""
        As a tourist safety expert, analyze the safety situation for this query:
        
        Query: {query}
        Location: {context['location']}
        
        Available safety data:
        {json.dumps(context['safety_data'], indent=2)}
        
        Provide a comprehensive safety assessment including:
        1. Current safety level (Low/Medium/High risk)
        2. Specific safety concerns for tourists
        3. Practical safety recommendations
        4. Emergency preparedness advice
        
        Be factual, balanced, and practical. Focus on actionable advice.
        """
    
    def _extract_safety_alerts(self, safety_data: Dict[str, Any]) -> List[Dict[str, Any]]:
        """Extract safety alerts from gathered data"""
        alerts = []
        
        # Process news for safety alerts
        news_data = safety_data.get("news", {})
        if news_data.get("success") and news_data.get("articles"):
            for article in news_data["articles"]:
                if any(keyword in article.get("title", "").lower() for keyword in ["warning", "alert", "danger", "crime", "security"]):
                    alerts.append({
                        "level": "medium",
                        "type": "news_alert",
                        "title": article.get("title", ""),
                        "description": article.get("description", ""),
                        "source": article.get("source", ""),
                        "published": article.get("published_at", "")
                    })
        
        return alerts[:3]  # Limit to 3 most relevant alerts
    
    def _generate_safety_recommendations(self, location: str, user_profile: UserProfile) -> List[str]:
        """Generate personalized safety recommendations"""
        recommendations = [
            f"Stay informed about current conditions in {location}",
            "Keep copies of important documents in separate locations",
            "Share your itinerary with trusted contacts",
            "Avoid displaying expensive items or large amounts of cash",
            "Trust your instincts - if something feels wrong, leave",
            "Know local emergency numbers and your embassy contacts",
            "Use reputable transportation services"
        ]
        
        # Add health-specific recommendations if user has health issues
        if user_profile.health_problems:
            recommendations.extend([
                "Carry medical information and emergency medications",
                "Know locations of nearby hospitals and pharmacies",
                "Consider wearing medical alert identification"
            ])
        
        return recommendations

class WeatherAgent:
    """Agent specialized in weather information and alerts"""
    
    async def handle_weather_query(
        self, 
        user_message: str, 
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle weather-related queries"""
        try:
            location = user_profile.location
            location_name = location.city if location else None
            
            if not location_name:
                return {
                    "success": False,
                    "message": "I need your location to provide weather information. Please update your profile with your current city.",
                    "tools_used": ["weather_validator"]
                }
            
            # Get weather information
            async with await create_weather_tool() as weather_tool:
                weather_result = await weather_tool.get_weather(location_name, include_forecast=True, days=3)
            
            if not weather_result.get("success"):
                return {
                    "success": False,
                    "message": f"I couldn't retrieve weather information for {location_name}. Please check the location name and try again.",
                    "tools_used": ["weather"]
                }
            
            # Generate weather-focused response
            weather_context = {
                "user_profile": user_profile.dict(),
                "weather_data": weather_result,
                "query": user_message
            }
            
            weather_prompt = self._build_weather_prompt(user_message, weather_context)
            weather_response = await gemini_client.agenerate_response(weather_prompt)
            
            return {
                "success": True,
                "message": weather_response,
                "weather_info": weather_result,
                "location": location_name,
                "tools_used": ["weather"]
            }
            
        except Exception as e:
            logger.error(f"Weather query handling error: {str(e)}")
            return {
                "success": False,
                "message": "I couldn't retrieve weather information right now. Please check local weather services or apps for current conditions.",
                "error": str(e),
                "tools_used": ["weather_fallback"]
            }
    
    def _build_weather_prompt(self, query: str, context: Dict[str, Any]) -> str:
        """Build weather-focused prompt"""
        weather_data = context['weather_data']
        
        return f"""
        As a tourist weather advisor, provide helpful weather information:
        
        Query: {query}
        Weather Data: {json.dumps(weather_data, indent=2)}
        
        Provide:
        1. Current weather summary
        2. Tourist-relevant weather alerts
        3. Activity recommendations based on weather
        4. What to pack/wear suggestions
        5. Safety considerations for the weather conditions
        
        Make it practical and tourist-focused.
        """

class CulturalAgent:
    """Agent specialized in cultural information and etiquette"""
    
    async def handle_cultural_query(
        self, 
        user_message: str, 
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle cultural and etiquette queries"""
        try:
            location = user_profile.location
            location_name = location.city if location else location.country if location else "general"
            
            # Get cultural information from Wikipedia
            cultural_info = {}
            tools_used = []
            
            try:
                async with await create_wiki_tool() as wiki_tool:
                    cultural_result = await wiki_tool.get_cultural_info(location_name)
                    cultural_info["wiki"] = cultural_result
                    tools_used.append("wiki")
            except Exception as e:
                logger.error(f"Error getting cultural info: {str(e)}")
            
            # Build cultural response using LLM
            cultural_context = {
                "user_profile": user_profile.dict(),
                "location": location_name,
                "cultural_data": cultural_info,
                "query": user_message
            }
            
            cultural_prompt = self._build_cultural_prompt(user_message, cultural_context)
            cultural_response = await gemini_client.agenerate_response(cultural_prompt)
            
            # Generate cultural tips
            cultural_tips = self._generate_cultural_tips(location_name)
            
            return {
                "success": True,
                "message": cultural_response,
                "cultural_tips": cultural_tips,
                "cultural_info": cultural_info,
                "location": location_name,
                "tools_used": tools_used
            }
            
        except Exception as e:
            logger.error(f"Cultural query handling error: {str(e)}")
            return {
                "success": False,
                "message": "I couldn't retrieve specific cultural information right now, but here are some general tips: Be respectful of local customs, dress appropriately for religious sites, learn basic greetings, and observe local etiquette.",
                "error": str(e),
                "tools_used": ["cultural_fallback"]
            }
    
    def _build_cultural_prompt(self, query: str, context: Dict[str, Any]) -> str:
        """Build culture-focused prompt"""
        return f"""
        As a cultural advisor for tourists, help with this query:
        
        Query: {query}
        Location: {context['location']}
        Cultural Information: {json.dumps(context['cultural_data'], indent=2)}
        
        Provide helpful guidance on:
        1. Local customs and traditions
        2. Appropriate behavior and etiquette
        3. Cultural do's and don'ts
        4. Dress codes and appropriate attire
        5. Language basics and useful phrases
        6. Religious and social sensitivities
        
        Be respectful, accurate, and practical.
        """
    
    def _generate_cultural_tips(self, location: str) -> List[Dict[str, Any]]:
        """Generate cultural tips for the location"""
        # Base cultural tips that apply to most locations
        base_tips = [
            {
                "category": "etiquette",
                "title": "Greeting Customs",
                "description": "Learn local greeting customs and use them appropriately",
                "importance": "medium"
            },
            {
                "category": "dress_code", 
                "title": "Appropriate Attire",
                "description": "Dress modestly, especially when visiting religious sites",
                "importance": "high"
            },
            {
                "category": "language",
                "title": "Basic Phrases",
                "description": "Learn 'hello', 'please', 'thank you', and 'excuse me' in the local language",
                "importance": "medium"
            },
            {
                "category": "customs",
                "title": "Tipping Practices", 
                "description": "Understand local tipping customs and expectations",
                "importance": "medium"
            }
        ]
        
        # Location-specific tips (simplified mapping)
        location_specific = {
            "india": [
                {"category": "customs", "title": "Remove Shoes", "description": "Remove shoes when entering homes and temples", "importance": "high"},
                {"category": "etiquette", "title": "Use Right Hand", "description": "Use your right hand for eating and greeting", "importance": "high"}
            ],
            "japan": [
                {"category": "etiquette", "title": "Bowing", "description": "Slight bow when greeting, deeper for respect", "importance": "high"},
                {"category": "customs", "title": "Shoes Off", "description": "Remove shoes in many indoor spaces", "importance": "high"}
            ],
            "arab": [
                {"category": "dress_code", "title": "Conservative Dress", "description": "Dress very conservatively, covering arms and legs", "importance": "high"},
                {"category": "customs", "title": "Ramadan Respect", "description": "Be respectful during Ramadan - avoid eating/drinking in public", "importance": "high"}
            ]
        }
        
        # Combine base tips with location-specific ones
        all_tips = base_tips.copy()
        location_lower = location.lower()
        
        for key, tips in location_specific.items():
            if key in location_lower:
                all_tips.extend(tips)
                break
        
        return all_tips

class TranslationAgent:
    """Agent specialized in translation and language assistance"""
    
    async def handle_translation_query(
        self, 
        user_message: str, 
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle translation requests"""
        try:
            # Parse translation request
            translation_request = self._parse_translation_request(user_message, user_profile)
            
            if not translation_request:
                return {
                    "success": False,
                    "message": "I couldn't understand your translation request. Please specify what you want to translate and to which language.",
                    "tools_used": ["translation_parser"]
                }
            
            # Perform translation
            async with await create_translation_tool() as translator:
                translation_result = await translator.translate_text(
                    translation_request["text"],
                    translation_request["target_language"],
                    translation_request["source_language"]
                )
            
            if not translation_result.get("success"):
                return {
                    "success": False,
                    "message": "I couldn't complete the translation. Please try again or rephrase your request.",
                    "tools_used": ["translator"]
                }
            
            # Format response
            response_message = self._format_translation_response(translation_result, translation_request)
            
            return {
                "success": True,
                "message": response_message,
                "translation_result": translation_result,
                "original_request": translation_request,
                "tools_used": ["translator"]
            }
            
        except Exception as e:
            logger.error(f"Translation query handling error: {str(e)}")
            return {
                "success": False,
                "message": "I encountered an error with the translation service. Please try again later.",
                "error": str(e),
                "tools_used": ["translation_fallback"]
            }
    
    def _parse_translation_request(self, message: str, user_profile: UserProfile) -> Optional[Dict[str, str]]:
        """Parse translation request from user message"""
        # Simple parsing logic - can be enhanced
        message_lower = message.lower()
        
        # Look for common translation patterns
        patterns = [
            r'translate ["\'](.+?)["\'] to (\w+)',
            r'how do you say ["\'](.+?)["\'] in (\w+)',
            r'what is ["\'](.+?)["\'] in (\w+)',
            r'say ["\'](.+?)["\'] in (\w+)'
        ]
        
        for pattern in patterns:
            match = re.search(pattern, message_lower)
            if match:
                text_to_translate = match.group(1)
                target_lang = match.group(2)
                
                # Map language names to codes
                target_code = LANGUAGE_CODES.get(target_lang.lower(), target_lang.lower())
                
                return {
                    "text": text_to_translate,
                    "target_language": target_code,
                    "source_language": "auto"
                }
        
        # If no specific pattern matched, use user's language preference
        if user_profile.language_preference:
            return {
                "text": message,
                "target_language": user_profile.language_preference.value,
                "source_language": "auto"
            }
        
        return None
    
    def _format_translation_response(self, translation_result: Dict[str, Any], request: Dict[str, str]) -> str:
        """Format translation response for display"""
        original = request["text"]
        translated = translation_result.get("translated_text", "Translation unavailable")
        source_lang = translation_result.get("source_language", "unknown")
        target_lang = translation_result.get("target_language", request["target_language"])
        confidence = translation_result.get("confidence", 0.0)
        pronunciation = translation_result.get("pronunciation", "")
        
        response = f"Translation Result:\n\n"
        response += f"Original ({source_lang}): {original}\n"
        response += f"Translation ({target_lang}): {translated}\n"
        
        if pronunciation and "not available" not in pronunciation.lower():
            response += f"\nPronunciation: {pronunciation}\n"
        
        if confidence > 0:
            response += f"\nConfidence: {confidence:.1%}\n"
        
        response += f"Service: {translation_result.get('service', 'Translation Service')}"
        
        return response

class NavigationAgent:
    """Agent specialized in navigation and location services"""
    
    async def handle_navigation_query(
        self,
        user_message: str,
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle navigation and direction requests"""
        try:
            location = user_profile.location
            current_location = f"{location.city}, {location.country}" if location else "Unknown location"
            
            # Parse navigation request
            nav_request = self._parse_navigation_request(user_message)
            
            navigation_data = {}
            tools_used = []
            
            # Get directions if origin and destination are specified
            if nav_request.get("type") == "directions" and nav_request.get("destination"):
                try:
                    async with await create_maps_tool() as maps_tool:
                        directions = await maps_tool.get_directions(
                            nav_request.get("origin", current_location),
                            nav_request["destination"],
                            nav_request.get("mode", "driving"),
                            nav_request.get("avoid", [])
                        )
                        navigation_data["directions"] = directions
                        tools_used.append("maps")
                except Exception as e:
                    logger.error(f"Error getting directions: {str(e)}")
            
            # Search for places if it's a place search
            elif nav_request.get("type") == "search":
                try:
                    async with await create_maps_tool() as maps_tool:
                        current_coords = (location.latitude, location.longitude) if location else None
                        places = await maps_tool.search_places(
                            nav_request.get("query", user_message),
                            current_coords,
                            nav_request.get("radius", 5000),
                            nav_request.get("place_type", "point_of_interest")
                        )
                        navigation_data["places"] = places
                        tools_used.append("maps")
                except Exception as e:
                    logger.error(f"Error searching places: {str(e)}")
            
            # Find nearby services
            elif nav_request.get("type") == "nearby":
                try:
                    async with await create_maps_tool() as maps_tool:
                        if location and location.latitude and location.longitude:
                            nearby = await maps_tool.find_nearby_services(
                                (location.latitude, location.longitude),
                                nav_request.get("service_type", "hospital"),
                                nav_request.get("radius", 2000)
                            )
                            navigation_data["nearby_services"] = nearby
                            tools_used.append("maps")
                except Exception as e:
                    logger.error(f"Error finding nearby services: {str(e)}")
            
            # Generate navigation response
            nav_context = {
                "user_profile": user_profile.dict(),
                "navigation_data": navigation_data,
                "nav_request": nav_request,
                "query": user_message
            }
            
            nav_prompt = self._build_navigation_prompt(user_message, nav_context)
            nav_response = await gemini_client.agenerate_response(nav_prompt)
            
            return {
                "success": True,
                "message": nav_response,
                "navigation_data": navigation_data,
                "navigation_type": nav_request.get("type", "general"),
                "tools_used": tools_used
            }
            
        except Exception as e:
            logger.error(f"Navigation query handling error: {str(e)}")
            return {
                "success": False,
                "message": "I couldn't provide navigation assistance right now. Please try using a maps app or ask locals for directions.",
                "error": str(e),
                "tools_used": ["navigation_fallback"]
            }
    
    def _parse_navigation_request(self, message: str) -> Dict[str, Any]:
        """Parse navigation request from user message"""
        message_lower = message.lower()
        
        # Direction patterns
        direction_patterns = [
            r"how to get from (.+) to (.+)",
            r"directions from (.+) to (.+)",
            r"route from (.+) to (.+)",
            r"navigate from (.+) to (.+)"
        ]
        
        for pattern in direction_patterns:
            match = re.search(pattern, message_lower)
            if match:
                return {
                    "type": "directions",
                    "origin": match.group(1).strip(),
                    "destination": match.group(2).strip(),
                    "mode": "driving"  # Default mode
                }
        
        # Simple destination patterns
        destination_patterns = [
            r"how to get to (.+)",
            r"directions to (.+)",
            r"navigate to (.+)",
            r"route to (.+)"
        ]
        
        for pattern in destination_patterns:
            match = re.search(pattern, message_lower)
            if match:
                return {
                    "type": "directions",
                    "destination": match.group(1).strip(),
                    "mode": "driving"
                }
        
        # Nearby service patterns
        nearby_patterns = [
            r"nearest (.+)",
            r"closest (.+)",
            r"find (.+) nearby",
            r"where is the (.+)"
        ]
        
        for pattern in nearby_patterns:
            match = re.search(pattern, message_lower)
            if match:
                service = match.group(1).strip()
                return {
                    "type": "nearby",
                    "service_type": service,
                    "radius": 2000
                }
        
        # General search
        return {
            "type": "search",
            "query": message,
            "place_type": "point_of_interest"
        }
    
    def _build_navigation_prompt(self, query: str, context: Dict[str, Any]) -> str:
        """Build navigation-focused prompt"""
        return f"""
        As a navigation assistant for tourists, help with this request:
        
        Query: {query}
        User Location: {context['user_profile']['location']['city'] if context['user_profile'].get('location') else 'Unknown'}
        Navigation Data: {json.dumps(context['navigation_data'], indent=2)}
        
        Provide helpful navigation guidance including:
        1. Clear directions or location information
        2. Transportation options available
        3. Estimated time and distance if available
        4. Safety considerations for the route
        5. Alternative options if needed
        
        Be practical and tourist-friendly.
        """

class ItineraryAgent:
    """Agent specialized in travel itinerary planning and management"""
    
    async def handle_itinerary_query(
        self,
        user_message: str,
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle itinerary planning and travel advice"""
        try:
            location = user_profile.location
            current_location = location.city if location else "general area"
            
            # Parse itinerary request
            itinerary_request = self._parse_itinerary_request(user_message, user_profile)
            
            # Gather information for itinerary planning
            itinerary_data = {}
            tools_used = []
            
            # Get attractions and places
            try:
                async with await create_search_tool() as search_tool:
                    attractions = await search_tool.search_tourism_info(
                        current_location,
                        "attractions"
                    )
                    itinerary_data["attractions"] = attractions
                    tools_used.append("search")
            except Exception as e:
                logger.error(f"Error getting attractions: {str(e)}")
            
            # Get cultural information
            try:
                async with await create_wiki_tool() as wiki_tool:
                    cultural_info = await wiki_tool.get_cultural_info(current_location)
                    itinerary_data["cultural_info"] = cultural_info
                    tools_used.append("wiki")
            except Exception as e:
                logger.error(f"Error getting cultural info: {str(e)}")
            
            # Get weather information for planning
            try:
                async with await create_weather_tool() as weather_tool:
                    weather = await weather_tool.get_weather(current_location, include_forecast=True, days=5)
                    itinerary_data["weather"] = weather
                    tools_used.append("weather")
            except Exception as e:
                logger.error(f"Error getting weather: {str(e)}")
            
            # Generate itinerary recommendations
            itinerary_context = {
                "user_profile": user_profile.dict(),
                "itinerary_data": itinerary_data,
                "itinerary_request": itinerary_request,
                "query": user_message
            }
            
            itinerary_prompt = self._build_itinerary_prompt(user_message, itinerary_context)
            itinerary_response = await gemini_client.agenerate_response(itinerary_prompt)
            
            # Generate specific recommendations
            recommendations = self._generate_itinerary_recommendations(itinerary_request, itinerary_data)
            
            return {
                "success": True,
                "message": itinerary_response,
                "itinerary_data": itinerary_data,
                "recommendations": recommendations,
                "itinerary_type": itinerary_request.get("type", "general"),
                "tools_used": tools_used
            }
            
        except Exception as e:
            logger.error(f"Itinerary query handling error: {str(e)}")
            return {
                "success": False,
                "message": "I couldn't create a detailed itinerary right now, but I recommend checking local tourist information centers and popular travel websites for current attractions and activities.",
                "error": str(e),
                "tools_used": ["itinerary_fallback"]
            }
    
    def _parse_itinerary_request(self, message: str, user_profile: UserProfile) -> Dict[str, Any]:
        """Parse itinerary planning request"""
        message_lower = message.lower()
        
        # Extract duration
        duration_match = re.search(r'(\d+)\s*(?:day|days)', message_lower)
        duration = int(duration_match.group(1)) if duration_match else 1
        
        # Extract interests
        interests = []
        interest_keywords = {
            "culture": ["culture", "museum", "history", "art", "heritage"],
            "food": ["food", "restaurant", "cuisine", "eating", "dining"],
            "adventure": ["adventure", "hiking", "outdoor", "sports", "activity"],
            "shopping": ["shopping", "market", "buy", "souvenir"],
            "nightlife": ["nightlife", "bar", "club", "entertainment"],
            "nature": ["nature", "park", "garden", "scenic", "wildlife"],
            "religious": ["temple", "church", "mosque", "religious", "spiritual"]
        }
        
        for category, keywords in interest_keywords.items():
            if any(keyword in message_lower for keyword in keywords):
                interests.append(category)
        
        # Determine budget level
        budget = "medium"  # default
        if any(word in message_lower for word in ["budget", "cheap", "affordable"]):
            budget = "low"
        elif any(word in message_lower for word in ["luxury", "expensive", "premium"]):
            budget = "high"
        
        return {
            "type": "planning",
            "duration": duration,
            "interests": interests or ["general"],
            "budget": budget,
            "group_size": 1,  # Default, could be extracted from message
            "existing_itinerary": user_profile.itinerary if user_profile.itinerary else []
        }
    
    def _build_itinerary_prompt(self, query: str, context: Dict[str, Any]) -> str:
        """Build itinerary planning prompt"""
        request = context["itinerary_request"]
        location = context["user_profile"]["location"]["city"] if context["user_profile"].get("location") else "Unknown"
        
        return f"""
        As a travel planning expert, create an itinerary for this request:
        
        Query: {query}
        Location: {location}
        Duration: {request['duration']} day(s)
        Interests: {', '.join(request['interests'])}
        Budget: {request['budget']}
        
        Available Information:
        {json.dumps(context["itinerary_data"], indent=2)}
        
        Create a detailed itinerary including:
        1. Day-by-day activities and attractions
        2. Recommended timing for each activity
        3. Transportation between locations
        4. Meal suggestions
        5. Budget considerations
        6. Weather-appropriate activities
        7. Cultural etiquette tips
        8. Safety considerations
        
        Make it practical, engaging, and culturally respectful.
        """
    
    def _generate_itinerary_recommendations(self, request: Dict[str, Any], data: Dict[str, Any]) -> List[str]:
        """Generate specific itinerary recommendations"""
        recommendations = []
        
        duration = request.get("duration", 1)
        interests = request.get("interests", ["general"])
        budget = request.get("budget", "medium")
        
        # Time-based recommendations
        if duration == 1:
            recommendations.append("Focus on 2-3 main attractions to avoid rushing")
            recommendations.append("Choose attractions within walking distance or short transport")
        elif duration <= 3:
            recommendations.append("Mix major attractions with local experiences")
            recommendations.append("Leave time for spontaneous discoveries")
        else:
            recommendations.append("Include both must-see sights and off-the-beaten-path locations")
            recommendations.append("Consider day trips to nearby areas")
        
        # Interest-based recommendations
        if "culture" in interests:
            recommendations.append("Visit museums and cultural sites in the morning when less crowded")
            recommendations.append("Check for special exhibitions or cultural events")
        
        if "food" in interests:
            recommendations.append("Try local breakfast, lunch, and dinner specialties")
            recommendations.append("Book restaurant reservations in advance for popular places")
        
        if "nature" in interests:
            recommendations.append("Check weather forecast and plan outdoor activities accordingly")
            recommendations.append("Bring appropriate gear for outdoor activities")
        
        # Budget-based recommendations
        if budget == "low":
            recommendations.append("Look for free walking tours and public spaces")
            recommendations.append("Use public transportation and eat at local food stalls")
        elif budget == "high":
            recommendations.append("Consider private tours and premium experiences")
            recommendations.append("Book high-end restaurants and luxury accommodations")
        
        # Weather considerations
        weather_data = data.get("weather", {})
        if weather_data.get("success"):
            current = weather_data.get("current", {})
            if current.get("temperature", 0) > 30:
                recommendations.append("Plan indoor activities during peak heat hours (12-4 PM)")
            elif "rain" in current.get("description", "").lower():
                recommendations.append("Have backup indoor activities ready")
        
        return recommendations

class NewsAgent:
    """Agent specialized in news and current events for tourists"""
    
    async def handle_news_query(
        self,
        user_message: str,
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle news and current events queries"""
        try:
            location = user_profile.location
            location_name = location.city if location else "general"
            
            # Parse news request
            news_request = self._parse_news_request(user_message)
            
            # Get relevant news
            news_data = {}
            tools_used = []
            
            # Get general news
            try:
                async with await create_news_tool() as news_tool:
                    if news_request["category"] == "tourism":
                        news = await news_tool.get_tourism_news(location_name, news_request["num_articles"])
                    elif news_request["category"] == "safety":
                        news = await news_tool.get_safety_news(location_name, news_request["num_articles"])
                    else:
                        news = await news_tool.get_news(
                            query=news_request.get("query"),
                            location=location_name,
                            category=news_request["category"],
                            num_articles=news_request["num_articles"]
                        )
                    news_data["news"] = news
                    tools_used.append("news")
            except Exception as e:
                logger.error(f"Error getting news: {str(e)}")
            
            # Generate news response
            news_context = {
                "user_profile": user_profile.dict(),
                "news_data": news_data,
                "news_request": news_request,
                "query": user_message
            }
            
            news_prompt = self._build_news_prompt(user_message, news_context)
            news_response = await gemini_client.agenerate_response(news_prompt)
            
            # Extract news items for structured response
            news_items = []
            if news_data.get("news", {}).get("success"):
                news_items = news_data["news"].get("articles", [])
            
            return {
                "success": True,
                "message": news_response,
                "news_items": news_items,
                "news_category": news_request["category"],
                "location": location_name,
                "tools_used": tools_used
            }
            
        except Exception as e:
            logger.error(f"News query handling error: {str(e)}")
            return {
                "success": False,
                "message": "I couldn't retrieve current news right now. Please check local news sources or official tourism websites for the latest information.",
                "error": str(e),
                "tools_used": ["news_fallback"]
            }
    
    def _parse_news_request(self, message: str) -> Dict[str, Any]:
        """Parse news request from user message"""
        message_lower = message.lower()
        
        # Determine category
        if any(word in message_lower for word in ["tourism", "tourist", "travel", "attraction"]):
            category = "tourism"
        elif any(word in message_lower for word in ["safety", "security", "crime", "warning"]):
            category = "safety"
        elif any(word in message_lower for word in ["weather", "storm", "disaster"]):
            category = "weather"
        elif any(word in message_lower for word in ["breaking", "urgent", "latest"]):
            category = "general"
        else:
            category = "general"
        
        # Determine number of articles
        num_match = re.search(r'(\d+)', message_lower)
        num_articles = int(num_match.group(1)) if num_match else 5
        num_articles = min(max(num_articles, 1), 10)  # Limit between 1-10
        
        return {
            "category": category,
            "num_articles": num_articles,
            "query": message if "news" not in message_lower else None
        }
    
    def _build_news_prompt(self, query: str, context: Dict[str, Any]) -> str:
        """Build news-focused prompt"""
        return f"""
        As a news curator for tourists, provide a helpful summary:
        
        Query: {query}
        Location: {context['user_profile']['location']['city'] if context['user_profile'].get('location') else 'General'}
        Category: {context['news_request']['category']}
        
        News Data: {json.dumps(context['news_data'], indent=2)}
        
        Provide:
        1. Summary of relevant news stories
        2. Impact on tourists and travelers
        3. Safety implications if any
        4. Recommendations based on current events
        5. Sources for more detailed information
        
        Focus on practical information that affects travel decisions.
        """

# Complete AgentRegistry with all agents
class AgentRegistry:
    """Registry to manage and route requests to appropriate agents"""
    
    def __init__(self):
        self.agents = {
            QueryType.EMERGENCY: EmergencyAgent(),
            QueryType.SAFETY: SafetyAgent(),
            QueryType.WEATHER: WeatherAgent(),
            QueryType.CULTURE: CulturalAgent(),
            QueryType.TRANSLATION: TranslationAgent(),
            QueryType.NAVIGATION: NavigationAgent(),
            QueryType.ITINERARY: ItineraryAgent(),
            QueryType.NEWS: NewsAgent()
        }
    
    async def route_query(
        self, 
        query_type: QueryType,
        user_message: str,
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Route query to appropriate agent"""
        try:
            agent = self.agents.get(query_type)
            
            if not agent:
                # Default handling for unsupported query types
                return await self._handle_general_query(user_message, user_profile, context)
            
            # Route to specific agent
            if query_type == QueryType.EMERGENCY:
                return await agent.handle_emergency(user_message, user_profile, context)
            elif query_type == QueryType.SAFETY:
                return await agent.handle_safety_query(user_message, user_profile, context)
            elif query_type == QueryType.WEATHER:
                return await agent.handle_weather_query(user_message, user_profile, context)
            elif query_type == QueryType.CULTURE:
                return await agent.handle_cultural_query(user_message, user_profile, context)
            elif query_type == QueryType.TRANSLATION:
                return await agent.handle_translation_query(user_message, user_profile, context)
            elif query_type == QueryType.NAVIGATION:
                return await agent.handle_navigation_query(user_message, user_profile, context)
            elif query_type == QueryType.ITINERARY:
                return await agent.handle_itinerary_query(user_message, user_profile, context)
            elif query_type == QueryType.NEWS:
                return await agent.handle_news_query(user_message, user_profile, context)
            else:
                return await self._handle_general_query(user_message, user_profile, context)
                
        except Exception as e:
            logger.error(f"Agent routing error: {str(e)}")
            return {
                "success": False,
                "message": "I encountered an error processing your request. Please try again or rephrase your question.",
                "error": str(e),
                "tools_used": ["error_handler"]
            }
    
    async def _handle_general_query(
        self, 
        user_message: str, 
        user_profile: UserProfile,
        context: Dict[str, Any] = None
    ) -> Dict[str, Any]:
        """Handle general queries that don't fit specific agent categories"""
        try:
            # Use search and wiki tools for general information
            search_results = {}
            wiki_results = {}
            tools_used = []
            
            # Get search results
            try:
                async with await create_search_tool() as search_tool:
                    location_name = user_profile.location.city if user_profile.location else None
                    search_results = await search_tool.search_tourism_info(
                        location_name or "general", 
                        "general"
                    )
                    tools_used.append("search")
            except Exception as e:
                logger.error(f"Search tool error: {str(e)}")
            
            # Get Wikipedia information
            try:
                async with await create_wiki_tool() as wiki_tool:
                    wiki_results = await wiki_tool.search_wikipedia(user_message, 2)
                    tools_used.append("wiki")
            except Exception as e:
                logger.error(f"Wiki tool error: {str(e)}")
            
            # Generate response using LLM with gathered information
            general_context = {
                "user_profile": user_profile.dict(),
                "search_results": search_results,
                "wiki_results": wiki_results,
                "query": user_message
            }
            
            general_prompt = f"""
            As a helpful tourist assistant, answer this query using available information:
            
            Query: {user_message}
            User Location: {user_profile.location.city if user_profile.location else 'Unknown'}
            
            Available Information:
            Search Results: {json.dumps(search_results, indent=2)}
            Wikipedia Info: {json.dumps(wiki_results, indent=2)}
            
            Provide a helpful, informative response focusing on:
            1. Direct answer to the user's question
            2. Practical advice for tourists
            3. Additional relevant information
            4. Safety considerations if applicable
            
            Be conversational, helpful, and tourist-focused.
            """
            
            response = await gemini_client.agenerate_response(general_prompt)
            
            return {
                "success": True,
                "message": response,
                "search_results": search_results,
                "wiki_results": wiki_results,
                "query_type": "general",
                "tools_used": tools_used
            }
            
        except Exception as e:
            logger.error(f"General query handling error: {str(e)}")
            return {
                "success": False,
                "message": "I can help you with tourist information, safety advice, weather updates, cultural guidance, translations, and more. Please let me know what specific information you need!",
                "error": str(e),
                "tools_used": ["general_fallback"]
            }

# Global agent registry instance
agent_registry = AgentRegistry()