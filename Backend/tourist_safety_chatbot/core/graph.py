# Global chatbot instance
"""
LangGraph implementation for Tourist Safety Chatbot
"""
import asyncio
import logging
from typing import Dict, Any, List, Optional, TypedDict, Annotated
from datetime import datetime
import json

from langgraph.graph import StateGraph, END
from langchain_core.tools import tool
from langchain_core.messages import HumanMessage, AIMessage

from tourist_safety_chatbot.models.schemas import ChatRequest, ChatResponse, QueryType
from tourist_safety_chatbot.utils.llm_client import gemini_client
from tourist_safety_chatbot.tools.translator import create_translation_tool
from tourist_safety_chatbot.tools.search import create_search_tool
from tourist_safety_chatbot.tools.maps import create_maps_tool
from tourist_safety_chatbot.tools.news import create_news_tool
from tourist_safety_chatbot.tools.wiki import create_wiki_tool
from tourist_safety_chatbot.tools.weather import create_weather_tool
from tourist_safety_chatbot.config.settings import settings, EMERGENCY_CONTACTS
import re
import json
from typing import Dict, Any

logger = logging.getLogger(__name__)

# State definition for the graph
class TouristChatState(TypedDict):
    messages: List[Dict[str, Any]]
    user_profile: Dict[str, Any]
    query_type: QueryType
    location: Optional[str]
    tools_used: List[str]
    tool_results: Dict[str, Any]
    safety_alerts: List[Dict[str, Any]]
    emergency_detected: bool
    response_data: Dict[str, Any]
    conversation_id: Optional[str]
    processing_start: float
    request_context: Dict[str, Any]

