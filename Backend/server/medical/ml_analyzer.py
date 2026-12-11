# Backend/server/medical/ml_analyzer.py
# ENHANCED VERSION - Replace existing analyze_medical_document() and add new methods

import os
import logging
import json
import re
from typing import Dict, Any, List, Optional, Tuple
import google.generativeai as genai
from sqlalchemy.orm import Session
from sqlalchemy import text
import time
import PyPDF2
from PIL import Image
import io
from docx import Document  # NEW: For Word document support
import asyncio
from sqlalchemy.ext.asyncio import AsyncSession

logger = logging.getLogger(__name__)
_WINDOWS_TESSERACT = r"C:\Program Files\Tesseract-OCR\tesseract.exe"


def _tesseract():
    """pytesseract, imported when an image is read: it loads pandas, which the server need not hold.

    The Windows install path applies only on Windows; in the container tesseract is on PATH.
    """
    import pytesseract
    if os.name == "nt" and os.path.exists(_WINDOWS_TESSERACT):
        pytesseract.pytesseract.tesseract_cmd = _WINDOWS_TESSERACT
    return pytesseract

class MedicalMLAnalyzer:
    def __init__(self):
        self.api_key = os.getenv('GEMINI_API_KEY')
        if self.api_key:
            genai.configure(api_key=self.api_key)
            logger.info("Gemini API configured successfully")
        else:
            logger.warning("GEMINI_API_KEY not found - ML analysis will be disabled")
    
    def is_configured(self) -> bool:
        return self.api_key is not None
    
    # NEW: Update progress in database
    
    def _update_progress_sync(
        self,
        file_hash: str,
        tourist_id: str,
        stage: str,
        progress: int,
        message: str,
        db
    ):
        """
        Safely run async update_progress from sync/thread context
        """
        if db is None:
            return

        try:
            asyncio.run(
                self.update_progress(
                    file_hash, tourist_id, stage, progress, message, db
                )
            )
        except RuntimeError:
            # event loop already running (shouldn't happen in to_thread, but safe)
            loop = asyncio.get_event_loop()
            loop.create_task(
                self.update_progress(
                    file_hash, tourist_id, stage, progress, message, db
                )
            )
        except Exception:
            logger.exception("Failed to update progress")

    async def update_progress(
        self,
        file_hash: str,
        tourist_id: str,
        stage: str,
        progress: int,
        message: str,
        db: AsyncSession | None
    ):
        if db is None:
            logger.warning("update_progress called with db=None, skipping")
            return

        try:
            current_time = int(time.time() * 1000)

            query = text("""
                INSERT INTO medical_analysis_progress
                (file_hash, tourist_id, stage, progress_percentage, status_message,
                started_at, updated_at)
                VALUES (:file_hash, :tourist_id, :stage, :progress, :message,
                        :started_at, :updated_at)
                ON DUPLICATE KEY UPDATE
                    stage = :stage,
                    progress_percentage = :progress,
                    status_message = :message,
                    updated_at = :updated_at
            """)

            await db.execute(query, {
                "file_hash": file_hash,
                "tourist_id": tourist_id,
                "stage": stage,
                "progress": progress,
                "message": message,
                "started_at": current_time,
                "updated_at": current_time,
            })
            await db.commit()

        except Exception:
            logger.exception("Failed to update progress")

    
    # NEW: Complete progress tracking
    def complete_progress(self, file_hash: str, db: Session):
        """Mark analysis as completed"""
        try:
            current_time = int(time.time() * 1000)
            query = text("""
                UPDATE medical_analysis_progress 
                SET progress_percentage = 100,
                    status_message = 'Analysis completed successfully',
                    completed_at = :completed_at,
                    updated_at = :completed_at
                WHERE file_hash = :file_hash
            """)
            db.execute(query, {
                'file_hash': file_hash,
                'completed_at': current_time
            })
            db.commit()
        except Exception as e:
            logger.error(f"Failed to complete progress: {e}")
    
    # NEW: Extract text from various file types
    def extract_text_from_file(
    self,
    content: bytes,
    filename: str
) -> Tuple[str, str]:

        """
        Extract text from PDF, Image, or Word document
        Returns: (extracted_text, file_type)
        """
        file_extension = filename.lower().split('.')[-1]
        
        try:
            if file_extension == 'pdf':
                return self._extract_from_pdf(content), 'pdf'
            elif file_extension in ['docx', 'doc']:
                return self._extract_from_word(content), 'docx'
            elif file_extension in ['jpg', 'jpeg', 'png', 'bmp', 'tiff']:
                return self._extract_from_image(content), 'image'
            else:
                raise ValueError(f"Unsupported file type: {file_extension}")
        except Exception as e:
            logger.error(f"Text extraction failed: {e}")
            raise
    
    def _extract_from_pdf(self, content: bytes) -> str:
        """Extract text from PDF"""
        pdf_reader = PyPDF2.PdfReader(io.BytesIO(content))
        text = ""
        for page in pdf_reader.pages:
            text += page.extract_text()
        return text.strip()
    
    def _extract_from_word(self, content: bytes) -> str:
        """Extract text from Word document"""
        doc = Document(io.BytesIO(content))
        text = "\n".join([para.text for para in doc.paragraphs if para.text.strip()])
        return text.strip()
    
    def _extract_from_image(self, content: bytes) -> str:
        """Extract text from image using OCR"""
        image = Image.open(io.BytesIO(content))
        text = _tesseract().image_to_string(image)
        return text.strip()
    
    # ENHANCED: Get comprehensive patient history
    def get_comprehensive_history(self, tourist_id: str, db: Session) -> Dict[str, Any]:
        """Get complete medical history for comparison"""
        try:
            # Get all previous records
            query = text("""
                SELECT file_hash, filename, detected_type, analyzed_at,
                       analysis_for_doctor, medication_history
                FROM medical_records
                WHERE tourist_id = :tourist_id 
                  AND analysis_status = 'completed'
                ORDER BY analyzed_at DESC
                LIMIT 10
            """)
            
            results = db.execute(query, {'tourist_id': tourist_id}).fetchall()
            
            previous_records = []
            all_medications = []
            all_conditions = []
            all_allergies = []
            
            for row in results:
                record = {
                    'file_hash': row[0],
                    'filename': row[1],
                    'type': row[2],
                    'date': row[3]
                }
                
                # Parse analysis
                if row[4]:  # analysis_for_doctor
                    try:
                        analysis = json.loads(row[4])
                        record['analysis'] = analysis
                    except:
                        pass
                
                previous_records.append(record)
            
            # Get medications
            meds_query = text("""
                SELECT medication_name, dosage, frequency, extracted_at
                FROM medication_interactions
                WHERE tourist_id = :tourist_id AND is_active = TRUE
                ORDER BY extracted_at DESC
            """)
            
            for row in db.execute(meds_query, {'tourist_id': tourist_id}):
                all_medications.append({
                    'name': row[0],
                    'dosage': row[1],
                    'frequency': row[2],
                    'since': row[3]
                })
            
            # Get conditions
            cond_query = text("""
                SELECT DISTINCT condition_name
                FROM patient_conditions
                WHERE tourist_id = :tourist_id AND is_active = TRUE
            """)
            all_conditions = [row[0] for row in db.execute(cond_query, {'tourist_id': tourist_id})]
            
            # Get allergies
            allergy_query = text("""
                SELECT DISTINCT allergen, severity
                FROM patient_allergies
                WHERE tourist_id = :tourist_id AND is_active = TRUE
            """)
            all_allergies = [{'allergen': row[0], 'severity': row[1]} 
                           for row in db.execute(allergy_query, {'tourist_id': tourist_id})]
            
            return {
                'previous_records': previous_records,
                'current_medications': all_medications,
                'chronic_conditions': all_conditions,
                'known_allergies': all_allergies
            }
        
        except Exception as e:
            logger.error(f"Failed to get comprehensive history: {e}")
            return {
                'previous_records': [],
                'current_medications': [],
                'chronic_conditions': [],
                'known_allergies': []
            }
    
    # ENHANCED: Advanced analysis with comparison
    def analyze_with_comparison(
        self, 
        text: str,
        file_hash: str,
        tourist_id: str,
        comprehensive_history: Dict[str, Any],
        db: Session
    ) -> Dict[str, Any]:
        """
        Advanced analysis with historical comparison
        """
        if not self.is_configured():
            raise Exception("Gemini API not configured")
        
        self._update_progress_sync(
            file_hash,
            tourist_id,
            'analyzing',
            50,
            'AI is analyzing your document...',
            db
        )
        
        model = genai.GenerativeModel('models/gemini-2.0-flash-exp')
        
        # Build comprehensive context
        context_sections = []
        
        comprehensive_history = comprehensive_history or {}

        if comprehensive_history.get("current_medications"):
            meds_text = "\n".join([
                f"- {m['name']} ({m['dosage']}, {m['frequency']}) - since {m['since']}"
                for m in comprehensive_history['current_medications'][:15]
            ])
            context_sections.append(f"CURRENT MEDICATIONS:\n{meds_text}")
        
        if comprehensive_history.get('known_allergies'):
            allergies_text = ", ".join([
                f"{a['allergen']} ({a['severity']})" if a['severity'] else a['allergen']
                for a in comprehensive_history['known_allergies']
            ])
            context_sections.append(f"KNOWN ALLERGIES: {allergies_text}")
        
        if comprehensive_history.get('chronic_conditions'):
            context_sections.append(f"CHRONIC CONDITIONS: {', '.join(comprehensive_history['chronic_conditions'])}")
        
        if comprehensive_history.get('previous_records'):
            prev_summary = "\n".join([
                f"- {r['filename']} ({r['type']}) analyzed on {r['date']}"
                for r in comprehensive_history['previous_records'][:5]
            ])
            context_sections.append(f"PREVIOUS MEDICAL RECORDS:\n{prev_summary}")
        
        full_context = "\n\n".join(context_sections) if context_sections else "None available (first document)"
        
        # ENHANCED PROMPT with comparison capabilities
        prompt = f"""
You are an advanced AI medical assistant analyzing prescriptions and medical reports with HISTORICAL CONTEXT.

PATIENT MEDICAL HISTORY:
{full_context}

CRITICAL INSTRUCTIONS:
- Extract all information factually and accurately
- COMPARE current document with previous records if available
- DETECT medication changes, new diagnoses, or treatment adjustments
- CHECK for drug interactions between new and existing medications
- IDENTIFY trends in lab values or vital signs
- FLAG any concerning patterns or contradictions
- DO NOT diagnose, prescribe, or modify treatments
- DO NOT scare the patient with medical terminology
- Be professional and reassuring

CURRENT MEDICAL DOCUMENT TEXT:
{text}

Provide response in this EXACT JSON format (no markdown):
{{
  "analysis_for_doctor": {{
    "document_type": "Type of document",
    "patient_name": "Patient name if found",
    "date": "Document date if found",
    "key_findings": [
      "List abnormal results or important findings"
    ],
    "medications": [
      {{
        "name": "Medicine name",
        "dosage": "Dose",
        "duration": "Duration if available",
        "frequency": "Frequency",
        "purpose": "General indication if known",
        "is_new": true/false,
        "replaced_medication": "If this replaces another medication"
      }}
    ],
    "test_results": [
      {{
        "test_name": "Name of test",
        "result": "Result value",
        "normal_range": "Normal range",
        "status": "Normal/Abnormal/High/Low",
        "trend": "Improving/Worsening/Stable/New (compared to previous)",
        "previous_value": "Previous value if available from history"
      }}
    ],
    "medication_changes": {{
      "new_medications": ["List new medications"],
      "discontinued_medications": ["Medications that were stopped"],
      "dosage_changes": ["Medications with changed dosages"]
    }},
    "drug_interactions": [
      {{
        "interaction": "Description of interaction",
        "severity": "Mild/Moderate/Severe",
        "medications_involved": ["Drug A", "Drug B"]
      }}
    ],
    "comparison_with_history": {{
      "changes_detected": ["List significant changes from previous records"],
      "trends": ["Describe trends in health metrics"],
      "concerns": ["Any concerning patterns"]
    }},
    "contraindications_check": [
      "Concerns based on allergies/conditions"
    ],
    "red_flags": [
      "Critical findings requiring immediate attention"
    ],
    "recommendations_for_doctor": [
      "Suggested follow-up actions or tests"
    ],
    "technical_summary": "Brief summary for healthcare professionals"
  }},
  "analysis_for_patient": {{
    "simple_explanation": "Very simple, reassuring explanation",
    "what_changed": [
      "Simple explanation of changes from your previous records"
    ],
    "what_tests_mean": [
      "Simple explanation of tests (avoid scary terms)"
    ],
    "your_medications": [
      {{
        "name": "Medicine name",
        "why_prescribed": "Simple reason",
        "how_to_take": "Clear instructions",
        "what_to_expect": "What to expect from this medicine",
        "is_this_new": "Yes/No - if yes, explain why the change"
      }}
    ],
    "important_precautions": [
      "Simple, practical precautions"
    ],
    "potential_side_effects": [
      "Common side effects to watch for (presented gently)"
    ],
    "lifestyle_tips": [
      "Diet, exercise, sleep advice"
    ],
    "when_to_call_doctor": [
      "Clear warning signs to watch for"
    ],
    "your_progress": "Summary of how you're progressing (if applicable)",
    "questions_to_ask_doctor": [
      "Suggested questions based on this document"
    ],
    "important_note": "Reassuring message emphasizing doctor's guidance"
  }},
  "general_info_affecting_future_medications": {{
    "allergies": ["Drug or food allergies mentioned"],
    "chronic_conditions": ["Long-term conditions"],
    "organ_function_issues": ["Kidney, liver, heart problems"],
    "pregnancy_breastfeeding": "Status if mentioned",
    "medical_history": ["Important past conditions"],
    "contraindications": ["Restrictions or things to avoid"],
    "current_medications": [
      {{
        "name": "Medicine name",
        "dosage": "Dose",
        "frequency": "Frequency"
      }}
    ],
    "medication_compliance_notes": ["Notes about adherence"],
    "follow_up_requirements": ["Required follow-ups"],
    "notes": "Other important information"
  }},
  "risk_assessment": {{
    "overall_risk_level": "Low/Medium/High",
    "specific_risks": ["Identified risk factors"],
    "preventive_measures": ["Recommended preventive actions"]
  }}
}}

CRITICAL RULES:
1. If historical data available, ALWAYS compare and highlight changes
2. Flag drug interactions with HIGH detail
3. Identify trends in test results
4. Be thorough but maintain empathetic tone
5. Never use medical jargon in patient section
"""
        
        try:
            self._update_progress_sync(
                file_hash,
                tourist_id,
                'analyzing',
                70,
                'Processing medical analysis...',
                db
            )

            
            logger.info("Sending enhanced analysis request to Gemini...")
            response = model.generate_content(prompt)
            logger.info("Received response from Gemini")
            
            response_text = response.text.strip()
            response_text = re.sub(r'```json\s*', '', response_text)
            response_text = re.sub(r'```\s*$', '', response_text)
            response_text = response_text.strip()
            
            parsed_response = json.loads(response_text)
            logger.info("Successfully parsed enhanced JSON response")
            
            # Add disclaimer
            if 'analysis_for_patient' in parsed_response:
                parsed_response['analysis_for_patient']['disclaimer'] = \
                    "This AI analysis is for informational purposes only. Always follow your doctor's instructions."
            
            return parsed_response
            
        except json.JSONDecodeError as e:
            logger.error(f"JSON parsing failed: {e}")
            return self._create_fallback_response(text, response_text)
        except Exception as e:
            logger.error(f"Gemini analysis error: {e}", exc_info=True)
            return self._create_error_response(str(e), text)
    
    # NEW: Store comparison results
    def store_comparison(
        self,
        tourist_id: str,
        current_file_hash: str,
        compared_hashes: List[str],
        analysis: Dict[str, Any],
        db: Session
    ):
        """Store comparative analysis results"""
        try:
            doctor_analysis = analysis.get('analysis_for_doctor', {})
            risk_assessment = analysis.get('risk_assessment', {})
            
            comparison_results = {
                'medication_changes': doctor_analysis.get('medication_changes', {}),
                'comparison_with_history': doctor_analysis.get('comparison_with_history', {}),
                'test_trends': [
                    {
                        'test': test['test_name'],
                        'trend': test.get('trend', 'Unknown')
                    }
                    for test in doctor_analysis.get('test_results', [])
                    if test.get('trend')
                ]
            }
            
            risk_flags = {
                'drug_interactions': doctor_analysis.get('drug_interactions', []),
                'red_flags': doctor_analysis.get('red_flags', []),
                'risk_level': risk_assessment.get('overall_risk_level', 'Unknown'),
                'specific_risks': risk_assessment.get('specific_risks', [])
            }
            
            recommendations = {
                'for_doctor': doctor_analysis.get('recommendations_for_doctor', []),
                'preventive_measures': risk_assessment.get('preventive_measures', [])
            }
            
            current_time = int(time.time() * 1000)
            
            query = text("""
                INSERT INTO medical_comparisons
                (tourist_id, current_file_hash, compared_with_hashes, 
                 comparison_results, risk_flags, recommendations, created_at)
                VALUES (:tourist_id, :current_hash, :compared_hashes,
                        :comparison, :risks, :recommendations, :created_at)
            """)
            
            db.execute(query, {
                'tourist_id': tourist_id,
                'current_hash': current_file_hash,
                'compared_hashes': json.dumps(compared_hashes),
                'comparison': json.dumps(comparison_results),
                'risks': json.dumps(risk_flags),
                'recommendations': json.dumps(recommendations),
                'created_at': current_time
            })
            
            # Update medical_records with comparison link
            update_query = text("""
                UPDATE medical_records
                SET comparison_id = LAST_INSERT_ID()
                WHERE file_hash = :file_hash
            """)
            db.execute(update_query, {'file_hash': current_file_hash})
            
            db.commit()
            
        except Exception as e:
            logger.error(f"Failed to store comparison: {e}")
            db.rollback()
    
    def _create_fallback_response(self, original_text: str, ai_response: str) -> Dict[str, Any]:
        """Fallback when JSON parsing fails"""
        return {
            "analysis_for_doctor": {
                "document_type": "Medical Document",
                "extracted_text": original_text[:1000],
                "technical_summary": ai_response[:500],
                "note": "AI provided unstructured response"
            },
            "analysis_for_patient": {
                "simple_explanation": "Your document has been uploaded. " + ai_response[:300],
                "disclaimer": "This is for information only. Follow your doctor's instructions."
            },
            "general_info_affecting_future_medications": {
                "notes": "Unable to parse structured information"
            }
        }
    
    def _create_error_response(self, error: str, text: str) -> Dict[str, Any]:
        """Error response"""
        return {
            "analysis_for_doctor": {
                "document_type": "Medical Document",
                "extracted_text": text[:500] + "...",
                "error": f"AI analysis failed: {error}"
            },
            "analysis_for_patient": {
                "simple_explanation": f"Document uploaded but analysis encountered an error: {error}",
                "disclaimer": "This is for information only. Follow your doctor's instructions."
            },
            "general_info_affecting_future_medications": {
                "notes": "Analysis unavailable due to error"
            }
        }
    
    def store_extracted_info(
        self, 
        tourist_id: str, 
        file_hash: str, 
        analysis: Dict[str, Any], 
        db: Session
    ) -> bool:
        """Store extracted medications, allergies, and conditions"""
        try:
            current_time = int(time.time() * 1000)
            future_meds = analysis.get('general_info_affecting_future_medications', {})
            
            # Store medications with enhanced info
            medications = future_meds.get('current_medications', [])
            for med_info in medications:
                if isinstance(med_info, dict):
                    med_name = med_info.get('name', '')
                    dosage = med_info.get('dosage')
                    frequency = med_info.get('frequency')
                elif isinstance(med_info, str):
                    med_name = med_info
                    dosage = None
                    frequency = None
                else:
                    continue
                
                if med_name:
                    query = text("""
                        INSERT INTO medication_interactions 
                        (tourist_id, medication_name, source_file_hash, extracted_at, dosage, frequency)
                        VALUES (:tourist_id, :med_name, :file_hash, :extracted_at, :dosage, :frequency)
                    """)
                    db.execute(query, {
                        'tourist_id': tourist_id,
                        'med_name': med_name,
                        'file_hash': file_hash,
                        'extracted_at': current_time,
                        'dosage': dosage,
                        'frequency': frequency
                    })
            
            # Store allergies
            allergies = future_meds.get('allergies', [])
            for allergen in allergies:
                if allergen and allergen.strip():
                    query = text("""
                        INSERT INTO patient_allergies 
                        (tourist_id, allergen, source_file_hash, extracted_at)
                        VALUES (:tourist_id, :allergen, :file_hash, :extracted_at)
                        ON DUPLICATE KEY UPDATE extracted_at = :extracted_at
                    """)
                    db.execute(query, {
                        'tourist_id': tourist_id,
                        'allergen': allergen.strip(),
                        'file_hash': file_hash,
                        'extracted_at': current_time
                    })
            
            # Store chronic conditions
            conditions = future_meds.get('chronic_conditions', [])
            for condition in conditions:
                if condition and condition.strip():
                    query = text("""
                        INSERT INTO patient_conditions 
                        (tourist_id, condition_name, source_file_hash, extracted_at)
                        VALUES (:tourist_id, :condition, :file_hash, :extracted_at)
                        ON DUPLICATE KEY UPDATE extracted_at = :extracted_at
                    """)
                    db.execute(query, {
                        'tourist_id': tourist_id,
                        'condition': condition.strip(),
                        'file_hash': file_hash,
                        'extracted_at': current_time
                    })
            
            db.commit()
            return True
            
        except Exception as e:
            db.rollback()
            logger.error(f"Failed to store extracted info: {e}")
            return False


