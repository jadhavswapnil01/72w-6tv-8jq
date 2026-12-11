// authority-dashboard/src/api/geofencing.js
/**
 * Geofencing API Client
 * Interfaces with backend geofencing endpoints for:
 * - Manual geofence creation
 * - AI-powered news analysis
 * - Geofence querying and management
 * - City-based auto-scraping configuration
 */

import axios from './axios';

export const geofencingAPI = {
  /**
   * Analyze news text and automatically create a geofence
   * Backend: POST /geofencing/analyze-news
   * Uses BERT + LLM to predict severity and radius
   * 
   * @param {Object} data - News analysis request
   * @param {string} data.news_text - News headline/description (10-1000 chars)
   * @param {string} data.city - City where incident occurred (optional)
   * @param {string} data.category - Category (default: 'news_alert')
   * @returns {Promise<Object>} Created geofence with AI reasoning
   */
    async analyzeNews(data) {
    try {
      const response = await axios.post('/geofencing/analyze-news', {
        news_text: data.news_text,
        city: data.city?.toLowerCase() || 'unknown',  // ✅ NORMALIZE
        category: data.category || 'news_alert',
        lat: data.lat, 
        lng: data.lng
      });
      
      console.log('News analyzed successfully:', {
        severity: response.data.severity_score,
        radius: response.data.radius,
        reasoning: response.data.reasoning,
        city: response.data.city
      });
      
      return response.data;
    } catch (error) {
      console.error('Failed to analyze news:', error.response?.data || error.message);
      const errorMsg = error.response?.data?.detail || error.message || 'News analysis failed';
      throw new Error(errorMsg);
    }
  },

  /**
   * Create a manual geofence with full control
   * Backend: POST /geofencing/create-manual
   * No AI analysis - direct input of all parameters
   * 
   * @param {Object} data - Geofence creation data
   * @param {string} data.title - Geofence title (required, 1-500 chars)
   * @param {string} data.description - Description (optional)
   * @param {number} data.lat - Latitude (-90 to 90)
   * @param {number} data.lng - Longitude (-180 to 180)
   * @param {number} data.radius - Radius in meters (50-10000)
   * @param {number} data.severity_score - Severity (0.0-1.0)
   * @param {string} data.risk_level - 'LOW', 'MEDIUM', or 'CRITICAL'
   * @param {string} data.city - City name (optional)
   * @param {string} data.category - Category (default: 'manual')
   * @param {number} data.expires_hours - Expiry time (1-720 hours, default: 24)
   * @param {string} data.reasoning - Why this geofence was created (optional)
   * @returns {Promise<Object>} Created geofence details
   */
  async createManualGeofence(data) {
    try {
      // Validate required fields
      if (!data.title || !data.lat || !data.lng) {
        throw new Error('Missing required fields: title, lat, lng');
      }

      // ✅ NORMALIZE CITY NAME
      const city = data.city?.toLowerCase() || '';

      // ✅ OPTIONAL RADIUS: Only send radius if provided
      const payload = {
        title: data.title,
        description: data.description || null,
        lat: parseFloat(data.lat),
        lng: parseFloat(data.lng),
        city: city,
        category: data.category || 'manual',
        expires_hours: parseInt(data.expires_hours || 24),
        reasoning: data.reasoning || 'Manually created geofence'
      };

      // Only include radius/severity/risk_level if manually specified
      if (data.radius !== undefined && data.radius !== null) {
        payload.radius = parseInt(data.radius);
        payload.severity_score = parseFloat(data.severity_score || 0.5);
        payload.risk_level = data.risk_level || 'MEDIUM';
      } else {
        // Auto-generate - backend will use AI
        console.log('Auto-generating radius using AI...');
      }

      const response = await axios.post('/geofencing/create-manual', payload);

      console.log('Manual geofence created:', response.data.id, 
        `(auto-radius: ${!data.radius}, city: ${city})`);
      
      return response.data;
    } catch (error) {
      console.error('Failed to create manual geofence:', error.response?.data || error.message);
      const errorMsg = error.response?.data?.detail || error.message || 'Geofence creation failed';
      throw new Error(errorMsg);
    }
  },

  /**
   * Get geofences for specific cities
   * Backend: GET /geofencing/by-cities
   * 
   * @param {string|string[]} cities - City name(s) - comma-separated string or array
   * @param {boolean} includeExpired - Include expired geofences (default: false)
   * @returns {Promise<Array>} List of geofences
   */
  async getGeofencesByCities(cities, includeExpired = false) {
    try {
      // ✅ NORMALIZE CITY NAMES
      const cityString = Array.isArray(cities) 
        ? cities.map(c => c.toLowerCase()).join(',') 
        : cities.toLowerCase();

      const response = await axios.get('/geofencing/by-cities', {
        params: {
          cities: cityString,
          include_expired: includeExpired
        }
      });

      console.log(`Fetched ${response.data.length || 0} geofences for cities: ${cityString}`);
      return response.data;
    } catch (error) {
      console.error('Failed to fetch geofences by cities:', error.response?.data || error.message);
      // Return empty array on error instead of throwing
      return [];
    }
  },

  /**
   * Get nearby geofences using Haversine distance
   * Backend: GET /geofencing/nearby
   * 
   * @param {number} lat - Latitude
   * @param {number} lon - Longitude (note: backend uses 'lon', not 'lng')
   * @param {number} radiusKm - Search radius in kilometers (default: 10)
   * @returns {Promise<Object>} Nearby geofences with distances
   */
  async getNearbyGeofences(lat, lon, radiusKm = 10) {
    try {
      const response = await axios.get('/geofencing/nearby', {
        params: {
          lat: parseFloat(lat),
          lon: parseFloat(lon), // Backend uses 'lon' not 'lng'
          radius_km: parseFloat(radiusKm)
        }
      });

      console.log(`Found ${response.data.count} geofences within ${radiusKm}km`);
      return response.data;
    } catch (error) {
      console.error('Failed to fetch nearby geofences:', error.response?.data || error.message);
      return { success: false, count: 0, geofences: [] };
    }
  },

  /**
   * Enable/disable cities for automatic news scraping
   * Backend: POST /geofencing/enable-cities
   * Cities will be scraped hourly for incident news
   * 
   * @param {string[]} cities - Array of city names (1-50 cities)
   * @param {boolean} enabled - Enable or disable (default: true)
   * @returns {Promise<Object>} Updated cities list
   */
  async enableCities(cities, enabled = true) {
    try {
      if (!Array.isArray(cities) || cities.length === 0) {
        throw new Error('cities must be a non-empty array');
      }

      if (cities.length > 50) {
        throw new Error('Maximum 50 cities allowed');
      }

      const response = await axios.post('/geofencing/enable-cities', {
        cities: cities.map(c => c.toLowerCase().trim()),
        enabled: enabled
      });

      console.log(`${enabled ? 'Enabled' : 'Disabled'} scraping for ${response.data.cities.length} cities`);
      return response.data;
    } catch (error) {
      console.error('Failed to enable cities:', error.response?.data || error.message);
      throw new Error(error.response?.data?.detail || error.message);
    }
  },

  /**
   * Manually trigger news scraping for all active cities
   * Backend: POST /geofencing/trigger-scrape
   * Runs in background - creates geofences automatically
   * 
   * @returns {Promise<Object>} Scrape status message
   */
  async triggerScrape() {
    try {
      const response = await axios.post('/geofencing/trigger-scrape');
      
      console.log('News scraping triggered:', response.data.message);
      return response.data;
    } catch (error) {
      console.error('Failed to trigger scrape:', error.response?.data || error.message);
      throw new Error(error.response?.data?.detail || 'Failed to trigger news scraping');
    }
  },

  /**
   * Get scraper status for all configured cities
   * Backend: GET /geofencing/scraper-status
   * 
   * @returns {Promise<Object>} Scraper configuration and status
   */
  async getScraperStatus() {
    try {
      const response = await axios.get('/geofencing/scraper-status');
      
      console.log(`Scraper status: ${response.data.active_cities}/${response.data.total_cities} active`);
      return response.data;
    } catch (error) {
      console.error('Failed to get scraper status:', error.response?.data || error.message);
      return { success: false, total_cities: 0, active_cities: 0, cities: [] };
    }
  },

  /**
   * Utility: Convert risk level to severity score
   * Helper for manual geofence creation
   * 
   * @param {string} riskLevel - 'LOW', 'MEDIUM', 'HIGH', or 'CRITICAL'
   * @returns {number} Severity score (0.0-1.0)
   */
  riskLevelToScore(riskLevel) {
    const mapping = {
      'LOW': 0.3,
      'MEDIUM': 0.5,
      'HIGH': 0.7,
      'CRITICAL': 0.9
    };
    return mapping[riskLevel.toUpperCase()] || 0.5;
  },

  /**
   * Utility: Convert severity score to risk level
   * Helper for news analysis results
   * 
   * @param {number} score - Severity score (0.0-1.0)
   * @returns {string} Risk level
   */
  scoreToRiskLevel(score) {
    if (score >= 0.8) return 'CRITICAL';
    if (score >= 0.6) return 'HIGH';
    if (score >= 0.4) return 'MEDIUM';
    return 'LOW';
  },

  /**
   * Utility: Get color for risk level (for UI)
   * 
   * @param {string} riskLevel - Risk level
   * @returns {string} Hex color code
   */
  getRiskLevelColor(riskLevel) {
    const colors = {
      'LOW': '#10b981',      // Green
      'MEDIUM': '#f59e0b',   // Amber
      'HIGH': '#f97316',     // Orange
      'CRITICAL': '#ef4444'  // Red
    };
    return colors[riskLevel.toUpperCase()] || '#6b7280';
  }
};

export default geofencingAPI;