"""
Translation Tool for Tourist Safety Chatbot
Supports Google Translate API with fallbacks to free services
"""
import asyncio
import aiohttp
import logging
from typing import Dict, Any, Optional, List
from tourist_safety_chatbot.config.settings import settings

logger = logging.getLogger(__name__)

class TranslationTool:
    """Translation service with multiple fallbacks"""
    
    def __init__(self):
        self.google_api_key = settings.google_translate_api_key
        self.session = None
        
    async def __aenter__(self):
        self.session = aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=settings.translate_timeout)
        )
        return self
        
    async def __aexit__(self, exc_type, exc_val, exc_tb):
        if self.session:
            await self.session.close()
    
    async def translate_text(
        self,
        text: str,
        target_language: str = "hi",
        source_language: str = "auto"
    ) -> Dict[str, Any]:
        """
        Translate text with fallback services
        
        Args:
            text: Text to translate
            target_language: Target language code (e.g., 'hi' for Hindi)
            source_language: Source language code ('auto' for detection)
            
        Returns:
            Translation result with metadata
        """
        if not text.strip():
            return self._empty_translation_result(text, target_language)
        
        # Try Google Translate first (if API key available)
        if self.google_api_key:
            result = await self._google_translate(text, target_language, source_language)
            if result.get("success"):
                return result
        
        # Fallback to LibreTranslate
        result = await self._libre_translate(text, target_language, source_language)
        if result.get("success"):
            return result
        
        # Final fallback: basic phrase mapping
        return await self._fallback_translate(text, target_language, source_language)
    
    async def _google_translate(
        self,
        text: str,
        target_lang: str,
        source_lang: str
    ) -> Dict[str, Any]:
        """Use Google Translate API"""
        try:
            url = "https://translation.googleapis.com/language/translate/v2"
            
            params = {
                "key": self.google_api_key,
                "q": text,
                "target": target_lang,
                "format": "text"
            }
            
            if source_lang != "auto":
                params["source"] = source_lang
                
            async with self.session.post(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    translations = data.get("data", {}).get("translations", [])
                    if translations:
                        translation = translations[0]
                        return {
                            "success": True,
                            "translated_text": translation.get("translatedText", text),
                            "source_language": translation.get("detectedSourceLanguage", source_lang),
                            "target_language": target_lang,
                            "service": "Google Translate",
                            "confidence": 0.95,
                            "pronunciation": self._get_pronunciation_guide(
                                translation.get("translatedText", text), 
                                target_lang
                            )
                        }
                        
        except Exception as e:
            logger.error(f"Google Translate error: {str(e)}")
            
        return {"success": False, "error": "Google Translate failed"}
    
    async def _libre_translate(
        self,
        text: str,
        target_lang: str,
        source_lang: str
    ) -> Dict[str, Any]:
        """Use LibreTranslate (free service)"""
        try:
            url = "https://libretranslate.de/translate"
            
            data = {
                "q": text,
                "source": source_lang,
                "target": target_lang,
                "format": "text"
            }
            
            async with self.session.post(url, data=data) as response:
                if response.status == 200:
                    result = await response.json()
                    translated_text = result.get("translatedText", text)
                    
                    return {
                        "success": True,
                        "translated_text": translated_text,
                        "source_language": source_lang,
                        "target_language": target_lang,
                        "service": "LibreTranslate",
                        "confidence": 0.80,
                        "pronunciation": self._get_pronunciation_guide(translated_text, target_lang)
                    }
                    
        except Exception as e:
            logger.error(f"LibreTranslate error: {str(e)}")
            
        return {"success": False, "error": "LibreTranslate failed"}
    
    async def _fallback_translate(
        self,
        text: str,
        target_lang: str,
        source_lang: str
    ) -> Dict[str, Any]:
        """Fallback using common tourist phrases"""
        tourist_phrases = {
            "en": {
                "help": {"hi": "मदद", "es": "ayuda", "fr": "aide", "de": "hilfe"},
                "emergency": {"hi": "आपातकाल", "es": "emergencia", "fr": "urgence", "de": "notfall"},
                "hospital": {"hi": "अस्पताल", "es": "hospital", "fr": "hôpital", "de": "krankenhaus"},
                "police": {"hi": "पुलिस", "es": "policía", "fr": "police", "de": "polizei"},
                "thank you": {"hi": "धन्यवाद", "es": "gracias", "fr": "merci", "de": "danke"},
                "hello": {"hi": "नमस्ते", "es": "hola", "fr": "bonjour", "de": "hallo"},
                "goodbye": {"hi": "अलविदा", "es": "adiós", "fr": "au revoir", "de": "auf wiedersehen"},
                "yes": {"hi": "हाँ", "es": "sí", "fr": "oui", "de": "ja"},
                "no": {"hi": "नहीं", "es": "no", "fr": "non", "de": "nein"},
                "water": {"hi": "पानी", "es": "agua", "fr": "eau", "de": "wasser"},
                "food": {"hi": "खाना", "es": "comida", "fr": "nourriture", "de": "essen"},
                "toilet": {"hi": "शौचालय", "es": "baño", "fr": "toilettes", "de": "toilette"},
                "taxi": {"hi": "टैक्सी", "es": "taxi", "fr": "taxi", "de": "taxi"},
                "hotel": {"hi": "होटल", "es": "hotel", "fr": "hôtel", "de": "hotel"},
                "airport": {"hi": "हवाई अड्डा", "es": "aeropuerto", "fr": "aéroport", "de": "flughafen"}
            }
        }
        
        text_lower = text.lower().strip()
        
        # Check for exact phrase matches
        if source_lang in tourist_phrases:
            for phrase, translations in tourist_phrases[source_lang].items():
                if phrase in text_lower or text_lower in phrase:
                    if target_lang in translations:
                        return {
                            "success": True,
                            "translated_text": translations[target_lang],
                            "source_language": source_lang,
                            "target_language": target_lang,
                            "service": "Fallback Dictionary",
                            "confidence": 0.60,
                            "pronunciation": self._get_pronunciation_guide(
                                translations[target_lang], 
                                target_lang
                            )
                        }
        
        # Return original text with explanation
        return {
            "success": True,
            "translated_text": f"[Translation unavailable] {text}",
            "source_language": source_lang,
            "target_language": target_lang,
            "service": "No Translation Available",
            "confidence": 0.10,
            "pronunciation": "Pronunciation not available"
        }
    
    def _get_pronunciation_guide(self, text: str, language: str) -> str:
        """Get basic pronunciation guide for common languages"""
        pronunciation_guides = {
            "hi": f"Hindi pronunciation: {text} (Read in Devanagari script)",
            "es": f"Spanish pronunciation: {text} (Phonetic pronunciation available)",
            "fr": f"French pronunciation: {text} (Mind nasal vowels and silent letters)",
            "de": f"German pronunciation: {text} (Emphasize consonants)",
            "ja": f"Japanese pronunciation: {text} (Hiragana/Katakana reading)",
            "ar": f"Arabic pronunciation: {text} (Right-to-left script)",
            "ru": f"Russian pronunciation: {text} (Cyrillic script)",
            "ko": f"Korean pronunciation: {text} (Hangul reading)",
            "zh": f"Chinese pronunciation: {text} (Pinyin available)",
            "pt": f"Portuguese pronunciation: {text} (Similar to Spanish with nasal sounds)"
        }
        
        return pronunciation_guides.get(language, f"Pronunciation guide not available for {language}")
    
    def _empty_translation_result(self, text: str, target_lang: str) -> Dict[str, Any]:
        """Return result for empty input"""
        return {
            "success": True,
            "translated_text": text,
            "source_language": "unknown",
            "target_language": target_lang,
            "service": "No Translation Needed",
            "confidence": 1.0,
            "pronunciation": "No pronunciation needed for empty text"
        }
    
    async def detect_language(self, text: str) -> Dict[str, Any]:
        """Detect language of input text"""
        if not text.strip():
            return {"language": "unknown", "confidence": 0.0}
            
        try:
            # Try Google Translate API for language detection
            if self.google_api_key:
                url = "https://translation.googleapis.com/language/translate/v2/detect"
                params = {
                    "key": self.google_api_key,
                    "q": text
                }
                
                async with self.session.post(url, params=params) as response:
                    if response.status == 200:
                        data = await response.json()
                        detections = data.get("data", {}).get("detections", [[]])
                        if detections and detections[0]:
                            detection = detections[0][0]
                            return {
                                "language": detection.get("language", "unknown"),
                                "confidence": detection.get("confidence", 0.0)
                            }
        except Exception as e:
            logger.error(f"Language detection error: {str(e)}")
        
        # Fallback: simple pattern matching for common languages
        return self._fallback_language_detection(text)
    
    def _fallback_language_detection(self, text: str) -> Dict[str, Any]:
        """Simple pattern-based language detection"""
        language_patterns = {
            "hi": ["नमस्ते", "धन्यवाद", "कैसे", "क्या", "है", "के", "में"],
            "es": ["hola", "gracias", "por favor", "sí", "no", "el", "la", "de", "en"],
            "fr": ["bonjour", "merci", "s'il vous plaît", "oui", "non", "le", "la", "de", "et"],
            "de": ["hallo", "danke", "bitte", "ja", "nein", "der", "die", "das", "und"],
            "ja": ["こんにちは", "ありがとう", "すみません", "はい", "いいえ"],
            "ar": ["مرحبا", "شكرا", "من فضلك", "نعم", "لا"],
            "ru": ["привет", "спасибо", "пожалуйста", "да", "нет"],
            "zh": ["你好", "谢谢", "请", "是", "不"]
        }
        
        text_lower = text.lower()
        max_matches = 0
        detected_lang = "en"  # Default to English
        
        for lang, patterns in language_patterns.items():
            matches = sum(1 for pattern in patterns if pattern in text_lower)
            if matches > max_matches:
                max_matches = matches
                detected_lang = lang
        
        confidence = min(max_matches / 3.0, 1.0) if max_matches > 0 else 0.5
        
        return {
            "language": detected_lang,
            "confidence": confidence
        }

# Factory function for tool usage
async def create_translation_tool():
    """Create and return translation tool instance"""
    return TranslationTool()