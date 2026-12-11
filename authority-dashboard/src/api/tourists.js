import axios from './axios';

export const touristsAPI = {
  // Get all tourists with filtering
  async getTourists(params = {}) {
    const response = await axios.get('/issuance/list', { params });
    return response.data;
  },

  // Get tourist status by token_id
  async getTouristStatus(tokenId) {
    const response = await axios.get(`/issuance/status/${tokenId}`);
    return response.data;
  },

  // Request access to tourist data (Break Glass)
  async requestDataAccess(data) {
    const response = await axios.post('/access/request', data);
    return response.data;
  },

  // Get access logs for a tourist
  async getAccessLogs(tokenId, params = {}) {
    const response = await axios.get(`/access/logs/${tokenId}`, { params });
    return response.data;
  },

  // Get tourist location samples
  async getLocationHistory(tokenId, params = {}) {
    const response = await axios.get(`/tracking/location/${tokenId}`, { params });
    return response.data;
  },

  async emergencyAccess(data) {
    const response = await axios.post('/access/emergency-access', data);
    return response.data;
  },

  async getProfilePhoto(touristId) {
    const response = await axios.get(`/auth/profile-photo/${touristId}`, {
      responseType: 'blob'
    });
    return response.data;
  }
};