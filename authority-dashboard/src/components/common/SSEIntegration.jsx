import { useEffect, useCallback, useRef } from 'react';
import { useNavigate } from 'react-router-dom';
import { useSSE } from '../../hooks/useSSE';
import { useAlertsStore } from '../../store/alertsStore';
import { useMapStore } from '../../store/mapStore';
import { useAuthStore } from '../../store/authStore';

export const SSEIntegration = () => {
  const navigate = useNavigate();

  // ===== Refs =====
  const lastNavRef = useRef(0);

  // ===== Auth state =====
  const { token, isAuthenticated, hasAuthority, isLoading } =
    useAuthStore((state) => ({
      token: state.token,
      isAuthenticated: state.isAuthenticated,
      hasAuthority: state.hasAuthority,
      isLoading: state.isLoading,
    }));

  const sseEnabled = isAuthenticated && hasAuthority && !isLoading;

  // ===== Stores =====
  const addAlert = useAlertsStore((state) => state.addAlert);
  const updateAlert = useAlertsStore((state) => state.updateAlert);
  const setCenter = useMapStore((state) => state.setCenter);

  // ===== Safe navigation helper =====
  const safeNavigateToMap = useCallback(
    (state) => {
      const now = Date.now();
      if (now - lastNavRef.current < 1000) return; // 1s debounce
      lastNavRef.current = now;
      navigate('/map', { state });
    },
    [navigate]
  );

  // ===== SSE Event handler =====
  const handleSSEEvent = useCallback(
    (eventType, data) => {
      console.log(`[SSE] Event received: ${eventType}`, data);

      switch (eventType) {
        case 'new_alert':
        case 'sos_triggered': {
          addAlert(data);

          if (data.location_lat && data.location_lon) {
            const lat = Number(data.location_lat);
            const lng = Number(data.location_lon);

            setCenter({ lat, lng });

            safeNavigateToMap({
              focusAlertId: data.alert_id,
              fromSSE: true,
            });

            console.log('[SSE] Navigated to alert:', {
              alertId: data.alert_id,
              lat,
              lng,
            });
          }

          if (
            'Notification' in window &&
            Notification.permission === 'granted'
          ) {
            new Notification(
              eventType === 'sos_triggered'
                ? '🆘 EMERGENCY SOS'
                : '🚨 New Alert',
              {
                body:
                  data.title ||
                  data.description ||
                  'Location-based alert triggered',
                icon: '/favicon.ico',
                tag: `alert-${data.alert_id}`,
                requireInteraction: eventType === 'sos_triggered',
              }
            );
          }
          break;
        }

        case 'new_geofence': {
          if (data.lat && data.lng) {
            window.dispatchEvent(
                new CustomEvent('geofence-created', { detail: data })
              );
            const lat = Number(data.lat);
            const lng = Number(data.lng);

            setCenter({ lat, lng });

            safeNavigateToMap({
              focusGeofence: data.id,
              lat,
              lng,
              fromSSE: true,
            });

            console.log('[SSE] Navigated to geofence:', {
              id: data.id,
              lat,
              lng,
            });
          }

          if (
            data.risk_level === 'CRITICAL' &&
            'Notification' in window &&
            Notification.permission === 'granted'
          ) {
            new Notification('⚠️ Critical Risk Zone Created', {
              body: data.title || 'New critical geofence established',
              icon: '/favicon.ico',
              tag: `geofence-${data.id}`,
            });
          }
          break;
        }

        case 'alert_updated': {
          updateAlert(data.alert_id, { status: data.status });
          console.log(
            `[SSE] Alert updated: ${data.alert_id} → ${data.status}`
          );
          break;
        }

        case 'authority_alert_created': {
          console.log(
            '[SSE] Authority alert created by another authority:',
            data
          );
          break;
        }

        default:
          console.warn('[SSE] Unknown event type:', eventType);
      }
    },
    [addAlert, updateAlert, setCenter, safeNavigateToMap]
  );

  // ===== SSE Error handler =====
  const handleSSEError = useCallback((error) => {
    console.error('[SSE] Connection error:', error);
  }, []);

  // ===== Initialize SSE =====
  const { isConnected, error } = useSSE('/stream/dashboard', {
    authToken: token,
    onEvent: handleSSEEvent,
    onError: handleSSEError,
    autoReconnect: true,
    reconnectDelay: 5000,
    enabled: sseEnabled,
  });

  // ===== Persist connection state =====
  useEffect(() => {
    sessionStorage.setItem('sse_connected', String(isConnected));
  }, [isConnected]);

  // ===== Request notification permission =====
  useEffect(() => {
    if ('Notification' in window && Notification.permission === 'default') {
      Notification.requestPermission().then((permission) => {
        console.log('[SSE] Notification permission:', permission);
      });
    }
  }, []);

  // ===== Connection logs =====
  useEffect(() => {
    if (isConnected) {
      console.log('[SSE] ✅ Connected to real-time updates');
    } else if (error) {
      console.error('[SSE] ❌ Connection failed:', error);
    }
  }, [isConnected, error]);

  return null;
};
