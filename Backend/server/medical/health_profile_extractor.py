# Backend/server/medical/health_profile_extractor.py
"""
Extracts structured health profile JSON from medical documents using LLM
Integrates with existing medical record system
"""

import os
import json
import logging
import re
import time
from typing import Dict, Any, Optional
from langchain_groq import ChatGroq
from sqlalchemy.orm import Session
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

logger = logging.getLogger(__name__)

class HealthProfileExtractor:
    def __init__(self):
        self.api_key = os.getenv('LLM_LLAMA3_API')
        if not self.api_key:
            logger.warning("LLM_LLAMA3_API not configured - health profile extraction disabled")
            self.llm = None
        else:
            self.llm = ChatGroq(api_key=self.api_key, model="llama-3.3-70b-versatile")
            logger.info("Health profile extractor initialized with Llama 3.3")
    
    def is_configured(self) -> bool:
        return self.llm is not None
    
    def build_extraction_prompt(self, text: str, previous_profile: Optional[Dict] = None) -> str:
        """Build prompt for extracting health profile from medical text"""
        
        context = ""
        if previous_profile:
            context = f"""
PREVIOUS HEALTH PROFILE (for comparison and updates):
{json.dumps(previous_profile, indent=2)}

IMPORTANT: Update existing values if new information is found. Keep unchanged values as-is.
If new medications/conditions are found, add them. If test results show improvement, update severity levels.
"""
        
        prompt = f"""
You are a medical health report interpreter. Read the following health report and extract all required values.
If any value is missing, you MUST predict a realistic medically reasonable assumption based on context, age, BMI, lifestyle, symptoms, and population data.

{context}

Report Text:
{text}

Return output in STRICT JSON format using this EXACT flat structure:

{{
  "health_profile": {{
    "asthma_severity": 0,
    "copd": 0,
    "bronchitis": 0,
    "allergies": 0,
    "heart_disease": 0,
    "hypertension": 0,
    "arrhythmia": 0,
    "age": 0,
    "bmi": 0.0,
    "smoking_status": 0,
    "fitness_level": 1,
    "inhaler_usage": 0,
    "medication_adherence_percent": 0,
    "pm25_sensitivity": 0,
    "o3_sensitivity": 0,
    "no2_sensitivity": 0,
    "pollen_sensitivity": 0
  }}
}}

### FIELD DEFINITIONS & RULES:

**Respiratory Conditions (0-3 scale):**
- asthma_severity: 0=None, 1=Mild, 2=Moderate, 3=Severe
- copd: 0=None, 1=Mild, 2=Moderate, 3=Severe  
- bronchitis: 0=None, 1=Mild, 2=Moderate, 3=Severe

**Allergies & Sensitivities (0-2 scale):**
- allergies: 0=None, 1=Seasonal, 2=Severe/Multiple
- pm25_sensitivity, o3_sensitivity, no2_sensitivity, pollen_sensitivity: 0=Normal, 1=Moderate, 2=High

**Cardiovascular (0-2 scale):**
- heart_disease: 0=None, 1=Controlled, 2=Active/Severe
- hypertension: 0=None, 1=Controlled, 2=Uncontrolled
- arrhythmia: 0=None, 1=Occasional, 2=Frequent

**Lifestyle Factors:**
- age: Numeric age in years
- bmi: Body Mass Index (float, e.g., 22.5)
- smoking_status: 0=Never, 1=Former, 2=Light, 3=Heavy
- fitness_level: 1=Poor, 2=Fair, 3=Average, 4=Good, 5=Excellent
- inhaler_usage: 0=None, 1=As-needed, 2=Daily
- medication_adherence_percent: 0-100 (how well patient follows prescriptions)

### PREDICTION RULES (when data is missing):
1. If age not mentioned: predict from context (young adult=25, middle-aged=45, senior=65)
2. If BMI not given but weight/height present: calculate it
3. If no respiratory conditions mentioned: assume 0 (healthy)
4. If asthma/COPD present but no inhaler mentioned: assume inhaler_usage=1
5. If chronic conditions present but adherence not mentioned: assume 50%
6. If lifestyle not discussed: assume average (fitness_level=3, smoking_status=0)
7. If environmental sensitivities not mentioned but has respiratory conditions: assume moderate sensitivity (1)

### CRITICAL RULES:
- Return ONLY valid JSON, no markdown, no explanations
- All numeric values must be within specified ranges
- BMI must be a realistic float between 15.0 and 50.0
- If updating previous profile, preserve unchanged values
- Use medical context to make realistic predictions
"""
        return prompt
    
    def extract_health_profile(self, text: str, previous_profile: Optional[Dict] = None) -> Dict[str, Any]:
        """Extract health profile JSON from medical document text"""
        if not self.is_configured():
            logger.warning("LLM not configured, returning default profile")
            return self._get_default_profile()
        
        try:
            prompt = self.build_extraction_prompt(text, previous_profile)
            
            logger.info("Sending health profile extraction request to LLM...")
            response = self.llm.invoke(prompt)
            response_content = response.content.strip()
            
            logger.debug(f"LLM Response: {response_content[:200]}...")
            
            # Extract JSON from response
            json_match = re.search(r"\{.*\}", response_content, re.DOTALL)
            if json_match:
                json_str = json_match.group()
                parsed = json.loads(json_str)
                
                # Validate structure
                if "health_profile" in parsed:
                    health_profile = parsed["health_profile"]
                    
                    # Validate required fields
                    required_fields = [
                        'asthma_severity', 'copd', 'bronchitis', 'allergies',
                        'heart_disease', 'hypertension', 'arrhythmia', 'age', 'bmi',
                        'smoking_status', 'fitness_level', 'inhaler_usage',
                        'medication_adherence_percent', 'pm25_sensitivity',
                        'o3_sensitivity', 'no2_sensitivity', 'pollen_sensitivity'
                    ]
                    
                    for field in required_fields:
                        if field not in health_profile:
                            logger.warning(f"Missing field {field}, using default")
                            health_profile[field] = 0 if field != 'fitness_level' else 3
                    
                    logger.info("Successfully extracted health profile")
                    return health_profile
                else:
                    logger.error("No 'health_profile' key in response")
                    return self._get_default_profile()
            else:
                logger.error("No JSON found in LLM response")
                return self._get_default_profile()
                
        except json.JSONDecodeError as e:
            logger.error(f"JSON parsing failed: {e}")
            return self._get_default_profile()
        except Exception as e:
            logger.error(f"Health profile extraction failed: {e}", exc_info=True)
            return self._get_default_profile()
    
    def _get_default_profile(self) -> Dict[str, Any]:
        """Return default healthy profile"""
        return {
            'asthma_severity': 0,
            'copd': 0,
            'bronchitis': 0,
            'allergies': 0,
            'heart_disease': 0,
            'hypertension': 0,
            'arrhythmia': 0,
            'age': 30,
            'bmi': 22.0,
            'smoking_status': 0,
            'fitness_level': 3,
            'inhaler_usage': 0,
            'medication_adherence_percent': 0,
            'pm25_sensitivity': 0,
            'o3_sensitivity': 0,
            'no2_sensitivity': 0,
            'pollen_sensitivity': 0
        }
    
    async def store_health_profile(
        self, 
        tourist_id: str, 
        health_profile: Dict[str, Any],
        source_file_hash: str,
        db: AsyncSession
    ) -> bool:
        """Store or update health profile in database"""
        try:
            current_time = int(time.time() * 1000)
            
            # Check if profile exists
            check_query = text("""
                SELECT id FROM health_profiles WHERE tourist_id = :tourist_id
            """)
            existing = (await db.execute(check_query, {'tourist_id': tourist_id})).fetchone()
            
            if existing:
                # Update existing profile
                update_query = text("""
                    UPDATE health_profiles
                    SET health_profile_json = :profile,
                        source_file_hash = :file_hash,
                        updated_at = :updated_at
                    WHERE tourist_id = :tourist_id
                """)
                await db.execute(update_query, {
                    'tourist_id': tourist_id,
                    'profile': json.dumps(health_profile),
                    'file_hash': source_file_hash,
                    'updated_at': current_time
                })
                logger.info(f"Updated health profile for tourist {tourist_id}")
            else:
                # Insert new profile
                insert_query = text("""
                    INSERT INTO health_profiles
                    (tourist_id, health_profile_json, source_file_hash, created_at, updated_at)
                    VALUES (:tourist_id, :profile, :file_hash, :created_at, :updated_at)
                """)
                await db.execute(insert_query, {
                    'tourist_id': tourist_id,
                    'profile': json.dumps(health_profile),
                    'file_hash': source_file_hash,
                    'created_at': current_time,
                    'updated_at': current_time
                })
                logger.info(f"Created new health profile for tourist {tourist_id}")
            
            await db.commit()
            return True
            
        except Exception as e:
            await db.rollback()
            logger.error(f"Failed to store health profile: {e}")
            return False
    
    async def get_health_profile_async(
        self,
        tourist_id: str,
        db: AsyncSession
    ) -> Optional[Dict[str, Any]]:
        try:
            result = await db.execute(
                text("""
                    SELECT health_profile_json 
                    FROM health_profiles 
                    WHERE tourist_id = :tourist_id
                """),
                {"tourist_id": tourist_id}
            )
            row = result.first()
            if row:
                return json.loads(row[0])
            return None
        except Exception as e:
            logger.error(f"Failed to get health profile (async): {e}")
            return None


# Global instance
health_profile_extractor = HealthProfileExtractor()