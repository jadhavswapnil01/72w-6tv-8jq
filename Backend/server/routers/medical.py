# Backend/server/routers/medical.py
from fileinput import filename
import json
import os
import uuid
import hashlib
import time
import logging
from typing import Dict, Any, List, Optional
from fastapi import APIRouter, Depends, HTTPException, status, UploadFile, File, Form, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import Response
from pydantic import BaseModel, Field
from sqlalchemy import text
from sqlalchemy.orm import Session

from ..db import Tourist
from .auth import get_current_user, verify_access_token
from ..medical.ipfs_client import medical_ipfs_client
from ..medical.encryption import medical_encryption_manager
from ..medical.blockchain_medical import medical_blockchain_manager
from ..medical.database import medical_db_manager
from ..medical.ml_analyzer import analyze_medical_document  # Placeholder function
from ..dependencies import get_token_from_header
from ..medical.ml_analyzer import ml_analyzer, analyze_medical_document
from ..medical.health_profile_extractor import health_profile_extractor
import time
from ..async_db import get_async_db
from sqlalchemy import select, and_
from sqlalchemy.ext.asyncio import AsyncSession
from anyio import to_thread

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/medical", tags=["Medical Records"])

# ============================================================
# Pydantic Models
# ============================================================

class UploadRecordResponse(BaseModel):
    success: bool
    file_hash: str
    filename: str
    ipfs_cid: str
    blockchain_tx: Optional[str]
    file_size: int
    analysis: Optional[Dict[str, Any]]

class MedicalRecordInfo(BaseModel):
    file_hash: str
    filename: str
    upload_date: str
    file_size: int
    record_type: Optional[str]
    detected_type: Optional[str]
    confidence_score: float

class CreateBundleRequest(BaseModel):
    bundle_name: str
    record_hashes: List[str]
    expires_hours: int = Field(default=24, ge=1, le=168)

class SubmitShareKeysRequest(BaseModel):
    encrypted_deks: Dict[str, str]  # file_hash -> encrypted_dek

class AccessRecordRequest(BaseModel):
    token: str

class EmergencyAccessRequest(BaseModel):
    tourist_id: str
    reason: str

# ============================================================
# Helper Functions
# ============================================================

def calculate_file_hash(content: bytes) -> str:
    """Calculate SHA-256 hash of file content"""
    return hashlib.sha256(content).hexdigest()

def get_client_info(request: Request) -> Dict[str, str]:
    """Extract client information"""
    return {
        "ip": request.client.host,
        "user_agent": request.headers.get("user-agent", "")
    }

def is_base64(s: str) -> bool:
    """Validate base64 string"""
    import base64
    import binascii
    if not isinstance(s, str) or not s.strip():
        return False
    try:
        base64.b64decode(s, validate=True)
        return True
    except (binascii.Error, ValueError):
        return False

# ============================================================
# API Endpoints
# ============================================================


