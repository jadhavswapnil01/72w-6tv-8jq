# server/geofencing/scraper.py
"""
News scraper for automatic geofence creation
"""

import logging
import os
import time
from pyparsing import Optional
import requests
import feedparser
import numpy as np
from typing import List, Dict
from datetime import datetime, timedelta
from urllib.parse import quote_plus
from sqlalchemy import select, text

from .database import Geofence, ScraperConfig
import httpx

from .analyzer import geofence_analyzer
from ..async_db import get_async_geofence_db
import asyncio
GOOGLE_MAPS_API_KEY = os.getenv("GOOGLE_MAPS_API_KEY", "")

logger = logging.getLogger(__name__)

INCIDENT_KEYWORDS = [
    "accident", "crime", "protest", "fire", "collapse", "killed", 
    "injured", "flood", "attack", "traffic", "robbery", "blast",
    "shooting", "explosion", "riot", "earthquake", "storm", "crash"
]

class NewsScraper:
    """Scrapes news and creates geofences"""
    
    def __init__(self):
        self.last_scrape = {}  # city -> timestamp
    
    async def get_active_cities(self) -> List[str]:
        """Get list of cities that have scraping enabled"""
        try:
            with get_async_geofence_db() as db:
                query = text("""
                    SELECT city FROM scraper_configs 
                    WHERE enabled = 1
                    ORDER BY last_scraped ASC NULLS FIRST
                """)
                results = await db.execute(query).fetchall()
                return [row[0] for row in results]
        except Exception as e:
            logger.error(f"Failed to get active cities: {e}")
            return []
    
    async def geocode_location(self, address: str) -> Dict:
        url = "https://maps.googleapis.com/maps/api/geocode/json"
        params = {"address": address, "key": GOOGLE_MAPS_API_KEY}

        try:
            self.http = httpx.AsyncClient(timeout=10)
            res = await self.http.get(url, params=params)

            data = res.json()

            if res.status_code == 200 and data.get("status") == "OK":
                loc = data["results"][0]["geometry"]["location"]
                return {
                    "lat": loc["lat"],
                    "lng": loc["lng"],
                    "display_name": data["results"][0].get("formatted_address")
                }
        except Exception as e:
            logger.error(f"Geocoding failed: {e}")
        return None
    
    async def analyze_async(self, title, category, city):
        loop = asyncio.get_running_loop()
        return await loop.run_in_executor(
            None,
            geofence_analyzer.analyze,
            title,
            category,
            city
        )

    
    async def scrape_city(self, city: str) -> int:
        """
        Scrape news for a single city and create geofences
        
        Returns:
            int: Number of new geofences created
        """
        logger.info(f"📡 Scraping news for {city.upper()}...")
        
        count = 0
        rss_url = f"https://news.google.com/rss/search?q={quote_plus(city + ' incident')}&hl=en-IN&gl=IN&ceid=IN:en"
        
        try:
            loop = asyncio.get_running_loop()
            feed = await loop.run_in_executor(None, feedparser.parse, rss_url)

            
            with get_async_geofence_db() as db:
                for entry in feed.entries[:8]:  # Limit to 8 articles per city
                    title = entry.title
                    
                    # Filter by keywords
                    if not any(kw in title.lower() for kw in INCIDENT_KEYWORDS):
                        continue
                    
                    # Check for duplicates
                    result = await db.execute(
                        select(Geofence).where(Geofence.title == title)
                    )
                    exists = result.scalars().first()
                    if exists:
                        logger.info(f"   ⏭️  Skipping duplicate: {title[:40]}...")
                        continue
                    
                    logger.info(f"   📰 Processing: {title[:50]}...")
                    
                    # Analyze with AI
                    score, radius, reasoning = await self.analyze_async(
                        title, "news_alert", city
                    )

                    
                    # Skip low-severity news
                    if score < 0.3:
                        logger.info(f"   📉 Ignored (score {score:.2f} too low)")
                        continue
                    
                    # Geocode
                    location = await self.geocode_location(f"{city}, India")
                    
                    if location:
                        # Add random offset for privacy
                        lat = location['lat'] + np.random.uniform(-0.03, 0.03)
                        lng = location['lng'] + np.random.uniform(-0.03, 0.03)
                        
                        # Determine risk level
                        risk_level = "LOW"
                        if score >= 0.8:
                            risk_level = "CRITICAL"
                        elif score >= 0.5:
                            risk_level = "MEDIUM"
                        
                        # Create geofence
                        new_zone = Geofence(
                            title=title,
                            description=f"News report: {title}",
                            city=city.capitalize(),
                            lat=lat,
                            lng=lng,
                            radius=radius,
                            severity_score=score,
                            risk_level=risk_level,
                            category="news_alert",
                            source="news_scraper",
                            geometry=f"POINT({lng} {lat})",
                            reasoning=reasoning,
                            created_at=datetime.utcnow(),
                            expires_at=datetime.utcnow() + timedelta(hours=48),
                            incident_details=[{"title": title, "link": entry.link, "source": "Google News"}]
                        )
                        
                        db.add(new_zone)
                        count += 1
                        logger.info(f"   ✅ Created geofence (Score: {score:.2f}, Radius: {radius}m)")
                    else:
                        logger.warning(f"   ❌ Geocoding failed for {city}")
                
                # Update scraper config
                await db.execute(
                    text("""
                        UPDATE scraper_configs 
                        SET last_scraped = :now, scrape_count = scrape_count + 1
                        WHERE city = :city
                    """),
                    {'now': datetime.utcnow(), 'city': city}
                )
                
                await db.commit()
                
        except Exception as e:
            logger.error(f"Scraping failed for {city}: {e}")
        
        logger.info(f"✅ Completed {city.upper()}: {count} new geofences")
        return count
    
    async def scrape_all_active_cities(self):
        cities = await self.get_active_cities()
        tasks = [await self.scrape_city(city) for city in cities]
        results = await asyncio.gather(*tasks)
        return dict(zip(cities, results))

# Global instance
news_scraper = NewsScraper()