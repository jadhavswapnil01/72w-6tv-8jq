# server/routers/vector_db_generation.py
"""
Vector Database Generation Router - FIXED FOR WINDOWS
Generates VDBs on server using Flutter Desktop tool
"""

import threading
import shutil
import queue
import os
import logging
import json
import hashlib
import time
from typing import Optional, AsyncGenerator
from pathlib import Path

from fastapi import APIRouter, HTTPException, BackgroundTasks, Query
from fastapi.responses import FileResponse, StreamingResponse
from pydantic import BaseModel, Field
import subprocess

from sqlalchemy import select

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/vdb-generation", tags=["Vector DB Generation"])

# Configuration
VDB_STORAGE_DIR = "storage/vector_dbs"
FLUTTER_PROJECT_ROOT = "C:/Dev/smart-tourist-safety-app/Frontend/tourist_safety"
# Change from the absolute path to a RELATIVE path from the project root
DART_GENERATOR_PATH = "lib/tools/vdb_generator_desktop.dart"
EXE_PATH = r"C:\Dev\smart-tourist-safety-app-1\frontend\tourist_safety\build\windows\x64\runner\Release\tourist_safety.exe"

os.makedirs(VDB_STORAGE_DIR, exist_ok=True)

# ==========================================
# MODELS
# ==========================================

class VDBGenerationRequest(BaseModel):
    city_name: str = Field(..., description="City name (must match knowledge base)")
    model_id: str = Field(..., description="Embedding model ID")
    kb_json_path: Optional[str] = Field(None, description="Optional: path to JSON file")

class VDBGenerationStatus(BaseModel):
    job_id: str
    status: str
    progress: float
    message: str
    db_path: Optional[str] = None
    error: Optional[str] = None

# ==========================================
# JOB TRACKING
# ==========================================

active_jobs = {}

def create_job_id(city_name: str, model_id: str) -> str:
    """Generate unique job ID"""
    timestamp = str(int(time.time() * 1000))
    data = f"{city_name}_{model_id}_{timestamp}"
    return hashlib.sha256(data.encode()).hexdigest()[:16]

# ==========================================
# WINDOWS-COMPATIBLE SUBPROCESS RUNNER
# ==========================================

def run_flutter_process_windows(cmd: list, cwd: str, job_id: str, output_queue: queue.Queue):
    """
    Run Flutter process in a thread (Windows-compatible)
    Pushes output lines to queue for async consumption
    """
    try:
        logger.info(f"[Thread] Starting subprocess: {' '.join(cmd)}")
        
        # Use Popen with proper Windows flags
        process = subprocess.Popen(
            cmd,
            cwd=cwd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            encoding='utf-8',       # <--- ADD THIS (Forces UTF-8 reading)
            errors='replace',       # <--- ADD THIS (Prevents crash on bad bytes)
            universal_newlines=True,
            creationflags=subprocess.CREATE_NO_WINDOW if os.name == 'nt' else 0
        )
        
        # Store process handle
        active_jobs[job_id]["process"] = process
        
        # [PATCH START] -------------------------------------------------------
        # Define noise patterns to ignore
        noise_patterns = [
            "CMake Deprecation Warning",
            "Compatibility with CMake",
            "Update the VERSION argument",
            "CMake that the project does not need",
            "Nuget.exe not found",
            "extracted/firebase_cpp_sdk_windows",
            "CMake.",
            "Building Windows application...",
            "compatibility with older versions",
            "does not need compatibility",
            "Visual Studio",
            "MSVC"
        ]

        # Read output line by line
        for line in iter(process.stdout.readline, ''):
            if not line:
                break
            line = line.rstrip('\r\n')
            
            # Filter noise: Check patterns or if line is just whitespace/separators
            if (not line.strip() or 
                any(pattern in line for pattern in noise_patterns) or
                line.strip() == "CMake."):
                continue
                
            output_queue.put(("line", line))
        # # [PATCH END] ---------------------------------------------------------
        
        # Wait for process to finish
        return_code = process.wait()
        output_queue.put(("exit", return_code))
        
    except Exception as e:
        logger.error(f"[Thread] Subprocess error: {e}", exc_info=True)
        output_queue.put(("error", str(e)))

