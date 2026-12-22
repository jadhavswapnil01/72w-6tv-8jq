import axios from 'axios';
import { API_BASE_URL } from '../utils/constants';

const axiosInstance = axios.create({
  baseURL: API_BASE_URL,
  timeout: 30000,
  headers: {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  },
  withCredentials: false, // Changed to false for local development
});

// Request interceptor - add auth token
axiosInstance.interceptors.request.use(
  (config) => {
    const token = localStorage.getItem('authority_token');
    if (token) {
      config.headers.Authorization = `Bearer ${token}`;
    }
    
    // Add ngrok bypass header (harmless when not behind ngrok; base URL may be relative "/api")
    config.headers['ngrok-skip-browser-warning'] = 'true';
    
    console.log('Request config:', {
      method: config.method,
      url: config.url,
    });
    
    return config;
  },
  (error) => {
    console.error('Request interceptor error:', error);
    return Promise.reject(error);
  }
);

// Response interceptor - handle errors
axiosInstance.interceptors.response.use(
  (response) => {
    console.log('Response received:', {
      status: response.status,
      url: response.config.url,
    });
    return response;
  },
  (error) => {
    console.error('Response error:', {
      message: error.message,
      status: error.response?.status,
      url: error.config?.url,
      data: error.response?.data,
    });
    
    if (error.response?.status === 401) {
      // Token expired or invalid
      localStorage.removeItem('authority_token');
      localStorage.removeItem('authority_info');
      window.location.href = '/login';
    }
    
    // Enhanced error message
    const message = error.response?.data?.detail || 
                    error.response?.data?.message || 
                    error.message || 
                    'An unknown error occurred';
    
    // The answer goes along: the sign-in page must know a refused password from an unreachable server.
    return Promise.reject(Object.assign(new Error(message), { response: error.response }));
  }
);

export default axiosInstance;