@router.get("/download/{file_hash}")
async def download_my_medical_file(
    file_hash: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Download own medical file (authenticated user)
    """
    try:
        # Get record and verify ownership
        record = await medical_db_manager.get_record_by_hash(file_hash, db)
        
        if not record or record['tourist_id'] != current_user.id:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Record not found or you don't have permission"
            )
        
        # Get encrypted file from IPFS
        encrypted_content = await to_thread.run_sync(
    medical_ipfs_client.get_file, record['ipfs_cid']
)
        if not encrypted_content:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="File not found in IPFS"
            )
        
        # Decrypt DEK with master key (user's own file)
        import json
        import binascii
        from ..crypto_utils import unwrap_dek
        
        master_key = binascii.unhexlify(os.getenv("MASTER_KEY"))
        wrapped_dek = json.loads(record['encrypted_dek'])
        dek = await run_in_threadpool(unwrap_dek,wrapped_dek, master_key)
        
        # Decrypt file
        decrypted_content = medical_encryption_manager.decrypt_file_with_dek(
            encrypted_content, dek
        )
        
        # Log download
        current_time = int(time.time() * 1000)
        await medical_db_manager.add_audit_log(
            action="OWN_FILE_DOWNLOADED",
            tourist_id=current_user.id,
            file_hash=file_hash,
            details={"self_download": True},
            db=db
        )
        filename = os.path.basename(record["filename"])
        return Response(
            content=decrypted_content,
            media_type='application/octet-stream',
            
            headers={
                "Content-Disposition": f'attachment; filename="{filename}"',
                "X-File-Hash": file_hash
            }
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Download failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.delete("/records/{file_hash}")
async def delete_medical_record(
    file_hash: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Delete a medical record (own records only)
    """
    try:
        # Get record and verify ownership
        record = await medical_db_manager.get_record_by_hash(file_hash, db)
        
        if not record or record['tourist_id'] != current_user.id:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Record not found or you don't have permission"
            )
        
        # Delete from database
        from sqlalchemy import text
        query = text("DELETE FROM medical_records WHERE file_hash = :file_hash")
        await db.execute(query, {'file_hash': file_hash})
        await db.commit()
        
        # Log deletion
        current_time = int(time.time() * 1000)
        await medical_db_manager.add_audit_log(
            action="MEDICAL_RECORD_DELETED",
            tourist_id=current_user.id,
            file_hash=file_hash,
            details={"filename": record['filename']},
            success=True,
            db=db
        )
        
        logger.info(f"Medical record deleted: {file_hash} by {current_user.id}")
        
        return {
            "success": True,
            "message": "Medical record deleted successfully",
            "file_hash": file_hash
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Delete failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )
        
@router.get("/records/{file_hash}/analysis")
async def get_record_analysis(
    file_hash: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get patient-friendly analysis for a medical record
    """
    try:
        # Get record and verify ownership
        record = await medical_db_manager.get_record_by_hash(file_hash, db)
        
        if not record or record['tourist_id'] != current_user.id:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Record not found or you don't have permission"
            )
        
        # Return analysis
        return {
            "success": True,
            "file_hash": file_hash,
            "filename": record['filename'],
            "analysis_status": record.get('analysis_status', 'unknown'),
            "analysis": json.loads(record.get('analysis_for_patient', '{}')),
            "analyzed_at": record.get('analyzed_at')
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get analysis failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )


# 4. ADD NEW ENDPOINT - Reanalyze Existing Records
@router.post("/records/{file_hash}/reanalyze")
async def reanalyze_record(
    file_hash: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Reanalyze an existing medical record (for records uploaded before ML was added)
    """
    try:
        # Get record and verify ownership
        record = await medical_db_manager.get_record_by_hash(file_hash, db)
        
        if not record or record['tourist_id'] != current_user.id:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Record not found or you don't have permission"
            )
        
        # Get encrypted file from IPFS
        encrypted_content = await to_thread.run_sync(
            medical_ipfs_client.get_file,record['ipfs_cid']
        )
        if not encrypted_content:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="File not found in IPFS"
            )
        
        # Decrypt file
        import json
        import binascii
        from ..crypto_utils import unwrap_dek
        
        master_key = binascii.unhexlify(os.getenv("MASTER_KEY"))
        wrapped_dek = json.loads(record['encrypted_dek'])
        dek = await run_in_threadpool(unwrap_dek,wrapped_dek, master_key)
        
        decrypted_content = medical_encryption_manager.decrypt_file_with_dek(
            encrypted_content, dek
        )
        
        # Analyze
        current_time = int(time.time() * 1000)
        analysis_result = await to_thread.run_sync(
            analyze_medical_document,
            decrypted_content,
            record['filename'],
            record.get('record_type'),
            current_user.id,
            file_hash
        )

        ml_analyzer.store_extracted_info(
            tourist_id=current_user.id,
            file_hash=file_hash,
            analysis=analysis_result,
            db=db
        )

        
        analysis_status = "completed" if 'error' not in analysis_result.get('analysis_for_doctor', {}) else "failed"
        
        # Update record with analysis
        from sqlalchemy import text
        query = text("""
            UPDATE medical_records 
            SET analysis_for_patient = :patient_analysis,
                analysis_for_doctor = :doctor_analysis,
                medication_history = :med_history,
                analysis_status = :status,
                analyzed_at = :analyzed_at
            WHERE file_hash = :file_hash
        """)
        
        await db.execute(query, {
            'patient_analysis': json.dumps(analysis_result.get('analysis_for_patient', {})),
            'doctor_analysis': json.dumps(analysis_result.get('analysis_for_doctor', {})),
            'med_history': json.dumps(analysis_result.get('general_info_affecting_future_medications', {})),
            'status': analysis_status,
            'analyzed_at': current_time if analysis_status == "completed" else None,
            'file_hash': file_hash
        })
        await db.commit()
        
        # Store extracted info
        if analysis_status == "completed":
            ml_analyzer.store_extracted_info(
                tourist_id=current_user.id,
                file_hash=file_hash,
                analysis=analysis_result,
                db=db
            )

        
        return {
            "success": True,
            "file_hash": file_hash,
            "analysis_status": analysis_status,
            "analysis": analysis_result.get('analysis_for_patient', {})
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Reanalysis failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )


