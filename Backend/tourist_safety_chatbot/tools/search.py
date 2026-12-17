"""
Search tools for the tourist safety chatbot.

Google's Custom Search JSON API is closed to new customers and shuts down on 1 January 2027, so web search now
goes through server.intel.web.search (Brave when a key is set, DuckDuckGo results page, then Wikipedia and
Wikivoyage). The public methods and result shape are unchanged for the agents that call them.
"""
import logging
from typing import Any, Dict, Optional

from server.intel.web.search import web_search

logger = logging.getLogger(__name__)

TYPE_KEYWORDS = {
    "safety": "safety travel advisory",
    "tourism": "travel guide",
    "emergency": "emergency helpline hospital police",
    "weather": "weather forecast",
    "culture": "customs etiquette",
    "news": "latest news",
}
FRESHNESS = {"news": "week", "safety": "month", "weather": "day"}


class SearchTool:
    """Web search with free providers first (see server.intel.web.search)."""

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        return None

    async def search_web(self, query: str, num_results: int = 5, search_type: str = "general",
                         location: Optional[str] = None) -> Dict[str, Any]:
        if not (query or "").strip():
            return self._empty_search_result()
        enhanced = self._enhance_query(query, search_type, location)
        try:
            found = await web_search(enhanced, n=num_results, freshness=FRESHNESS.get(search_type))
        except Exception as exc:  # noqa: BLE001 - search must never break a chat turn
            logger.warning("web search failed: %s", exc)
            found = {"results": [], "provider": None}
        results = [{
            "title": r["title"], "description": r["snippet"], "url": r["url"], "domain": r["domain"],
            "published": r.get("published"), "relevance_score": round(0.9 - i * 0.05, 2),
        } for i, r in enumerate(found.get("results") or [])]
        if not results:
            return {"success": False, "query": query, "results": [], "error": "No results from free search sources",
                    "total_results": 0}
        return {"success": True, "query": enhanced, "results": results, "total_results": len(results),
                "service": found.get("provider")}

    def _enhance_query(self, query: str, search_type: str, location: Optional[str]) -> str:
        enhanced = query
        if location and location.lower() not in query.lower():
            enhanced = f"{enhanced} {location}"
        if search_type in TYPE_KEYWORDS:
            enhanced = f"{enhanced} {TYPE_KEYWORDS[search_type]}"
        return enhanced.strip()

    def _empty_search_result(self) -> Dict[str, Any]:
        return {"success": True, "query": "", "results": [], "total_results": 0, "service": "No Search Performed"}

    async def search_tourism_info(self, location: str, info_type: str = "general") -> Dict[str, Any]:
        type_queries = {
            "attractions": f"{location} places to visit",
            "restaurants": f"{location} best local food restaurants",
            "safety": f"{location} travel safety tips",
            "transportation": f"{location} getting around bus taxi",
            "accommodation": f"{location} where to stay",
            "culture": f"{location} culture customs etiquette",
            "emergency": f"{location} emergency services hospitals police",
            "general": f"{location} travel guide",
        }
        query = type_queries.get(info_type, type_queries["general"])
        return await self.search_web(query, num_results=8, search_type="general", location=None)

    async def search_safety_info(self, location: str, safety_type: str = "general") -> Dict[str, Any]:
        safety_queries = {
            "crime": f"{location} tourist scams theft safety",
            "health": f"{location} hospitals health advice travellers",
            "natural": f"{location} weather warning landslide flood",
            "transportation": f"{location} road conditions traffic advisory",
            "political": f"{location} protest bandh curfew",
            "general": f"{location} travel safety tips",
        }
        query = safety_queries.get(safety_type, safety_queries["general"])
        return await self.search_web(query, num_results=6, search_type="safety", location=None)


async def create_search_tool():
    """Create and return search tool instance"""
    return SearchTool()
