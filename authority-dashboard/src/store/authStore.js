import { create } from 'zustand';
import { authAPI } from '../api/auth';

// Read before the first page is drawn: a reload must not look like being signed out.
const kept = () => {
  try {
    const token = localStorage.getItem('authority_token');
    const authority = JSON.parse(localStorage.getItem('authority_info'));
    if (token && authority) return { authority, token, isAuthenticated: true };
  } catch {
    localStorage.removeItem('authority_token');
    localStorage.removeItem('authority_info');
  }
  return { authority: null, token: null, isAuthenticated: false };
};

export const useAuthStore = create((set) => ({
  ...kept(),
  isLoading: false,
  error: null,

  initialize: () => set(kept()),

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