# Add this NEW endpoint for real-time progress tracking
@router.get("/analysis-progress/{file_hash}")
async def get_analysis_progress(
    file_hash: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get real-time analysis progress for a file
    """
    try:
        query = text("""
            SELECT stage, progress_percentage, status_message, 
                   started_at, updated_at, completed_at
            FROM medical_analysis_progress
            WHERE file_hash = :file_hash AND tourist_id = :tourist_id
            ORDER BY updated_at DESC
            LIMIT 1
        """)
        
        result1 = await db.execute(query, {
            'file_hash': file_hash,
            'tourist_id': current_user.id
        })
        result= result1.fetchone()
        
        if not result:
            return {
                "success": False,
                "message": "No progress found"
            }
        
        return {
            "success": True,
            "progress": {
                "stage": result[0],
                "percentage": result[1],
                "message": result[2],
                "started_at": result[3],
                "updated_at": result[4],
                "completed_at": result[5],
                "is_complete": result[5] is not None
            }
        }
        
    except Exception as e:
        logger.error(f"Get progress failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )


# MODIFY the upload endpoint to pass file_hash to analysis
@router.post("/upload", response_model=UploadRecordResponse)
async def upload_medical_record(
    request: Request,
    file: UploadFile = File(...),
    record_type: Optional[str] = Form(None),
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Upload medical record with ENHANCED analysis and health profile extraction
    """
    try:
        content = await file.read()
        file_hash = calculate_file_hash(content)
        
        existing = await medical_db_manager.get_record_by_hash(file_hash, db)
        if existing:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="This medical record has already been uploaded"
            )
        
        # Initialize progress
        await ml_analyzer.update_progress(
            file_hash, current_user.id, 'uploading', 5,
            'Starting upload...', db
        )
        
        current_time = int(time.time() * 1000)
        analysis_status = "processing"
        
        logger.info(f"Starting ENHANCED ML analysis for {file.filename}")
        
        # STEP 1: ML Analysis (existing)
        # Progress: upload finished
        await ml_analyzer.update_progress(
            file_hash,
            current_user.id,
            "uploading",
            10,
            "Upload complete, starting analysis",
            db
        )

        analysis_result = await to_thread.run_sync(
            analyze_medical_document,
            content,
            file.filename,
            record_type,
            current_user.id,
            file_hash
        )

        await ml_analyzer.update_progress(
            file_hash,
            current_user.id,
            "analysis_complete",
            80,
            "Analysis completed",
            db
        )


        
        if 'error' in analysis_result.get('analysis_for_doctor', {}):
            analysis_status = "failed"
            logger.warning(f"Analysis failed: {analysis_result['analysis_for_doctor']['error']}")
        else:
            analysis_status = "completed"
            logger.info("Enhanced analysis completed successfully")
        
        file_type = analysis_result.get('file_type', 'unknown')
        
        # STEP 2: HEALTH PROFILE EXTRACTION (NEW)
        health_profile = None
        if analysis_status == "completed" and health_profile_extractor.is_configured():
            try:
                logger.info("Extracting health profile JSON...")
                await ml_analyzer.update_progress(
                    file_hash, current_user.id, 'extracting_profile', 75,
                    'Extracting structured health data...', db
                )
                
                # Get existing profile for comparison
                existing_profile = await health_profile_extractor.get_health_profile_async(
                    current_user.id, db
                )
                
                # Extract text for health profile
                text, _ = await to_thread.run_sync(
                    ml_analyzer.extract_text_from_file,
                    content,
                    file.filename
                )

                
                # Extract health profile (with update logic if previous exists)
                health_profile = health_profile_extractor.extract_health_profile(
                    text, existing_profile
                )
                
                # Store health profile
                health_profile_extractor.store_health_profile(
                    tourist_id=current_user.id,
                    health_profile=health_profile,
                    source_file_hash=file_hash,
                    db=db
                )
                
                logger.info(f"Health profile {'updated' if existing_profile else 'created'} for {current_user.id}")
                
            except Exception as e:
                logger.error(f"Health profile extraction failed: {e}")
                # Continue even if health profile extraction fails
        
        # Generate DEK and encrypt file (existing logic)
        dek = medical_encryption_manager.generate_symmetric_key()
        encrypted_content = await to_thread.run_sync(
            medical_encryption_manager.encrypt_file_with_dek,
            content,
            dek
        )


        
        ipfs_cid = await medical_ipfs_client.add_file(encrypted_content, file.filename)
        if not ipfs_cid:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Failed to store in IPFS"
            )
        
        medical_ipfs_client.pin_file(ipfs_cid)
        
        # Encrypt DEK (existing logic)
        master_key = os.getenv("MASTER_KEY")
        if not master_key:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Master key not configured"
            )
        
        import binascii
        master_key_bytes = binascii.unhexlify(master_key)
        
        from ..crypto_utils import wrap_dek
        wrapped_dek = await run_in_threadpool(wrap_dek,dek, master_key_bytes)
        encrypted_dek = json.dumps(wrapped_dek)
        
        # Blockchain (existing)
        blockchain_tx = None
        try:
            blockchain_tx = await run_in_threadpool(
                medical_blockchain_manager.add_record,
                file_hash, 
                current_user.id)
        except Exception as e:
            logger.warning(f"Blockchain storage failed: {e}")
        
        # Store record (existing)
        analysis_for_patient = json.dumps(analysis_result.get('analysis_for_patient', {}))
        analysis_for_doctor = json.dumps(analysis_result.get('analysis_for_doctor', {}))
        medication_history = json.dumps(analysis_result.get('general_info_affecting_future_medications', {}))
        
        success = await medical_db_manager.add_medical_record_with_analysis(
            file_hash=file_hash,
            filename=file.filename,
            tourist_id=current_user.id,
            ipfs_cid=ipfs_cid,
            encrypted_dek=encrypted_dek,
            file_size=len(content),
            file_type=file_type,
            record_type=record_type,
            detected_type=analysis_result.get('detected_type'),
            confidence_score=analysis_result.get('confidence_score', 0.0),
            analysis_for_patient=analysis_for_patient,
            analysis_for_doctor=analysis_for_doctor,
            medication_history=medication_history,
            analysis_status=analysis_status,
            analyzed_at=current_time if analysis_status == "completed" else None,
            blockchain_tx=blockchain_tx,
            created_at=current_time,
            db=db
        )
        
        if not success:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Failed to store record metadata"
            )
        
        # Store extracted info (existing)
        if analysis_status == "completed":
            ml_analyzer.store_extracted_info(
                tourist_id=current_user.id,
                file_hash=file_hash,
                analysis=analysis_result,
                db=db
            )
        
        # Log audit (existing)
        client_info = get_client_info(request)
        await medical_db_manager.add_audit_log(
            action="MEDICAL_RECORD_UPLOADED",
            tourist_id=current_user.id,
            file_hash=file_hash,
            ip_address=client_info['ip'],
            user_agent=client_info['user_agent'],
            details={
                "filename": file.filename,
                "record_type": record_type,
                "file_type": file_type,
                "health_profile_extracted": health_profile is not None
            },
            db=db
        )
        
        logger.info(f"Medical record uploaded with enhanced analysis: {file_hash}")

        # The phone let go while the document was read (the app was closed): tell it with a push.
        try:
            if await request.is_disconnected():
                from ..intel.common import jobs
                ok = analysis_status == "completed"
                await jobs.finished(
                    current_user.id, "medical", file_hash,
                    title="Medical record read" if ok else "Could not read your document",
                    body="Tap to see what Saarthi found." if ok else "It is saved. Tap to open your records.",
                    route="/medical", ok=ok)
        except Exception as exc:  # noqa: BLE001 - the record is stored either way
            logger.debug("medical upload notify: %s", exc)

        return UploadRecordResponse(
            success=True,
            file_hash=file_hash,
            filename=file.filename,
            ipfs_cid=ipfs_cid,
            blockchain_tx=blockchain_tx,
            file_size=len(content),
            analysis=analysis_result if analysis_status == "completed" else None
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Upload failed: {e}", exc_info=True)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Upload failed: {str(e)}"
        )

