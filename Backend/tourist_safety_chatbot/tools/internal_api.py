"""
Internal API Client for Chatbot Backend Integration
Allows chatbot to trigger real backend actions
"""
import aiohttp
import logging
from typing import Dict, Any, Optional, List
from tourist_safety_chatbot.config.settings import settings

logger = logging.getLogger(__name__)

class InternalAPIClient:
    """Client for calling internal backend APIs"""
    
    def __init__(self, access_token: str):
        self.base_url = settings.backend_base_url
        self.access_token = access_token
        self.session = None
        
    async def __aenter__(self):
        self.session = aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=settings.internal_api_timeout),
            headers={
                "Authorization": f"Bearer {self.access_token}",
                "X-Internal-Secret": settings.internal_api_secret,
                "Content-Type": "application/json"
            }
        )
        return self
        
    async def __aexit__(self, exc_type, exc_val, exc_tb):
        if self.session:
            await self.session.close()
    
    # ============================================================
    # SOS & ALERT OPERATIONS
    # ============================================================
    
    async def trigger_sos(
        self,
        latitude: float,
        longitude: float,
        battery_level: Optional[int] = None,
        additional_info: Optional[str] = None
    ) -> Dict[str, Any]:
        """Trigger SOS alert for the user"""
        try:
            url = f"{self.base_url}/alerts/sos"
            payload = {
                "latitude": latitude,
                "longitude": longitude,
                "battery_level": battery_level,
                "additional_info": additional_info or "Triggered via AI Assistant"
            }
            
            async with self.session.post(url, json=payload) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    error_text = await response.text()
                    logger.error(f"SOS trigger failed: {error_text}")
                    return {"success": False, "error": error_text}
                    
        except Exception as e:
            logger.error(f"SOS trigger exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    async def resolve_sos(self, alert_id: int) -> Dict[str, Any]:
        """Resolve an active SOS alert"""
        try:
            url = f"{self.base_url}/alerts/{alert_id}/resolve-sos"
            
            async with self.session.post(url) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"SOS resolve exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    async def check_active_sos(self) -> Dict[str, Any]:
        """Check if user has active SOS"""
        try:
            url = f"{self.base_url}/alerts/active-sos"
            
            async with self.session.get(url) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"has_active_sos": False}
                    
        except Exception as e:
            logger.error(f"Check SOS exception: {str(e)}")
            return {"has_active_sos": False}
    
    # ============================================================
    # LIVE LOCATION SHARING
    # ============================================================
    
    async def start_live_sharing(
        self,
        sampling_rate: int = 5,
        shared_with_groups: Optional[List[str]] = None,
        shared_with_authorities: Optional[List[str]] = None
    ) -> Dict[str, Any]:
        """Start live location sharing session"""
        try:
            url = f"{self.base_url}/alerts/live-session/start"
            payload = {
                "sampling_rate_seconds": sampling_rate,
                "shared_with": {
                    "groups": shared_with_groups or [],
                    "authorities": shared_with_authorities or ["POLICE", "RESCUE"]
                }
            }
            
            async with self.session.post(url, json=payload) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"Start live sharing exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    async def stop_live_sharing(self, session_id: str) -> Dict[str, Any]:
        """Stop live location sharing session"""
        try:
            url = f"{self.base_url}/alerts/live-session/{session_id}/stop"
            
            async with self.session.post(url) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"Stop live sharing exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    # ============================================================
    # GROUP OPERATIONS
    # ============================================================
    
    async def create_group(
        self,
        name: str,
        visibility: str = "INVITE_ONLY",
        settings: Optional[Dict[str, Any]] = None
    ) -> Dict[str, Any]:
        """Create a new tourist group"""
        try:
            url = f"{self.base_url}/groups"
            payload = {
                "name": name,
                "visibility": visibility,
                "settings": settings or {
                    "proximity_alert_meters": 50,
                    "auto_share_sos": True,
                    "location_sharing_enabled": True
                }
            }
            
            async with self.session.post(url, json=payload) as response:
                if response.status == 201:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"Create group exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    async def generate_group_invite(self, group_id: str) -> Dict[str, Any]:
        """Generate invite token for a group"""
        try:
            url = f"{self.base_url}/groups/{group_id}/invites"
            
            async with self.session.post(url) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"Generate invite exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    async def get_my_groups(self) -> Dict[str, Any]:
        """Get user's groups"""
        try:
            url = f"{self.base_url}/groups/me"
            
            async with self.session.get(url) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "groups": []}
                    
        except Exception as e:
            logger.error(f"Get groups exception: {str(e)}")
            return {"success": False, "groups": []}
    
    async def get_group_members(self, group_id: str) -> Dict[str, Any]:
        """Get members of a group"""
        try:
            url = f"{self.base_url}/groups/{group_id}/members"
            
            async with self.session.get(url) as response:
                if response.status == 200:
                    members = await response.json()
                    return {"success": True, "members": members}
                else:
                    return {"success": False, "members": []}
                    
        except Exception as e:
            logger.error(f"Get members exception: {str(e)}")
            return {"success": False, "members": []}
    
    async def leave_group(self, group_id: str) -> Dict[str, Any]:
        """Leave a group"""
        try:
            url = f"{self.base_url}/groups/{group_id}/leave"
            
            async with self.session.delete(url) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"Leave group exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    # ============================================================
    # ITINERARY OPERATIONS
    # ============================================================
    
    async def get_my_profile(self) -> Dict[str, Any]:
        """Get user's complete profile"""
        try:
            url = f"{self.base_url}/issuance/my-profile"
            
            async with self.session.get(url) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False}
                    
        except Exception as e:
            logger.error(f"Get profile exception: {str(e)}")
            return {"success": False}
    
    async def update_itinerary(
        self,
        itinerary: Dict[str, Any]
    ) -> Dict[str, Any]:
        """Update user's itinerary"""
        try:
            url = f"{self.base_url}/issuance/my-profile"
            payload = {"itinerary": itinerary}
            
            async with self.session.put(url, json=payload) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"Update itinerary exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    async def get_my_itinerary(self) -> Dict[str, Any]:
        """Get user's itinerary"""
        try:
            url = f"{self.base_url}/issuance/my-itinerary"
            
            async with self.session.get(url) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "destinations": []}
                    
        except Exception as e:
            logger.error(f"Get itinerary exception: {str(e)}")
            return {"success": False, "destinations": []}
    
    # ============================================================
    # ENTITY OPERATIONS (NEW)
    # ============================================================
    
    async def get_verified_entities(
        self,
        latitude: float,
        longitude: float,
        entity_type: Optional[str] = None,
        radius: int = 5000
    ) -> Dict[str, Any]:
        """Get verified entities near location"""
        try:
            url = f"{self.base_url}/entities/nearby"
            params = {
                "lat": latitude,
                "lon": longitude,
                "radius": radius
            }
            if entity_type:
                params["type"] = entity_type
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "entities": []}
                    
        except Exception as e:
            logger.error(f"Get entities exception: {str(e)}")
            return {"success": False, "entities": []}
    
    async def rate_entity(
        self,
        entity_id: str,
        rating: int,
        comment: Optional[str] = None
    ) -> Dict[str, Any]:
        """Rate a verified entity"""
        try:
            url = f"{self.base_url}/entities/{entity_id}/rate"
            payload = {"rating": rating}
            if comment:
                payload["comment"] = comment
            
            async with self.session.post(url, json=payload) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"Rate entity exception: {str(e)}")
            return {"success": False, "error": str(e)}
    
    # ============================================================
    # REPORTING (DIGITAL WITNESS) (NEW)
    # ============================================================
    
    async def create_incident_report(
        self,
        description: str,
        latitude: float,
        longitude: float,
        incident_type: str = "general"
    ) -> Dict[str, Any]:
        """Create a non-emergency incident report"""
        try:
            url = f"{self.base_url}/reports/document"
            payload = {
                "description": description,
                "latitude": latitude,
                "longitude": longitude,
                "incident_type": incident_type
            }
            
            async with self.session.post(url, json=payload) as response:
                if response.status == 200:
                    return await response.json()
                else:
                    return {"success": False, "error": await response.text()}
                    
        except Exception as e:
            logger.error(f"Create report exception: {str(e)}")
            return {"success": False, "error": str(e)}


# Factory function
async def create_internal_api_client(access_token: str):
    """Create and return internal API client"""
    return InternalAPIClient(access_token)