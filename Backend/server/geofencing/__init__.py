# server/geofencing/__init__.py
"""
Geofencing module for Smart Tourist Safety App
Handles news scraping, BERT analysis, and geofence creation
"""

from .database import geofence_engine, GeofenceSessionLocal, init_geofence_db
from .models import GeofencingModels
from .analyzer import GeofenceAnalyzer
from .scraper import NewsScraper

__all__ = [
    'geofence_engine',
    'GeofenceSessionLocal', 
    'init_geofence_db',
    'GeofencingModels',
    'GeofenceAnalyzer',
    'NewsScraper'
]