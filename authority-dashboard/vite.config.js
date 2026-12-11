import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// Single-domain setup: the dashboard is served at "/" and the FastAPI backend
// (localhost:8000) is reverse-proxied under "/api". Expose port 3000 through
// ngrok and both the dashboard and the mobile-app API live on one domain:
//   https://<domain>/          -> authority dashboard
//   https://<domain>/api/...   -> backend (the "/api" prefix is stripped)
const BACKEND_TARGET = process.env.BACKEND_URL || 'http://localhost:8000'

const backendProxy = {
  '/api': {
    target: BACKEND_TARGET,
    changeOrigin: true,
    ws: true, // live-tracking WebSocket
    rewrite: (path) => path.replace(/^\/api/, ''),
  },
}

const ngrokHosts = ['.ngrok-free.app', '.ngrok-free.dev', '.ngrok.app', '.ngrok.dev', '.ngrok.io']

export default defineConfig({
  plugins: [react()],

  server: {
    host: '0.0.0.0',
    port: 3000,
    allowedHosts: ngrokHosts,
    proxy: backendProxy,
  },

  preview: {
    host: '0.0.0.0',
    port: 3000,
    strictPort: true,
    allowedHosts: ngrokHosts,
    proxy: backendProxy,
  },

  define: {
    'process.env': {}
  }
})
