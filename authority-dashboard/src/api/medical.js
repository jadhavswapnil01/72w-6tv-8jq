import axios from './axios';

export const medicalAPI = {
  // Authority emergency access to fetch records
  async authorityEmergencyAccess(data) {
    const response = await axios.post('/medical/authority-emergency-access', data);
    return response.data;
  },

  // Get full analysis for a specific record using the temp token
  async getRecordAnalysis(fileHash, token) {
    const response = await axios.get(`/medical/record-analysis/${fileHash}/${token}`);
    return response.data;
  }
};