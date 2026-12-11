// REPLACE analyticsAPI in src/api/analytics.js

import axios from './axios';

export const analyticsAPI = {
  // Get system statistics
  async getSystemStats() {
    const response = await axios.get('/stats');
    return response.data;
  },

  // Get dashboard overview (authorities)
  async getDashboardOverview() {
    const response = await axios.get('/dashboard/overview');
    return response.data;
  },

  // Get issuance statistics
  async getIssuanceStats() {
    const response = await axios.get('/issuance/stats');
    return response.data;
  },

  // Get heatmap data (aggregated location data)
  async getHeatmapData(params = {}) {
    const response = await axios.get('/dashboard/heatmap-data', { params });
    return response.data;
  },

  // Get safety trends
  async getSafetyTrends(params = {}) {
    const response = await axios.get('/analytics/trends', { params });
    return response.data;
  },

  // Get alert statistics
  async getAlertStats(timeframe = '24h') {
    const response = await axios.get('/analytics/alerts', {
      params: { timeframe }
    });
    return response.data;
  }
};