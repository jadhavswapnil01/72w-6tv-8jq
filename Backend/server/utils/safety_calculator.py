# Backend/server/utils/safety_calculator.py
"""
Personal health score from where someone is (weather, air, altitude) and their health profile.

Data comes from Google (Weather, Air Quality, Elevation; the server key) and falls back to the older providers
(OpenWeather, WAQI, the public SRTM elevation set) when Google has no answer, then to neutral values. The score
formula below was tuned on the US EPA AQI scale and AQI sub-indices, so Google's Indian index (CPCB) and its
pollutant concentrations are turned into that scale before they reach it.
"""

import os
import logging
from typing import Dict, Any, Optional, Tuple
import httpx
import asyncio
logger = logging.getLogger(__name__)

# (low concentration, high concentration, low index, high index): US EPA breakpoints (PM2.5 from the 2024 revision).
_PM25 = [(0.0, 9.0, 0, 50), (9.1, 35.4, 51, 100), (35.5, 55.4, 101, 150), (55.5, 125.4, 151, 200),
         (125.5, 225.4, 201, 300), (225.5, 325.4, 301, 500)]
_PM10 = [(0, 54, 0, 50), (55, 154, 51, 100), (155, 254, 101, 150), (255, 354, 151, 200), (355, 424, 201, 300),
         (425, 604, 301, 500)]
_O3_PPB = [(0, 54, 0, 50), (55, 70, 51, 100), (71, 85, 101, 150), (86, 105, 151, 200), (106, 200, 201, 300)]
_NO2_PPB = [(0, 53, 0, 50), (54, 100, 51, 100), (101, 360, 101, 150), (361, 649, 151, 200), (650, 1249, 201, 300)]
# India's index (CPCB, 0-500) band by band onto the EPA scale the formula expects:
# good, satisfactory, moderate, poor, very poor, severe.
_CPCB_TO_EPA = [(0, 50, 0, 50), (51, 100, 51, 100), (101, 200, 101, 150), (201, 300, 151, 200),
                (301, 400, 201, 300), (401, 500, 301, 500)]
# Google's Universal AQI runs the other way (100 is clean air).
_UAQI_TO_EPA = [(80, 100, 50, 0), (60, 79, 100, 51), (40, 59, 150, 101), (20, 39, 200, 151), (0, 19, 300, 201)]


def _scale(value: Optional[float], table) -> Optional[float]:
    if value is None:
        return None
    v = float(value)
    for lo, hi, a, b in table:
        if lo <= v <= hi + 0.999:
            span = (hi - lo) or 1
            return round(a + (min(v, hi) - lo) * (b - a) / span, 1)
    last = table[-1]
    return float(max(last[2], last[3]) if v > last[1] else min(table[0][2], table[0][3]))


def epa_from_google(air: dict) -> Optional[float]:
    """The EPA-scale AQI for Google's answer, whichever index it came in."""
    code = str(air.get("code") or "")
    aqi = air.get("aqi")
    if aqi is None:
        return None
    if code.startswith("ind"):
        return _scale(aqi, _CPCB_TO_EPA)
    if code == "uaqi":
        return _scale(aqi, _UAQI_TO_EPA)
    return float(aqi)


def oxygen_equivalent(altitude_m: float) -> float:
    """Oxygen as a share of sea-level air at this height (barometric formula): 20.9 at sea level, about 16 at 2,240 m."""
    h = max(0.0, min(float(altitude_m), 8800.0))
    return round(20.9 * (1 - 2.25577e-5 * h) ** 5.25588, 2)


