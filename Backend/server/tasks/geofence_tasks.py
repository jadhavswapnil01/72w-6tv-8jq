# Backend/server/tasks/geofence_tasks.py
"""Geofencing background tasks"""
import logging
from server.worker import celery_app

logger = logging.getLogger(__name__)

@celery_app.task(name="server.tasks.geofence_tasks.scrape_all_cities")
def scrape_all_cities():
    """Scrape news for all active cities"""
    try:
        from server.geofencing.scraper import news_scraper
        news_scraper.scrape_all_active_cities()
        return {"status": "success"}
    except Exception as e:
        logger.error(f"News scraping failed: {e}")
        raise

@celery_app.task(name="server.tasks.geofence_tasks.cleanup_expired")
def cleanup_expired():
    """Clean up expired geofences"""
    logger.info("Cleaning up expired geofences...")
    return {"status": "success"}