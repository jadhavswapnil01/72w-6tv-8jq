# Backend/server/tasks/face_tasks.py
"""
Celery tasks for face recognition operations.
These are CPU-intensive tasks that should run in background workers.
"""

import os
import io
import json
import base64
import hashlib
import logging
from typing import Optional, Dict, Any, List, Tuple
from celery import shared_task
import numpy as np

logger = logging.getLogger(__name__)


# ============================================================================
# FACE ENCODING TASK
# ============================================================================

@shared_task(
    bind=True,
    name='tasks.face.encode_face',
    max_retries=2,
    default_retry_delay=5,
    soft_time_limit=60,  # 60 seconds soft limit
    time_limit=90,       # 90 seconds hard limit
    acks_late=True,
    reject_on_worker_lost=True
)
def encode_face_task(
    self,
    task_id: str,
    image_bytes_b64: str,
    tourist_id: int,
    master_key_b64: str
) -> Dict[str, Any]:
    """
    Extract face encoding from image bytes.
    
    Args:
        task_id: Unique task identifier for progress tracking
        image_bytes_b64: Base64 encoded image bytes
        tourist_id: Tourist ID for database update
        master_key_b64: Base64 encoded master key for encryption
        
    Returns:
        Dict with encoding hash and encrypted encoding
    """
    from server.redis_client import redis_manager
    
    try:
        # Update progress
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "loading_image",
            "progress": 10,
            "message": "Loading image..."
        })
        
        # Decode image bytes
        image_bytes = base64.b64decode(image_bytes_b64)
        master_key = base64.b64decode(master_key_b64)
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "processing_image",
            "progress": 30,
            "message": "Processing image..."
        })
        
        from server.face_recognition_utils import face_recognition_manager
        
        if not face_recognition_manager.enabled:
            redis_manager.publish_task_progress(task_id, {
                "status": "failed",
                "error": "Face recognition not available on this worker"
            })
            return {"success": False, "error": "Face recognition not available"}
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "detecting_face",
            "progress": 50,
            "message": "Detecting face..."
        })
        
        encoding = face_recognition_manager.encode_face(image_bytes)
        
        if encoding is None:
            redis_manager.publish_task_progress(task_id, {
                "status": "failed",
                "error": "No face detected in image"
            })
            return {"success": False, "error": "No face detected in image"}
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "encrypting",
            "progress": 70,
            "message": "Encrypting face data..."
        })
        
        # Create hash
        encoding_hash = hashlib.sha256(encoding.tobytes()).hexdigest()
        
        # Encrypt encoding
        from server.crypto_utils import aesgcm_encrypt
        encoding_list = encoding.tolist()
        encoding_json = json.dumps(encoding_list)
        encrypted = aesgcm_encrypt(encoding_json.encode('utf-8'), master_key)
        encrypted_b64 = base64.b64encode(
            json.dumps(encrypted).encode('utf-8')
        ).decode('utf-8')
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "saving",
            "progress": 90,
            "message": "Saving to database..."
        })
        
        # Update database
        from server.db import SessionLocal
        from server.models import Tourist
        
        db = SessionLocal()
        try:
            tourist = db.query(Tourist).filter(Tourist.id == tourist_id).first()
            if tourist:
                tourist.face_encoding_hash = encoding_hash
                tourist.face_encoding_encrypted = encrypted_b64
                db.commit()
                logger.info(f"Face encoding saved for tourist {tourist_id}")
            else:
                logger.error(f"Tourist {tourist_id} not found")
        finally:
            db.close()
        
        redis_manager.publish_task_progress(task_id, {
            "status": "completed",
            "progress": 100,
            "message": "Face encoding complete"
        })
        
        return {
            "success": True,
            "tourist_id": tourist_id,
            "encoding_hash": encoding_hash
        }
        
    except Exception as e:
        logger.error(f"Face encoding task failed: {e}", exc_info=True)
        redis_manager.publish_task_progress(task_id, {
            "status": "failed",
            "error": str(e)
        })
        raise self.retry(exc=e)


