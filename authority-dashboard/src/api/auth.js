import axios from './axios';
import { ethers } from 'ethers';


export const authAPI = {
  async loginWithWallet() {
    try {
      console.log('[FRONTEND] MVP Mode: Bypassing wallet and auto-logging in...');
      
      // Send dummy data to satisfy Pydantic model requirements on backend
      const response = await axios.post('/auth/authority/login', {
        signer_address: "0x0000000000000000000000000000000000000000",
        message: "MVP_AUTO_LOGIN",
        signature: "0x00"
      });
      
      return response.data;
    } catch (error) {
      console.error('[FRONTEND] Auto-login error:', error);
      if (error.response) {
        throw new Error(error.response.data?.detail || 'Server error');
      }
      throw error;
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