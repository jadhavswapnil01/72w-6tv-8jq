# Backend/server/tasks/medical_tasks.py
"""
Celery Tasks for Medical Document Processing

This moves the heavy AI analysis from your API endpoints to background workers.

BEFORE (Blocking):
- User uploads medical document
- API takes 30-60 seconds to respond
- Other users wait because thread is blocked

AFTER (Non-blocking):
- User uploads medical document
- API returns task_id in <1 second
- Worker processes in background
- Frontend receives SSE notification when complete
"""

import os
import io
import json
import time
import base64
import logging
import hashlib
from typing import Dict, Any, Optional

from celery import shared_task
from server.worker import celery_app, TaskStatus

logger = logging.getLogger(__name__)


# ============================================
# Medical Document Analysis Task
# ============================================

@celery_app.task(
    bind=True,
    name="server.tasks.medical_tasks.analyze_document",
    queue="medical",
    max_retries=2,
    soft_time_limit=300,  # 5 minutes
    time_limit=600,       # 10 minutes hard limit
)
def analyze_medical_document_task(
    self,
    file_content_b64: str,
    filename: str,
    tourist_id: str,
    file_hash: str,
    record_type: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Background task for medical document analysis.
    
    Args:
        self: Celery task instance (for updating progress)
        file_content_b64: Base64 encoded file content
        filename: Original filename
        tourist_id: Tourist DTID
        file_hash: SHA-256 hash of file
        record_type: Optional record type hint
    
    Returns:
        Analysis results dictionary
    """
    try:
        # ==========================================
        # Step 1: Setup (5%)
        # ==========================================
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 5, "message": "Initializing analysis..."}
        )
        
        # Decode file content
        file_content = base64.b64decode(file_content_b64)
        
        # ==========================================
        # Step 2: Extract Text (20%)
        # ==========================================
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 20, "message": "Extracting text from document..."}
        )
        
        text, file_type = extract_text_from_file(file_content, filename)
        
        if not text or len(text.strip()) < 50:
            return {
                "success": False,
                "error": "Could not extract readable text from document",
                "file_type": file_type,
            }
        
        logger.info(f"Extracted {len(text)} characters from {file_type}")
        
        # ==========================================
        # Step 3: Get Patient History (30%)
        # ==========================================
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 30, "message": "Retrieving medical history..."}
        )
        
        # Import here to avoid circular imports
        from server.medical.ml_analyzer import ml_analyzer
        
        # Get comprehensive history (this needs async handling)
        import asyncio
        
        async def get_history():
            from server.async_db import get_db_session
            async with get_db_session() as db:
                return ml_analyzer.get_comprehensive_history(tourist_id, db)
        
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            comprehensive_history = loop.run_until_complete(get_history())
        finally:
            loop.close()
        
        # ==========================================
        # Step 4: AI Analysis (70%)
        # ==========================================
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 50, "message": "AI is analyzing your document..."}
        )
        
        # Run the Gemini analysis
        analysis = run_gemini_analysis(text, comprehensive_history)
        
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 70, "message": "Processing analysis results..."}
        )
        
        # ==========================================
        # Step 5: Store Results (90%)
        # ==========================================
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 90, "message": "Storing results..."}
        )
        
        # Store analysis in database
        async def store_results():
            from server.async_db import get_db_session
            from server.medical.database import medical_db_manager
            
            async with get_db_session() as db:
                # Update the medical record with analysis
                await update_medical_record_analysis(
                    file_hash=file_hash,
                    tourist_id=tourist_id,
                    analysis=analysis,
                    file_type=file_type,
                    db=db
                )
                
                # Store extracted info (medications, allergies, etc.)
                ml_analyzer.store_extracted_info(tourist_id, file_hash, analysis, db)
        
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            loop.run_until_complete(store_results())
        finally:
            loop.close()
        
        # ==========================================
        # Step 6: Publish SSE Notification (100%)
        # ==========================================
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 95, "message": "Notifying..."}
        )
        
        # Publish completion event for SSE
        async def notify():
            from server.redis_client import redis_pubsub
            await redis_pubsub.publish(
                "medical_analysis",
                {
                    "event": "analysis_complete",
                    "tourist_id": tourist_id,
                    "file_hash": file_hash,
                    "task_id": self.request.id,
                }
            )
        
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            loop.run_until_complete(notify())
        finally:
            loop.close()
        
        # ==========================================
        # Return Results
        # ==========================================
        return {
            "success": True,
            "file_hash": file_hash,
            "file_type": file_type,
            "detected_type": analysis.get("analysis_for_doctor", {}).get("document_type", "medical_document"),
            "confidence_score": 0.95 if "error" not in analysis.get("analysis_for_doctor", {}) else 0.0,
            "analysis_for_patient": analysis.get("analysis_for_patient"),
            "analysis_for_doctor": analysis.get("analysis_for_doctor"),
            "general_info_affecting_future_medications": analysis.get("general_info_affecting_future_medications"),
            "task_id": self.request.id,
        }
        
    except Exception as e:
        logger.error(f"Medical analysis task failed: {e}", exc_info=True)
        
        # Publish failure notification
        reason = str(e)
        try:
            import asyncio
            async def notify_failure():
                from server.redis_client import redis_pubsub
                await redis_pubsub.publish(
                    "medical_analysis",
                    {
                        "event": "analysis_failed",
                        "tourist_id": tourist_id,
                        "file_hash": file_hash,
                        "error": reason,
                    }
                )
            loop = asyncio.new_event_loop()
            loop.run_until_complete(notify_failure())
            loop.close()
        except:
            pass
        
        # Retry or fail
        raise self.retry(exc=e, countdown=60)


# ============================================
# Helper Functions
# ============================================

def extract_text_from_file(content: bytes, filename: str) -> tuple:
    """Extract text from PDF, Word doc, or image"""
    import io
    
    file_extension = filename.lower().split('.')[-1]
    
    try:
        if file_extension == 'pdf':
            import PyPDF2
            pdf_reader = PyPDF2.PdfReader(io.BytesIO(content))
            text = ""
            for page in pdf_reader.pages:
                text += page.extract_text()
            return text.strip(), 'pdf'
            
        elif file_extension in ['docx', 'doc']:
            from docx import Document
            doc = Document(io.BytesIO(content))
            text = "\n".join([para.text for para in doc.paragraphs if para.text.strip()])
            return text.strip(), 'docx'
            
        elif file_extension in ['jpg', 'jpeg', 'png', 'bmp', 'tiff']:
            from PIL import Image
            import pytesseract
            image = Image.open(io.BytesIO(content))
            text = pytesseract.image_to_string(image)
            return text.strip(), 'image'
            
        else:
            raise ValueError(f"Unsupported file type: {file_extension}")
            
    except Exception as e:
        logger.error(f"Text extraction failed: {e}")
        raise


def run_gemini_analysis(text: str, history: Dict[str, Any]) -> Dict[str, Any]:
    """Run Gemini LLM analysis on medical text"""
    import google.generativeai as genai
    import re
    
    api_key = os.getenv("GEMINI_API_KEY")
    if not api_key:
        raise ValueError("GEMINI_API_KEY not configured")
    
    genai.configure(api_key=api_key)
    model = genai.GenerativeModel('models/gemini-2.0-flash-exp')
    
    # Build context from history
    context_sections = []
    
    if history.get('current_medications'):
        meds_text = "\n".join([
            f"- {m['name']} ({m.get('dosage', 'N/A')}, {m.get('frequency', 'N/A')})"
            for m in history['current_medications'][:15]
        ])
        context_sections.append(f"CURRENT MEDICATIONS:\n{meds_text}")
    
    if history.get('known_allergies'):
        allergies_text = ", ".join([
            f"{a['allergen']} ({a.get('severity', 'unknown')})"
            for a in history['known_allergies']
        ])
        context_sections.append(f"KNOWN ALLERGIES: {allergies_text}")
    
    if history.get('chronic_conditions'):
        context_sections.append(f"CHRONIC CONDITIONS: {', '.join(history['chronic_conditions'])}")
    
    full_context = "\n\n".join(context_sections) if context_sections else "None available (first document)"
    
    # Build prompt (same as your existing ml_analyzer.py)
    prompt = f"""
You are an advanced AI medical assistant analyzing prescriptions and medical reports with HISTORICAL CONTEXT.

PATIENT MEDICAL HISTORY:
{full_context}

CRITICAL INSTRUCTIONS:
- Extract all information factually and accurately
- COMPARE current document with previous records if available
- CHECK for drug interactions between new and existing medications
- DO NOT diagnose, prescribe, or modify treatments
- Be professional and reassuring

CURRENT MEDICAL DOCUMENT TEXT:
{text}

Provide response in this EXACT JSON format (no markdown):
{{
  "analysis_for_doctor": {{
    "document_type": "Type of document",
    "patient_name": "Patient name if found",
    "date": "Document date if found",
    "key_findings": ["List abnormal results"],
    "medications": [{{"name": "Medicine", "dosage": "Dose", "frequency": "Freq"}}],
    "test_results": [{{"test_name": "Name", "result": "Value", "status": "Normal/Abnormal"}}],
    "drug_interactions": [{{"interaction": "Description", "severity": "Mild/Moderate/Severe"}}],
    "red_flags": ["Critical findings"],
    "technical_summary": "Brief summary"
  }},
  "analysis_for_patient": {{
    "simple_explanation": "Simple explanation",
    "your_medications": [{{"name": "Medicine", "why_prescribed": "Reason", "how_to_take": "Instructions"}}],
    "important_precautions": ["Precautions"],
    "when_to_call_doctor": ["Warning signs"],
    "disclaimer": "Always follow your doctor's instructions"
  }},
  "general_info_affecting_future_medications": {{
    "allergies": ["Allergies"],
    "chronic_conditions": ["Conditions"],
    "current_medications": [{{"name": "Medicine", "dosage": "Dose"}}]
  }}
}}
"""
    
    try:
        response = model.generate_content(prompt)
        response_text = response.text.strip()
        
        # Clean up response
        response_text = re.sub(r'```json\s*', '', response_text)
        response_text = re.sub(r'```\s*$', '', response_text)
        response_text = response_text.strip()
        
        parsed = json.loads(response_text)
        
        # Add disclaimer
        if 'analysis_for_patient' in parsed:
            parsed['analysis_for_patient']['disclaimer'] = \
                "This AI analysis is for informational purposes only. Always follow your doctor's instructions."
        
        return parsed
        
    except json.JSONDecodeError as e:
        logger.error(f"JSON parsing failed: {e}")
        return {
            "analysis_for_doctor": {"error": "AI returned invalid response"},
            "analysis_for_patient": {"simple_explanation": "Analysis error occurred"},
            "general_info_affecting_future_medications": {}
        }
    except Exception as e:
        logger.error(f"Gemini analysis failed: {e}")
        raise


async def update_medical_record_analysis(
    file_hash: str,
    tourist_id: str,
    analysis: Dict[str, Any],
    file_type: str,
    db
) -> bool:
    """Update medical record with analysis results"""
    from sqlalchemy import text
    
    try:
        current_time = int(time.time() * 1000)
        
        query = text("""
            UPDATE medical_records
            SET analysis_for_patient = :patient,
                analysis_for_doctor = :doctor,
                medication_history = :meds,
                analysis_status = 'completed',
                analyzed_at = :analyzed_at,
                file_type = :file_type
            WHERE file_hash = :file_hash
        """)
        
        await db.execute(query, {
            'file_hash': file_hash,
            'patient': json.dumps(analysis.get('analysis_for_patient', {})),
            'doctor': json.dumps(analysis.get('analysis_for_doctor', {})),
            'meds': json.dumps(analysis.get('general_info_affecting_future_medications', {})),
            'analyzed_at': current_time,
            'file_type': file_type,
        })
        
        await db.commit()
        return True
        
    except Exception as e:
        logger.error(f"Failed to update medical record: {e}")
        await db.rollback()
        return False


# ============================================
# Health Profile Extraction Task
# ============================================

@celery_app.task(
    bind=True,
    name="server.tasks.medical_tasks.extract_health_profile",
    queue="medical",
)
def extract_health_profile_task(
    self,
    tourist_id: str,
    file_hash: str,
    extracted_text: str,
) -> Dict[str, Any]:
    """
    Extract structured health profile from medical document.
    Used for safety score calculations.
    """
    try:
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 20, "message": "Extracting health profile..."}
        )
        
        from server.medical.health_profile_extractor import health_profile_extractor
        
        # Get existing profile for comparison
        import asyncio
        
        async def get_existing():
            from server.async_db import get_db_session
            async with get_db_session() as db:
                return health_profile_extractor.get_health_profile(tourist_id, db)
        
        loop = asyncio.new_event_loop()
        existing_profile = loop.run_until_complete(get_existing())
        loop.close()
        
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 50, "message": "Analyzing health data..."}
        )
        
        # Extract new profile
        new_profile = health_profile_extractor.extract_health_profile(
            extracted_text,
            existing_profile
        )
        
        self.update_state(
            state=TaskStatus.PROGRESS,
            meta={"progress": 80, "message": "Storing health profile..."}
        )
        
        # Store profile
        async def store():
            from server.async_db import get_db_session
            async with get_db_session() as db:
                return health_profile_extractor.store_health_profile(
                    tourist_id, new_profile, file_hash, db
                )
        
        loop = asyncio.new_event_loop()
        success = loop.run_until_complete(store())
        loop.close()
        
        return {
            "success": success,
            "tourist_id": tourist_id,
            "health_profile": new_profile,
        }
        
    except Exception as e:
        logger.error(f"Health profile extraction failed: {e}")
        raise self.retry(exc=e, countdown=30)