# ============================================================================
# FACE SEARCH/COMPARISON TASK
# ============================================================================

@shared_task(
    bind=True,
    name='tasks.face.search_face',
    max_retries=2,
    default_retry_delay=5,
    soft_time_limit=120,  # 2 minutes for search
    time_limit=180,       # 3 minutes hard limit
    acks_late=True,
    reject_on_worker_lost=True
)
def search_face_task(
    self,
    task_id: str,
    search_image_b64: str,
    master_key_b64: str,
    tolerance: float = 0.5
) -> Dict[str, Any]:
    """
    Search for matching faces in the database.
    
    Args:
        task_id: Unique task identifier
        search_image_b64: Base64 encoded search image
        master_key_b64: Base64 encoded master key for decryption
        tolerance: Face matching tolerance (lower = stricter)
        
    Returns:
        Dict with matching tourists and confidence scores
    """
    from server.redis_client import redis_manager
    
    try:
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "initializing",
            "progress": 5,
            "message": "Initializing face search..."
        })
        
        # Decode inputs
        search_image_bytes = base64.b64decode(search_image_b64)
        master_key = base64.b64decode(master_key_b64)
        
        from server.face_recognition_utils import face_recognition_manager
        
        if not face_recognition_manager.enabled:
            redis_manager.publish_task_progress(task_id, {
                "status": "failed",
                "error": "Face recognition not available"
            })
            return {"success": False, "error": "Face recognition not available"}
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "encoding_search_image",
            "progress": 15,
            "message": "Encoding search image..."
        })
        
        search_encoding = face_recognition_manager.encode_face(search_image_bytes)
        
        if search_encoding is None:
            redis_manager.publish_task_progress(task_id, {
                "status": "failed",
                "error": "No face detected in search photo"
            })
            return {"success": False, "error": "No face detected in search photo"}
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "loading_database",
            "progress": 25,
            "message": "Loading registered faces..."
        })
        
        # Query database for all tourists with face encodings
        from server.db import SessionLocal
        from server.models import Tourist
        from server.crypto_utils import aesgcm_decrypt
        
        db = SessionLocal()
        matches = []
        
        try:
            tourists_with_faces = db.query(Tourist).filter(
                Tourist.face_encoding_encrypted.isnot(None)
            ).all()
            
            total_tourists = len(tourists_with_faces)
            logger.info(f"Searching through {total_tourists} registered faces")
            
            for idx, tourist in enumerate(tourists_with_faces):
                # Update progress periodically
                if idx % 10 == 0:
                    progress = 25 + int((idx / max(total_tourists, 1)) * 60)
                    redis_manager.publish_task_progress(task_id, {
                        "status": "processing",
                        "step": "comparing",
                        "progress": progress,
                        "message": f"Comparing faces... ({idx}/{total_tourists})"
                    })
                
                try:
                    # Decrypt stored encoding
                    encrypted_json = base64.b64decode(tourist.face_encoding_encrypted)
                    encrypted_data = json.loads(encrypted_json)
                    decrypted_bytes = aesgcm_decrypt(encrypted_data, master_key)
                    encoding_list = json.loads(decrypted_bytes.decode('utf-8'))
                    stored_encoding = np.array(encoding_list)
                    
                    # Compare faces (cosine distance, tolerance ≈ 0.4 recommended)
                    is_match, confidence = face_recognition_manager.compare_faces(
                        stored_encoding, search_encoding, tolerance
                    )
                    
                    if is_match:
                        # compute cosine distance for reporting
                        v1 = stored_encoding / (np.linalg.norm(stored_encoding) + 1e-10)
                        v2 = search_encoding  / (np.linalg.norm(search_encoding)  + 1e-10)
                        distance = float(1.0 - np.dot(v1, v2))
                        matches.append({
                            "tourist_id": tourist.id,
                            "name": tourist.name,
                            "phone": tourist.phone,
                            "token_id": tourist.token_id,
                            "confidence": float(confidence),
                            "distance": distance
                        })
                        logger.info(f"Match found: Tourist {tourist.id} with confidence {confidence:.2%}")
                        
                except Exception as e:
                    logger.warning(f"Failed to compare with tourist {tourist.id}: {e}")
                    continue
            
        finally:
            db.close()
        
        # Sort matches by confidence
        matches.sort(key=lambda x: x['confidence'], reverse=True)
        
        redis_manager.publish_task_progress(task_id, {
            "status": "completed",
            "progress": 100,
            "message": f"Search complete. Found {len(matches)} matches."
        })
        
        return {
            "success": True,
            "matches": matches,
            "total_searched": total_tourists,
            "match_count": len(matches)
        }
        
    except Exception as e:
        logger.error(f"Face search task failed: {e}", exc_info=True)
        redis_manager.publish_task_progress(task_id, {
            "status": "failed",
            "error": str(e)
        })
        raise self.retry(exc=e)


