import axios from './axios';

export const authAPI = {
  // On the owner's own computer the server lets the dashboard in without a password; a real server asks for the
  // desk password (DESK_PASSWORD in the server settings) and answers 403 until it is right.
  async login(password) {
    try {
      const response = await axios.post('/auth/authority/login', { password: password || null });
      return response.data;
    } catch (error) {
      const failed = new Error(error.response?.data?.detail || 'Cannot reach the server. Check the connection.');
      failed.needsPassword = error.response?.status === 403;
      throw failed;
    }
  },

  // Logout
  logout() {
    localStorage.removeItem('authority_token');
    localStorage.removeItem('authority_info');
  },

  // Get current authority info
  getCurrentAuthority() {
    const info = localStorage.getItem('authority_info');
    return info ? JSON.parse(info) : null;
  },

  // Check if authenticated
  isAuthenticated() {
    return !!localStorage.getItem('authority_token');
  }
};