async def run_flutter_generator(
    city_name: str,
    model_id: str,
    json_path: str,
    job_id: str
) -> AsyncGenerator[str, None]:
    
    # 1. Ensure absolute path for the JSON file (use forward slashes for Dart compatibility)
    abs_json_path = os.path.abspath(json_path).replace("\\", "/")
    
    # 2. Construct the command list for the EXE
    # Format: app.exe --json path --model id --city name
    cmd = [
        EXE_PATH,
        "--json", abs_json_path,
        "--model", model_id,
        "--city", city_name
    ]

    logger.info(f"Launching Compiled Generator: {' '.join(cmd)}")
    
    # ---------------------------------------------------------
    # 3. EXECUTION LOGIC
    # ---------------------------------------------------------
    
    # Update job status
    active_jobs[job_id]["status"] = "generating"
    active_jobs[job_id]["message"] = "Starting generator..."
    active_jobs[job_id]["progress"] = 0.0
    
    # Create queue for thread communication
    output_queue = queue.Queue()
    
    # Start subprocess in thread
    thread = threading.Thread(
        target=run_flutter_process_windows,
        args=(cmd, FLUTTER_PROJECT_ROOT, job_id, output_queue),
        daemon=True
    )
    thread.start()
    
    try:
        finished = False
        last_yield = time.time()
        
        while not finished:
            try:
                # Get output with timeout to remain responsive
                item = output_queue.get(timeout=0.5)
                msg_type, payload = item
                
                if msg_type == "line":
                    line = payload
                    logger.info(f"Generator({job_id}): {line}")
                    
                    # Parse progress
                    progress = active_jobs[job_id].get("progress", 0.0)
                    try:
                        if "%" in line:
                            # Extract percentage
                            idx = line.index("%")
                            snippet = line[max(0, idx-7):idx]
                            num = ''.join(ch for ch in snippet if (ch.isdigit() or ch == '.' or ch == '-'))
                            if num:
                                p = float(num)
                                if 0 <= p <= 100:
                                    progress = p / 100.0
                    except Exception:
                        pass
                    
                    # Update job
                    active_jobs[job_id]["progress"] = progress
                    active_jobs[job_id]["message"] = line
                    
                    # Yield SSE event
                    yield f"data: {json.dumps({'progress': progress, 'message': line})}\n\n"
                    last_yield = time.time()
                
                elif msg_type == "exit":
                    return_code = payload
                    finished = True
                    logger.info(f"Generator exit code: {return_code}")
                    
                    if return_code == 0:
                        # Success - locate generated DB
                        city_normalized = city_name.lower().replace(" ", "_")
                        db_filename = f"{city_normalized}_vdb.db"
                        
                        docs_path = Path.home() / "Documents" / "generated_dbs"
                        source_db = docs_path / db_filename
                        
                        if source_db.exists():
                            dest_db = Path(VDB_STORAGE_DIR) / db_filename
                            try:
                                shutil.move(str(source_db), str(dest_db))
                                active_jobs[job_id]["status"] = "completed"
                                active_jobs[job_id]["progress"] = 1.0
                                active_jobs[job_id]["db_path"] = str(dest_db)
                                active_jobs[job_id]["message"] = "Generation complete!"
                                yield f"data: {json.dumps({'progress': 1.0, 'message': 'Complete!', 'db_path': str(dest_db)})}\n\n"
                            except Exception as e:
                                logger.error(f"Failed to move DB: {e}")
                                active_jobs[job_id]["status"] = "failed"
                                active_jobs[job_id]["error"] = str(e)
                                yield f"data: {json.dumps({'error': str(e)})}\n\n"
                        else:
                            err = f"Generated DB not found at {source_db}"
                            logger.error(err)
                            active_jobs[job_id]["status"] = "failed"
                            active_jobs[job_id]["error"] = err
                            yield f"data: {json.dumps({'error': err})}\n\n"
                    else:
                        err = f"Generator exited with code {return_code}"
                        active_jobs[job_id]["status"] = "failed"
                        active_jobs[job_id]["error"] = err
                        logger.error(err)
                        yield f"data: {json.dumps({'error': err})}\n\n"
                
                elif msg_type == "error":
                    errmsg = payload
                    logger.error(f"Thread error: {errmsg}")
                    active_jobs[job_id]["status"] = "failed"
                    active_jobs[job_id]["error"] = errmsg
                    yield f"data: {json.dumps({'error': errmsg})}\n\n"
                    finished = True
            
            except queue.Empty:
                # No output - send heartbeat if needed
                if time.time() - last_yield > 2.0:
                    yield f"data: {json.dumps({'heartbeat': True})}\n\n"
                    last_yield = time.time()
                continue
    
    finally:
        # Cleanup
        process = active_jobs[job_id].get("process")
        if process and process.poll() is None:
            try:
                process.terminate()
                process.wait(timeout=2)
            except Exception:
                try:
                    process.kill()
                except Exception:
                    pass
        
        active_jobs[job_id]["process"] = None
        
        # Wait for thread
        if thread.is_alive():
            thread.join(timeout=1.0)

