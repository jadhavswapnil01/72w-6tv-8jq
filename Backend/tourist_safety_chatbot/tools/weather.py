"""
Weather Tool for Tourist Safety Chatbot
Supports OpenWeatherMap API with safety alerts
"""
import asyncio
import aiohttp
import logging
from typing import Dict, Any, List, Optional
from datetime import datetime
from tourist_safety_chatbot.config.settings import settings, WEATHER_THRESHOLDS

logger = logging.getLogger(__name__)

class WeatherTool:
    """Weather service with safety alerts for tourists"""
    
    def __init__(self):
        self.api_key = settings.openweather_api_key
        self.session = None
        
    async def __aenter__(self):
        self.session = aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=settings.api_timeout)
        )
        return self
        
    async def __aexit__(self, exc_type, exc_val, exc_tb):
        if self.session:
            await self.session.close()
    
    async def get_weather(
        self,
        location: str,
        include_forecast: bool = True,
        days: int = 3
    ) -> Dict[str, Any]:
        """
        Get weather information with tourist safety alerts
        
        Args:
            location: Location name or coordinates
            include_forecast: Whether to include forecast
            days: Number of forecast days
            
        Returns:
            Weather information with safety recommendations
        """
        if not location.strip():
            return self._empty_weather_result()
        
        if not self.api_key:
            return {
                "success": False,
                "error": "Weather API key not available",
                "fallback_advice": "Please check local weather conditions before traveling"
            }
        
        try:
            # Get current weather
            current_weather = await self._get_current_weather(location)
            if not current_weather.get("success"):
                return current_weather
            
            result = current_weather
            
            # Get forecast if requested
            if include_forecast:
                forecast = await self._get_forecast(location, days)
                if forecast.get("success"):
                    result["forecast"] = forecast["forecast"]
                    result["forecast_summary"] = forecast["forecast_summary"]
            
            # Generate safety alerts and recommendations
            result["safety_alerts"] = self._generate_safety_alerts(result)
            result["tourist_recommendations"] = self._generate_tourist_recommendations(result)
            
            return result
            
        except Exception as e:
            logger.error(f"Weather API error: {str(e)}")
            return {
                "success": False,
                "location": location,
                "error": f"Weather service error: {str(e)}",
                "fallback_advice": "Please check local weather apps or websites for current conditions"
            }
    
    async def _get_current_weather(self, location: str) -> Dict[str, Any]:
        """Get current weather from OpenWeatherMap"""
        try:
            url = "https://api.openweathermap.org/data/2.5/weather"
            params = {
                "q": location,
                "appid": self.api_key,
                "units": "metric"
            }
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    return {
                        "success": True,
                        "location": f"{data['name']}, {data['sys']['country']}",
                        "current": {
                            "temperature": data["main"]["temp"],
                            "feels_like": data["main"]["feels_like"],
                            "humidity": data["main"]["humidity"],
                            "pressure": data["main"]["pressure"],
                            "description": data["weather"][0]["description"],
                            "icon": data["weather"][0]["icon"],
                            "wind_speed": data.get("wind", {}).get("speed", 0),
                            "wind_direction": data.get("wind", {}).get("deg", 0),
                            "visibility": data.get("visibility", 10000) / 1000,  # Convert to km
                            "uv_index": data.get("uvi", 0),
                            "sunrise": datetime.fromtimestamp(data["sys"]["sunrise"]).strftime("%H:%M"),
                            "sunset": datetime.fromtimestamp(data["sys"]["sunset"]).strftime("%H:%M")
                        },
                        "service": "OpenWeatherMap"
                    }
                else:
                    return {
                        "success": False,
                        "error": f"Weather API returned status {response.status}"
                    }
                    
        except Exception as e:
            logger.error(f"Current weather error: {str(e)}")
            return {
                "success": False,
                "error": f"Failed to get current weather: {str(e)}"
            }
    
    async def _get_forecast(self, location: str, days: int) -> Dict[str, Any]:
        """Get weather forecast"""
        try:
            url = "https://api.openweathermap.org/data/2.5/forecast"
            params = {
                "q": location,
                "appid": self.api_key,
                "units": "metric",
                "cnt": days * 8  # 8 forecasts per day (3-hour intervals)
            }
            
            async with self.session.get(url, params=params) as response:
                if response.status == 200:
                    data = await response.json()
                    
                    # Process forecast data
                    forecast_list = data.get("list", [])
                    daily_forecast = self._process_forecast_data(forecast_list)
                    
                    return {
                        "success": True,
                        "forecast": daily_forecast,
                        "forecast_summary": self._generate_forecast_summary(daily_forecast)
                    }
                    
        except Exception as e:
            logger.error(f"Forecast error: {str(e)}")
            
        return {"success": False, "error": "Forecast unavailable"}
    
    def _process_forecast_data(self, forecast_list: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
        """Process raw forecast data into daily summaries"""
        daily_data = {}
        
        for item in forecast_list:
            date = datetime.fromtimestamp(item["dt"]).strftime("%Y-%m-%d")
            
            if date not in daily_data:
                daily_data[date] = {
                    "date": date,
                    "temperatures": [],
                    "descriptions": [],
                    "humidity": [],
                    "wind_speeds": [],
                    "precipitation": 0
                }
            
            daily_data[date]["temperatures"].append(item["main"]["temp"])
            daily_data[date]["descriptions"].append(item["weather"][0]["description"])
            daily_data[date]["humidity"].append(item["main"]["humidity"])
            daily_data[date]["wind_speeds"].append(item.get("wind", {}).get("speed", 0))
            
            # Add precipitation if present
            if "rain" in item:
                daily_data[date]["precipitation"] += item["rain"].get("3h", 0)
            if "snow" in item:
                daily_data[date]["precipitation"] += item["snow"].get("3h", 0)
        
        # Convert to daily summaries
        daily_forecast = []
        for date, data in sorted(daily_data.items()):
            daily_forecast.append({
                "date": date,
                "temperature_min": min(data["temperatures"]),
                "temperature_max": max(data["temperatures"]),
                "temperature_avg": sum(data["temperatures"]) / len(data["temperatures"]),
                "description": max(set(data["descriptions"]), key=data["descriptions"].count),
                "humidity": sum(data["humidity"]) / len(data["humidity"]),
                "wind_speed": sum(data["wind_speeds"]) / len(data["wind_speeds"]),
                "precipitation": data["precipitation"]
            })
        
        return daily_forecast
    
    def _generate_forecast_summary(self, daily_forecast: List[Dict[str, Any]]) -> str:
        """Generate a human-readable forecast summary"""
        if not daily_forecast:
            return "Forecast unavailable"
        
        summaries = []
        for day in daily_forecast:
            date_obj = datetime.strptime(day["date"], "%Y-%m-%d")
            day_name = date_obj.strftime("%A")
            temp_range = f"{day['temperature_min']:.0f}°-{day['temperature_max']:.0f}°C"
            description = day["description"].title()
            
            summary = f"{day_name}: {temp_range}, {description}"
            if day["precipitation"] > 0:
                summary += f" (Rain: {day['precipitation']:.1f}mm)"
            
            summaries.append(summary)
        
        return " | ".join(summaries)
    
    def _generate_safety_alerts(self, weather_data: Dict[str, Any]) -> List[Dict[str, Any]]:
        """Generate safety alerts based on weather conditions"""
        alerts = []
        current = weather_data.get("current", {})
        
        if not current:
            return alerts
        
        temp = current.get("temperature", 20)
        humidity = current.get("humidity", 50)
        wind_speed = current.get("wind_speed", 0)
        
        # Extreme temperature alerts
        if temp >= WEATHER_THRESHOLDS["extreme_heat"]:
            alerts.append({
                "level": "high",
                "type": "extreme_heat",
                "title": "Extreme Heat Warning",
                "description": f"Temperature is {temp}°C. Risk of heat exhaustion and dehydration.",
                "actions": [
                    "Stay hydrated - drink water frequently",
                    "Avoid outdoor activities during 12-4 PM",
                    "Seek air conditioning or shade",
                    "Wear light, loose-fitting clothing",
                    "Watch for signs of heat stroke"
                ]
            })
        
        if temp <= WEATHER_THRESHOLDS["extreme_cold"]:
            alerts.append({
                "level": "medium",
                "type": "extreme_cold",
                "title": "Cold Weather Alert",
                "description": f"Temperature is {temp}°C. Risk of hypothermia and frostbite.",
                "actions": [
                    "Dress in warm layers",
                    "Cover exposed skin",
                    "Stay dry",
                    "Limit time outdoors",
                    "Check if attractions are open"
                ]
            })
        
        # High humidity alert
        if humidity >= WEATHER_THRESHOLDS["high_humidity"]:
            alerts.append({
                "level": "low",
                "type": "high_humidity",
                "title": "High Humidity",
                "description": f"Humidity is {humidity}%. May feel hotter than actual temperature.",
                "actions": [
                    "Stay hydrated",
                    "Take frequent breaks in cool areas",
                    "Wear breathable clothing"
                ]
            })
        
        # High wind alert
        if wind_speed >= WEATHER_THRESHOLDS["high_wind"]:
            alerts.append({
                "level": "medium",
                "type": "high_winds",
                "title": "Strong Winds",
                "description": f"Wind speed is {wind_speed} m/s. Use caution near water and heights.",
                "actions": [
                    "Secure loose items",
                    "Be cautious near water bodies",
                    "Avoid high places and bridges",
                    "Consider indoor activities"
                ]
            })
        
        return alerts
    
    def _generate_tourist_recommendations(self, weather_data: Dict[str, Any]) -> List[str]:
        """Generate tourism recommendations based on weather"""
        recommendations = []
        current = weather_data.get("current", {})
        
        if not current:
            return ["Check local weather conditions before planning activities"]
        
        temp = current.get("temperature", 20)
        description = current.get("description", "").lower()
        
        # Temperature-based recommendations
        if 20 <= temp <= 30 and "clear" in description:
            recommendations.append("Perfect weather for outdoor sightseeing and walking tours")
            recommendations.append("Great time for photography and outdoor dining")
        
        elif temp > 35:
            recommendations.append("Visit air-conditioned museums and shopping centers")
            recommendations.append("Plan outdoor activities for early morning or evening")
            recommendations.append("Consider indoor attractions during midday")
        
        elif temp < 10:
            recommendations.append("Perfect weather for indoor cultural experiences")
            recommendations.append("Hot drinks and warm local cuisine recommended")
            recommendations.append("Check winter activity availability")
        
        # Weather condition recommendations
        if "rain" in description:
            recommendations.append("Great day for museums, galleries, and covered markets")
            recommendations.append("Carry umbrella and waterproof gear")
            recommendations.append("Check indoor entertainment options")
        
        elif "snow" in description:
            recommendations.append("Enjoy winter activities if available")
            recommendations.append("Be cautious on roads and walkways")
            recommendations.append("Check transportation schedules for delays")
        
        elif "clear" in description or "sunny" in description:
            recommendations.append("Excellent visibility for scenic viewpoints")
            recommendations.append("Perfect for outdoor photography")
            recommendations.append("Don't forget sunscreen and sunglasses")
        
        if not recommendations:
            recommendations.append("Plan activities according to current weather conditions")
        
        return recommendations
    
    def _empty_weather_result(self) -> Dict[str, Any]:
        """Return empty result for invalid requests"""
        return {
            "success": False,
            "error": "Invalid location provided",
            "fallback_advice": "Please provide a valid city name or coordinates"
        }
    
    async def get_weather_alerts(self, location: str) -> Dict[str, Any]:
        """Get weather alerts and warnings for a location"""
        try:
            # Get current weather with alerts focus
            weather = await self.get_weather(location, include_forecast=False)
            
            if weather.get("success"):
                return {
                    "success": True,
                    "location": weather.get("location"),
                    "alerts": weather.get("safety_alerts", []),
                    "current_conditions": weather.get("current", {}),
                    "recommendations": weather.get("tourist_recommendations", [])
                }
            else:
                return weather
                
        except Exception as e:
            return {
                "success": False,
                "error": f"Weather alerts unavailable: {str(e)}"
            }
    
    async def is_good_weather_for_activity(
        self,
        location: str,
        activity: str
    ) -> Dict[str, Any]:
        """Check if weather is suitable for specific activities"""
        activity_requirements = {
            "sightseeing": {"min_temp": 10, "max_temp": 35, "avoid": ["heavy rain", "storm"]},
            "hiking": {"min_temp": 5, "max_temp": 30, "avoid": ["rain", "storm", "snow"]},
            "beach": {"min_temp": 25, "max_temp": 40, "avoid": ["rain", "storm"]},
            "photography": {"min_temp": 0, "max_temp": 40, "avoid": ["heavy rain", "fog"]},
            "outdoor_dining": {"min_temp": 15, "max_temp": 35, "avoid": ["rain", "strong wind"]},
            "shopping": {"min_temp": -10, "max_temp": 50, "avoid": []},  # Indoor activity
            "museum": {"min_temp": -10, "max_temp": 50, "avoid": []}   # Indoor activity
        }
        
        requirements = activity_requirements.get(activity.lower(), activity_requirements["sightseeing"])
        weather = await self.get_weather(location, include_forecast=False)
        
        if not weather.get("success"):
            return weather
        
        current = weather.get("current", {})
        temp = current.get("temperature", 20)
        description = current.get("description", "").lower()
        
        # Check temperature range
        temp_suitable = requirements["min_temp"] <= temp <= requirements["max_temp"]
        
        # Check weather conditions
        weather_suitable = not any(avoid_condition in description for avoid_condition in requirements["avoid"])
        
        is_suitable = temp_suitable and weather_suitable
        
        return {
            "success": True,
            "location": weather.get("location"),
            "activity": activity,
            "is_suitable": is_suitable,
            "current_temperature": temp,
            "current_conditions": description,
            "suitability_reason": self._get_suitability_reason(
                is_suitable, temp_suitable, weather_suitable, temp, description, requirements
            )
        }
    
    def _get_suitability_reason(
        self,
        is_suitable: bool,
        temp_suitable: bool,
        weather_suitable: bool,
        temp: float,
        description: str,
        requirements: Dict[str, Any]
    ) -> str:
        """Generate reason for activity suitability"""
        if is_suitable:
            return f"Weather is suitable - {temp}°C with {description}"
        
        reasons = []
        if not temp_suitable:
            if temp < requirements["min_temp"]:
                reasons.append(f"too cold ({temp}°C)")
            else:
                reasons.append(f"too hot ({temp}°C)")
        
        if not weather_suitable:
            reasons.append(f"unsuitable conditions ({description})")
        
        return f"Not recommended: {', '.join(reasons)}"

# Factory function for tool usage
async def create_weather_tool():
    """Create and return weather tool instance"""
    return WeatherTool()