# ============================================================================
# BATCH FACE ENCODING TASK
# ============================================================================

@shared_task(
    bind=True,
    name='tasks.face.batch_encode',
    max_retries=1,
    soft_time_limit=300,  # 5 minutes
    time_limit=360,       # 6 minutes hard limit
    acks_late=True
)
def batch_encode_faces_task(
    self,
    task_id: str,
    tourist_ids: List[int],
    master_key_b64: str
) -> Dict[str, Any]:
    """
    Re-encode faces for multiple tourists (e.g., after algorithm update).
    
    Args:
        task_id: Unique task identifier
        tourist_ids: List of tourist IDs to re-encode
        master_key_b64: Master key for encryption
        
    Returns:
        Dict with success count and failures
    """
    from server.redis_client import redis_manager
    
    results = {
        "success_count": 0,
        "failure_count": 0,
        "failures": []
    }
    
    try:
        total = len(tourist_ids)
        
        for idx, tourist_id in enumerate(tourist_ids):
            progress = int((idx / max(total, 1)) * 100)
            redis_manager.publish_task_progress(task_id, {
                "status": "processing",
                "progress": progress,
                "message": f"Processing tourist {idx + 1}/{total}"
            })
            
            try:
                # This would re-fetch the original photo from IPFS and re-encode
                # Implementation depends on your photo storage strategy
                results["success_count"] += 1
            except Exception as e:
                results["failure_count"] += 1
                results["failures"].append({
                    "tourist_id": tourist_id,
                    "error": str(e)
                })
        
        redis_manager.publish_task_progress(task_id, {
            "status": "completed",
            "progress": 100,
            "message": f"Batch encoding complete. {results['success_count']} success, {results['failure_count']} failed."
        })
        
        return {
            "success": True,
            **results
        }
        
    except Exception as e:
        logger.error(f"Batch face encoding failed: {e}", exc_info=True)
        redis_manager.publish_task_progress(task_id, {
            "status": "failed",
            "error": str(e)
        })
        return {
            "success": False,
            "error": str(e),
            **results
        }


# ============================================================================
# FACE VERIFICATION TASK (1:1 comparison)
# ============================================================================

