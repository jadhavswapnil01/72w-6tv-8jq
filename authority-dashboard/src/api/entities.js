import axios from './axios';

export const entitiesAPI = {
  // Get all entities
  async getEntities(params = {}) {
    const response = await axios.get('/entities', { params });
    return response.data;
  },

  // Get nearby entities
  async getNearbyEntities(lat, lon, params = {}) {
    const response = await axios.get('/entities/nearby', {
      params: { lat, lon, ...params }
    });
    return response.data;
  },

  // Get entity details
  async getEntityDetails(entityId) {
    const response = await axios.get(`/entities/${entityId}`);
    return response.data;
  }
};