class TouristSafetyChatbot:
    """Main chatbot class using LangGraph"""
    
    def __init__(self):
        self.graph = None
        self.conversation_history = {}
        self._build_graph()
    
    def _build_graph(self):
        """Build the LangGraph workflow"""
        workflow = StateGraph(TouristChatState)
        
        # Add nodes
        workflow.add_node("analyze_query", self.analyze_query)
        workflow.add_node("handle_emergency", self.handle_emergency)
        workflow.add_node("gather_information", self.gather_information)
        workflow.add_node("generate_response", self.generate_response)
        workflow.add_node("format_output", self.format_output)
        
        # Set entry point
        workflow.set_entry_point("analyze_query")
        
        # Add edges with conditional routing
        workflow.add_conditional_edges(
            "analyze_query",
            self.route_based_on_query,
            {
                "emergency": "handle_emergency",
                "normal": "gather_information"
            }
        )
        
        workflow.add_edge("handle_emergency", "gather_information")
        workflow.add_edge("gather_information", "generate_response")
        workflow.add_edge("generate_response", "format_output")
        workflow.add_edge("format_output", END)
        
        self.graph = workflow.compile()
    
    async def process_chat(self, request: ChatRequest, access_token: str = None) -> ChatResponse:
        """Process a chat request through the graph"""
        try:
            # Initialize state
            state = TouristChatState(
                messages=[{
                    "role": "user",
                    "content": request.message,
                    "timestamp": datetime.now().isoformat()
                }],
                user_profile=request.user_profile.dict(),
                query_type=QueryType.GENERAL,
                location=None,
                tools_used=[],
                tool_results={},
                safety_alerts=[],
                emergency_detected=False,
                response_data={},
                conversation_id=request.conversation_id,
                processing_start=datetime.now().timestamp(),
                access_token=access_token,
                request_context=request.context or {}
            )
            
            # Run through the graph
            result = await self.graph.ainvoke(state)
            
            # Build response
            response = self._build_chat_response(result, request.message)
            
            # Store conversation history
            self._update_conversation_history(request.conversation_id, request.message, response)
            
            return response
            
        except Exception as e:
            logger.error(f"Chat processing error: {str(e)}")
            return ChatResponse(
                response_id=f"error_{datetime.now().timestamp()}",
                query_type=QueryType.GENERAL,
                message=f"I apologize, but I encountered an error processing your request. Please try again or rephrase your question.",
                confidence=0.1,
                tools_used=["error_handler"],
                processing_time=0.0
            )
    
    # tourist_safety_chatbot/core/graph.py - REPLACE analyze_query function

    # Replace the analyze_query method in tourist_safety_chatbot/core/graph.py (line 127-180)

    # tourist_safety_chatbot/core/graph.py - EMERGENCY DETECTION FIX

    async def analyze_query(self, state: TouristChatState) -> TouristChatState:
        """
        🔧 ENHANCED: Multi-layer emergency detection with PRIORITY
        """
        try:
            user_message = state["messages"][-1]["content"]
            user_profile = state["user_profile"]
            
            # ========================================
            # 🚨 LAYER 1: EXPLICIT EMERGENCY KEYWORDS (HIGHEST PRIORITY)
            # ========================================
            emergency_patterns = [
                r'\bsos\b', r'\bemergency\b', r'\bhelp\s+me\b', r'\bhelp\s*!\s*$',
                r'\bnot\s+safe\b', r'\bfeel\s+unsafe\b', r'\bfeel\s+threatened\b',
                r'\bin\s+danger\b', r'\bdanger\b', r'\bscared\b', r'\bafraid\b',
                r'\battack', r'\brobbed\b', r'\bstolen\b', r'\bthreaten', 
                r'\bfollow', r'\bstalk', r'\bharass',
                r'\bstuck\b', r'\blost\b', r'\bstranded\b', r'\bcan\'?t\s+find',
                r'\binjured\b', r'\bhurt\b', r'\bpain\b', r'\baccident\b', 
                r'\bbleeding\b', r'\bsick\b', r'\bcollapse',
                r'\bcall\s+police\b', r'\bcall\s+ambulance\b', r'\bcall\s+help\b',
                r'\bneed\s+help\b', r'\bquick\s+help\b', r'\bimmediate\s+help\b',
                r'\bget\s+me\s+out\b', r'\bsave\s+me\b', r'\bturn\s+on\s+sos\b',
                r'\bactivate\s+sos\b', r'\benable\s+sos\b', r'\bstart\s+sos\b',
                r'\bi\'m\s+in\s+emergency\b', r'\bthis\s+is\s+emergency\b',
            ]
            
            message_lower = user_message.lower()
            is_emergency_explicit = any(re.search(pattern, message_lower) for pattern in emergency_patterns)
            
            # ========================================
            # 🚨 CRITICAL: If EXPLICIT emergency, IMMEDIATELY set state and RETURN
            # ========================================
            if is_emergency_explicit:
                logger.critical(f"🚨 EMERGENCY DETECTED (Explicit Keywords)")
                logger.critical(f"   Message: {user_message}")
                state["query_type"] = QueryType.EMERGENCY
                state["emergency_detected"] = True
                # ✅ CRITICAL: Return immediately, skip LLM analysis
                return state
            
            # ========================================
            # LAYER 2: URGENCY INDICATORS (Secondary Check)
            # ========================================
            urgency_indicators = ['!', 'please', 'now', 'quick', 'urgent', 'asap', 'immediately']
            has_urgency = sum(1 for word in urgency_indicators if word in message_lower)
            
            # Check for danger-related words + urgency
            danger_words = ['safe', 'danger', 'help', 'police', 'ambulance', 'hospital']
            has_danger = any(word in message_lower for word in danger_words)
            
            if has_urgency >= 2 and has_danger:
                logger.critical(f"🚨 EMERGENCY DETECTED (Urgency + Danger)")
                logger.critical(f"   Message: {user_message}")
                state["query_type"] = QueryType.EMERGENCY
                state["emergency_detected"] = True
                return state
            
            # ========================================
            # LAYER 3: LLM Analysis (ONLY for non-emergency queries)
            # ========================================
            analysis_prompt = f"""
    Analyze this tourist's query with MAXIMUM SENSITIVITY to emergencies:

    Query: "{user_message}"
    User Location: {user_profile.get('location', {}).get('city', 'Unknown')}

    ⚠️ CRITICAL: Classify as EMERGENCY if the user:
    - Feels unsafe, threatened, or in any danger
    - Is lost/stuck in an unfamiliar place
    - Has medical issues or injuries  
    - Mentions crime (robbery, assault, harassment)
    - Is in a natural disaster or accident
    - Explicitly asks for SOS/help/police/ambulance
    - Uses urgent language (!!, "now", "quick", "help me")

    Respond in this EXACT JSON format (NO markdown, NO ```json):
    {{
        "query_type": "emergency|safety|weather|translation|navigation|culture|itinerary|news|general",
        "is_emergency": true|false,
        "emergency_reason": "explanation if emergency",
        "confidence": 0.0-1.0,
        "tools_needed": ["tool1", "tool2"]
    }}
    """
            
            response = await gemini_client.agenerate_response(analysis_prompt)
            
            try:
                # Clean JSON response
                cleaned = response.strip()
                cleaned = re.sub(r'^```(?:json)?\s*', '', cleaned)
                cleaned = re.sub(r'\s*```$', '', cleaned)
                cleaned = re.sub(r'^[^{]*', '', cleaned)
                cleaned = re.sub(r'[^}]*$', '', cleaned)
                
                analysis = json.loads(cleaned)
            except json.JSONDecodeError as e:
                logger.error(f"[LLM Analysis] JSON parse failed: {e}")
                analysis = self._fallback_query_analysis_with_emergency_bias(user_message)
            
            # ========================================
            # FINAL DECISION WITH EMERGENCY PRIORITY
            # ========================================
            state["query_type"] = QueryType(analysis.get("query_type", "general"))
            state["emergency_detected"] = analysis.get("is_emergency", False)
            state["location"] = analysis.get("location_mentioned")
            
            if state["emergency_detected"]:
                logger.critical(f"🚨 EMERGENCY DETECTED (LLM)")
                logger.critical(f"   Message: {user_message}")
                logger.critical(f"   Reason: {analysis.get('emergency_reason', 'N/A')}")
            
            logger.info(f"[Query Analysis] Type: {state['query_type']}, Emergency: {state['emergency_detected']}")
            
            return state
            
        except Exception as e:
            logger.error(f"Query analysis error: {str(e)}", exc_info=True)
            # ✅ FIX: On error, check for explicit emergency keywords again
            message_lower = state["messages"][-1]["content"].lower()
            emergency_keywords = ['sos', 'emergency', 'help', 'danger']
            if any(kw in message_lower for kw in emergency_keywords):
                state["query_type"] = QueryType.EMERGENCY
                state["emergency_detected"] = True
            else:
                state["query_type"] = QueryType.GENERAL
                state["emergency_detected"] = False
            return state

    def _fallback_query_analysis_with_emergency_bias(self, message: str) -> Dict[str, Any]:
        """
        🔧 ENHANCED: Fallback with strong emergency detection
        """
        message_lower = message.lower()
        
        # 🚨 PRIORITY: Emergency keywords (expanded)
        emergency_keywords = [
            'emergency', 'help', 'urgent', 'danger', 'crisis', 'accident',
            'medical', 'police', 'sos', 'attack', 'robbed', 'stolen',
            'threatened', 'scared', 'unsafe', 'lost', 'stuck', 'stranded',
            'injured', 'hurt', 'bleeding', 'pain', 'sick', 'turn on sos',
            'activate sos', 'enable sos', 'call ambulance', 'call police'
        ]
        
        if any(keyword in message_lower for keyword in emergency_keywords):
            logger.critical(f"🚨 EMERGENCY DETECTED (Fallback)")
            return {
                "query_type": "emergency",
                "is_emergency": True,
                "emergency_reason": "Keyword match in fallback",
                "location_mentioned": None,
                "confidence": 0.95,
                "tools_needed": ["emergency", "maps", "sos_action"],
                "priority_level": "critical"
            }
        
        # ... (rest of fallback logic for non-emergency queries)
        safety_keywords = ['safe', 'safety', 'secure', 'crime', 'dangerous', 'warning']
        if any(keyword in message_lower for keyword in safety_keywords):
            return {"query_type": "safety", "is_emergency": False, "tools_needed": ["search", "news"], "priority_level": "high"}
        
        return {
            "query_type": "general",
            "is_emergency": False,
            "location_mentioned": None,
            "confidence": 0.6,
            "tools_needed": ["search"],
            "priority_level": "low"
        }
    
    def _fallback_query_analysis(self, message: str) -> Dict[str, Any]:
        """
        🔧 ENHANCED: Improved keyword-based emergency detection
        """
        message_lower = message.lower()
        
        # Expanded emergency keywords
        emergency_keywords = [
            'emergency', 'help', 'urgent', 'danger', 'crisis', 'accident',
            'medical', 'police', 'sos', 'attack', 'robbed', 'stolen',
            'threatened', 'scared', 'unsafe', 'lost', 'stuck', 'stranded',
            'injured', 'hurt', 'bleeding', 'pain', 'sick'
        ]
        
        if any(keyword in message_lower for keyword in emergency_keywords):
            return {
                "query_type": "emergency",
                "is_emergency": True,
                "emergency_reason": "Keyword match",
                "location_mentioned": None,
                "confidence": 0.85,
                "tools_needed": ["emergency", "maps", "search"],
                "priority_level": "critical"
            }
        
        # Check other query types...
        safety_keywords = ['safe', 'safety', 'secure', 'crime', 'dangerous', 'warning']
        if any(keyword in message_lower for keyword in safety_keywords):
            return {"query_type": "safety", "is_emergency": False, "tools_needed": ["search", "news"], "priority_level": "high"}
        
        weather_keywords = ['weather', 'rain', 'temperature', 'forecast', 'climate', 'storm']
        if any(keyword in message_lower for keyword in weather_keywords):
            return {"query_type": "weather", "is_emergency": False, "tools_needed": ["weather"], "priority_level": "medium"}
        
        # Default to general
        return {
            "query_type": "general",
            "is_emergency": False,
            "location_mentioned": None,
            "confidence": 0.6,
            "tools_needed": ["search"],
            "priority_level": "low"
        }
    
    def route_based_on_query(self, state: TouristChatState) -> str:
        """Route to appropriate handler based on query analysis"""
        if state["emergency_detected"]:
            return "emergency"
        return "normal"
    
    async def handle_emergency(self, state: TouristChatState) -> TouristChatState:
        """Handle emergency situations with immediate response"""
        try:
            user_profile = state["user_profile"]
            location = user_profile.get("location", {})
            country_code = location.get("country_code", "default")
            
            # Get emergency contacts for the country
            emergency_contacts = EMERGENCY_CONTACTS.get(country_code, EMERGENCY_CONTACTS["default"])
            
            # Get user's emergency contacts
            user_emergency_contacts = user_profile.get("emergency_contacts", [])
            
            # Build emergency response
            emergency_response = {
                "type": "emergency",
                "local_emergency_numbers": emergency_contacts,
                "user_emergency_contacts": user_emergency_contacts,
                "current_location": location,
                "immediate_actions": [
                    "Stay calm and assess the situation",
                    "Call appropriate emergency number if in immediate danger",
                    "Share your location with emergency services",
                    "Contact your emergency contact if safe to do so"
                ]
            }
            
            # Try to get nearby emergency services if location available
            if location.get("latitude") and location.get("longitude"):
                try:
                    async with await create_maps_tool() as maps_tool:
                        nearby_services = await maps_tool.get_emergency_services(
                            (location["latitude"], location["longitude"])
                        )
                        emergency_response["nearby_services"] = nearby_services
                        state["tools_used"].append("maps")
                except Exception as e:
                    logger.error(f"Maps tool error in emergency: {str(e)}")
            
            state["tool_results"]["emergency"] = emergency_response
            state["tools_used"].append("emergency_handler")
            
            return state
            
        except Exception as e:
            logger.error(f"Emergency handling error: {str(e)}")
            return state
    
    # Replace gather_information method in tourist_safety_chatbot/core/graph.py (line 235-280)

    # tourist_safety_chatbot/core/graph.py - TOOL EXECUTION FIX

    async def gather_information(self, state: TouristChatState) -> TouristChatState:
        """
        🔧 ENHANCED: Tool orchestration with proper emergency handling
        """
        try:
            query_type = state["query_type"]
            access_token = state.get("access_token")
            user_message = state["messages"][-1]["content"]
            location = state["location"] or state["user_profile"].get("location", {}).get("city")
            
            logger.info(f"[Tool Orchestration] Query Type: {query_type}, Emergency: {state['emergency_detected']}")
            
            # ========================================
            # 🚨 PRIORITY 1: EMERGENCY ACTIONS
            # ========================================
            if state["emergency_detected"]:
                logger.critical(f"🚨 [Tool Orchestration] EMERGENCY - Triggering SOS")
                
                if not access_token:
                    logger.error("❌ No access token for emergency actions")
                    state["tool_results"]["error"] = {
                        "success": False,
                        "message": "Authentication required to trigger SOS"
                    }
                    return state
                
                from tourist_safety_chatbot.tools.action_tools import create_action_tools
                
                try:
                    action_tools = await create_action_tools(access_token)
                    
                    user_location = state["user_profile"].get("location", {})
                    latitude = user_location.get("latitude", 26.9124)
                    longitude = user_location.get("longitude", 75.7873)
                    
                    # ✅ FIX: Actually trigger SOS
                    logger.critical(f"📡 Calling SOS API with lat={latitude}, lon={longitude}")
                    sos_result = await action_tools.trigger_sos_action(
                        latitude=latitude,
                        longitude=longitude,
                        reason=user_message
                    )
                    
                    state["tool_results"]["sos_action"] = sos_result
                    state["tools_used"].append("sos_action")
                    
                    logger.critical(f"✅ SOS Result: {sos_result.get('success')}")
                    
                    if sos_result.get('success'):
                        logger.critical(f"🚨 SOS ACTIVATED - Alert ID: {sos_result.get('alert_id')}")
                    else:
                        logger.error(f"❌ SOS Failed: {sos_result.get('error')}")
                    
                except Exception as e:
                    logger.error(f"❌ SOS trigger failed: {e}", exc_info=True)
                    state["tool_results"]["sos_action"] = {
                        "success": False,
                        "error": str(e),
                        "message": "Failed to trigger SOS. Call emergency services directly."
                    }
                
                # Get emergency services nearby
                try:
                    async with await create_maps_tool() as maps_tool:
                        emergency_services = await maps_tool.get_emergency_services(
                            (latitude, longitude),
                            radius=5000
                        )
                        state["tool_results"]["emergency_services"] = emergency_services
                        state["tools_used"].append("maps")
                        logger.info(f"✅ Emergency services found: {len(emergency_services.get('emergency_services', {}))}")
                except Exception as e:
                    logger.error(f"❌ Emergency services lookup failed: {e}")
                
                # ✅ CRITICAL: Return here to prevent other tools from executing
                return state
            
            # ========================================
            # STANDARD TOOL SELECTION (Non-emergency)
            # ========================================
            tool_tasks = []
            
            # Weather queries
            if query_type in [QueryType.WEATHER]:
                logger.debug(f"[Tool Orchestration] Adding weather tool")
                tool_tasks.append(self._use_weather_tool(user_message, location))
            
            # Navigation queries
            if query_type in [QueryType.NAVIGATION]:
                logger.debug(f"[Tool Orchestration] Adding maps tool")
                tool_tasks.append(self._use_maps_tool(user_message, location))
            
            # News/Safety queries
            if query_type in [QueryType.NEWS, QueryType.SAFETY]:
                logger.debug(f"[Tool Orchestration] Adding news tool")
                tool_tasks.append(self._use_news_tool(user_message, location, query_type))
            
            # Always add search as backup
            logger.debug(f"[Tool Orchestration] Adding search tool")
            tool_tasks.append(self._use_search_tool(user_message, location, query_type))
            
            # ========================================
            # Execute tools concurrently
            # ========================================
            if tool_tasks:
                logger.info(f"[Tool Orchestration] Executing {len(tool_tasks)} tools concurrently")
                results = await asyncio.gather(*tool_tasks, return_exceptions=True)
                
                for i, result in enumerate(results):
                    if isinstance(result, Exception):
                        logger.error(f"[Tool Orchestration] Tool {i} failed: {result}")
                    elif isinstance(result, dict) and "tool_name" in result:
                        state["tool_results"][result["tool_name"]] = result["result"]
                        if result["tool_name"] not in state["tools_used"]:
                            state["tools_used"].append(result["tool_name"])
                        logger.debug(f"[Tool Orchestration] Tool {result['tool_name']} completed successfully")
            
            logger.info(f"[Tool Orchestration] Completed. Tools used: {state['tools_used']}")
            return state
            
        except Exception as e:
            logger.error(f"[Tool Orchestration] Error: {str(e)}", exc_info=True)
            return state
    
    async def _use_weather_tool(self, message: str, location: Optional[str]) -> Dict[str, Any]:
        """Use weather tool"""
        try:
            if not location:
                return {"tool_name": "weather", "result": {"error": "No location provided"}}
            
            async with await create_weather_tool() as weather_tool:
                result = await weather_tool.get_weather(location, include_forecast=True, days=3)
                return {"tool_name": "weather", "result": result}
                
        except Exception as e:
            logger.error(f"Weather tool error: {str(e)}")
            return {"tool_name": "weather", "result": {"error": str(e)}}
    
    async def _use_translation_tool(self, message: str) -> Dict[str, Any]:
        """Use translation tool"""
        try:
            # Extract text to translate and target language from message
            # This is a simple implementation - could be enhanced with better parsing
            async with await create_translation_tool() as translator:
                # For now, detect language and provide translation options
                detection = await translator.detect_language(message)
                return {"tool_name": "translator", "result": {"detection": detection}}
                
        except Exception as e:
            logger.error(f"Translation tool error: {str(e)}")
            return {"tool_name": "translator", "result": {"error": str(e)}}
    
    async def _use_maps_tool(self, message: str, location: Optional[str]) -> Dict[str, Any]:
        """Use maps tool"""
        try:
            async with await create_maps_tool() as maps_tool:
                if "direction" in message.lower() or "route" in message.lower():
                    # Extract origin and destination from message (simplified)
                    result = await maps_tool.search_places(message, None, 5000, "point_of_interest")
                else:
                    result = await maps_tool.search_places(message, None, 5000, "tourist_attraction")
                
                return {"tool_name": "maps", "result": result}
                
        except Exception as e:
            logger.error(f"Maps tool error: {str(e)}")
            return {"tool_name": "maps", "result": {"error": str(e)}}
    
    async def _use_news_tool(self, message: str, location: Optional[str], query_type: QueryType) -> Dict[str, Any]:
        """Use news tool"""
        try:
            async with await create_news_tool() as news_tool:
                if query_type == QueryType.SAFETY:
                    result = await news_tool.get_safety_news(location or "general", 3)
                else:
                    result = await news_tool.get_tourism_news(location or "general", 3)
                
                return {"tool_name": "news", "result": result}
                
        except Exception as e:
            logger.error(f"News tool error: {str(e)}")
            return {"tool_name": "news", "result": {"error": str(e)}}
    
    async def _use_wiki_tool(self, message: str, location: Optional[str]) -> Dict[str, Any]:
        """Use Wikipedia tool"""
        try:
            async with await create_wiki_tool() as wiki_tool:
                if location:
                    result = await wiki_tool.get_location_info(location)
                else:
                    result = await wiki_tool.search_wikipedia(message, 2)
                
                return {"tool_name": "wiki", "result": result}
                
        except Exception as e:
            logger.error(f"Wiki tool error: {str(e)}")
            return {"tool_name": "wiki", "result": {"error": str(e)}}
    
    async def _use_search_tool(self, message: str, location: Optional[str], query_type: QueryType) -> Dict[str, Any]:
        """Use search tool"""
        try:
            async with await create_search_tool() as search_tool:
                if query_type == QueryType.SAFETY:
                    result = await search_tool.search_safety_info(location or "general", "general")
                else:
                    result = await search_tool.search_tourism_info(location or "general", "general")
                
                return {"tool_name": "search", "result": result}
                
        except Exception as e:
            logger.error(f"Search tool error: {str(e)}")
            return {"tool_name": "search", "result": {"error": str(e)}}
    
    async def generate_response(self, state: TouristChatState) -> TouristChatState:
        """Generate the main response using LLM"""
        try:
            user_message = state["messages"][-1]["content"]
            tool_results = state["tool_results"]
            user_profile = state["user_profile"]
            query_type = state["query_type"]
            
            # Build context for LLM
            context = {
                "user_message": user_message,
                "query_type": query_type.value,
                "user_profile": user_profile,
                "tool_results": tool_results,
                "tools_used": state["tools_used"]
            }
            
            # Get conversation history: prefer client-supplied context.history when present
            req_ctx = state.get("request_context") or {}
            client_history = req_ctx.get("history")
            if isinstance(client_history, list) and client_history:
                conversation_history = client_history[-6:]
            else:
                conversation_history = self.conversation_history.get(state["conversation_id"], [])[-6:]
            context["conversation_history"] = conversation_history
            if req_ctx.get("reply_language"):
                context["reply_language"] = req_ctx["reply_language"]
            
            # Generate response
            response = await gemini_client.agenerate_response(
                user_message,
                context=context
            )
            
            state["response_data"]["main_response"] = response
            
            return state
            
        except Exception as e:
            logger.error(f"Response generation error: {str(e)}")
            state["response_data"]["main_response"] = "I apologize, but I'm having trouble processing your request right now. Please try again."
            return state
    
    async def format_output(self, state: TouristChatState) -> TouristChatState:
        """Format the final output"""
        try:
            processing_time = datetime.now().timestamp() - state["processing_start"]
            
            # Extract structured data from tool results
            formatted_data = self._extract_structured_data(state["tool_results"])
            
            state["response_data"].update({
                "processing_time": processing_time,
                "structured_data": formatted_data,
                "conversation_id": state["conversation_id"]
            })
            
            return state
            
        except Exception as e:
            logger.error(f"Output formatting error: {str(e)}")
            return state
    
    def _extract_structured_data(self, tool_results: Dict[str, Any]) -> Dict[str, Any]:
        """Extract structured data from tool results"""
        structured = {}
        
        # Weather data
        if "weather" in tool_results:
            weather_data = tool_results["weather"]
            if weather_data.get("success"):
                structured["weather"] = weather_data
        
        # News data
        if "news" in tool_results:
            news_data = tool_results["news"]
            if news_data.get("success"):
                structured["news_items"] = news_data.get("articles", [])
        
        # Maps data
        if "maps" in tool_results:
            maps_data = tool_results["maps"]
            if maps_data.get("success"):
                structured["places"] = maps_data.get("places", [])
        
        # Search results
        if "search" in tool_results:
            search_data = tool_results["search"]
            if search_data.get("success"):
                structured["search_results"] = search_data.get("results", [])
        
        return structured
    
    async def format_output(self, state: TouristChatState) -> TouristChatState:
        """
        🆕 ENHANCED: Format output with rich visual components
        """
        try:
            processing_time = datetime.now().timestamp() - state["processing_start"]
            
            tool_results = state["tool_results"]
            query_type = state["query_type"]
            user_profile = state["user_profile"]
            
            # Build rich response components
            rich_components = {
                "location_cards": [],
                "weather_card": None,
                "news_cards": [],
                "action_buttons": [],
                "quick_replies": [],
                "image_url": None,
                "map_url": None
            }
            
            # 1️⃣ LOCATION CARDS (from maps/search results)
            if "maps" in tool_results:
                maps_data = tool_results["maps"]
                if maps_data.get("success") and maps_data.get("places"):
                    for place in maps_data["places"][:5]:
                        rich_components["location_cards"].append({
                            "place_id": place.get("place_id", ""),
                            "name": place.get("name", "Unknown"),
                            "address": place.get("address", ""),
                            "latitude": place.get("latitude", 0),
                            "longitude": place.get("longitude", 0),
                            "distance_km": place.get("distance", 0),
                            "place_type": place.get("place_type", "point_of_interest"),
                            "rating": place.get("rating", 0),
                            "phone": place.get("phone"),
                            "is_open": place.get("is_open")
                        })
            
            # 2️⃣ WEATHER CARD
            if "weather" in tool_results:
                weather_data = tool_results["weather"]
                if weather_data.get("success"):
                    current = weather_data.get("current", {})
                    rich_components["weather_card"] = {
                        "location": weather_data.get("location", "Current Location"),
                        "temperature": current.get("temperature", 0),
                        "feels_like": current.get("feels_like", 0),
                        "description": current.get("description", ""),
                        "icon_code": current.get("icon", "01d"),
                        "humidity": current.get("humidity", 0),
                        "wind_speed": current.get("wind_speed", 0),
                        "alerts": [alert.get("title", "") for alert in weather_data.get("safety_alerts", [])[:3]]
                    }
            
            # 3️⃣ NEWS CARDS
            if "news" in tool_results:
                news_data = tool_results["news"]
                if news_data.get("success") and news_data.get("articles"):
                    for article in news_data["articles"][:3]:
                        rich_components["news_cards"].append({
                            "title": article.get("title", ""),
                            "description": article.get("description", ""),
                            "url": article.get("url", ""),
                            "image_url": article.get("image_url"),
                            "published_at": article.get("published_at", ""),
                            "source": article.get("source", ""),
                            "category": article.get("category", "general")
                        })
            
            # 4️⃣ ACTION BUTTONS (context-aware)
            if query_type == QueryType.EMERGENCY:
                rich_components["action_buttons"].extend([
                    {
                        "label": "🚨 Activate SOS",
                        "action_type": "sos",
                        "action_data": {
                            "latitude": user_profile.get("location", {}).get("latitude", 0),
                            "longitude": user_profile.get("location", {}).get("longitude", 0)
                        },
                        "color": "error",
                        "icon": "danger"
                    },
                    {
                        "label": "📞 Call Emergency",
                        "action_type": "call",
                        "action_data": {"phone": "112"},
                        "color": "warning",
                        "icon": "call"
                    }
                ])
            
            if rich_components["location_cards"]:
                first_location = rich_components["location_cards"][0]
                rich_components["action_buttons"].append({
                    "label": "🗺️ Navigate",
                    "action_type": "navigate",
                    "action_data": {
                        "latitude": first_location["latitude"],
                        "longitude": first_location["longitude"],
                        "name": first_location["name"]
                    },
                    "color": "primary",
                    "icon": "routing"
                })
            
            # 5️⃣ QUICK REPLIES (intelligent suggestions)
            if query_type == QueryType.SAFETY:
                rich_components["quick_replies"] = [
                    "Find nearest police station",
                    "Safety tips for tourists",
                    "Emergency contacts"
                ]
            elif query_type == QueryType.WEATHER:
                rich_components["quick_replies"] = [
                    "What should I wear?",
                    "Is it safe to go out?",
                    "Weekly forecast"
                ]
            elif query_type == QueryType.NAVIGATION:
                rich_components["quick_replies"] = [
                    "Find nearest hospital",
                    "Public transport info",
                    "Tourist attractions nearby"
                ]
            else:
                rich_components["quick_replies"] = [
                    "Find nearby places",
                    "Weather forecast",
                    "Safety information",
                    "Emergency help"
                ]
            
            # 6️⃣ DETERMINE RESPONSE FORMAT
            has_rich_content = (
                rich_components["location_cards"] or
                rich_components["weather_card"] or
                rich_components["news_cards"] or
                rich_components["action_buttons"]
            )
            
            response_format = "rich" if has_rich_content else "text"
            if query_type == QueryType.EMERGENCY:
                response_format = "emergency"
            
            state["response_data"].update({
                "processing_time": processing_time,
                "rich_components": rich_components,
                "response_format": response_format,
                "conversation_id": state["conversation_id"]
            })
            
            return state
            
        except Exception as e:
            logger.error(f"Output formatting error: {str(e)}")
            return state

    
    def _build_chat_response(self, state: TouristChatState, original_message: str) -> ChatResponse:
        """
        🆕 ENHANCED: Build ChatResponse with rich components
        """
        response_data = state["response_data"]
        main_response = response_data.get("main_response", "I couldn't process your request properly.")
        rich_components = response_data.get("rich_components", {})
        response_format = response_data.get("response_format", "text")
        
        # Build RichChatResponse if we have rich content
        rich_response = None
        if response_format in ["rich", "emergency"]:
            from tourist_safety_chatbot.models.schemas import (
                RichChatResponse, LocationCard, WeatherCard, NewsCard, 
                ActionButton, QuickReply
            )
            
            # Convert location cards
            location_cards = []
            for loc in rich_components.get("location_cards", []):
                location_cards.append(LocationCard(**loc))
            
            # Convert weather card
            weather_card = None
            if rich_components.get("weather_card"):
                weather_card = WeatherCard(**rich_components["weather_card"])
            
            # Convert news cards
            news_cards = []
            for news in rich_components.get("news_cards", []):
                news_cards.append(NewsCard(**news))
            
            # Convert action buttons
            action_buttons = []
            for btn in rich_components.get("action_buttons", []):
                action_buttons.append(ActionButton(**btn))
            
            # Convert quick replies
            quick_replies = []
            for reply in rich_components.get("quick_replies", []):
                if isinstance(reply, str):
                    quick_replies.append(QuickReply(text=reply))
                else:
                    quick_replies.append(QuickReply(**reply))
            
            rich_response = RichChatResponse(
                message=main_response,
                location_cards=location_cards,
                weather_card=weather_card,
                news_cards=news_cards,
                action_buttons=action_buttons,
                quick_replies=quick_replies,
                image_url=rich_components.get("image_url"),
                map_url=rich_components.get("map_url"),
                query_type=state["query_type"].value,
                confidence=0.85,
                tools_used=state["tools_used"],
                processing_time=response_data.get("processing_time", 0.0)
            )
        
        return ChatResponse(
            response_id=f"resp_{datetime.now().timestamp()}",
            query_type=state["query_type"],
            message=main_response,
            confidence=0.8,
            location_mentioned=state.get("location"),
            safety_alerts=[],
            weather_info=state["tool_results"].get("weather") if response_format != "rich" else None,
            news_items=state["tool_results"].get("news", {}).get("articles", []) if response_format != "rich" else [],
            search_results=[],
            map_locations=[],
            emergency_contacts=state["tool_results"].get("emergency", {}).get("local_emergency_numbers"),
            suggestions=self._generate_follow_up_suggestions(state),
            tools_used=state["tools_used"],
            processing_time=response_data.get("processing_time", 0.0),
            conversation_id=state["conversation_id"],
            rich_response=rich_response,
            response_format=response_format
        )
    
    def _generate_follow_up_suggestions(self, state: TouristChatState) -> List[str]:
        """Generate follow-up suggestions based on query type and results"""
        suggestions = []
        query_type = state["query_type"]
        location = state.get("location")
        
        if query_type == QueryType.WEATHER:
            suggestions = [
                "What activities are good for this weather?",
                "Are there any weather warnings I should know about?",
                "What should I pack for this weather?"
            ]
        elif query_type == QueryType.SAFETY:
            suggestions = [
                "What are the emergency contacts for this area?",
                "Are there any recent safety incidents I should know about?",
                "What safety precautions should I take?"
            ]
        elif query_type == QueryType.CULTURE:
            suggestions = [
                "What are some cultural etiquette tips?",
                "Are there any local festivals happening?",
                "What are some must-try local foods?"
            ]
        elif query_type == QueryType.NAVIGATION:
            suggestions = [
                "How do I get to the nearest hospital?",
                "What's the best way to get around the city?",
                "Are there any transportation apps I should download?"
            ]
        else:
            suggestions = [
                "Tell me about local attractions",
                "What's the weather forecast?",
                "Are there any safety concerns in this area?",
                "Help me find nearby restaurants"
            ]
        
        # Add location-specific suggestions if location is known
        if location:
            suggestions.append(f"What else should I know about {location}?")
        
        return suggestions[:4]  # Limit to 4 suggestions
    
    def _update_conversation_history(self, conversation_id: Optional[str], user_message: str, response: ChatResponse):
        """Update conversation history for context"""
        if not conversation_id:
            return
        
        if conversation_id not in self.conversation_history:
            self.conversation_history[conversation_id] = []
        
        # Add user message
        self.conversation_history[conversation_id].append({
            "role": "user",
            "content": user_message,
            "timestamp": datetime.now().isoformat()
        })
        
        # Add assistant response
        self.conversation_history[conversation_id].append({
            "role": "assistant",
            "content": response.message,
            "timestamp": datetime.now().isoformat()
        })
        
        # Keep only last 20 messages
        if len(self.conversation_history[conversation_id]) > 20:
            self.conversation_history[conversation_id] = self.conversation_history[conversation_id][-20:]
def debugPrint(message: str):
    """Print debug messages with timestamp"""
    from datetime import datetime
    timestamp = datetime.now().strftime("%H:%M:%S.%f")[:-3]
    print(f"[{timestamp}] {message}")
# Global chatbot instance
chatbot = TouristSafetyChatbot()