# ==========================================
# API ENDPOINTS
# ==========================================

@router.post("/generate")
async def start_vdb_generation(request: VDBGenerationRequest):
    """Start VDB generation job"""
    try:
        # Validate model ID
        valid_models = [
            'gecko_64_quant', 'gecko_256_quant', 'gecko_512_quant', 'gecko_1024_quant',
            'gecko_64_f32', 'gecko_256_f32', 'gecko_512_f32', 'gecko_1024_f32',
            'embeddinggemma_256_mixed', 'embeddinggemma_512_mixed',
            'embeddinggemma_1024_mixed', 'embeddinggemma_2048_mixed'
        ]
        
        if request.model_id not in valid_models:
            raise HTTPException(
                status_code=400,
                detail=f"Invalid model_id. Must be one of: {valid_models}"
            )
        
        # Get KB JSON path
        if request.kb_json_path:
            json_path = request.kb_json_path
        else:
            from ..async_db import get_async_db
            from ..db import CityKnowledgeBase
            db = next(get_async_db())
            
            city_normalized = request.city_name.lower().replace(" ", "_")
            result = await db.execute(
                        select(CityKnowledgeBase).where(
                CityKnowledgeBase.city_name_normalized == city_normalized,
                CityKnowledgeBase.is_active == True
            )

			)
            kb = result.scalars().first()
            
            if not kb:
                raise HTTPException(
                    status_code=404,
                    detail=f"Knowledge base not found for {request.city_name}"
                )
            
            json_path = kb.file_path
        
        if not os.path.exists(json_path):
            raise HTTPException(status_code=404, detail="JSON file not found")
        
        # Create job
        job_id = create_job_id(request.city_name, request.model_id)
        
        active_jobs[job_id] = {
            "job_id": job_id,
            "city_name": request.city_name,
            "model_id": request.model_id,
            "status": "queued",
            "progress": 0.0,
            "message": "Job queued",
            "created_at": int(time.time() * 1000),
            "db_path": None,
            "error": None,
            "json_path": json_path,
            "process": None
        }
        
        logger.info(f"Created VDB generation job: {job_id}")
        
        return {
            "success": True,
            "job_id": job_id,
            "message": "Generation job created",
            "stream_url": f"/vdb-generation/stream/{job_id}"
        }
    
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to create job: {e}", exc_info=True)
        raise HTTPException(status_code=500, detail=str(e))

