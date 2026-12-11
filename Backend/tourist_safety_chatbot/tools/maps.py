"""
Google Maps API Tool for Tourist Safety Chatbot
Supports Places API, Geocoding, and Directions
"""
import asyncio
import aiohttp
import logging
from typing import Dict, Any, List, Optional, Tuple
from tourist_safety_chatbot.config.settings import settings
import urllib.parse

logger = logging.getLogger(__name__)

class MapsTool:
    """Google Maps integration with OpenStreetMap fallback"""
    
    def __init__(self):
        self.google_api_key = settings.google_maps_api_key
        self.session = None
        
    async def __aenter__(self):
        self.session = aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=settings.api_timeout)
        )
        return self
        
    async def __aexit__(self, exc_type, exc_val, exc_tb):
        if self.session:
            await self.session.close()
    
    async def search_places(
        self,
        query: str,
        location: Optional[Tuple[float, float]] = None,
        radius: int = 5000,
        place_type: str = "tourist_attraction"
    ) -> Dict[str, Any]:
        """
        Search for places using Google Places API
        
        Args:
            query: Search query (e.g., "restaurants near me")
            location: (latitude, longitude) for location bias
            radius: Search radius in meters
            place_type: Type of place to search for
            
        Returns:
            Places search results
        """
        if not query.strip():
            return self._empty_places_result()
        
        # Try Google Places API first
        if self.google_api_key:
            result = await self._google_places_search(query, location, radius, place_type)
            if result.get("success"):
                return result
        
        # Fallback to Nominatim (OpenStreetMap)
        result = await self._nominatim_search(query, location)
        if result.get("success"):
            return result
            
        return {
            "success": False,
            "query": query,
            "places": [],
            "error": "Places search services unavailable"
        }
    
    async def _google_places_search(
        self,
        query: str,
        location: Optional[Tuple[float, float]],
        radius: int,
        place_type: str
    ) -> Dict[str, Any]:
        """Search using Google Places API"""
        try:
            # Use Text Search for more flexible queries
            url = "https://maps.googleapis.com/maps/api/place/textsearch/json"
            
            params = {
                "query": query,
                "key": self.google_api_key,
                "type": place_type,
                "fields": "name,formatted_address,geometry,rating,price_level,opening_hours,photos,place_id"
            }
            
            if location:
                params["location"] = f"{location[0]},{location[1]}"
                params["radius"] = radius
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    if data.get("status") == "OK":
                        places = []
                        for place in data.get("results", []):
                            place_info = await self._format_google_place(place)
                            places.append(place_info)
                        
                        return {
                            "success": True,
                            "query": query,
                            "places": places,
                            "total_results": len(places),
                            "service": "Google Places API"
                        }
                    else:
                        logger.warning(f"Google Places API error: {data.get('status')}")
                        
        except Exception as e:
            logger.error(f"Google Places search error: {str(e)}")
            
        return {"success": False, "error": "Google Places API failed"}
    
    async def _format_google_place(self, place: Dict[str, Any]) -> Dict[str, Any]:
        """Format Google Places result"""
        geometry = place.get("geometry", {})
        location = geometry.get("location", {})
        
        return {
            "name": place.get("name", "Unknown"),
            "address": place.get("formatted_address", "Address not available"),
            "latitude": location.get("lat"),
            "longitude": location.get("lng"),
            "rating": place.get("rating", 0.0),
            "price_level": place.get("price_level", 0),
            "place_type": place.get("types", ["establishment"])[0] if place.get("types") else "establishment",
            "place_id": place.get("place_id"),
            "is_open": self._get_opening_status(place.get("opening_hours", {})),
            "photos": len(place.get("photos", [])) > 0,
            "source": "Google Places"
        }
    
    def _get_opening_status(self, opening_hours: Dict[str, Any]) -> Optional[bool]:
        """Extract opening status from Google Places data"""
        if "open_now" in opening_hours:
            return opening_hours["open_now"]
        return None
    
    async def _nominatim_search(
        self,
        query: str,
        location: Optional[Tuple[float, float]]
    ) -> Dict[str, Any]:
        """Fallback search using Nominatim (OpenStreetMap)"""
        try:
            url = "https://nominatim.openstreetmap.org/search"
            
            params = {
                "q": query,
                "format": "json",
                "limit": 10,
                "addressdetails": 1,
                "extratags": 1
            }
            
            if location:
                params["lat"] = location[0]
                params["lon"] = location[1]
                params["bounded"] = 1
                params["viewbox"] = f"{location[1]-0.1},{location[0]+0.1},{location[1]+0.1},{location[0]-0.1}"
            
            headers = {
                "User-Agent": "TouristSafetyChatbot/1.0"
            }
            
            async with self.session.get(url, params=params, headers=headers) as response:
                if response.status == 200:
                    results = await response.json()
                    
                    places = []
                    for result in results:
                        place_info = {
                            "name": result.get("display_name", "").split(",")[0],
                            "address": result.get("display_name", ""),
                            "latitude": float(result.get("lat", 0)),
                            "longitude": float(result.get("lon", 0)),
                            "rating": 0.0,  # Not available in Nominatim
                            "price_level": 0,  # Not available in Nominatim
                            "place_type": result.get("type", "unknown"),
                            "place_id": result.get("place_id"),
                            "is_open": None,  # Not available in Nominatim
                            "photos": False,  # Not available in Nominatim
                            "source": "OpenStreetMap"
                        }
                        places.append(place_info)
                    
                    return {
                        "success": True,
                        "query": query,
                        "places": places,
                        "total_results": len(places),
                        "service": "OpenStreetMap Nominatim"
                    }
                    
        except Exception as e:
            logger.error(f"Nominatim search error: {str(e)}")
            
        return {"success": False, "error": "Nominatim search failed"}
    
    async def get_directions(
        self,
        origin: str,
        destination: str,
        mode: str = "driving",
        avoid: Optional[List[str]] = None
    ) -> Dict[str, Any]:
        """
        Get directions between two points
        
        Args:
            origin: Starting location
            destination: Ending location
            mode: Travel mode (driving, walking, transit, bicycling)
            avoid: Things to avoid (tolls, highways, ferries)
            
        Returns:
            Directions with route information
        """
        if self.google_api_key:
            result = await self._google_directions(origin, destination, mode, avoid)
            if result.get("success"):
                return result
        
        # Fallback to basic routing info
        return await self._fallback_directions(origin, destination, mode)
    
    async def _google_directions(
        self,
        origin: str,
        destination: str,
        mode: str,
        avoid: Optional[List[str]] = None
    ) -> Dict[str, Any]:
        """Get directions using Google Directions API"""
        try:
            url = "https://maps.googleapis.com/maps/api/directions/json"
            
            params = {
                "origin": origin,
                "destination": destination,
                "mode": mode,
                "key": self.google_api_key,
                "alternatives": True,
                "units": "metric"
            }
            
            if avoid:
                params["avoid"] = "|".join(avoid)
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    if data.get("status") == "OK" and data.get("routes"):
                        route = data["routes"][0]  # Take the first route
                        leg = route["legs"][0]  # Take the first leg
                        
                        return {
                            "success": True,
                            "origin": origin,
                            "destination": destination,
                            "distance": leg.get("distance", {}).get("text", "Unknown"),
                            "duration": leg.get("duration", {}).get("text", "Unknown"),
                            "steps": self._format_directions_steps(leg.get("steps", [])),
                            "overview_polyline": route.get("overview_polyline", {}).get("points", ""),
                            "warnings": route.get("warnings", []),
                            "service": "Google Directions API"
                        }
                        
        except Exception as e:
            logger.error(f"Google Directions error: {str(e)}")
            
        return {"success": False, "error": "Google Directions API failed"}
    
    def _format_directions_steps(self, steps: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
        """Format directions steps for display"""
        formatted_steps = []
        for step in steps:
            formatted_step = {
                "instruction": step.get("html_instructions", "").replace("<b>", "").replace("</b>", ""),
                "distance": step.get("distance", {}).get("text", ""),
                "duration": step.get("duration", {}).get("text", ""),
                "maneuver": step.get("maneuver", "")
            }
            formatted_steps.append(formatted_step)
        return formatted_steps
    
    async def _fallback_directions(
        self,
        origin: str,
        destination: str,
        mode: str
    ) -> Dict[str, Any]:
        """Provide basic directions info when API unavailable"""
        return {
            "success": True,
            "origin": origin,
            "destination": destination,
            "distance": "Distance calculation unavailable",
            "duration": "Duration calculation unavailable",
            "steps": [
                {
                    "instruction": f"Navigate from {origin} to {destination}",
                    "distance": "Unknown",
                    "duration": "Unknown",
                    "maneuver": ""
                }
            ],
            "overview_polyline": "",
            "warnings": ["Detailed directions unavailable - use local maps app"],
            "service": "Fallback Directions"
        }
    
    async def geocode_address(self, address: str) -> Dict[str, Any]:
        """Convert address to coordinates"""
        if not address.strip():
            return {"success": False, "error": "Empty address"}
        
        if self.google_api_key:
            result = await self._google_geocode(address)
            if result.get("success"):
                return result
        
        # Fallback to Nominatim
        return await self._nominatim_geocode(address)
    
    async def _google_geocode(self, address: str) -> Dict[str, Any]:
        """Geocode using Google Geocoding API"""
        try:
            url = "https://maps.googleapis.com/maps/api/geocode/json"
            params = {
                "address": address,
                "key": self.google_api_key
            }
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    if data.get("status") == "OK" and data.get("results"):
                        result = data["results"][0]
                        location = result["geometry"]["location"]
                        
                        return {
                            "success": True,
                            "address": address,
                            "formatted_address": result.get("formatted_address", address),
                            "latitude": location["lat"],
                            "longitude": location["lng"],
                            "place_id": result.get("place_id"),
                            "service": "Google Geocoding API"
                        }
                        
        except Exception as e:
            logger.error(f"Google Geocoding error: {str(e)}")
            
        return {"success": False, "error": "Google Geocoding failed"}
    
    async def _nominatim_geocode(self, address: str) -> Dict[str, Any]:
        """Geocode using Nominatim"""
        try:
            url = "https://nominatim.openstreetmap.org/search"
            params = {
                "q": address,
                "format": "json",
                "limit": 1,
                "addressdetails": 1
            }
            
            headers = {"User-Agent": "TouristSafetyChatbot/1.0"}
            
            async with self.session.get(url, params=params, headers=headers) as response:
                if response.status == 200:
                    results = await response.json()
                    
                    if results:
                        result = results[0]
                        return {
                            "success": True,
                            "address": address,
                            "formatted_address": result.get("display_name", address),
                            "latitude": float(result["lat"]),
                            "longitude": float(result["lon"]),
                            "place_id": result.get("place_id"),
                            "service": "OpenStreetMap Nominatim"
                        }
                        
        except Exception as e:
            logger.error(f"Nominatim geocoding error: {str(e)}")
            
        return {"success": False, "error": "Geocoding services unavailable"}
    
    async def find_nearby_services(
        self,
        location: Tuple[float, float],
        service_type: str,
        radius: int = 2000
    ) -> Dict[str, Any]:
        """
        Find nearby services (hospitals, police, etc.)
        
        Args:
            location: (latitude, longitude)
            service_type: Type of service (hospital, police, pharmacy, etc.)
            radius: Search radius in meters
            
        Returns:
            Nearby services information
        """
        service_queries = {
            "hospital": "hospital emergency medical center",
            "police": "police station law enforcement",
            "pharmacy": "pharmacy drug store medicine",
            "embassy": "embassy consulate diplomatic mission",
            "bank": "bank ATM financial services",
            "gas_station": "gas station petrol pump fuel",
            "restaurant": "restaurant food dining",
            "hotel": "hotel accommodation lodging",
            "tourist_info": "tourist information center visitor center"
        }
        
        query = service_queries.get(service_type, service_type)
        return await self.search_places(query, location, radius, service_type)
    
    async def get_emergency_services(
        self,
        location: Tuple[float, float],
        radius: int = 5000
    ) -> Dict[str, Any]:
        """Get all emergency services near a location"""
        emergency_services = ["hospital", "police", "pharmacy"]
        all_services = {}
        
        for service in emergency_services:
            result = await self.find_nearby_services(location, service, radius)
            if result.get("success"):
                all_services[service] = result.get("places", [])
            else:
                all_services[service] = []
        
        return {
            "success": True,
            "location": location,
            "emergency_services": all_services,
            "radius": radius
        }
    
    def _empty_places_result(self) -> Dict[str, Any]:
        """Return empty result for invalid queries"""
        return {
            "success": True,
            "query": "",
            "places": [],
            "total_results": 0,
            "service": "No Search Performed"
        }

# Factory function for tool usage
async def create_maps_tool():
    """Create and return maps tool instance"""
    return MapsTool()