# Global instance
ml_analyzer = MedicalMLAnalyzer()


# REPLACE analyze_medical_document function with this enhanced version
def analyze_medical_document(
    content: bytes,
    filename: str,
    record_type: str = None,
    tourist_id: str = None,
    file_hash: str = None
) -> Dict[str, Any]:
    """
    PURE ML FUNCTION
    - NO database access
    - NO SQLAlchemy session
    - SAFE to run in thread pool
    """

    try:
        if not file_hash:
            import hashlib
            file_hash = hashlib.sha256(content).hexdigest()

        # 1️⃣ Extract text
        text, file_type = ml_analyzer.extract_text_from_file(
            content,
            filename
        )

        if not text or len(text.strip()) < 10:
            return {
                "detected_type": record_type or "unknown",
                "file_type": file_type,
                "confidence_score": 0.0,
                "analysis_for_doctor": {
                    "error": "Could not extract readable text from document"
                },
                "analysis_for_patient": {
                    "simple_explanation": "The document could not be read clearly.",
                    "disclaimer": "Always follow your doctor's instructions."
                },
                "general_info_affecting_future_medications": {}
            }

        # 2️⃣ If ML not configured → fallback
        if not ml_analyzer.is_configured():
            return {
                "detected_type": record_type or "medical_document",
                "file_type": file_type,
                "confidence_score": 0.0,
                "analysis_for_doctor": {
                    "document_type": "Medical Document",
                    "extracted_text": text
                },
                "analysis_for_patient": {
                    "simple_explanation": "Document uploaded successfully. AI analysis is unavailable.",
                    "disclaimer": "Always follow your doctor's instructions."
                },
                "general_info_affecting_future_medications": {}
            }

        # 3️⃣ PURE AI analysis (NO DB, NO HISTORY)
        analysis = ml_analyzer.analyze_with_comparison(
            text=text,
            file_hash=file_hash,
            tourist_id=tourist_id,
            comprehensive_history=None,
            db=None
        )

        # 4️⃣ Metadata
        analysis["detected_type"] = analysis.get(
            "analysis_for_doctor", {}
        ).get("document_type", record_type or "medical_document")

        analysis["file_type"] = file_type
        analysis["confidence_score"] = (
            0.95 if "error" not in analysis.get("analysis_for_doctor", {}) else 0.0
        )

        return analysis

    except Exception as e:
        logger.error(f"Document analysis failed: {e}", exc_info=True)

        return {
            "detected_type": "unknown",
            "file_type": "unknown",
            "confidence_score": 0.0,
            "analysis_for_doctor": {
                "error": str(e)
            },
            "analysis_for_patient": {
                "simple_explanation": "An error occurred while analyzing the document.",
                "disclaimer": "Always follow your doctor's instructions."
            },
            "general_info_affecting_future_medications": {}
        }