class SafetyScoreCalculator:
    def __init__(self):
        self.weather_api_key = os.getenv('WEATHER_API')
        self.air_api_key = os.getenv('AIR_API')
        self.client = httpx.AsyncClient(timeout=5)

    async def get_weather_data(self, lat: float, lon: float) -> Dict[str, Any]:
        """Weather now and for the next hours. Temperature stays in kelvin for the callers that expect it; the
        Google fields (feels_c, rain_pct, thunder_pct, vis_km, hours, ...) ride along."""
        try:
            from ..intel.chat import live
            w = await live.weather(lat, lon, hours=12)
        except Exception as e:  # noqa: BLE001
            logger.info(f"Google weather unavailable: {e}")
            w = None
        if w and (w.get("now") or {}).get("temp_c") is not None:
            now = w["now"]
            vis = now.get("vis_km")
            return {
                "temperature": now["temp_c"] + 273.15,
                "pressure": 1013,
                "humidity": now.get("humidity") if now.get("humidity") is not None else 60,
                "visibility": int(vis * 1000) if vis is not None else 10000,
                "feels_c": now.get("feels_c"), "text": now.get("text"), "icon": now.get("icon"),
                "kind": now.get("kind"), "rain_pct": now.get("rain_pct"), "thunder_pct": now.get("thunder_pct"),
                "uv": now.get("uv"), "wind_kmh": now.get("wind_kmh"), "day": now.get("day", True),
                "hours": w.get("hours") or [], "source": "google",
            }
        if self.weather_api_key:
            try:
                res = await self.client.get(
                    "https://api.openweathermap.org/data/2.5/weather",
                    params={"lat": lat, "lon": lon, "appid": self.weather_api_key}
                )
                data = res.json()
                return {
                    "temperature": data["main"]["temp"],
                    "pressure": data["main"]["pressure"],
                    "humidity": data["main"]["humidity"],
                    "visibility": data.get("visibility", 10000),
                    "feels_c": round(data["main"].get("feels_like", data["main"]["temp"]) - 273.15, 1),
                    "text": ((data.get("weather") or [{}])[0]).get("description"),
                    "hours": [], "source": "openweather",
                }
            except Exception as e:  # noqa: BLE001
                logger.error(f"Weather API failed: {e}")
        return {"temperature": 298, "pressure": 1013, "humidity": 60, "visibility": 10000, "hours": [],
                "source": None}

    async def get_altitude_o2(self, lat: float, lon: float) -> Tuple[float, float]:
        """Height above sea level (Google Elevation, else the public SRTM set) and the oxygen equivalent there.
        Heights do not change: each spot (about 100 m) is asked once a month."""
        from ..intel.common import cache

        async def fetch():
            from ..intel.geo import google
            key = google.server_key()
            if key:
                try:
                    r = await self.client.get("https://maps.googleapis.com/maps/api/elevation/json",
                                              params={"locations": f"{lat:.4f},{lon:.4f}", "key": key})
                    data = r.json()
                    if data.get("status") == "OK" and data.get("results"):
                        return round(float(data["results"][0]["elevation"]), 1)
                    logger.info("Google elevation: %s", data.get("status"))
                except Exception as e:  # noqa: BLE001
                    logger.info(f"Google elevation failed: {e}")
            try:
                r = await self.client.get("https://api.opentopodata.org/v1/srtm90m",
                                          params={"locations": f"{lat:.4f},{lon:.4f}"})
                data = r.json()
                if data.get("results") and data["results"][0].get("elevation") is not None:
                    return round(float(data["results"][0]["elevation"]), 1)
            except Exception as e:  # noqa: BLE001
                logger.error(f"Altitude API failed: {e}")
            return None

        altitude = await cache.cached(cache.key("elev", round(lat, 3), round(lon, 3)), 30 * 86400, fetch,
                                      keep=lambda v: v is not None)
        altitude = 100.0 if altitude is None else float(altitude)
        return altitude, oxygen_equivalent(altitude)

    async def get_air_quality(self, lat: float, lon: float) -> Dict[str, Any]:
        """Air quality on the EPA scale the formula uses (AQI and sub-indices), plus the local index as people
        know it (India: CPCB) for what the app shows."""
        try:
            from ..intel.chat import live
            g = await live.air(lat, lon)
        except Exception as e:  # noqa: BLE001
            logger.info(f"Google air quality unavailable: {e}")
            g = None
        epa = epa_from_google(g) if g else None
        if epa is not None:
            pol = g.get("pollutants") or {}
            return {
                "AQI": epa,
                "PM2.5": _scale(pol.get("pm25"), _PM25) if pol.get("pm25") is not None else min(epa, 500),
                "PM10": _scale(pol.get("pm10"), _PM10) if pol.get("pm10") is not None else 30,
                "O3": _scale(pol.get("o3"), _O3_PPB) if pol.get("o3") is not None else 50,
                "NO2": _scale(pol.get("no2"), _NO2_PPB) if pol.get("no2") is not None else 20,
                "aqi_local": g.get("aqi"), "aqi_index": g.get("index"), "aqi_category": g.get("category"),
                "aqi_dominant": g.get("dominant"), "aqi_advice": g.get("advice"),
                "aqi_sensitive_advice": g.get("sensitive_advice"), "aqi_heart_advice": g.get("heart_advice"),
                "source": "google",
            }
        if self.air_api_key:
            try:
                res = await self.client.get(
                    f"https://api.waqi.info/feed/geo:{lat};{lon}/",
                    params={'token': self.air_api_key}
                )
                data = res.json()
                if data.get("status") == "ok":
                    aqi_data = data["data"]
                    return {
                        "AQI": aqi_data.get("aqi", 50),
                        "PM2.5": aqi_data.get("iaqi", {}).get("pm25", {}).get("v", 15),
                        "PM10": aqi_data.get("iaqi", {}).get("pm10", {}).get("v", 30),
                        "O3": aqi_data.get("iaqi", {}).get("o3", {}).get("v", 50),
                        "NO2": aqi_data.get("iaqi", {}).get("no2", {}).get("v", 20),
                        "aqi_local": aqi_data.get("aqi"), "aqi_index": "AQI (US)", "source": "waqi",
                    }
            except Exception as e:  # noqa: BLE001
                logger.error(f"Air quality API failed: {e}")
        return {"AQI": 50, "PM2.5": 15, "PM10": 30, "O3": 50, "NO2": 20, "source": None}

    async def close(self):
        await self.client.aclose()

    
    async def calculate_safety_score(self, lat, lon, health_profile):
        weather, air_quality, (altitude, o2) = await asyncio.gather(
            self.get_weather_data(lat, lon),
            self.get_air_quality(lat, lon),
            self.get_altitude_o2(lat, lon)
        )

        loop = asyncio.get_running_loop()
        location_data = {
            **weather,
            **air_quality,
            "altitude": altitude,
            "O2": o2,
            **health_profile
        }

        score = await loop.run_in_executor(
            None,
            self._calculate_health_score_revised,
            location_data
        )


        category, emoji = self._get_score_category(score)
        
        return {
            "safety_score": score,
            "category": category,
            "emoji": emoji,
            "environmental_data": {
                "AQI": air_quality["AQI"],
                "PM2.5": air_quality["PM2.5"],
                "temperature_celsius": round(weather["temperature"] - 273.15, 1),
                "humidity": weather["humidity"],
                "altitude_m": round(altitude, 1),
                "oxygen_level": round(o2, 2),
                # What people read: the local index (India: CPCB) and the feel of the air.
                "aqi_local": air_quality.get("aqi_local"),
                "aqi_index": air_quality.get("aqi_index"),
                "aqi_category": air_quality.get("aqi_category"),
                "feels_like_celsius": weather.get("feels_c"),
                "conditions": weather.get("text"),
                "icon": weather.get("icon"),
            },
            "health_factors": {
                "respiratory_risk": self._assess_respiratory_risk(location_data),
                "cardiovascular_risk": self._assess_cardiovascular_risk(location_data),
                "overall_vulnerability": self._assess_vulnerability(location_data)
            }
        }
    
    def _calculate_health_score_revised(self, row: Dict) -> int:
        """
        Core safety score calculation algorithm
        Returns: Score from 0-100 (higher is safer)
        """
        score = 88.0
        
        RAW_MIN = -25.0
        RAW_MAX = 95.0
        
        # ===== POLLUTION IMPACT =====
        aqi = row.get('AQI', 50)
        pm25 = row.get('PM2.5', 15)
        o3 = row.get('O3', 50)
        no2 = row.get('NO2', 20)
        
        pm25_effect = -min(16, pm25 * 0.16)
        
        if aqi <= 50:
            aqi_effect = 0
        elif aqi <= 100:
            aqi_effect = -2.0
        elif aqi <= 150:
            aqi_effect = -5.0
        elif aqi <= 200:
            aqi_effect = -10.0
        elif aqi <= 300:
            aqi_effect = -15.0
        else:
            aqi_effect = -20.0
        
        o3_effect = -min(8, o3 * 0.08)
        no2_effect = -min(6, no2 * 0.06)
        
        high_pollutant_count = sum([
            1 if pm25 > 35 else 0,
            1 if o3 > 70 else 0,
            1 if no2 > 40 else 0,
            1 if row.get('PM10', 30) > 50 else 0
        ])
        synergy_penalty = -high_pollutant_count * 1.5
        
        pollution_penalty = pm25_effect + aqi_effect + o3_effect + no2_effect + synergy_penalty
        
        # Sensitivity multipliers
        sensitivity_multiplier = 1.0
        sensitivities = [
            ('pm25_sensitivity', 0.3),
            ('o3_sensitivity', 0.25),
            ('no2_sensitivity', 0.25),
            ('pollen_sensitivity', 0.2)
        ]
        for sens_key, weight in sensitivities:
            sens_value = row.get(sens_key, 0)
            if sens_value > 0:
                sensitivity_multiplier += sens_value * weight
        
        pollution_penalty *= sensitivity_multiplier
        
        if aqi < 150 and sensitivity_multiplier <= 1.0:
            pollution_penalty *= 0.5
        elif aqi < 150:
            pollution_penalty *= 0.7
        
        score += pollution_penalty
        
        # ===== HEALTH CONDITIONS =====
        conditions = {
            'asthma': row.get('asthma_severity', 0),
            'copd': row.get('copd', 0),
            'bronchitis': row.get('bronchitis', 0),
            'heart_disease': row.get('heart_disease', 0),
            'hypertension': row.get('hypertension', 0),
            'arrhythmia': row.get('arrhythmia', 0),
            'allergies': row.get('allergies', 0)
        }
        
        condition_weights = {
            'asthma': 4.5, 'copd': 5.5, 'bronchitis': 2.5,
            'heart_disease': 5.0, 'hypertension': 2.5,
            'arrhythmia': 3.0, 'allergies': 1.5
        }
        
        total_condition_penalty = sum(
            condition_weights[c] * v for c, v in conditions.items() if v > 0
        )
        
        interaction_penalty = 0
        respiratory_conditions = conditions['asthma'] + conditions['copd'] + conditions['bronchitis']
        if respiratory_conditions >= 2:
            interaction_penalty -= 3
        if (conditions['heart_disease'] > 0 or conditions['hypertension'] > 0) and respiratory_conditions > 0:
            interaction_penalty -= 2
        
        age = row.get('age', 40)
        if age < 25:
            age_factor = 0.8
        elif age < 75:
            age_factor = 1.4
        else:
            age_factor = 1.6
        
        condition_penalty = (total_condition_penalty + interaction_penalty) * age_factor
        score -= min(35, condition_penalty)
        
        # ===== LIFESTYLE FACTORS =====
        bmi = row.get('bmi', 22)
        if bmi < 16:
            bmi_penalty = -7
        elif bmi < 18.5:
            bmi_penalty = -3
        elif bmi <= 25:
            bmi_penalty = 0
        elif bmi <= 40:
            bmi_penalty = -8
        else:
            bmi_penalty = -10
        
        smoking = row.get('smoking_status', 0)
        if smoking == 1:
            smoking_penalty = -1
        elif smoking == 3:
            smoking_penalty = -7
        else:
            smoking_penalty = 0
        
        if smoking > 0 and aqi > 150:
            smoking_penalty *= 1.3
        if smoking > 0 and respiratory_conditions > 0:
            smoking_penalty -= 2
        
        fitness = row.get('fitness_level', 3)
        if fitness == 1:
            fitness_bonus = -4
        elif fitness == 4:
            fitness_bonus = 4
        else:
            fitness_bonus = 6
        
        if fitness >= 4:
            bmi_penalty = bmi_penalty * 0.7
        
        score += bmi_penalty + smoking_penalty + fitness_bonus
        
        # ===== PROTECTIVE FACTORS =====
        protective_bonus = 0
        adherence = row.get('medication_adherence_percent', 0)
        
        if total_condition_penalty > 0:
            if adherence >= 95:
                protective_bonus += 8
            elif adherence >= 85:
                protective_bonus += 5
        
        if 18.5 <= bmi <= 25:
            protective_bonus += 3
        
        if age < 30 and total_condition_penalty == 0 and smoking == 0:
            protective_bonus += 6
        
        score += min(20, protective_bonus)
        
        # ===== ENVIRONMENTAL STRESS =====
        altitude = row.get('altitude', 100)
        if altitude > 1500:
            o2_deficit = max(0, 20.9 - row.get('O2', 20.9))
            altitude_stress = min(6, (altitude - 1500) / 1000 * 4 + o2_deficit * 8)
            score -= altitude_stress
        
        # Vulnerable population check
        if age > 60 and smoking > 1 and total_condition_penalty > 5 and aqi > 150:
            score -= 3
        if respiratory_conditions > 0 and pm25 > 50 and aqi > 150:
            score -= min(2, pm25 / 50)
        
        # ===== NORMALIZATION =====
        raw_score_capped = max(RAW_MIN, min(RAW_MAX, score))
        normalized_score = (raw_score_capped - RAW_MIN) / (RAW_MAX - RAW_MIN)
        final_score = normalized_score * 100
        final_score = max(0, min(100, final_score))
        
        return int(round(final_score))
    
    def _get_score_category(self, score: int) -> Tuple[str, str]:
        """The category word; the second value stays for old callers and is empty (the app draws no emoji)."""
        if score >= 95:
            return "Excellent", ""
        elif score >= 85:
            return "Good", ""
        elif score >= 70:
            return "Moderate", ""
        elif score >= 50:
            return "Poor", ""
        else:
            return "Hazardous", ""
    
    def _assess_respiratory_risk(self, data: Dict) -> str:
        """Assess respiratory health risk"""
        respiratory = data.get('asthma_severity', 0) + data.get('copd', 0) + data.get('bronchitis', 0)
        aqi = data.get('AQI', 50)
        
        if respiratory >= 4 and aqi > 150:
            return "High Risk"
        elif respiratory >= 2 or aqi > 100:
            return "Moderate Risk"
        return "Low Risk"
    
    def _assess_cardiovascular_risk(self, data: Dict) -> str:
        """Assess cardiovascular risk"""
        cardio = data.get('heart_disease', 0) + data.get('hypertension', 0)
        altitude = data.get('altitude', 100)
        
        if cardio >= 2 and altitude > 2000:
            return "High Risk"
        elif cardio >= 1 or altitude > 1500:
            return "Moderate Risk"
        return "Low Risk"
    
    def _assess_vulnerability(self, data: Dict) -> str:
        """Overall vulnerability assessment"""
        age = data.get('age', 30)
        conditions = sum([
            data.get('asthma_severity', 0),
            data.get('copd', 0),
            data.get('heart_disease', 0),
            data.get('hypertension', 0)
        ])
        
        if (age > 65 or conditions >= 4):
            return "High Vulnerability"
        elif (age > 50 or conditions >= 2):
            return "Moderate Vulnerability"
        return "Low Vulnerability"
    

# Global instance
safety_calculator = SafetyScoreCalculator()