@router.get("/stream/{job_id}")
async def stream_generation_progress(job_id: str):
    """Stream generation progress via SSE"""
    if job_id not in active_jobs:
        raise HTTPException(status_code=404, detail="Job not found")
    
    job = active_jobs[job_id]
    
    # If already completed, return status
    if job["status"] in ["completed", "failed"]:
        return {
            "job_id": job_id,
            "status": job["status"],
            "progress": job["progress"],
            "message": job["message"],
            "db_path": job.get("db_path"),
            "error": job.get("error")
        }
    
    # Start generator if queued
    if job["status"] == "queued":
        active_jobs[job_id]["status"] = "starting"
        
        async def event_stream():
            try:
                async for event in run_flutter_generator(
                    city_name=job["city_name"],
                    model_id=job["model_id"],
                    json_path=job["json_path"],
                    job_id=job_id
                ):
                    yield event
            except Exception as e:
                logger.error(f"Stream error: {e}", exc_info=True)
                yield f"data: {json.dumps({'error': str(e)})}\n\n"
        
        return StreamingResponse(
            event_stream(),
            media_type="text/event-stream",
            headers={
                "Cache-Control": "no-cache",
                "Connection": "keep-alive",
                "X-Accel-Buffering": "no"
            }
        )

@router.get("/status/{job_id}")
async def get_generation_status(job_id: str):
    """Get current status of generation job"""
    if job_id not in active_jobs:
        raise HTTPException(status_code=404, detail="Job not found")
    
    job = active_jobs[job_id]
    
    return VDBGenerationStatus(
        job_id=job_id,
        status=job["status"],
        progress=job["progress"],
        message=job["message"],
        db_path=job.get("db_path"),
        error=job.get("error")
    )

@router.get("/download/{job_id}")
async def download_generated_vdb(job_id: str):
    """Download generated .db file"""
    if job_id not in active_jobs:
        raise HTTPException(status_code=404, detail="Job not found")
    
    job = active_jobs[job_id]
    
    if job["status"] != "completed":
        raise HTTPException(
            status_code=400,
            detail=f"Job not completed. Status: {job['status']}"
        )
    
    db_path = job.get("db_path")
    if not db_path or not os.path.exists(db_path):
        raise HTTPException(status_code=404, detail="DB file not found")
    
    filename = os.path.basename(db_path)
    
    return FileResponse(
        path=db_path,
        media_type="application/octet-stream",
        filename=filename,
        headers={
            "X-Model-ID": job["model_id"],
            "X-City-Name": job["city_name"],
            "X-Generated-At": str(job.get("created_at", 0))
        }
    )

@router.delete("/job/{job_id}")
async def cancel_generation_job(job_id: str):
    """Cancel and delete a generation job"""
    if job_id not in active_jobs:
        raise HTTPException(status_code=404, detail="Job not found")
    
    job = active_jobs[job_id]
    
    # Terminate process if running
    process = job.get("process")
    if process:
        try:
            if process.poll() is None:
                logger.info(f"Terminating process for job {job_id}")
                process.terminate()
                try:
                    process.wait(timeout=3)
                except Exception:
                    process.kill()
        except Exception as e:
            logger.warning(f"Failed to terminate process: {e}")
    
    # Clean up DB file
    if job.get("db_path") and os.path.exists(job["db_path"]):
        try:
            os.remove(job["db_path"])
        except Exception as e:
            logger.warning(f"Failed to remove DB file: {e}")
    
    # Remove from active jobs
    del active_jobs[job_id]
    
    return {"success": True, "message": "Job deleted"}

@router.get("/jobs")
async def list_generation_jobs(status: Optional[str] = Query(None)):
    """List all generation jobs"""
    jobs = list(active_jobs.values())
    
    if status:
        jobs = [j for j in jobs if j["status"] == status]
    
    return {
        "success": True,
        "total": len(jobs),
        "jobs": jobs
    }