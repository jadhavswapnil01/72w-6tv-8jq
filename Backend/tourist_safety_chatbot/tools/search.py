"""
Search Tools for Tourist Safety Chatbot
Supports Google Custom Search with DuckDuckGo fallback
"""
import asyncio
import aiohttp
import logging
from typing import Dict, Any, List, Optional
from tourist_safety_chatbot.config.settings import settings
import json

logger = logging.getLogger(__name__)

class SearchTool:
    """Search service with multiple search engines"""
    
    def __init__(self):
        self.google_api_key = settings.google_search_api_key
        self.search_engine_id = settings.google_search_engine_id
        self.session = None
        
    async def __aenter__(self):
        self.session = aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=settings.search_timeout)
        )
        return self
        
    async def __aexit__(self, exc_type, exc_val, exc_tb):
        if self.session:
            await self.session.close()
    
    async def search_web(
        self,
        query: str,
        num_results: int = 5,
        search_type: str = "general",
        location: Optional[str] = None
    ) -> Dict[str, Any]:
        """
        Search the web with multiple fallback services
        
        Args:
            query: Search query
            num_results: Number of results to return
            search_type: Type of search (general, news, safety, tourism)
            location: Location to focus search on
            
        Returns:
            Search results with metadata
        """
        if not query.strip():
            return self._empty_search_result()
        
        # Enhance query based on search type and location
        enhanced_query = self._enhance_query(query, search_type, location)
        
        # Try Google Custom Search first
        if self.google_api_key and self.search_engine_id:
            result = await self._google_search(enhanced_query, num_results)
            if result.get("success"):
                return result
        
        # Fallback to DuckDuckGo
        result = await self._duckduckgo_search(enhanced_query, num_results)
        if result.get("success"):
            return result
        
        # Final fallback
        return {
            "success": False,
            "query": query,
            "results": [],
            "error": "All search services unavailable",
            "total_results": 0
        }
    
    async def _google_search(self, query: str, num_results: int) -> Dict[str, Any]:
        """Use Google Custom Search API"""
        try:
            url = "https://www.googleapis.com/customsearch/v1"
            params = {
                "key": self.google_api_key,
                "cx": self.search_engine_id,
                "q": query,
                "num": min(num_results, 10),  # Google allows max 10 per request
                "safe": "active",
                "fields": "items(title,link,snippet,displayLink),searchInformation(totalResults)"
            }
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    items = data.get("items", [])
                    
                    results = []
                    for item in items:
                        results.append({
                            "title": item.get("title", ""),
                            "description": item.get("snippet", ""),
                            "url": item.get("link", ""),
                            "domain": item.get("displayLink", ""),
                            "relevance_score": 0.9  # High relevance for Google results
                        })
                    
                    return {
                        "success": True,
                        "query": query,
                        "results": results,
                        "total_results": len(results),
                        "service": "Google Custom Search"
                    }
                    
        except Exception as e:
            logger.error(f"Google Search error: {str(e)}")
            
        return {"success": False, "error": "Google Search failed"}
    
    async def _duckduckgo_search(self, query: str, num_results: int) -> Dict[str, Any]:
        """Use DuckDuckGo Instant Answer API"""
        try:
            # DuckDuckGo Instant Answer API
            url = "https://api.duckduckgo.com/"
            params = {
                "q": query,
                "format": "json",
                "no_html": "1",
                "skip_disambig": "1"
            }
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    results = []
                    
                    # Check for instant answer
                    if data.get("AbstractText"):
                        results.append({
                            "title": data.get("Heading", "DuckDuckGo Instant Answer"),
                            "description": data.get("AbstractText", ""),
                            "url": data.get("AbstractURL", ""),
                            "domain": "duckduckgo.com",
                            "relevance_score": 0.85
                        })
                    
                    # Add related topics
                    related_topics = data.get("RelatedTopics", [])
                    for topic in related_topics[:num_results-len(results)]:
                        if isinstance(topic, dict) and topic.get("Text"):
                            results.append({
                                "title": topic.get("Text", "").split(" - ")[0] if " - " in topic.get("Text", "") else "Related Topic",
                                "description": topic.get("Text", ""),
                                "url": topic.get("FirstURL", ""),
                                "domain": "duckduckgo.com",
                                "relevance_score": 0.7
                            })
                    
                    if results:
                        return {
                            "success": True,
                            "query": query,
                            "results": results,
                            "total_results": len(results),
                            "service": "DuckDuckGo"
                        }
                        
        except Exception as e:
            logger.error(f"DuckDuckGo Search error: {str(e)}")
        
        return {"success": False, "error": "DuckDuckGo Search failed"}
    
    def _enhance_query(self, query: str, search_type: str, location: Optional[str]) -> str:
        """Enhance search query based on type and location"""
        enhanced_query = query
        
        # Add location context
        if location:
            enhanced_query = f"{enhanced_query} {location}"
        
        # Add type-specific keywords
        type_keywords = {
            "safety": "safety travel advisory security",
            "tourism": "tourism travel guide attractions",
            "emergency": "emergency contact help services",
            "weather": "weather forecast conditions",
            "culture": "culture customs etiquette traditions",
            "news": "news latest current events"
        }
        
        if search_type in type_keywords:
            enhanced_query = f"{enhanced_query} {type_keywords[search_type]}"
        
        return enhanced_query.strip()
    
    def _empty_search_result(self) -> Dict[str, Any]:
        """Return empty search result for invalid queries"""
        return {
            "success": True,
            "query": "",
            "results": [],
            "total_results": 0,
            "service": "No Search Performed"
        }
    
    async def search_tourism_info(
        self,
        location: str,
        info_type: str = "general"
    ) -> Dict[str, Any]:
        """
        Search for tourism-specific information
        
        Args:
            location: Location to search for
            info_type: Type of tourism info (attractions, restaurants, safety, etc.)
            
        Returns:
            Tourism-focused search results
        """
        type_queries = {
            "attractions": f"{location} tourist attractions places to visit",
            "restaurants": f"{location} best restaurants local food dining",
            "safety": f"{location} travel safety security tips warnings",
            "transportation": f"{location} public transport taxi bus metro",
            "accommodation": f"{location} hotels hostels places to stay",
            "culture": f"{location} culture customs traditions etiquette",
            "emergency": f"{location} emergency services hospitals police",
            "general": f"{location} travel guide tourism information"
        }
        
        query = type_queries.get(info_type, type_queries["general"])
        return await self.search_web(query, num_results=8, search_type="tourism", location=location)
    
    async def search_safety_info(
        self,
        location: str,
        safety_type: str = "general"
    ) -> Dict[str, Any]:
        """
        Search for safety-specific information
        
        Args:
            location: Location to search for
            safety_type: Type of safety info (crime, health, natural disasters, etc.)
            
        Returns:
            Safety-focused search results
        """
        safety_queries = {
            "crime": f"{location} crime safety security travel warnings",
            "health": f"{location} health risks medical facilities hospitals",
            "natural": f"{location} natural disasters weather warnings climate",
            "transportation": f"{location} transportation safety road conditions traffic",
            "political": f"{location} political situation stability travel advisories",
            "general": f"{location} travel safety tips warnings security advice"
        }
        
        query = safety_queries.get(safety_type, safety_queries["general"])
        return await self.search_web(query, num_results=6, search_type="safety", location=location)

# Factory function for tool usage
async def create_search_tool():
    """Create and return search tool instance"""
    return SearchTool()