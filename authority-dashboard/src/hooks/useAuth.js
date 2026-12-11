// src/hooks/useAuth.js
import { useEffect } from 'react';
import { useAuthStore } from '../store/authStore';

export const useAuth = () => {
  const { 
    authority, 
    isAuthenticated, 
    isLoading, 
    error, 
    initialize, 
    login, 
    logout, 
    clearError 
  } = useAuthStore();

  useEffect(() => {
    // Initialize auth state from localStorage on mount
    const initializeAuth = async () => {
      console.log('[useAuth] Initializing auth state...');
      initialize();
    };
    
    initializeAuth();
  }, [initialize]);

  // Debug logging
  useEffect(() => {
    console.log('[useAuth] State:', {
      isAuthenticated,
      hasAuthority: !!authority,
      isLoading
    });
  }, [isAuthenticated, authority, isLoading]);

  return {
    authority,
    isAuthenticated,
    isLoading,
    error,
    login,
    logout,
    clearError
  };
};