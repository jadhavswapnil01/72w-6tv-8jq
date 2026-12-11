# Backend/server/tasks/notification_tasks.py
"""Notification and monitoring background tasks"""
import logging
from server.worker import celery_app

logger = logging.getLogger(__name__)

@celery_app.task(name="server.tasks.notification_tasks.check_inactivity")
def check_inactivity():
    """Check for inactive tourists"""
    logger.info("Checking for inactive tourists...")
    return {"status": "success"}

@celery_app.task(name="server.tasks.notification_tasks.cleanup_cache")
def cleanup_cache():
    """Clean up old cache entries"""
    import asyncio
    from server.redis_client import redis_cache
    
    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)
    try:
        result = loop.run_until_complete(redis_cache.clear_expired())
        return result
    finally:
        loop.close()