@router.get("/my-records")
async def get_my_medical_records(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get all medical records for authenticated user with analysis status
    """
    try:
        records = await medical_db_manager.get_tourist_records_with_analysis(current_user.id, db)
        
        return {
            "success": True,
            "records": records,
            "total_count": len(records)
        }
        
    except Exception as e:
        logger.error(f"Get records failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.post("/create-share-bundle")
async def create_share_bundle(
    request: Request,
    bundle_req: CreateBundleRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Create sharing bundle for medical records
    """
    try:
        # Validate records exist and belong to user
        for file_hash in bundle_req.record_hashes:
            record = await medical_db_manager.get_record_by_hash(file_hash, db)
            if not record or record['tourist_id'] != current_user.id:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail=f"Record {file_hash} not found or not owned by you"
                )
        
        # Generate bundle ID and temp keypair
        bundle_id = str(uuid.uuid4())
        temp_private_key, temp_public_key = medical_encryption_manager.generate_patient_keypair()
        
        current_time = int(time.time() * 1000)
        expires_at = current_time + (bundle_req.expires_hours * 3600 * 1000)
        
        # Create bundle
        success = await medical_db_manager.create_sharing_bundle(
            bundle_id=bundle_id,
            tourist_id=current_user.id,
            bundle_name=bundle_req.bundle_name,
            record_hashes=bundle_req.record_hashes,
            temp_public_key=temp_public_key,
            expires_at=expires_at,
            created_at=current_time,
            db=db
        )
        
        if not success:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Failed to create bundle"
            )
        
        # Create access token
        token = str(uuid.uuid4())
        await medical_db_manager.create_access_token(
            token=token,
            tourist_id=current_user.id,
            bundle_id=bundle_id,
            expires_at=expires_at,
            temp_private_key=temp_private_key,
            created_at=current_time,
            db=db
        )
        
        # Log audit
        client_info = get_client_info(request)
        await medical_db_manager.add_audit_log(
            action="MEDICAL_BUNDLE_CREATED",
            tourist_id=current_user.id,
            bundle_id=bundle_id,
            ip_address=client_info['ip'],
            details={"record_count": len(bundle_req.record_hashes)},
            db=db
        )
        
        return {
            "success": True,
            "bundle_id": bundle_id,
            "access_token": token,
            "temp_public_key": temp_public_key,
            "expires_in_hours": bundle_req.expires_hours,
            "qr_code_url": f"/api/medical/qr/{token}"
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Create bundle failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.post("/get-deks")
async def get_encrypted_deks(
    file_hashes: List[str],
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get encrypted DEKs for user's records (for client-side re-encryption)
    """
    try:
        deks = {}
        for file_hash in file_hashes:
            record = await medical_db_manager.get_record_by_hash(file_hash, db)
            if record and record['tourist_id'] == current_user.id:
                deks[file_hash] = record['encrypted_dek']
        
        if not deks:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="No valid records found"
            )
        
        return deks
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get DEKs failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.post("/submit-share-keys")
async def submit_share_keys(
    share_req: SubmitShareKeysRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Submit re-encrypted DEKs for sharing (validated)
    """
    try:
        # Validate all entries
        bad_keys = []
        for file_hash, encrypted_dek in share_req.encrypted_deks.items():
            if not isinstance(file_hash, str) or not file_hash:
                bad_keys.append((file_hash, "invalid file_hash"))
                continue
            if not isinstance(encrypted_dek, str) or not is_base64(encrypted_dek):
                bad_keys.append((file_hash, "encrypted_dek not valid base64"))
        
        if bad_keys:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid encrypted_deks format"
            )
        
        # Store re-encrypted DEKs
        current_time = int(time.time() * 1000)
        for file_hash, encrypted_dek in share_req.encrypted_deks.items():
            record = await medical_db_manager.get_record_by_hash(file_hash, db)
            if not record or record['tourist_id'] != current_user.id:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail=f"Record {file_hash} not found"
                )
            
            await medical_db_manager.store_shared_dek(
                file_hash, encrypted_dek, current_user.id, current_time, db
            )
        
        return {"success": True, "message": "Share keys submitted successfully"}
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Submit share keys failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )
        
