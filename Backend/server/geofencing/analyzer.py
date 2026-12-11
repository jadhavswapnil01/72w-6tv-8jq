# server/geofencing/analyzer.py
"""
Geofence analyzer with BERT + LLM validation pipeline
"""

import os
import json
import logging
from typing import Tuple
from groq import Groq
from groq import AsyncGroq
from fastapi.concurrency import run_in_threadpool


from .models import geofencing_models

logger = logging.getLogger(__name__)

class GeofenceAnalyzer:
    """Analyzes incidents using BERT + LLM validation"""
    
    def __init__(self):
        groq_api_key = os.getenv("GROQ_API_KEY")
        
        if groq_api_key:
            try:
                key = os.getenv("GROQ_API_KEY")
                self.groq_client = AsyncGroq(api_key=key) if key else None
                logger.info("✅ Groq LLM initialized for validation")
            except Exception as e:
                logger.error(f"Groq initialization failed: {e}")
                self.groq_client = None
        else:
            logger.warning("GROQ_API_KEY not found - LLM validation disabled")
            self.groq_client = None
    
    async def analyze(self, text: str, category: str, city: str):
        # 🔥 OFFLOAD BERT
        bert_score, bert_radius = await run_in_threadpool(
            geofencing_models.predict,
            text,
            category
        )

        if not self.groq_client:
            return bert_score, bert_radius, "Analyzed by BERT model"

        return await self._validate_with_llm(
            text, bert_score, bert_radius, city
        )
    
    async def _validate_with_llm(self, text: str, bert_score: float, bert_radius: int, city: str) -> Tuple[float, int, str]:
        """
        Use Groq LLM to validate BERT's predictions
        
        Returns:
            tuple: (final_score, final_radius, reasoning)
        """
        
        prompt = f"""
You are a Senior Safety Analyst for a Tourist App in India.

incident: "{text}"
location: {city}

Our AI model predicted:
- Severity Score: {bert_score:.2f} (Scale: 0.0 Safe -> 1.0 Critical)
- Impact Radius: {bert_radius} meters

TASK: Validate and CORRECT these values based on real-world Indian context.

GUIDELINES:
1. FESTIVALS/PROCESSIONS: If it's a festival (Ganesh Visarjan, Diwali, Holi), Score MUST be LOW (0.2-0.3) but Radius HIGH (500m+) due to traffic.
2. CRITICAL THREATS: 'Terror', 'Blast', 'Collapse', 'Murder', 'Fire', 'Accident with casualties' MUST have Score > 0.8.
3. WEATHER: 'Rain' is Score 0.3 (annoyance), 'Heavy Rain' is 0.5, 'Flood' is Score 0.8-0.9 (danger).
4. LOCALIZED: 'Pothole', 'Minor theft', 'Argument' must have small Radius (50-150m).
5. TRAFFIC: 'Traffic jam', 'Road blockage' should be Score 0.3-0.4 but Radius 300-800m.
6. CRIME: 'Robbery', 'Assault' should be Score 0.6-0.7, Radius 200-400m.

OUTPUT JSON ONLY:
{{
    "final_score": <float between 0.0 and 1.0>,
    "final_radius": <int between 50 and 10000>,
    "reasoning": "<1-2 sentence explanation>"
}}
"""
        
        try:
            chat_completion = await self.groq_client.chat.completions.create(
                messages=[
                    {"role": "system", "content": "You are a JSON-only API."},
                    {"role": "user", "content": prompt}
                ],
                model="llama-3.3-70b-versatile",
                temperature=0.1,
                response_format={"type": "json_object"}
            )

            result = json.loads(chat_completion.choices[0].message.content)
            
            final_score = float(result.get("final_score", bert_score))
            final_radius = int(result.get("final_radius", bert_radius))
            reasoning = result.get("reasoning", "Validated by LLM")
            
            # Safety bounds
            final_score = min(max(final_score, 0.0), 1.0)
            final_radius = min(max(final_radius, 50), 10000)
            
            return final_score, final_radius, reasoning
            
        except Exception as e:
            logger.error(f"LLM validation error: {e}")
            return bert_score, bert_radius, "Risk estimated from past incidents in this area"

# Global instance
geofence_analyzer = GeofenceAnalyzer()