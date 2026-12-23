# Backend/server/worker.py
"""
Celery Configuration for Background Task Processing

WHY CELERY?
Your current setup blocks the main thread when:
1. Analyzing medical documents (30-60 seconds)
2. Processing face recognition (5-10 seconds)
3. Rating incidents for geofences (rules, refined by the LLM router)
4. Scraping news for geofences (10+ seconds)

With Celery, these tasks run in SEPARATE processes, keeping your API responsive.

HOW IT WORKS:
1. API receives request → Creates task → Returns task ID immediately
2. Celery worker picks up task → Processes in background
3. Frontend polls for status OR receives SSE notification when complete
"""

import json
import os
import logging

from celery import Celery

logger = logging.getLogger(__name__)
os.environ.setdefault("SMALL_MODELS_IDLE_S", "60")      # a worker needs them for one task, not all day

# ============================================
# Celery Configuration
# ============================================

# Redis URLs for broker and backend
CELERY_BROKER_URL = os.getenv("CELERY_BROKER_URL", "redis://redis:6379/1")
CELERY_RESULT_BACKEND = os.getenv("CELERY_RESULT_BACKEND", "redis://redis:6379/2")

# Create Celery app
celery_app = Celery(
    "dtid_worker",
    broker=CELERY_BROKER_URL,
    backend=CELERY_RESULT_BACKEND,
    include=[
        "server.tasks.medical_tasks",
        "server.tasks.face_tasks",
        "server.tasks.geofence_tasks",
        "server.tasks.intel_tasks",
    ]
)

# ============================================
# Celery Settings
# ============================================

celery_app.conf.update(
    # Task execution settings
    task_serializer="json",
    accept_content=["json"],
    result_serializer="json",
    timezone="Asia/Kolkata",
    enable_utc=True,
    
    # Task result settings
    result_expires=3600,  # Results expire after 1 hour
    task_track_started=True,
    task_time_limit=600,  # 10 minute hard limit
    task_soft_time_limit=300,  # 5 minute soft limit
    
    # Worker settings
    worker_prefetch_multiplier=1,  # One task at a time per worker
    worker_concurrency=2,  # 2 worker threads (adjust based on CPU)
    
    # Every queue named here, and every lane of a job, must be read by the worker (-Q in the compose files): a job in any
    # other queue is never run and nobody is told. ops/deploy/test_worker_queues.py checks it.
    task_routes={
        "tasks.face.*": {"queue": "face_tasks"},
        "intel.*": {"queue": "intel"},
    },
    
    # Queue for tasks without explicit route
    task_default_queue="celery",
    
    # Retry settings
    task_acks_late=True,
    task_reject_on_worker_lost=True,
)

# What runs by itself, and when: @job in server/tasks/intel_tasks.py and the clock in server/intel/clock.py. Celery's own
# beat is not used: it forgets its runs, and a job cannot be paused, moved to another time or started by hand.


# ============================================
# Task Decorators (Convenience)
# ============================================

def create_task(name: str, **options):
    """Create a Celery task with standard options"""
    return celery_app.task(
        name=name,
        bind=True,  # Include self parameter for retries
        autoretry_for=(Exception,),
        retry_backoff=True,
        retry_backoff_max=600,
        retry_jitter=True,
        max_retries=3,
        **options
    )


# ============================================
# Task Status Tracking
# ============================================

class TaskStatus:
    """Task status constants"""
    PENDING = "PENDING"
    STARTED = "STARTED"
    PROGRESS = "PROGRESS"
    SUCCESS = "SUCCESS"
    FAILURE = "FAILURE"
    REVOKED = "REVOKED"


