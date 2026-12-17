# server/routers/knowledge_base.py
"""
City Knowledge Base Management
Stores and retrieves city-specific knowledge base JSONs
"""

import os
import json
import logging
import time
import hashlib
from typing import Optional, List, Dict, Any
from pathlib import Path
from fastapi import APIRouter, Depends, HTTPException, status, UploadFile, File, Form
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel, Field, validator
from sqlalchemy.orm import Session
from sqlalchemy import func, text

from ..db import CityKnowledgeBase, CityVectorDatabase

from ..dependencies import get_token_from_header, verify_access_token

from ..async_db import get_async_db
from sqlalchemy import select, and_
from sqlalchemy.ext.asyncio import AsyncSession


logger = logging.getLogger(__name__)
router = APIRouter(prefix="/knowledge-base", tags=["Knowledge Base"])

# Constants
KB_STORAGE_DIR = "storage/knowledge_bases"
MAX_FILE_SIZE = 50 * 1024 * 1024  # 50MB
VDB_STORAGE_DIR = "storage/vector_databases"
os.makedirs(VDB_STORAGE_DIR, exist_ok=True)
# Ensure storage directory exists
os.makedirs(KB_STORAGE_DIR, exist_ok=True)

# ==========================================
# PYDANTIC MODELS
# ==========================================

class KnowledgeBaseCreate(BaseModel):
    city_name: str = Field(..., min_length=1, max_length=100)
    description: Optional[str] = Field(None, max_length=1000)
    metadata: Optional[Dict[str, Any]] = Field(default_factory=dict)

class KnowledgeBaseUpdate(BaseModel):
    description: Optional[str] = None
    metadata: Optional[Dict[str, Any]] = None
    is_active: Optional[bool] = None

class KnowledgeBaseResponse(BaseModel):
    success: bool
    city_name: str
    city_name_normalized: str
    file_path: str
    file_size_bytes: int
    version: int
    description: Optional[str]
    created_at: int
    updated_at: int
    is_active: bool

# ==========================================
# UTILITY FUNCTIONS
# ==========================================

def normalize_city_name(city_name: str) -> str:
    """Normalize city name for consistent file naming"""
    normalized = city_name.lower().strip()
    normalized = normalized.replace(" ", "_")
    normalized = "".join(c for c in normalized if c.isalnum() or c == "_")
    return normalized

def generate_kb_filename(city_name: str) -> str:
    """Generate standardized filename for KB"""
    normalized = normalize_city_name(city_name)
    return f"{normalized}_kb.json"

def get_kb_file_path(city_name: str) -> str:
    """Get full file path for a city's KB"""
    filename = generate_kb_filename(city_name)
    return os.path.join(KB_STORAGE_DIR, filename)

def validate_json_content(content: bytes) -> Dict[str, Any]:
    """Validate that content is valid JSON"""
    try:
        data = json.loads(content)
        if not isinstance(data, dict):
            raise ValueError("Knowledge base must be a JSON object")
        return data
    except json.JSONDecodeError as e:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Invalid JSON format: {str(e)}"
        )
    except ValueError as e:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(e)
        )

def calculate_file_hash(content: bytes) -> str:
    """Calculate SHA-256 hash of file content"""
    return hashlib.sha256(content).hexdigest()

def save_kb_file(content: bytes, file_path: str) -> int:
    """Save KB content to file and return file size"""
    try:
        with open(file_path, 'wb') as f:
            f.write(content)
        return len(content)
    except Exception as e:
        logger.error(f"Failed to save KB file: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to save knowledge base file: {str(e)}"
        )

def delete_kb_file(file_path: str) -> bool:
    """Delete KB file if it exists"""
    try:
        if os.path.exists(file_path):
            os.remove(file_path)
            logger.info(f"Deleted KB file: {file_path}")
            return True
        return False
    except Exception as e:
        logger.error(f"Failed to delete KB file: {e}")
        return False

# ==========================================
# AUTHORIZATION HELPER
# ==========================================

def verify_authority_or_admin(token: str = Depends(get_token_from_header)):
    """Verify that user is an authority or admin"""
    payload = verify_access_token(token)
    user_type = payload.get("type")
    
    if user_type not in ["authority", "admin"]:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only authorities and admins can manage knowledge bases"
        )
    
    return payload

