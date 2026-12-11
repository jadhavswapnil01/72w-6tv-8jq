import { useEffect, useCallback } from 'react';
import { TrackingWebSocket } from '../api/tracking';
import { useMapStore } from '../store/mapStore';
import { useAuthStore } from '../store/authStore';

export const useWebSocket = (sessionId, enabled = true) => {
  const token = useAuthStore((state) => state.token);
  const addTrackingSession = useMapStore((state) => state.addTrackingSession);
  const updateLocation = useMapStore((state) => state.updateLocation);
  const removeTrackingSession = useMapStore((state) => state.removeTrackingSession);

  const handleLocationUpdate = useCallback((data) => {
    updateLocation(sessionId, data);
  }, [sessionId, updateLocation]);

  useEffect(() => {
    if (!enabled || !sessionId || !token) return;

    const ws = new TrackingWebSocket(sessionId, token);
    ws.addListener(handleLocationUpdate);
    ws.connect();
    addTrackingSession(sessionId, ws);

    return () => {
      removeTrackingSession(sessionId);
    };
  }, [sessionId, token, enabled, handleLocationUpdate, addTrackingSession, removeTrackingSession]);
};