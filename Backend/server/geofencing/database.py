# server/geofencing/database.py
"""
PostgreSQL database setup for geofencing
Separate from main MySQL database
"""

import os
import logging
from datetime import datetime
from sqlalchemy import create_engine, Column, Integer, String, Float, DateTime, Text, JSON, inspect
from sqlalchemy.ext.declarative import declarative_base
from sqlalchemy.orm import sessionmaker
from contextlib import contextmanager

logger = logging.getLogger(__name__)

# PostgreSQL connection
# FIX: Extract a sync-compatible URI for the sync engine
RAW_POSTGRES_URI = os.getenv("GEOFENCE_DATABASE_URL", "postgresql://postgres:postgres@postgres:5432/geofencing_db")
# This removes "+asyncpg" to make it compatible with the sync engine
SYNC_POSTGRES_URI = RAW_POSTGRES_URI.replace("+asyncpg", "")

geofence_engine = create_engine(SYNC_POSTGRES_URI, pool_pre_ping=True, echo=False)
GeofenceSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=geofence_engine)
GeofenceBase = declarative_base()

# ==========================================
# GEOFENCE MODEL
# ==========================================
class Geofence(GeofenceBase):
    __tablename__ = "geofences"
    
    id = Column(Integer, primary_key=True, index=True)
    title = Column(String(500), nullable=False)
    description = Column(Text)
    lat = Column(Float, nullable=False)
    lng = Column(Float, nullable=False)
    radius = Column(Integer, nullable=False)  # meters
    
    # Risk assessment
    risk_level = Column(String(20))  # LOW, MEDIUM, CRITICAL
    severity_score = Column(Float)  # 0.0 - 1.0
    
    # Classification
    category = Column(String(50), default="user_report")
    source = Column(String(50), default="manual")
    city = Column(String(100))
    
    # Details
    incident_details = Column(JSON)
    environment_details = Column(JSON)
    geometry = Column(String(500))  # WKT format
    reasoning = Column(Text)  # Why this geofence was created
    
    # Timestamps
    created_at = Column(DateTime, default=datetime.utcnow)
    expires_at = Column(DateTime, nullable=True)
    
    def to_dict(self):
        return {
            'id': self.id,
            'title': self.title,
            'description': self.description,
            'lat': self.lat,
            'lng': self.lng,
            'radius': self.radius,
            'risk_level': self.risk_level,
            'severity_score': self.severity_score,
            'category': self.category,
            'source': self.source,
            'city': self.city,
            'reasoning': self.reasoning,
            'created_at': self.created_at.isoformat() if self.created_at else None,
            'expires_at': self.expires_at.isoformat() if self.expires_at else None
        }

# ==========================================
# SCRAPER CONFIG MODEL
# ==========================================
class ScraperConfig(GeofenceBase):
    __tablename__ = "scraper_configs"
    
    id = Column(Integer, primary_key=True, index=True)
    city = Column(String(100), unique=True, nullable=False)
    enabled = Column(Integer, default=1)  # 0 = disabled, 1 = enabled
    last_scraped = Column(DateTime, nullable=True)
    scrape_count = Column(Integer, default=0)
    created_at = Column(DateTime, default=datetime.utcnow)

# ==========================================
# API CACHE MODEL (for Weather/AQI)
# ==========================================
class APICache(GeofenceBase):
    __tablename__ = "api_cache"
    
    id = Column(Integer, primary_key=True, index=True)
    cache_key = Column(String(200), unique=True, nullable=False)  # e.g., "weather_18.5_73.8"
    cache_value = Column(JSON, nullable=False)
    expires_at = Column(DateTime, nullable=False)
    created_at = Column(DateTime, default=datetime.utcnow)

# ==========================================
# DATABASE INITIALIZATION
# ==========================================
def init_geofence_db():
    """Initialize PostgreSQL database and create tables"""
    try:
        # Try to create database if it doesn't exist
        from sqlalchemy_utils import database_exists, create_database
        if not database_exists(geofence_engine.url):
            create_database(geofence_engine.url)
            logger.info("✅ Created geofencing_db PostgreSQL database")
    except ImportError:
        logger.warning("sqlalchemy_utils not installed. Assuming database exists.")
    except Exception as e:
        logger.warning(f"Database creation check failed (may already exist): {e}")
    
    # Create all tables
    try:
        inspector = inspect(geofence_engine)
        
        if not inspector.has_table("geofences"):
            GeofenceBase.metadata.create_all(bind=geofence_engine)
            logger.info("✅ Created geofencing tables in PostgreSQL")
        else:
            # Ensure all tables exist (in case of partial setup)
            GeofenceBase.metadata.create_all(bind=geofence_engine)
            logger.info("✅ Geofencing tables verified")
            
    except Exception as e:
        logger.error(f"Failed to initialize geofencing database: {e}")
        raise

@contextmanager
def get_geofence_db():
    """Context manager for geofence database sessions"""
    session = GeofenceSessionLocal()
    try:
        yield session
        session.commit()
    except Exception as e:
        session.rollback()
        logger.error(f"Geofence DB error: {e}")
        raise
    finally:
        session.close()