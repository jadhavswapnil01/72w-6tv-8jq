import { useEffect, useRef, useState } from 'react';
import { API_BASE_URL } from '../utils/constants';

/**
 * Custom React hook for managing SSE connections
 * 
 * @param {string} url - SSE endpoint URL
 * @param {object} options - Configuration options
 * @returns {object} - { isConnected, error, lastEvent }
 */
export const useSSE = (url, options = {}) => {
  const {
    authToken,
    onEvent,
    onError,
    autoReconnect = true,
    reconnectDelay = 5000,
    enabled = true,
  } = options;

  const [isConnected, setIsConnected] = useState(false);
  const [error, setError] = useState(null);
  const [lastEvent, setLastEvent] = useState(null);
  
  const eventSourceRef = useRef(null);
  const reconnectTimeoutRef = useRef(null);

  useEffect(() => {
    // 1. Basic validation - don't connect if disabled or missing data
    if (!enabled || !url || !authToken) return;

    let reconnectAttempts = 0;
    const maxReconnectAttempts = 10;

    const connect = async () => {
      try {
        console.log('🔌 Connecting to SSE:', url);
        
        // Second arg lets a relative base (e.g. "/api") resolve against the current origin
        const connectionUrl = new URL(`${API_BASE_URL}/stream/dashboard`, window.location.origin);
        connectionUrl.searchParams.append('token', authToken);
        connectionUrl.searchParams.append('ngrok-skip-browser-warning', 'true');

        const eventSource = new EventSource(connectionUrl.toString());

        eventSourceRef.current = eventSource;

        eventSource.onopen = () => {
          console.log('✅ SSE Connected');
          setIsConnected(true);
          setError(null);
          reconnectAttempts = 0;
        };

        // Handle different event types
        eventSource.addEventListener('connected', (e) => {
          console.log('🔗 Connection established:', JSON.parse(e.data));
        });

        eventSource.addEventListener('new_alert', (e) => {
          const alert = JSON.parse(e.data);
          console.log('🚨 New Alert:', alert);
          setLastEvent({ type: 'new_alert', data: alert });
          onEvent?.('new_alert', alert);
        });

        eventSource.addEventListener('sos_triggered', (e) => {
          const sos = JSON.parse(e.data);
          console.log('🆘 SOS Triggered:', sos);
          setLastEvent({ type: 'sos_triggered', data: sos });
          onEvent?.('sos_triggered', sos);
        });

        eventSource.addEventListener('new_geofence', (e) => {
          const geofence = JSON.parse(e.data);
          console.log('📍 New Geofence:', geofence);
          setLastEvent({ type: 'new_geofence', data: geofence });
          onEvent?.('new_geofence', geofence);
        });

        eventSource.addEventListener('alert_updated', (e) => {
          const update = JSON.parse(e.data);
          console.log('🔄 Alert Updated:', update);
          setLastEvent({ type: 'alert_updated', data: update });
          onEvent?.('alert_updated', update);
        });

        eventSource.addEventListener('authority_alert_created', (e) => {
          const alert = JSON.parse(e.data);
          console.log('👮 Authority Alert:', alert);
          setLastEvent({ type: 'authority_alert_created', data: alert });
          onEvent?.('authority_alert_created', alert);
        });

        eventSource.addEventListener('ping', (e) => {
          // Keepalive ping - ignore
        });

        // Error handling
 eventSource.onerror = (err) => {
          console.error('❌ SSE Error:', err);
          setIsConnected(false);
          eventSource.close();

          const errorMessage = 'SSE connection failed';
          setError(errorMessage);
          onError?.(errorMessage);

          if (autoReconnect && reconnectAttempts < maxReconnectAttempts) {
            reconnectAttempts++;
            // Exponential backoff for reconnect (5s, 10s, 15s...)
            const delay = reconnectDelay * Math.min(reconnectAttempts, 5);
            console.log(`🔄 Reconnecting in ${delay}ms (attempt ${reconnectAttempts})`);
            reconnectTimeoutRef.current = setTimeout(connect, delay);
          }
        };

      } catch (err) {
        console.error('❌ Failed to create EventSource:', err);
        setError(err.message);
      }
    };

    connect();

    // Cleanup
    return () => {
      if (reconnectTimeoutRef.current) clearTimeout(reconnectTimeoutRef.current);
      if (eventSourceRef.current) {
        console.log('🔌 Disconnecting SSE');
        eventSourceRef.current.close();
      }
      setIsConnected(false);
    };
  }, [url, authToken, enabled]); // Only re-run if these change

  return { isConnected, error, lastEvent };
};