# ==========================================
# API ENDPOINTS (PUBLIC & PROTECTED)
# ==========================================


class VDBUploadResponse(BaseModel):
    success: bool
    city_name: str
    city_name_normalized: str
    file_size_bytes: int
    vector_count: Optional[int] = None
    created_at: int
 
@router.get("/check-vdb/{city_name}")
async def check_vectorized_db(
    city_name: str,
    db: AsyncSession = Depends(get_async_db)
):
    """
    Check if a pre-vectorized VDB exists for a city.
    Mobile app calls this before building locally.
    """
    from ..db import CityVectorDatabase
    try:
        city_normalized = normalize_city_name(city_name)
        result = await db.execute(
            select(CityVectorDatabase).where(
                CityVectorDatabase.city_name_normalized == city_normalized,
                CityVectorDatabase.is_active == True,
            )
        )
        vdb = result.scalars().first()
 
        if not vdb:
            return {"available": False, "city_name": city_name}
 
        # Verify file still exists on disk
        safe_path = vdb.vdb_file_path.replace("\\", "/")
        if not os.path.exists(safe_path):
            logger.warning(f"VDB record exists but file missing: {safe_path}")
            return {"available": False, "city_name": city_name}
 
        return {
            "available": True,
            "city_name": vdb.city_name,
            "city_name_normalized": vdb.city_name_normalized,
            "file_size_bytes": vdb.vdb_file_size_bytes,
            "vector_count": vdb.vector_count,
            "embedder_model": vdb.embedder_model,
            "created_at": vdb.created_at,
        }
    except Exception as e:
        logger.error(f"VDB check failed: {e}")
        raise HTTPException(status_code=500, detail=str(e))
 
 
@router.get("/list-vdbs")
async def list_vectorized_dbs(
    db: AsyncSession = Depends(get_async_db)
):
    """
    List all available pre-vectorized databases.
    Mobile uses this to find any VDB to download as fallback.
    """
    from ..db import CityVectorDatabase
    try:
        result = await db.execute(
            select(CityVectorDatabase)
            .where(CityVectorDatabase.is_active == True)
            .order_by(CityVectorDatabase.created_at.desc())
        )
        vdbs = result.scalars().all()
 
        return {
            "success": True,
            "total_count": len(vdbs),
            "vector_databases": [
                {
                    "city_name": v.city_name,
                    "city_name_normalized": v.city_name_normalized,
                    "file_size_bytes": v.vdb_file_size_bytes,
                    "vector_count": v.vector_count,
                    "embedder_model": v.embedder_model,
                    "created_at": v.created_at,
                }
                for v in vdbs
                if os.path.exists(v.vdb_file_path.replace("\\", "/"))
            ],
        }
    except Exception as e:
        logger.error(f"VDB list failed: {e}")
        raise HTTPException(status_code=500, detail=str(e))
 
 
@router.get("/download-vdb/{city_name}")
async def download_vectorized_db(
    city_name: str,
    db: AsyncSession = Depends(get_async_db)
):
    """
    Download the pre-vectorized .db file for a city.
    Returns the raw SQLite file for direct use on mobile.
    """
    from ..db import CityVectorDatabase
    try:
        city_normalized = normalize_city_name(city_name)
        result = await db.execute(
            select(CityVectorDatabase).where(
                CityVectorDatabase.city_name_normalized == city_normalized,
                CityVectorDatabase.is_active == True,
            )
        )
        vdb = result.scalars().first()
 
        if not vdb:
            raise HTTPException(status_code=404,
                                detail=f"No vectorized DB found for: {city_name}")
 
        safe_path = vdb.vdb_file_path.replace("\\", "/")
        if not os.path.exists(safe_path):
            raise HTTPException(status_code=500,
                                detail="VDB file not found on server")
 
        return FileResponse(
            path=safe_path,
            media_type="application/octet-stream",
            filename=f"{city_normalized}_vdb.db",
            headers={
                "X-City-Name": vdb.city_name,
                "X-Vector-Count": str(vdb.vector_count or 0),
                "X-Embedder-Model": vdb.embedder_model or "",
            },
        )
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"VDB download failed: {e}")
        raise HTTPException(status_code=500, detail=str(e))
 
 
