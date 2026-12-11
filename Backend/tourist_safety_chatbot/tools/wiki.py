"""
Wikipedia Tool for Tourist Safety Chatbot
"""
import asyncio
import aiohttp
import logging
from typing import Dict, Any, Optional, List
from tourist_safety_chatbot.config.settings import settings

logger = logging.getLogger(__name__)

class WikipediaTool:
    """Wikipedia integration for educational information"""
    
    def __init__(self):
        self.session = None
        self.base_url = "https://en.wikipedia.org/api/rest_v1"
        
    async def __aenter__(self):
        self.session = aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=settings.api_timeout),
            headers={"User-Agent": "TouristSafetyChatbot/1.0"}
        )
        return self
        
    async def __aexit__(self, exc_type, exc_val, exc_tb):
        if self.session:
            await self.session.close()
    
    async def search_wikipedia(
        self,
        query: str,
        num_results: int = 3
    ) -> Dict[str, Any]:
        """
        Search Wikipedia for educational content
        
        Args:
            query: Search query
            num_results: Number of results to return
            
        Returns:
            Wikipedia search results
        """
        if not query.strip():
            return self._empty_wiki_result()
        
        try:
            # First, search for articles
            search_results = await self._search_articles(query, num_results)
            if not search_results:
                return {
                    "success": False,
                    "query": query,
                    "articles": [],
                    "error": "No Wikipedia articles found"
                }
            
            # Get detailed info for each article
            detailed_articles = []
            for result in search_results[:num_results]:
                article_info = await self._get_article_summary(result["title"])
                if article_info:
                    detailed_articles.append(article_info)
            
            return {
                "success": True,
                "query": query,
                "articles": detailed_articles,
                "total_results": len(detailed_articles),
                "service": "Wikipedia"
            }
            
        except Exception as e:
            logger.error(f"Wikipedia search error: {str(e)}")
            return {
                "success": False,
                "query": query,
                "articles": [],
                "error": f"Wikipedia search failed: {str(e)}"
            }
    
    async def _search_articles(self, query: str, limit: int) -> List[Dict[str, Any]]:
        """Search for Wikipedia articles"""
        try:
            url = "https://en.wikipedia.org/w/api.php"
            params = {
                "action": "query",
                "format": "json",
                "list": "search",
                "srsearch": query,
                "srlimit": limit,
                "srprop": "title|snippet|size"
            }
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    search_results = data.get("query", {}).get("search", [])
                    return search_results
                    
        except Exception as e:
            logger.error(f"Wikipedia search API error: {str(e)}")
            
        return []
    
    async def _get_article_summary(self, title: str) -> Optional[Dict[str, Any]]:
        """Get article summary from Wikipedia"""
        try:
            # URL encode the title
            import urllib.parse
            encoded_title = urllib.parse.quote(title.replace(" ", "_"))
            url = f"{self.base_url}/page/summary/{encoded_title}"
            
            async with self.session.get(url) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    return {
                        "title": data.get("displaytitle", title),
                        "description": data.get("description", ""),
                        "extract": data.get("extract", ""),
                        "url": data.get("content_urls", {}).get("desktop", {}).get("page", ""),
                        "thumbnail": data.get("thumbnail", {}).get("source") if data.get("thumbnail") else None,
                        "coordinates": data.get("coordinates"),
                        "type": data.get("type", "standard"),
                        "source": "Wikipedia"
                    }
                    
        except Exception as e:
            logger.error(f"Wikipedia article summary error for '{title}': {str(e)}")
            
        return None
    
    async def get_location_info(self, location: str) -> Dict[str, Any]:
        """Get detailed information about a location from Wikipedia"""
        # Enhance search query for better location results
        location_query = f"{location} geography tourism"
        return await self.search_wikipedia(location_query, num_results=2)
    
    async def get_cultural_info(self, location: str) -> Dict[str, Any]:
        """Get cultural information about a location"""
        cultural_query = f"{location} culture traditions customs"
        return await self.search_wikipedia(cultural_query, num_results=2)
    
    async def get_historical_info(self, location: str) -> Dict[str, Any]:
        """Get historical information about a location"""
        historical_query = f"{location} history heritage"
        return await self.search_wikipedia(historical_query, num_results=2)
    
    def _empty_wiki_result(self) -> Dict[str, Any]:
        """Return empty result for invalid queries"""
        return {
            "success": True,
            "query": "",
            "articles": [],
            "total_results": 0,
            "service": "Wikipedia"
        }

# Factory function for tool usage
async def create_wiki_tool():
    """Create and return Wikipedia tool instance"""
    return WikipediaTool()