def get_task_status(task_id: str) -> dict:
    """
    Get status of a Celery task.
    
    Returns:
        {
            "task_id": "xxx",
            "status": "PROGRESS",
            "progress": 50,
            "message": "Analyzing document...",
            "result": null  # Populated on SUCCESS
        }
    """
    from celery.result import AsyncResult
    
    result = AsyncResult(task_id, app=celery_app)
    
    response = {
        "task_id": task_id,
        "status": result.status,
        "progress": 0,
        "message": "",
        "result": None,
    }
    
    if result.status == "PENDING":
        response["message"] = "Task is waiting to be processed"
        
    elif result.status == "STARTED":
        response["message"] = "Task has started"
        
    elif result.status == "PROGRESS":
        # Custom progress info stored in result.info
        info = result.info or {}
        response["progress"] = info.get("progress", 0)
        response["message"] = info.get("message", "Processing...")
        
    elif result.status == "SUCCESS":
        response["progress"] = 100
        response["message"] = "Task completed successfully"
        response["result"] = result.result
        
    elif result.status == "FAILURE":
        response["message"] = str(result.result)
        
    elif result.status == "REVOKED":
        response["message"] = "Task was cancelled"
    
    return response


# ============================================
# Celery Signals (Event Hooks)
# ============================================

from celery.signals import after_setup_logger, task_success, task_failure, task_prerun, task_postrun, worker_ready

# Until 3.1 these jobs were scheduled into queues that no worker read, so they piled up in Redis (one every five
# minutes). Exactly they are taken out; anything else in those queues is left alone.
_NEVER_READ = {
    "geofence": "server.tasks.geofence_tasks.cleanup_expired",
    "notifications": "server.tasks.notification_tasks.check_inactivity",
    "default": "server.tasks.notification_tasks.cleanup_cache",
}


def drop_never_read(client) -> int:
    dropped = 0
    for queue, task in _NEVER_READ.items():
        while True:
            old = [raw for raw in client.lrange(queue, 0, 499)
                   if (json.loads(raw).get("headers") or {}).get("task") == task]
            if not old:
                break
            pipe = client.pipeline()
            for raw in old:
                pipe.lrem(queue, 1, raw)
            dropped += sum(pipe.execute())
    return dropped


@after_setup_logger.connect
def keep_errors(**extra):
    """What goes wrong here shows in the developer section."""
    from server import pulse
    pulse.listen("worker")


@worker_ready.connect
def worker_ready_handler(**extra):
    try:
        import redis
        n = drop_never_read(redis.from_url(CELERY_BROKER_URL))
        if n:
            logger.info("%d old jobs that no worker ever read were taken out of their queues", n)
    except Exception as exc:  # noqa: BLE001 - tidying up never keeps the worker from starting
        logger.info("old queues not tidied: %s", exc)


@task_prerun.connect
def task_prerun_handler(sender=None, task_id=None, task=None, args=None, kwargs=None, **extra):
    """Log when task starts"""
    logger.info(f"🚀 Task starting: {task.name} [{task_id}]")


@task_postrun.connect
def task_postrun_handler(sender=None, task_id=None, task=None, args=None, kwargs=None, retval=None, state=None, **extra):
    """Log when task completes"""
    logger.info(f"✅ Task completed: {task.name} [{task_id}] - State: {state}")
    from server.lazy_model import release_idle_models
    release_idle_models()


@task_success.connect
def task_success_handler(sender=None, result=None, **kwargs):
    """Handle successful task completion"""
    # Optionally publish to Redis for SSE notification
    pass


@task_failure.connect
def task_failure_handler(sender=None, task_id=None, exception=None, traceback=None, **kwargs):
    """Handle task failure (Celery logs the error itself, with the place in the code)"""
    logger.warning(f"❌ Task failed: {sender.name} [{task_id}] - {exception}")


# ============================================
# Usage Example
# ============================================

"""
HOW TO USE IN YOUR ROUTERS:

1. Import the task:
    from server.tasks.medical_tasks import analyze_medical_document_task

2. Trigger the task (non-blocking):
    task = analyze_medical_document_task.delay(
        file_content_base64="...",
        filename="report.pdf",
        tourist_id="DTID-XXX",
        file_hash="abc123..."
    )
    
    # Return immediately with task ID
    return {"task_id": task.id, "status": "PROCESSING"}

3. Check status (polling endpoint):
    @router.get("/task/{task_id}")
    async def get_task_status(task_id: str):
        from server.worker import get_task_status
        return get_task_status(task_id)

4. Or use SSE for real-time updates (recommended)
"""