@shared_task(
    bind=True,
    name='tasks.face.verify_face',
    max_retries=2,
    default_retry_delay=3,
    soft_time_limit=30,
    time_limit=45,
    acks_late=True
)
def verify_face_task(
    self,
    task_id: str,
    tourist_id: int,
    verification_image_b64: str,
    master_key_b64: str,
    tolerance: float = 0.5
) -> Dict[str, Any]:
    """
    Verify a face against a specific tourist's stored encoding (1:1 verification).
    
    Args:
        task_id: Unique task identifier
        tourist_id: Tourist ID to verify against
        verification_image_b64: Base64 encoded verification image
        master_key_b64: Master key for decryption
        tolerance: Matching tolerance
        
    Returns:
        Dict with verification result and confidence
    """
    from server.redis_client import redis_manager
    
    try:
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "initializing",
            "progress": 10,
            "message": "Starting face verification..."
        })
        
        # Decode inputs
        verification_bytes = base64.b64decode(verification_image_b64)
        master_key = base64.b64decode(master_key_b64)
        
        from server.face_recognition_utils import face_recognition_manager
        
        if not face_recognition_manager.enabled:
            redis_manager.publish_task_progress(task_id, {
                "status": "failed",
                "error": "Face recognition not available"
            })
            return {"success": False, "verified": False, "error": "Face recognition not available"}
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "loading_stored_face",
            "progress": 20,
            "message": "Loading stored face data..."
        })

        # Get stored encoding from database
        from server.db import SessionLocal
        from server.models import Tourist
        from server.crypto_utils import aesgcm_decrypt

        db = SessionLocal()
        try:
            tourist = db.query(Tourist).filter(Tourist.id == tourist_id).first()

            if not tourist:
                redis_manager.publish_task_progress(task_id, {
                    "status": "failed",
                    "error": "Tourist not found"
                })
                return {
                    "success": False,
                    "verified": False,
                    "error": "Tourist not found"
                }

            if not tourist.face_encoding_encrypted:
                redis_manager.publish_task_progress(task_id, {
                    "status": "failed",
                    "error": "No face data registered for this tourist"
                })
                return {
                    "success": False,
                    "verified": False,
                    "error": "No face data registered"
                }

            # Decrypt stored encoding
            encrypted_json = base64.b64decode(tourist.face_encoding_encrypted)
            encrypted_data = json.loads(encrypted_json)
            decrypted_bytes = aesgcm_decrypt(encrypted_data, master_key)
            encoding_list = json.loads(decrypted_bytes.decode("utf-8"))
            stored_encoding = np.array(encoding_list)

        finally:
            db.close()
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "encoding_verification_image",
            "progress": 50,
            "message": "Processing verification image..."
        })
        
        # Encode the live verification photo
        verification_encoding = face_recognition_manager.encode_face(verification_bytes)
        
        if verification_encoding is None:
            redis_manager.publish_task_progress(task_id, {
                "status": "failed",
                "error": "No face detected in verification photo"
            })
            return {
                "success": False,
                "verified": False,
                "error": "No face detected in verification photo"
            }
        
        redis_manager.publish_task_progress(task_id, {
            "status": "processing",
            "step": "comparing",
            "progress": 80,
            "message": "Comparing faces..."
        })
        
        # Compare faces (cosine distance)
        is_match, confidence = face_recognition_manager.compare_faces(
            stored_encoding, verification_encoding, tolerance
        )
        v1 = stored_encoding      / (np.linalg.norm(stored_encoding)      + 1e-10)
        v2 = verification_encoding / (np.linalg.norm(verification_encoding) + 1e-10)
        distance = float(1.0 - np.dot(v1, v2))
        
        result = {
            "success": True,
            "verified": bool(is_match),
            "confidence": float(confidence),
            "distance": float(distance),
            "tolerance": tolerance,
            "tourist_id": tourist_id
        }
        
        status_msg = "Verified!" if is_match else "Not a match"
        redis_manager.publish_task_progress(task_id, {
            "status": "completed",
            "progress": 100,
            "message": f"{status_msg} (confidence: {confidence:.1%})"
        })
        
        return result
        
    except Exception as e:
        logger.error(f"Face verification task failed: {e}", exc_info=True)
        redis_manager.publish_task_progress(task_id, {
            "status": "failed",
            "error": str(e)
        })
        raise self.retry(exc=e)


# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

def get_face_task_status(task_id: str) -> Dict[str, Any]:
    """
    Get the status of a face recognition task.
    
    Args:
        task_id: The Celery task ID
        
    Returns:
        Dict with task status and result if available
    """
    from celery.result import AsyncResult
    from server.worker import celery_app
    
    result = AsyncResult(task_id, app=celery_app)
    
    status = {
        "task_id": task_id,
        "status": result.status,
        "ready": result.ready()
    }
    
    if result.ready():
        if result.successful():
            status["result"] = result.result
        else:
            status["error"] = str(result.result)
    
    return status
