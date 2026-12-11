"""
Gemini client for the Saarthi tourist-safety chatbot.

All generation goes through the quota-aware fallback router (utils/gemini_router.py),
which walks the free-tier Gemini/Gemma models for GEMINI_API_KEY and skips models that
are over their per-minute or per-day quota.
"""
import asyncio
import logging
from typing import Optional, Dict, Any

try:  # imported as a package (backend) or with the chatbot dir on sys.path (standalone)
    from tourist_safety_chatbot.utils.gemini_router import GeminiRouter, LLMUnavailable, get_router
except ImportError:  # pragma: no cover
    from utils.gemini_router import GeminiRouter, LLMUnavailable, get_router

from tourist_safety_chatbot.config.settings import settings

logger = logging.getLogger(__name__)
logger.addHandler(logging.NullHandler())

BUSY_MESSAGE = ("Saarthi is very busy right now and couldn't reach its online models. "
                "Please try again in a minute, or switch to the offline assistant.")


class VertexAIGeminiClient:
    """Name kept for compatibility with existing imports; backed by GeminiRouter."""

    def __init__(self, router: Optional[GeminiRouter] = None):
        self.router = router or get_router()
        self.client = self.router
        self.model_name = "gemini-fallback-chain"

    async def agenerate_response(
        self,
        prompt: str,
        system_prompt: Optional[str] = None,
        context: Optional[Dict[str, Any]] = None
    ) -> str:
        """generate_response off the event loop: a Gemini call takes seconds, and the
        API runs one worker, so a blocking call would hold up every other request."""
        return await asyncio.to_thread(self.generate_response, prompt, system_prompt, context)

    def generate_response(
        self,
        prompt: str,
        system_prompt: Optional[str] = None,
        context: Optional[Dict[str, Any]] = None
    ) -> str:
        """Generate a response, falling back across models as quotas run out."""
        full_prompt = self._build_prompt(prompt, system_prompt, context)
        try:
            # Thinking models spend output tokens on thoughts before the answer.
            return self.router.generate(full_prompt, max_output_tokens=settings.max_tokens)
        except LLMUnavailable as e:
            logger.error(f"All Gemini models unavailable: {e}")
            return BUSY_MESSAGE
        except Exception as e:  # never let the chatbot crash on an LLM error
            logger.error(f"Error generating response: {e}")
            return "I encountered an error while processing your request. Please try again later."

    def _build_prompt(
        self, 
        user_prompt: str, 
        system_prompt: Optional[str] = None, 
        context: Optional[Dict[str, Any]] = None
    ) -> str:
        """
        Build a comprehensive prompt for the tourist safety chatbot
        
        Args:
            user_prompt: The user's query
            system_prompt: System instructions
            context: Additional context including user profile and conversation history
            
        Returns:
            Complete prompt string
        """
        # Default system prompt for tourist safety
        default_system = """You are Saarthi, the travel safety assistant inside the Saarthi app. You help travelers with comprehensive travel support.

CORE RESPONSIBILITIES:
- SAFETY FIRST: Always prioritize user safety and provide accurate emergency information
- CULTURAL SENSITIVITY: Provide respectful cultural guidance and etiquette tips
- PRACTICAL ASSISTANCE: Offer actionable travel advice and local information
- EMERGENCY SUPPORT: Provide immediate help during crisis situations
- LANGUAGE SUPPORT: Help with translation and communication barriers

RESPONSE GUIDELINES:
- Be concise but comprehensive
- Include specific, actionable advice
- Mention safety considerations when relevant
- Provide emergency contact information when appropriate
- Be culturally sensitive and respectful
- Use simple, clear language
- Structure responses in a tourist-friendly format

EMERGENCY PROTOCOL:
- If user indicates emergency: immediately provide local emergency numbers
- Always include relevant emergency contacts based on user location
- Prioritize life safety over convenience

Remember: Your goal is to make travel safer, more informed, and culturally respectful."""
        
        # Use provided system prompt or default
        system_instruction = system_prompt or default_system
        
        # Build context information
        context_info = ""
        if context:
            user_profile = context.get("user_profile") or {}
            if user_profile:
                location = user_profile.get("location") or {}
                context_info += f"\nUSER CONTEXT:\n"
                if location.get("city"):
                    context_info += f"- Current Location: {location.get('city')}, {location.get('country', 'Unknown')}\n"
                if user_profile.get("language_preference"):
                    context_info += f"- Language Preference: {user_profile.get('language_preference')}\n"
                if user_profile.get("emergency_contacts"):
                    context_info += f"- Has Emergency Contacts: Yes\n"
                if user_profile.get("health_problems"):
                    context_info += f"- Has Health Considerations: Yes\n"
                if user_profile.get("itinerary"):
                    context_info += f"- Has Travel Itinerary: Yes\n"
            
            # Add conversation history if available
            conversation_history = context.get("conversation_history", [])
            if conversation_history:
                context_info += f"\nRECENT CONVERSATION:\n"
                for msg in conversation_history[-6:]:
                    role = msg.get("role", "unknown")
                    content = msg.get("content", "")
                    context_info += f"{role.upper()}: {content[:600]}\n"

            reply_language = context.get("reply_language")
            if reply_language:
                lang_names = {
                    "hi": "Hindi (Devanagari script)",
                    "hi-Latn": "Hinglish (Hindi written in Roman/Latin script)",
                    "ta": "Tamil",
                    "te": "Telugu",
                    "bn": "Bengali",
                    "mr": "Marathi",
                    "kn": "Kannada",
                    "ml": "Malayalam",
                    "gu": "Gujarati",
                    "pa": "Punjabi",
                }
                lang_label = lang_names.get(str(reply_language), str(reply_language))
                context_info += f"\nLANGUAGE INSTRUCTION:\n- Reply in {lang_label}.\n"
        
        # Build the complete prompt
        complete_prompt = f"{system_instruction}\n{context_info}\n\nUSER QUERY: {user_prompt}\n\nPROVIDE A HELPFUL RESPONSE:"
        
        return complete_prompt
    
    def extract_json_response(self, prompt: str, schema: Optional[str] = None) -> Dict[str, Any]:
        """
        Generate a structured JSON response
        
        Args:
            prompt: Input prompt
            schema: Optional JSON schema description
            
        Returns:
            Dictionary containing the structured response
        """
        try:
            # Add JSON formatting instruction
            json_prompt = f"{prompt}\n\nPlease respond in valid JSON format"
            if schema:
                json_prompt += f" following this schema:\n{schema}"
            
            response_text = self.generate_response(json_prompt)
            
            # Try to extract JSON from response
            import json
            import re
            
            # Look for JSON in the response
            json_match = re.search(r'\{.*\}', response_text, re.DOTALL)
            if json_match:
                json_str = json_match.group(0)
                return json.loads(json_str)
            else:
                # If no JSON found, create a simple structure
                return {
                    "response": response_text,
                    "status": "success"
                }
                
        except json.JSONDecodeError as e:
            logger.error(f"JSON decode error: {str(e)}")
            return {
                "response": response_text,
                "status": "error",
                "error": "Invalid JSON format"
            }
        except Exception as e:
            logger.error(f"Error extracting JSON response: {str(e)}")
            return {
                "response": "Error processing request",
                "status": "error",
                "error": str(e)
            }

    def health_check(self) -> bool:
        """True when at least one model in the chain has budget left. Spends no quota."""
        try:
            return any(m["available"] for m in self.router.status())
        except Exception as e:
            logger.error(f"Health check failed: {e}")
            return False

    def quota_status(self) -> list:
        return self.router.status()


# Global instance
gemini_client = VertexAIGeminiClient()
