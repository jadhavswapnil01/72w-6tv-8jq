"""
News API Tool for Tourist Safety Chatbot
Supports NewsAPI.org and NewsData.io with fallbacks
"""
import asyncio
import aiohttp
import logging
from typing import Dict, Any, List, Optional
from datetime import datetime, timedelta
from tourist_safety_chatbot.config.settings import settings

logger = logging.getLogger(__name__)

class NewsTool:
    """News service with multiple API fallbacks"""
    
    def __init__(self):
        self.newsapi_key = settings.newsapi_key
        self.newsdata_key = settings.newsdata_api_key
        self.session = None
        
    async def __aenter__(self):
        self.session = aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=settings.api_timeout)
        )
        return self
        
    async def __aexit__(self, exc_type, exc_val, exc_tb):
        if self.session:
            await self.session.close()
    
    async def get_news(
        self,
        query: Optional[str] = None,
        location: Optional[str] = None,
        category: str = "general",
        num_articles: int = 5,
        days_back: int = 1
    ) -> Dict[str, Any]:
        """
        Get news with multiple API fallbacks
        
        Args:
            query: Search query for news
            location: Location to filter news
            category: News category
            num_articles: Number of articles to return
            days_back: How many days back to search
            
        Returns:
            News results with metadata
        """
        # Free sources first: Google News RSS (several languages) and GDELT, no key needed.
        result = await self._free_search(query, location, category, num_articles, days_back)
        if result.get("success"):
            return result

        # Then NewsAPI.org (developer plan only) and NewsData.io when keys are set
        if self.newsapi_key:
            result = await self._newsapi_search(query, location, category, num_articles, days_back)
            if result.get("success"):
                return result
        
        # Fallback to NewsData.io
        if self.newsdata_key:
            result = await self._newsdata_search(query, location, category, num_articles)
            if result.get("success"):
                return result
        
        return {
            "success": False,
            "articles": [],
            "error": "All news services unavailable",
            "total_results": 0
        }
    
    async def _newsapi_search(
        self,
        query: Optional[str],
        location: Optional[str],
        category: str,
        num_articles: int,
        days_back: int
    ) -> Dict[str, Any]:
        """Search using NewsAPI.org"""
        try:
            # Use 'everything' endpoint for more flexibility
            url = "https://newsapi.org/v2/everything"
            
            # Build search query
            search_query = self._build_search_query(query, location, category)
            
            params = {
                "apiKey": self.newsapi_key,
                "pageSize": min(num_articles, 100),
                "sortBy": "publishedAt",
                "language": "en"
            }
            
            if search_query:
                params["q"] = search_query
            
            # Add date range
            from_date = (datetime.now() - timedelta(days=days_back)).strftime("%Y-%m-%d")
            params["from"] = from_date
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    if data.get("status") == "ok":
                        articles = []
                        for article in data.get("articles", []):
                            formatted_article = self._format_newsapi_article(article)
                            articles.append(formatted_article)
                        
                        return {
                            "success": True,
                            "articles": articles,
                            "total_results": data.get("totalResults", len(articles)),
                            "service": "NewsAPI.org"
                        }
                        
        except Exception as e:
            logger.error(f"NewsAPI error: {str(e)}")
            
        return {"success": False, "error": "NewsAPI failed"}
    
    async def _free_search(self, query: Optional[str], location: Optional[str], category: str,
                           num_articles: int, days_back: int) -> Dict[str, Any]:
        """Google News RSS + GDELT through server.intel.web.news (cached, never raises)."""
        topic = {"safety": "safety OR police OR protest OR accident OR warning",
                 "health": "health OR hospital OR outbreak",
                 "weather": "rain OR weather OR landslide OR flood",
                 "transport": "traffic OR bus OR train OR road"}.get(category, "")
        base = (query or "").strip()
        if location and location.lower() not in base.lower():
            base = f"{location} {base}".strip()
        # The old callers append words like "tourism travel"; keep the query short for news search.
        for noise in (" tourism travel", " safety security travel advisory", " breaking news emergency"):
            base = base.replace(noise, "")
        q = f"{base} ({topic})" if topic else base
        try:
            from server.intel.web.news import latest_news
            articles = await latest_news(q or "India travel", days=max(1, days_back), limit=num_articles)
        except Exception as e:  # noqa: BLE001
            logger.warning(f"Free news sources failed: {e}")
            return {"success": False}
        if not articles:
            return {"success": False}
        formatted = [{
            "title": a["title"], "description": a.get("snippet") or "", "url": a["url"],
            "published_at": a.get("published_at") or "", "source": a.get("source") or "Unknown",
            "author": a.get("source") or "Unknown", "image_url": a.get("image_url"),
            "relevance_score": self._calculate_relevance({"title": a["title"], "description": a.get("snippet") or ""},
                                                         category if category in ("safety", "health") else "tourism"),
            "category": category,
        } for a in articles]
        return {"success": True, "articles": formatted, "total_results": len(formatted),
                "service": "+".join(sorted({a["provider"] for a in articles}))}

    def _format_newsapi_article(self, article: Dict[str, Any]) -> Dict[str, Any]:
        """Format NewsAPI.org article"""
        return {
            "title": article.get("title", "No title"),
            "description": article.get("description", ""),
            "url": article.get("url", ""),
            "published_at": article.get("publishedAt", ""),
            "source": article.get("source", {}).get("name", "Unknown"),
            "author": article.get("author", "Unknown"),
            "image_url": article.get("urlToImage"),
            "relevance_score": self._calculate_relevance(article, "tourism"),
            "category": "general"
        }
    
    async def _newsdata_search(
        self,
        query: Optional[str],
        location: Optional[str],
        category: str,
        num_articles: int
    ) -> Dict[str, Any]:
        """Search using NewsData.io"""
        try:
            url = "https://newsdata.io/api/1/latest"
            
            params = {
                "apikey": self.newsdata_key,
                "language": "en",
                "size": min(num_articles, 50)
            }
            
            # Build search query
            search_query = self._build_search_query(query, location, category)
            if search_query:
                params["q"] = search_query
            
            # Map category
            newsdata_categories = {
                "general": "top",
                "tourism": "business",
                "safety": "top",
                "health": "health",
                "business": "business",
                "technology": "technology"
            }
            params["category"] = newsdata_categories.get(category, "top")
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    if data.get("status") == "success":
                        articles = []
                        for article in data.get("results", []):
                            formatted_article = self._format_newsdata_article(article)
                            articles.append(formatted_article)
                        
                        return {
                            "success": True,
                            "articles": articles,
                            "total_results": len(articles),
                            "service": "NewsData.io"
                        }
                        
        except Exception as e:
            logger.error(f"NewsData.io error: {str(e)}")
            
        return {"success": False, "error": "NewsData.io failed"}
    
    def _format_newsdata_article(self, article: Dict[str, Any]) -> Dict[str, Any]:
        """Format NewsData.io article"""
        return {
            "title": article.get("title", "No title"),
            "description": article.get("description", ""),
            "url": article.get("link", ""),
            "published_at": article.get("pubDate", ""),
            "source": article.get("source_name", "Unknown"),
            "author": ", ".join(article.get("creator", [])) if article.get("creator") else "Unknown",
            "image_url": article.get("image_url"),
            "relevance_score": self._calculate_relevance(article, "tourism"),
            "category": ", ".join(article.get("category", [])) if article.get("category") else "general"
        }
    
    def _build_search_query(
        self,
        query: Optional[str],
        location: Optional[str],
        category: str
    ) -> str:
        """Build comprehensive search query"""
        search_parts = []
        
        if query:
            search_parts.append(query)
        
        if location:
            search_parts.append(location)
        
        # Add category-specific keywords
        category_keywords = {
            "tourism": "tourism travel tourist attractions",
            "safety": "safety security warning advisory",
            "health": "health medical outbreak disease",
            "weather": "weather storm disaster climate",
            "transport": "transport transportation traffic",
            "general": ""
        }
        
        if category in category_keywords and category_keywords[category]:
            search_parts.append(category_keywords[category])
        
        return " ".join(search_parts)
    
    def _calculate_relevance(self, article: Dict[str, Any], context: str) -> float:
        """Calculate relevance score for tourism context"""
        relevance_keywords = {
            "tourism": ["tourism", "tourist", "travel", "visit", "attraction", "hotel", "restaurant", "culture"],
            "safety": ["safety", "security", "warning", "advisory", "danger", "risk", "crime", "emergency"],
            "health": ["health", "medical", "hospital", "disease", "outbreak", "vaccination", "medicine"]
        }
        
        keywords = relevance_keywords.get(context, relevance_keywords["tourism"])
        
        title = article.get("title", "").lower()
        description = article.get("description", "").lower()
        content = title + " " + description
        
        matches = sum(1 for keyword in keywords if keyword in content)
        max_score = len(keywords)
        
        return min(matches / max_score if max_score > 0 else 0.5, 1.0)
    
    async def get_tourism_news(
        self,
        location: str,
        num_articles: int = 3
    ) -> Dict[str, Any]:
        """Get tourism-specific news for a location"""
        return await self.get_news(
            query=f"{location} tourism travel",
            location=location,
            category="tourism",
            num_articles=num_articles,
            days_back=7
        )
    
    async def get_safety_news(
        self,
        location: str,
        num_articles: int = 3
    ) -> Dict[str, Any]:
        """Get safety-related news for a location"""
        return await self.get_news(
            query=f"{location} safety security travel advisory",
            location=location,
            category="safety",
            num_articles=num_articles,
            days_back=7
        )
    
    async def get_breaking_news(
        self,
        location: Optional[str] = None,
        num_articles: int = 5
    ) -> Dict[str, Any]:
        """Get breaking news, optionally for a specific location"""
        query = "breaking news"
        if location:
            query = f"{location} breaking news emergency"
        
        return await self.get_news(
            query=query,
            location=location,
            category="general",
            num_articles=num_articles,
            days_back=1
        )

# Factory function for tool usage
async def create_news_tool():
    """Create and return news tool instance"""
    return NewsTool()