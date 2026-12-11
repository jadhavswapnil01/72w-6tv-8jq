"""
Action-Oriented Chatbot Tools
These tools make REAL changes to the backend, not just information retrieval
"""
import logging
from typing import Dict, Any, Optional, List
from tourist_safety_chatbot.tools.internal_api import create_internal_api_client

logger = logging.getLogger(__name__)

class ActionTools:
    """Tools that perform real backend actions"""
    
    def __init__(self, access_token: str):
        self.access_token = access_token
    
    # ============================================================
    # SOS & EMERGENCY ACTIONS
    # ============================================================
    
    async def trigger_sos_action(
        self,
        latitude: float,
        longitude: float,
        reason: str = "Emergency triggered via AI Assistant"
    ) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Actually trigger SOS, don't just suggest it
        """
        try:
            async with await create_internal_api_client(self.access_token) as api:
                result = await api.trigger_sos(
                    latitude=latitude,
                    longitude=longitude,
                    additional_info=reason
                )
            
            if result.get("success"):
                return {
                    "success": True,
                    "message": "🚨 SOS ACTIVATED! Live location sharing started. Emergency contacts notified.",
                    "alert_id": result.get("alert_id"),
                    "live_session_id": result.get("live_session_id"),
                    "action_taken": "SOS_TRIGGERED"
                }
            else:
                return {
                    "success": False,
                    "message": "Failed to activate SOS. Please call emergency services directly.",
                    "error": result.get("error")
                }
                
        except Exception as e:
            logger.error(f"SOS trigger action failed: {e}")
            return {
                "success": False,
                "message": "SOS activation failed. Please call emergency services immediately.",
                "error": str(e)
            }
    
    async def check_sos_status(self) -> Dict[str, Any]:
        """Check if user has active SOS"""
        try:
            async with await create_internal_api_client(self.access_token) as api:
                return await api.check_active_sos()
        except Exception as e:
            logger.error(f"Check SOS status failed: {e}")
            return {"has_active_sos": False}
    
    async def resolve_sos_action(self, alert_id: int) -> Dict[str, Any]:
        """Resolve active SOS"""
        try:
            async with await create_internal_api_client(self.access_token) as api:
                result = await api.resolve_sos(alert_id)
            
            if result.get("success"):
                return {
                    "success": True,
                    "message": "✅ SOS resolved. Live location sharing stopped.",
                    "action_taken": "SOS_RESOLVED"
                }
            else:
                return {"success": False, "error": result.get("error")}
                
        except Exception as e:
            logger.error(f"Resolve SOS failed: {e}")
            return {"success": False, "error": str(e)}
    
    # ============================================================
    # LIVE LOCATION SHARING ACTIONS
    # ============================================================
    
    async def start_live_sharing_action(
        self,
        group_ids: Optional[List[str]] = None,
        sampling_rate: int = 5
    ) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Start live location sharing
        """
        try:
            async with await create_internal_api_client(self.access_token) as api:
                result = await api.start_live_sharing(
                    sampling_rate=sampling_rate,
                    shared_with_groups=group_ids or [],
                    shared_with_authorities=[]
                )
            
            if result.get("success"):
                return {
                    "success": True,
                    "message": f"📍 Live location sharing started (every {sampling_rate} seconds)",
                    "live_session_id": result.get("live_session_id"),
                    "action_taken": "LIVE_SHARING_STARTED"
                }
            else:
                return {"success": False, "error": result.get("error")}
                
        except Exception as e:
            logger.error(f"Start live sharing failed: {e}")
            return {"success": False, "error": str(e)}
    
    async def stop_live_sharing_action(self, session_id: str) -> Dict[str, Any]:
        """Stop live location sharing"""
        try:
            async with await create_internal_api_client(self.access_token) as api:
                result = await api.stop_live_sharing(session_id)
            
            if result.get("success"):
                return {
                    "success": True,
                    "message": "🛑 Live location sharing stopped",
                    "action_taken": "LIVE_SHARING_STOPPED"
                }
            else:
                return {"success": False, "error": result.get("error")}
                
        except Exception as e:
            logger.error(f"Stop live sharing failed: {e}")
            return {"success": False, "error": str(e)}
    
    # ============================================================
    # GROUP MANAGEMENT ACTIONS
    # ============================================================
    
    async def create_group_action(
        self,
        name: str,
        auto_share_sos: bool = True
    ) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Create a tourist group
        """
        try:
            settings = {
                "proximity_alert_meters": 50,
                "auto_share_sos": auto_share_sos,
                "location_sharing_enabled": True
            }
            
            async with await create_internal_api_client(self.access_token) as api:
                result = await api.create_group(name, "INVITE_ONLY", settings)
            
            if result.get("success") or result.get("group_id"):
                group_id = result.get("group_id")
                
                # Generate invite token
                invite_result = await api.generate_group_invite(group_id)
                invite_token = invite_result.get("invite_token") if invite_result.get("success") else None
                
                return {
                    "success": True,
                    "message": f"✅ Group '{name}' created successfully!",
                    "group_id": group_id,
                    "invite_token": invite_token,
                    "action_taken": "GROUP_CREATED"
                }
            else:
                return {"success": False, "error": result.get("error")}
                
        except Exception as e:
            logger.error(f"Create group failed: {e}")
            return {"success": False, "error": str(e)}
    
    async def get_group_locations_action(self, group_id: str) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Get real-time locations of group members
        """
        try:
            async with await create_internal_api_client(self.access_token) as api:
                # This will call the NEW /reports/groups/{group_id}/locations endpoint
                import aiohttp
                url = f"{api.base_url}/reports/groups/{group_id}/locations"
                async with api.session.get(url) as response:
                    if response.status == 200:
                        return await response.json()
                    else:
                        return {"success": False, "member_locations": []}
                        
        except Exception as e:
            logger.error(f"Get group locations failed: {e}")
            return {"success": False, "member_locations": []}
    
    async def set_rendezvous_action(
        self,
        group_id: str,
        latitude: float,
        longitude: float,
        description: str
    ) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Set meeting point for lost group members
        """
        try:
            async with await create_internal_api_client(self.access_token) as api:
                import aiohttp
                url = f"{api.base_url}/reports/groups/{group_id}/set-rendezvous"
                payload = {
                    "latitude": latitude,
                    "longitude": longitude,
                    "description": description,
                    "expires_in_minutes": 60
                }
                
                async with api.session.post(url, json=payload) as response:
                    if response.status == 200:
                        result = await response.json()
                        return {
                            "success": True,
                            "message": f"📍 Rendezvous set: {description}",
                            "notifications_sent": result.get("notifications_sent", 0),
                            "action_taken": "RENDEZVOUS_SET"
                        }
                    else:
                        return {"success": False, "error": await response.text()}
                        
        except Exception as e:
            logger.error(f"Set rendezvous failed: {e}")
            return {"success": False, "error": str(e)}
    
    # ============================================================
    # ITINERARY MANAGEMENT ACTIONS
    # ============================================================
    
    async def add_to_itinerary_action(
        self,
        place_name: str,
        date: str,
        time: str,
        latitude: Optional[float] = None,
        longitude: Optional[float] = None
    ) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Add place to user's itinerary
        """
        try:
            async with await create_internal_api_client(self.access_token) as api:
                # Get current itinerary
                profile = await api.get_my_profile()
                current_itinerary = profile.get("profile", {}).get("itinerary", {})
                
                # Add new destination
                destinations = current_itinerary.get("destinations", [])
                destinations.append({
                    "id": f"dest-{len(destinations)+1}",
                    "name": place_name,
                    "latitude": latitude or 0.0,
                    "longitude": longitude or 0.0,
                    "date_range_start": date,
                    "time": time,
                    "is_ai_suggestion": True
                })
                
                current_itinerary["destinations"] = destinations
                
                # Update itinerary
                result = await api.update_itinerary(current_itinerary)
                
                if result.get("success"):
                    return {
                        "success": True,
                        "message": f"✅ Added '{place_name}' to your itinerary for {date} at {time}",
                        "action_taken": "ITINERARY_UPDATED"
                    }
                else:
                    return {"success": False, "error": result.get("error")}
                    
        except Exception as e:
            logger.error(f"Add to itinerary failed: {e}")
            return {"success": False, "error": str(e)}
    
    # ============================================================
    # VERIFIED ENTITIES ACTIONS
    # ============================================================
    
    async def find_verified_services_action(
        self,
        latitude: float,
        longitude: float,
        service_type: Optional[str] = None
    ) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Find DTID-verified services (not just any Google result)
        """
        try:
            async with await create_internal_api_client(self.access_token) as api:
                result = await api.get_verified_entities(
                    latitude=latitude,
                    longitude=longitude,
                    entity_type=service_type
                )
            
            if result.get("success"):
                entities = result.get("entities", [])
                return {
                    "success": True,
                    "entities": entities,
                    "message": f"Found {len(entities)} DTID-verified services nearby",
                    "action_taken": "VERIFIED_SERVICES_FOUND"
                }
            else:
                return {"success": False, "entities": []}
                
        except Exception as e:
            logger.error(f"Find verified services failed: {e}")
            return {"success": False, "entities": []}
    
    async def rate_service_action(
        self,
        entity_id: str,
        rating: int,
        comment: Optional[str] = None
    ) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Rate a service to maintain ecosystem trust
        """
        try:
            async with await create_internal_api_client(self.access_token) as api:
                result = await api.rate_entity(entity_id, rating, comment)
            
            if result.get("success"):
                return {
                    "success": True,
                    "message": f"✅ Rating submitted: {rating} stars. Thank you for helping keep our network safe!",
                    "action_taken": "SERVICE_RATED"
                }
            else:
                return {"success": False, "error": result.get("error")}
                
        except Exception as e:
            logger.error(f"Rate service failed: {e}")
            return {"success": False, "error": str(e)}
    
    # ============================================================
    # DIGITAL WITNESS ACTIONS
    # ============================================================
    
    async def create_incident_report_action(
        self,
        description: str,
        latitude: float,
        longitude: float,
        incident_type: str = "general"
    ) -> Dict[str, Any]:
        """
        LEGENDARY ACTION: Create immutable incident report
        """
        try:
            async with await create_internal_api_client(self.access_token) as api:
                result = await api.create_incident_report(
                    description=description,
                    latitude=latitude,
                    longitude=longitude,
                    incident_type=incident_type
                )
            
            if result.get("success"):
                return {
                    "success": True,
                    "message": f"✅ Digital Witness report created (ID: {result.get('report_id')})",
                    "report_id": result.get("report_id"),
                    "blockchain_tx": result.get("blockchain_tx"),
                    "note": "This report is now permanently logged and cannot be altered",
                    "action_taken": "INCIDENT_REPORTED"
                }
            else:
                return {"success": False, "error": result.get("error")}
                
        except Exception as e:
            logger.error(f"Create incident report failed: {e}")
            return {"success": False, "error": str(e)}


# Factory function
async def create_action_tools(access_token: str):
    """Create and return action tools instance"""
    return ActionTools(access_token)