@router.get("/record-analysis/{file_hash}/{token}")
async def get_record_full_analysis(
    file_hash: str,
    token: str,
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get complete medical analysis including doctor's notes and medication effects
    (Requires valid access token)
    """
    try:
        # Verify token is valid and used
        token_data = await medical_db_manager.get_token_data(token, db)
        if not token_data:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Invalid or expired token"
            )
        
        # Get record
        record = await medical_db_manager.get_record_by_hash(file_hash, db)
        if not record:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Record not found"
            )
        
        # Verify record belongs to the accessed tourist
        if record['tourist_id'] != token_data['tourist_id']:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access denied for this record"
            )
        
        # Return complete analysis
        analysis_data = {
            "file_hash": file_hash,
            "filename": record['filename'],
            "record_type": record['record_type'],
            "file_type": record.get('file_type'),
            "analysis_status": record.get('analysis_status'),
            "analyzed_at": record.get('analyzed_at')
        }
        
        if record.get('analysis_status') == 'completed':
            try:
                analysis_data['patient_summary'] = json.loads(record.get('analysis_for_patient', '{}'))
                analysis_data['professional_analysis'] = json.loads(record.get('analysis_for_doctor', '{}'))
                analysis_data['medication_effects'] = json.loads(record.get('medication_history', '{}'))
                
                # Get extracted medications, allergies, conditions
                from sqlalchemy import text
                
                result =  await db.execute(
                    text("SELECT medication_name, dosage, frequency FROM medication_interactions WHERE source_file_hash = :hash AND is_active = 1"),
                    {'hash': file_hash}
                )
                
                medications =result.fetchall()
                
                result =  await db.execute(
                    text("SELECT allergen, severity FROM patient_allergies WHERE source_file_hash = :hash AND is_active = 1"),
                    {'hash': file_hash}
                )
                
                allergies = result.fetchall()
                
                result =  await db.execute(
                    text("SELECT condition_name FROM patient_conditions WHERE source_file_hash = :hash AND is_active = 1"),
                    {'hash': file_hash}
                )
                
                conditions = result.fetchall()
                
                analysis_data['extracted_data'] = {
                    "medications": [{"name": m[0], "dosage": m[1], "frequency": m[2]} for m in medications],
                    "allergies": [{"allergen": a[0], "severity": a[1]} for a in allergies],
                    "conditions": [c[0] for c in conditions]
                }
                
            except Exception as e:
                logger.error(f"Failed to parse analysis: {e}")
        
        return {
            "success": True,
            **analysis_data
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get analysis failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.post("/access-record")
async def access_medical_record(
    request: Request,
    access_req: AccessRecordRequest,
    db: AsyncSession = Depends(get_async_db)
):
    """
    Access medical records using token (for doctors/authorized personnel)
    Includes full analysis and medication effects
    """
    try:
        client_info = get_client_info(request)
        current_time = int(time.time() * 1000)
        
        # Validate and use token
        token_data = await medical_db_manager.validate_and_use_token(
            token=access_req.token,
            accessed_by="healthcare_professional",
            access_ip=client_info['ip'],
            user_agent=client_info['user_agent'],
            used_at=current_time,
            db=db
        )
        
        if not token_data:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Invalid, expired, or used token"
            )
        
        records = []
        
        if token_data['token_type'] == 'bundle':
            bundle = await medical_db_manager.get_bundle_by_id(token_data['bundle_id'], db)
            if not bundle:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail="Bundle not found"
                )
            
            for file_hash in bundle['record_hashes']:
                record = await medical_db_manager.get_record_by_hash(file_hash, db)
                if record:
                    record_info = {
                        "file_hash": file_hash,
                        "filename": record['filename'],
                        "record_type": record['record_type'],
                        "detected_type": record['detected_type'],
                        "upload_date": record['upload_date'],
                        "file_size": record['file_size'],
                        "file_type": record.get('file_type'),
                        "download_url": f"/api/medical/download/{file_hash}/{access_req.token}",
                        "has_analysis": record.get('analysis_status') == 'completed'
                    }
                    
                    # Include full analysis for authorized access
                    if record.get('analysis_status') == 'completed':
                        try:
                            record_info['analysis_patient'] = json.loads(record.get('analysis_for_patient', '{}'))
                            record_info['analysis_doctor'] = json.loads(record.get('analysis_for_doctor', '{}'))
                            record_info['medication_effects'] = json.loads(record.get('medication_history', '{}'))
                        except:
                            pass
                    
                    records.append(record_info)
        
        return {
            "success": True,
            "bundle_name": token_data.get('bundle_name', 'Medical Records'),
            "tourist_id": token_data['tourist_id'],
            "records": records,
            "access_time": current_time,
            "access_type": "authorized_healthcare"
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Access record failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.get("/download/{file_hash}/{token}")
async def download_medical_file(
    file_hash: str,
    token: str,
    db: AsyncSession = Depends(get_async_db)
):
    """
    Download decrypted medical file using token
    """
    try:
        # Get token data
        token_data = await medical_db_manager.get_token_data(token, db)
        if not token_data or not token_data.get('temp_private_key'):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Invalid or expired token"
            )
        
        # Get record and shared DEK
        record = await medical_db_manager.get_record_by_hash(file_hash, db)
        shared_dek = medical_db_manager.get_shared_dek(file_hash, token_data['tourist_id'], db)
        
        if not record or not shared_dek:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Record or decryption key not found"
            )
        
        # Get encrypted file from IPFS
        encrypted_content = await to_thread.run_sync(
            medical_ipfs_client.get_file,record['ipfs_cid']
        )
        if not encrypted_content:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="File not found in IPFS"
            )
        
        # Decrypt DEK
        temp_dek = medical_encryption_manager.decrypt_dek_with_private_key(
            shared_dek['encrypted_dek'],
            token_data['temp_private_key']
        )
        
        # Decrypt file
        decrypted_content = medical_encryption_manager.decrypt_file_with_dek(
            encrypted_content, temp_dek
        )
        
        # Log download
        current_time = int(time.time() * 1000)
        await medical_db_manager.add_audit_log(
            action="MEDICAL_FILE_DOWNLOADED",
            tourist_id=token_data['tourist_id'],
            file_hash=file_hash,
            details={"token": token},
            db=db
        )
        filename = os.path.basename(record["filename"])
        return Response(
            content=decrypted_content,
            media_type='application/octet-stream',
            headers={
                "Content-Disposition": f'attachment; filename="{filename}"',
                "X-File-Hash": file_hash,
                "X-IPFS-CID": record['ipfs_cid']
            }
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Download failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.post("/authority-emergency-access")
async def authority_emergency_access(
    emergency_req: EmergencyAccessRequest,
    token: str = Depends(get_token_from_header),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Emergency access to all medical records of a tourist (authorities only)
    """
    try:
        # Verify authority token
        payload = verify_access_token(token)
        if payload.get("type") != "authority":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Authority access required"
            )
        
        authority_role = payload.get("role")
        authority_address = payload.get("sub")
        
        # Check if authority has medical access rights
        from ..db import Authority, AuthorityStatus
        result = await db.execute(
                        select(Authority).where(
            Authority.eth_address == authority_address,
            Authority.status == AuthorityStatus.ACTIVE
        )

			)
        authority = result.scalars().first()
        
        if not authority:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Authority not found or inactive"
            )
        
        # Get all medical records for tourist
        records = await medical_db_manager.get_tourist_records(emergency_req.tourist_id, db)
        
        if not records:
            return {
                "success": True,
                "records": [],
                "message": "No medical records found for this tourist"
            }
        
        # Generate temporary tokens for each record
        current_time = int(time.time() * 1000)
        expires_at = current_time + (24 * 3600 * 1000)  # 24 hours
        
        record_tokens = []
        for record in records:
            # Generate emergency access token
            emergency_token = str(uuid.uuid4())
            
            await medical_db_manager.create_access_token(
                token=emergency_token,
                tourist_id=emergency_req.tourist_id,
                file_hash=record['file_hash'],
                expires_at=expires_at,
                temp_private_key=None,  # Will use authority access
                created_at=current_time,
                db=db
            )
            
            record_tokens.append({
                "file_hash": record['file_hash'],
                "filename": record['filename'],
                "record_type": record['record_type'],
                "upload_date": record['upload_date'],
                "access_token": emergency_token,
                "download_url": f"/api/medical/authority-download/{record['file_hash']}/{emergency_token}"
            })
        
        # Log emergency access
        await medical_db_manager.add_audit_log(
            action="EMERGENCY_ACCESS_GRANTED",
            tourist_id=emergency_req.tourist_id,
            authority_address=authority_address,
            details={
                "reason": emergency_req.reason,
                "authority_role": authority_role,
                "records_count": len(records)
            },
            db=db
        )
        
        logger.critical(
            f"EMERGENCY ACCESS: Authority {authority_address} ({authority_role}) "
            f"accessed medical records of {emergency_req.tourist_id}. "
            f"Reason: {emergency_req.reason}"
        )
        
        return {
            "success": True,
            "records": record_tokens,
            "expires_in_hours": 24,
            "message": "Emergency access granted"
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Emergency access failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.get("/authority-download/{file_hash}/{token}")
async def authority_download(
    file_hash: str,
    token: str,
    authority_token: str = Depends(get_token_from_header),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Authority download with emergency access
    """
    try:
        # Verify authority
        payload = verify_access_token(authority_token)
        if payload.get("type") != "authority":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Authority access required"
            )
        
        # Get record
        record = await medical_db_manager.get_record_by_hash(file_hash, db)
        if not record:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Record not found"
            )
        
        # Get encrypted file from IPFS
        encrypted_content = await to_thread.run_sync(
            medical_ipfs_client.get_file,record['ipfs_cid']
        )
        if not encrypted_content:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="File not found in IPFS"
            )
        
        # Decrypt with master key (emergency access)
        import json
        import binascii
        from ..crypto_utils import unwrap_dek
        
        master_key = binascii.unhexlify(os.getenv("MASTER_KEY"))
        wrapped_dek = json.loads(record['encrypted_dek'])
        dek = await run_in_threadpool(unwrap_dek,wrapped_dek, master_key)
        
        # Decrypt file
        decrypted_content = medical_encryption_manager.decrypt_file_with_dek(
            encrypted_content, dek
        )
        
        # Log download
        await medical_db_manager.add_audit_log(
            action="AUTHORITY_DOWNLOAD",
            tourist_id=record['tourist_id'],
            file_hash=file_hash,
            authority_address=payload.get("sub"),
            details={"authority_role": payload.get("role")},
            db=db
        )
        filename = os.path.basename(record["filename"])
        return Response(
            content=decrypted_content,
            media_type='application/octet-stream',

            headers={
                "Content-Disposition": f'attachment; filename="{filename}"',
                "X-File-Hash": file_hash
            }
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Authority download failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

# Import for token validation
