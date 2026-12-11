import { create } from 'zustand';
import { authAPI } from '../api/auth';

export const useAuthStore = create((set, get) => ({
  authority: null,
  token: null,
  isAuthenticated: false,
  isLoading: false,
  error: null,

  initialize: async () => {
    try {
      const token = localStorage.getItem('authority_token');
      const authorityInfo = localStorage.getItem('authority_info');
      
      if (token && authorityInfo) {
        set({
          token,
          authority: JSON.parse(authorityInfo),
          isAuthenticated: true,
          error: null
        });
      } else {
        // MVP: No token found, trigger auto-login immediately
        console.log('No session found. Triggering MVP Auto-login...');
        await get().login();
      }
    } catch (error) {
      console.error('Failed to initialize auth:', error);
      localStorage.removeItem('authority_token');
      localStorage.removeItem('authority_info');
      set({ isAuthenticated: false });
    }
  },

  // Login with wallet
  login: async () => {
    set({ isLoading: true, error: null });
    
    try {
      console.log('Starting wallet login...');
      const response = await authAPI.loginWithWallet();
      
      console.log('Login response:', response);
      
      // Store in localStorage
      localStorage.setItem('authority_token', response.access_token);
      localStorage.setItem('authority_info', JSON.stringify(response.authority_info));
      
      set({
        token: response.access_token,
        authority: response.authority_info,
        isAuthenticated: true,
        isLoading: false,
        error: null
      });
      
      console.log('Login successful');
    } catch (error) {
      console.error('Login failed:', error);
      
      let errorMessage = 'Login failed. Please try again.';
      
      if (error.response?.status === 403) {
        errorMessage = 'Access denied. Your wallet address is not registered as an authority or your account is inactive.';
      } else if (error.response?.status === 400) {
        errorMessage = error.response.data?.detail || 'Invalid login request. Please check your message format.';
      } else if (error.message) {
        errorMessage = error.message;
      }
      
      set({ 
        error: errorMessage, 
        isLoading: false,
        isAuthenticated: false,
        token: null,
        authority: null
      });
      
      throw new Error(errorMessage);
    }
  },

  // Logout
  logout: () => {
    authAPI.logout();
    set({
      authority: null,
      token: null,
      isAuthenticated: false,
      error: null
    });
    console.log('Logged out');
  },

  // Clear error
  clearError: () => set({ error: null })
}));