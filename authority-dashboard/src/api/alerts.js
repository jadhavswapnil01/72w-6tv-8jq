import axios from './axios';

export const alertsAPI = {
  // Get all active alerts with enhanced filtering
  async getActiveAlerts(params = {}) {
    try {
      const response = await axios.get('/dashboard/active-alerts', { 
        params: {
          severity: params.severity,
          alert_type: params.alert_type,
          limit: params.limit || 50
        }
      });
      return response.data;
    } catch (error) {
      console.error('Failed to fetch active alerts:', error);
      throw error;
    }
  },

  // Get alert details by ID
  async getAlertById(alertId) {
    const response = await axios.get(`/alerts/${alertId}`);
    return response.data;
  },

  // Acknowledge an alert
  async acknowledgeAlert(alertId, data) {
    const response = await axios.post(`/alerts/${alertId}/acknowledge`, data);
    return response.data;
  },

  // Dispatch unit to alert
  async dispatchUnit(alertId, unitData) {
    const response = await axios.post(`/dashboard/alerts/${alertId}/dispatch`, unitData);
    return response.data;
  },

  // Get alert evidence
  async getAlertEvidence(alertId) {
    const response = await axios.get(`/alerts/${alertId}/evidence`);
    return response.data;
  },

  // Get live session info
  async getLiveSession(sessionId) {
    const response = await axios.get(`/tracking/live-session/${sessionId}`);
    return response.data;
  },

  // NEW: Mass Emergency Broadcast
  async broadcastEmergency(data) {
    // Expected data: { lat, lng, radius, type, message }
    const response = await axios.post('/alerts/broadcast', data);
    return response.data;
  }
};