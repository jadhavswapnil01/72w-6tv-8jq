// authority-dashboard/src/api/authorityAlerts.js
// NEW FILE: API client for authority alerts

import axios from './axios';

export const authorityAlertsAPI = {
  /**
   * Submit a news item for AI analysis and automatic alert creation
   * @param {Object} data - News data
   * @param {string} data.news_text - News headline or description
   * @param {string} data.city - City name
   * @param {string} data.category - Alert category (optional)
   * @param {string} data.source_url - Source URL (optional)
   */
  async submitNews(data) {
    try {
      const response = await axios.post('/authority-alerts/submit-news', {
        news_text: data.news_text,
        city: data.city?.toLowerCase() || '',  // ✅ NORMALIZE
        category: data.category || 'news_alert',
        source_url: data.source_url
      });
      
      console.log('News submitted successfully:', {
        alert_id: response.data.alert_id,
        severity: response.data.severity,
        city: response.data.city
      });
      
      return response.data;
    } catch (error) {
      console.error('Failed to submit news:', error.response?.data || error.message);
      const errorMsg = error.response?.data?.detail || error.message || 'News submission failed';
      throw new Error(errorMsg);
    }
  },

  /**
   * Create a manual alert with full details
   * @param {Object} data - Alert data
   */
    async createManualAlert(data) {
    try {
      const response = await axios.post('/authority-alerts/create-manual', {
        title: data.title,
        description: data.description,
        city: data.city?.toLowerCase() || '',  // ✅ NORMALIZE
        lat: data.lat,
        lng: data.lng,
        radius: data.radius || 100,
        severity: data.severity || 'MEDIUM',
        alert_type: data.alert_type || 'MANUAL',
        expires_hours: data.expires_hours || 24,
        affected_areas: data.affected_areas || []
      });
      
      console.log('Manual alert created:', {
        alert_id: response.data.alert_id,
        city: response.data.city
      });
      
      return response.data;
    } catch (error) {
      console.error('Failed to create manual alert:', error.response?.data || error.message);
      const errorMsg = error.response?.data?.detail || error.message || 'Alert creation failed';
      throw new Error(errorMsg);
    }
  },

  /**
   * Get alerts for a specific city
   * @param {string} city - City name
   * @param {boolean} includeExpired - Include expired alerts
   * @param {number} limit - Maximum number of alerts
   */
    async getAlertsByCity(city, includeExpired = false, limit = 50) {
    try {
      const response = await axios.get(`/authority-alerts/by-city/${city.toLowerCase()}`, {  // ✅ NORMALIZE
        params: { include_expired: includeExpired, limit }
      });
      
      console.log(`Fetched ${response.data.total} alerts for city: ${city.toLowerCase()}`);
      return response.data;
    } catch (error) {
      console.error(`Failed to fetch alerts for ${city}:`, error.response?.data || error.message);
      const errorMsg = error.response?.data?.detail || error.message || 'Failed to fetch alerts';
      throw new Error(errorMsg);
    }
  }
,

  /**
   * Get all active alerts with optional filtering
   * @param {Object} params - Filter parameters
   */
  async getActiveAlerts(params = {}) {
    try {
      // ✅ NORMALIZE CITIES if provided
      const requestParams = {
        severity: params.severity,
        limit: params.limit || 100
      };
      
      if (params.cities) {
        const cities = Array.isArray(params.cities) 
          ? params.cities.map(c => c.toLowerCase()).join(',')
          : params.cities.toLowerCase();
        requestParams.cities = cities;
      }
      
      const response = await axios.get('/authority-alerts/active', {
        params: requestParams
      });
      
      console.log(`Fetched ${response.data.total} active alerts`);
      return response.data;
    } catch (error) {
      console.error('Failed to fetch active alerts:', error.response?.data || error.message);
      const errorMsg = error.response?.data?.detail || error.message || 'Failed to fetch alerts';
      throw new Error(errorMsg);
    }
  },
  /**
   * Delete an alert
   * @param {number} alertId - Alert ID
   */
  async deleteAlert(alertId) {
    try {
      const response = await axios.delete(`/authority-alerts/${alertId}`);
      return response.data;
    } catch (error) {
      console.error(`Failed to delete alert ${alertId}:`, error);
      throw error;
    }
  }
};