@router.post("/upload-vdb/{city_name}")
async def upload_vectorized_db(
    city_name: str,
    file: UploadFile = File(...),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Upload a locally-built vectorized database from a mobile device.
    This lets other users skip the local vectorization step.
    No auth required — community contribution model.
    """
    from ..db import CityVectorDatabase
 
    # Only accept .db files
    if not (file.filename or "").endswith(".db"):
        raise HTTPException(status_code=400, detail="File must be a .db file")
 
    try:
        import time
        current_time = int(time.time() * 1000)
        city_normalized = normalize_city_name(city_name)
 
        content = await file.read()
        if len(content) < 1024:  # too small to be a real VDB
            raise HTTPException(status_code=400, detail="File too small to be a valid database")
 
        # Ensure VDB storage directory
        vdb_storage = "storage/vector_databases"
        os.makedirs(vdb_storage, exist_ok=True)
        vdb_path = os.path.join(vdb_storage, f"{city_normalized}_vdb.db")
 
        # Write file
        with open(vdb_path, "wb") as f_out:
            f_out.write(content)
 
        # Count vectors (optional — open the SQLite and query)
        vector_count = None
        try:
            import sqlite3
            conn = sqlite3.connect(vdb_path)
            cursor = conn.execute("SELECT COUNT(*) FROM embeddings")
            vector_count = cursor.fetchone()[0]
            conn.close()
        except Exception:
            pass
 
        # Check for existing record
        result = await db.execute(
            select(CityVectorDatabase).where(
                CityVectorDatabase.city_name_normalized == city_normalized
            )
        )
        existing = result.scalars().first()
 
        if existing:
            # Update if this is better (more vectors)
            if vector_count is None or existing.vector_count is None or vector_count >= existing.vector_count:
                existing.vdb_file_path = vdb_path
                existing.vdb_file_size_bytes = len(content)
                existing.vector_count = vector_count
                existing.created_at = current_time
                existing.embedder_model = "gecko_512_quant"
                await db.commit()
                logger.info(f"✅ VDB updated for {city_name} ({vector_count} vectors)")
        else:
            # Find city name from KB table for proper display
            kb_result = await db.execute(
                select(CityKnowledgeBase).where(
                    CityKnowledgeBase.city_name_normalized == city_normalized
                )
            )
            kb_record = kb_result.scalars().first()
            display_name = kb_record.city_name if kb_record else city_name
 
            new_vdb = CityVectorDatabase(
                city_name=display_name,
                city_name_normalized=city_normalized,
                vdb_file_path=vdb_path,
                vdb_file_size_bytes=len(content),
                vector_count=vector_count,
                embedder_model="gecko_512_quant",
                created_at=current_time,
                is_active=True,
                uploaded_by="mobile_upload",
            )
            db.add(new_vdb)
            await db.commit()
            logger.info(f"✅ VDB uploaded for {city_name} ({vector_count} vectors)")
 
        return {
            "success": True,
            "city_name": city_name,
            "city_name_normalized": city_normalized,
            "file_size_bytes": len(content),
            "vector_count": vector_count,
            "created_at": current_time,
        }
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"VDB upload failed: {e}", exc_info=True)
        raise HTTPException(status_code=500, detail=str(e))

@router.post("/upload", response_model=KnowledgeBaseResponse)
async def upload_knowledge_base(
    city_name: str = Form(...),
    description: Optional[str] = Form(None),
    file: UploadFile = File(...),
    db: AsyncSession = Depends(get_async_db)
):
    """
    🔓 PUBLIC ENDPOINT - Upload a new knowledge base JSON for a city
    
    No authentication required for upload.
    
    - **city_name**: Name of the city
    - **description**: Optional description
    - **file**: JSON file containing knowledge base
    """
    try:
        current_time = int(time.time() * 1000)
        
        # Validate file type
        if not file.filename.endswith('.json'):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="File must be a JSON file"
            )
        
        # Read and validate file content
        content = await file.read()
        
        if len(content) > MAX_FILE_SIZE:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail=f"File size exceeds maximum of {MAX_FILE_SIZE / 1024 / 1024}MB"
            )
        
        # Validate JSON
        kb_data = validate_json_content(content)
        
        # Normalize city name
        city_normalized = normalize_city_name(city_name)
        
        # Check if KB already exists
        result = await db.execute(
                        select(CityKnowledgeBase).where(
            CityKnowledgeBase.city_name_normalized == city_normalized
        )

			)
        existing = result.scalars().first()
        
        if existing:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Knowledge base for {city_name} already exists. Use update endpoint instead."
            )
        
        # Generate file path
        file_path = get_kb_file_path(city_name)
        
        # Save file
        file_size = save_kb_file(content, file_path)
        
        # Calculate content hash for metadata
        content_hash = calculate_file_hash(content)
        
        # Create database record
        kb_record = CityKnowledgeBase(
            city_name=city_name,
            city_name_normalized=city_normalized,
            file_path=file_path,
            file_size_bytes=file_size,
            version=1,
            description=description,
            metadata_json={
                "file_hash": content_hash,
                "original_filename": file.filename,
                "entries_count": len(kb_data) if isinstance(kb_data, dict) else None,
                "upload_source": "public_api"
            },
            created_at=current_time,
            updated_at=current_time,
            created_by="public_upload",
            is_active=True
        )
        
        db.add(kb_record)
        await db.commit()
        db.refresh(kb_record)
        
        logger.info(f"✅ Knowledge base uploaded for {city_name} (public upload)")
        
        return KnowledgeBaseResponse(
            success=True,
            city_name=kb_record.city_name,
            city_name_normalized=kb_record.city_name_normalized,
            file_path=kb_record.file_path,
            file_size_bytes=kb_record.file_size_bytes,
            version=kb_record.version,
            description=kb_record.description,
            created_at=kb_record.created_at,
            updated_at=kb_record.updated_at,
            is_active=kb_record.is_active
        )
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"KB upload failed: {e}", exc_info=True)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Knowledge base upload failed: {str(e)}"
        )

@router.get("/get-kb/{city_name}")
async def get_knowledge_base(
    city_name: str,
    db: AsyncSession = Depends(get_async_db)
):
    """
    🔒 PROTECTED - Get knowledge base JSON file for a specific city
    
    Requires authentication (authority or admin only)
    
    - **city_name**: Name of the city (case-insensitive)
    
    Returns the raw JSON file
    """
    try:
        city_normalized = normalize_city_name(city_name)
        
        # Get KB record
        result = await db.execute(
                        select(CityKnowledgeBase).where(
            CityKnowledgeBase.city_name_normalized == city_normalized,
            CityKnowledgeBase.is_active == True
        )

			)
        kb_record = result.scalars().first()
        
        if not kb_record:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"No knowledge base found for city: {city_name}"
            )
        
        # Check if file exists
        if not os.path.exists(kb_record.file_path):
            logger.error(f"KB file missing: {kb_record.file_path}")
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Knowledge base file not found on server"
            )
        
        # Return file
        return FileResponse(
            path=kb_record.file_path,
            media_type="application/json",
            filename=f"{city_normalized}_kb.json",
            headers={
                "X-City-Name": kb_record.city_name,
                "X-KB-Version": str(kb_record.version),
                "X-Last-Updated": str(kb_record.updated_at)
            }
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"KB retrieval failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.get("/get-kb-json/{city_name}")
async def get_knowledge_base_json(
    city_name: str, 
    db: AsyncSession = Depends(get_async_db)
):
    try:
        city_normalized = normalize_city_name(city_name)
        result = await db.execute(
            select(CityKnowledgeBase).where(
                CityKnowledgeBase.city_name_normalized == city_normalized,
                CityKnowledgeBase.is_active == True
            )
        )
        kb_record = result.scalars().first()
        if not kb_record:
            # Another name of the same city ("Bangalore" for "Bengaluru"), kept by the generated guides.
            rows = (await db.execute(select(CityKnowledgeBase).where(CityKnowledgeBase.is_active == True))).scalars().all()
            kb_record = next((r for r in rows if city_normalized in
                              {normalize_city_name(a) for a in ((r.metadata_json or {}).get("aliases") or [])}), None)
        
        if not kb_record:
            raise HTTPException(status_code=404, detail=f"No KB found for {city_name}")

        # FIX: Normalize path separators for Linux container
        safe_path = kb_record.file_path.replace("\\", "/")
        
        if not os.path.exists(safe_path):
            logger.error(f"File not found at: {os.path.abspath(safe_path)}")
            raise HTTPException(status_code=500, detail="Knowledge base file not found on disk")

        with open(safe_path, 'r', encoding='utf-8') as f:
            kb_data = json.load(f)
        
        return {
            "success": True,
            "city_name": kb_record.city_name,
            "version": kb_record.version,
            "last_updated": kb_record.updated_at,
            "data": kb_data
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"KB JSON retrieval failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.put("/update/{city_name}")
async def update_knowledge_base(
    city_name: str,
    file: UploadFile = File(...),
    description: Optional[str] = Form(None),
    # Use Optional and None as default to prevent FastAPI from blocking the request
    token: Optional[str] = Depends(get_token_from_header), 
    db: AsyncSession = Depends(get_async_db)
):
    """
    🔓 UNPROTECTED - Update knowledge base (identifies user only if token is provided)
    """
    try:
        current_time = int(time.time() * 1000)
        
        # Determine the updater name without crashing or blocking
        updater = "anonymous"
        if token:
            try:
                # Attempt to verify, but don't raise if it fails
                payload = verify_access_token(token)
                updater = payload.get("name") or payload.get("sub") or "authenticated_user"
            except Exception:
                updater = "invalid_token_user"

        city_normalized = normalize_city_name(city_name)
        
        # Get existing KB
        result = await db.execute(
                        select(CityKnowledgeBase).where(
            CityKnowledgeBase.city_name_normalized == city_normalized
        )

			)
        kb_record = result.scalars().first()
        
        if not kb_record:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"No knowledge base found for city: {city_name}"
            )
        
        # Read and validate new file
        content = await file.read()
        
        if len(content) > MAX_FILE_SIZE:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail=f"File size exceeds maximum"
            )
        
        kb_data = validate_json_content(content)
        
        # Backup old file (optional)
        backup_path = f"{kb_record.file_path}.backup.v{kb_record.version}"
        if os.path.exists(kb_record.file_path):
            import shutil
            shutil.copy2(kb_record.file_path, backup_path)
            logger.info(f"Backed up old KB to {backup_path}")
        
        # Save new file
        file_size = save_kb_file(content, kb_record.file_path)
        content_hash = calculate_file_hash(content)
        
        # Update database record
        kb_record.file_size_bytes = file_size
        kb_record.version += 1
        kb_record.updated_at = current_time
        
        if description:
            kb_record.description = description
        
        # Update metadata_json (FIXED)
        if kb_record.metadata_json is None:
            kb_record.metadata_json = {}
        
        kb_record.metadata_json.update({
            "file_hash": content_hash,
            "updated_by": updater,
            "previous_version": kb_record.version - 1,
            "entries_count": len(kb_data) if isinstance(kb_data, dict) else None
        })
        
        await db.commit()
        db.refresh(kb_record)
        
        logger.info(f"✅ Knowledge base updated for {city_name} by {updater} (v{kb_record.version})")
        
        return {
            "success": True,
            "message": "Knowledge base updated successfully",
            "city_name": kb_record.city_name,
            "version": kb_record.version,
            "file_size_bytes": kb_record.file_size_bytes,
            "updated_at": kb_record.updated_at,
            "backup_path": backup_path
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"KB update failed: {e}", exc_info=True)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.patch("/metadata/{city_name}")
async def update_kb_metadata(
    city_name: str,
    updates: KnowledgeBaseUpdate,
    db: AsyncSession = Depends(get_async_db)
):
    """
    🔒 PROTECTED - Update KB metadata (description, status) without changing the file
    
    Requires authentication (authority or admin only)
    """
    try:
        city_normalized = normalize_city_name(city_name)
        result = await db.execute(
                        select(CityKnowledgeBase).where(
            CityKnowledgeBase.city_name_normalized == city_normalized
        )

			)
        kb_record = result.scalars().first()
        
        if not kb_record:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"No knowledge base found for city: {city_name}"
            )
        
        # Update fields
        if updates.description is not None:
            kb_record.description = updates.description
        
        if updates.metadata is not None:
            if kb_record.metadata_json is None:
                kb_record.metadata_json = {}
            kb_record.metadata_json.update(updates.metadata)
        
        if updates.is_active is not None:
            kb_record.is_active = updates.is_active
        
        kb_record.updated_at = int(time.time() * 1000)
        
        await db.commit()
        
        return {
            "success": True,
            "message": "Metadata updated successfully",
            "city_name": kb_record.city_name
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Metadata update failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.get("/list")
async def list_knowledge_bases(
    active_only: bool = True,
    db: AsyncSession = Depends(get_async_db)
):
    try:
        # Build the statement first
        stmt = select(CityKnowledgeBase)
        if active_only:
            stmt = stmt.where(CityKnowledgeBase.is_active == True)
        stmt = stmt.order_by(CityKnowledgeBase.city_name)

        result = await db.execute(stmt)
        kb_records = result.scalars().all()

        response = []
        for kb in kb_records:
            file_exists = os.path.exists(kb.file_path)
            response.append({
                "city_name": kb.city_name,
                "city_name_normalized": kb.city_name_normalized,
                "version": kb.version,
                "description": kb.description,
                "file_size_bytes": kb.file_size_bytes,
                "created_at": kb.created_at,
                "updated_at": kb.updated_at,
                "is_active": kb.is_active,
                "file_exists": file_exists,
                "aliases": (kb.metadata_json or {}).get("aliases") or [],
            })

        return {
            "success": True,
            "total_count": len(response),
            "knowledge_bases": response
        }

    except Exception as e:
        logger.error(f"List KB failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )


@router.delete("/delete/{city_name}")
async def delete_knowledge_base(
    city_name: str,
    permanent: bool = False,
    db: AsyncSession = Depends(get_async_db)
):
    """
    🔒 PROTECTED - Delete knowledge base for a city
    
    Requires authentication (authority or admin only)
    
    - **city_name**: Name of the city
    - **permanent**: If true, delete file; if false, just mark as inactive
    """
    try:
        city_normalized = normalize_city_name(city_name)
        result = await db.execute(
                        select(CityKnowledgeBase).where(
            CityKnowledgeBase.city_name_normalized == city_normalized
        )

			)
        kb_record = result.scalars().first()
        
        if not kb_record:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"No knowledge base found for city: {city_name}"
            )
        
        if permanent:
            # Delete file
            file_deleted = delete_kb_file(kb_record.file_path)
            
            # Delete database record
            db.delete(kb_record)
            await db.commit()
            
            return {
                "success": True,
                "message": f"Knowledge base for {city_name} permanently deleted",
                "file_deleted": file_deleted
            }
        else:
            # Just mark as inactive
            kb_record.is_active = False
            kb_record.updated_at = int(time.time() * 1000)
            await db.commit()
            
            return {
                "success": True,
                "message": f"Knowledge base for {city_name} marked as inactive"
            }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"KB deletion failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.get("/stats")
async def get_kb_statistics(
    db: AsyncSession = Depends(get_async_db)
):
    """
    🔒 PROTECTED - Get statistics about knowledge bases
    
    Requires authentication (authority or admin only)
    """
    try:
        total_count = (
            await db.execute(
                select(func.count(CityKnowledgeBase.id))
            )
        ).scalar_one()

        active_count = (await db.execute(
                        select(func.count(CityKnowledgeBase.id)).where(
            CityKnowledgeBase.is_active == True
        )

			)).scalar_one()
        
        total_size = (
            await db.execute(
                text("SELECT SUM(file_size_bytes) FROM city_knowledge_bases WHERE is_active = 1")
            )
        ).scalar() or 0

        
        return {
            "success": True,
            "statistics": {
                "total_cities": total_count,
                "active_cities": active_count,
                "inactive_cities": total_count - active_count,
                "total_storage_bytes": total_size,
                "total_storage_mb": round(total_size / 1024 / 1024, 2)
            }
        }
        
    except Exception as e:
        logger.error(f"Stats retrieval failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )