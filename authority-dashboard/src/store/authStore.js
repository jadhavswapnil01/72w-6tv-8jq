import { create } from 'zustand';
import { authAPI } from '../api/auth';

export const useAuthStore = create((set) => ({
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
      }
    } catch (error) {
      console.error('Failed to initialize auth:', error);
      localStorage.removeItem('authority_token');
      localStorage.removeItem('authority_info');
      set({ isAuthenticated: false });
    }
  },

  login: async (password) => {
    set({ isLoading: true, error: null });
    try {
      const response = await authAPI.login(password);
      localStorage.setItem('authority_token', response.access_token);
      localStorage.setItem('authority_info', JSON.stringify(response.authority_info));
      set({
        token: response.access_token,
        authority: response.authority_info,
        isAuthenticated: true,
        isLoading: false,
        error: null
      });
    } catch (error) {
      set({ error: error.message, isLoading: false, isAuthenticated: false, token: null, authority: null });
      throw error;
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