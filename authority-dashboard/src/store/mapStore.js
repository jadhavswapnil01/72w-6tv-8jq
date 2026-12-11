import { create } from 'zustand';
import { DEFAULT_CENTER, DEFAULT_ZOOM } from '../utils/constants';

export const useMapStore = create((set) => ({
  center: DEFAULT_CENTER,
  zoom: DEFAULT_ZOOM,
  layers: {
    tourists: true,
    activeSOS: true,
    geofences: true, // ADDED
    heatmap: false,
    entities: true,
    breadcrumbs: false
  },
  tracking: {
    sessions: new Map(), // sessionId -> TrackingWebSocket
    locations: new Map() // sessionId -> location data
  },

  // Set map center
  setCenter: (center) => set({ center }),

  // Set map zoom
  setZoom: (zoom) => set({ zoom }),

  // Toggle layer visibility
  toggleLayer: (layerName) => set((state) => ({
    layers: {
      ...state.layers,
      [layerName]: !state.layers[layerName]
    }
  })),

  // Pan to location
  panTo: (lat, lon, zoom = 16) => set({
    center: { lat, lng: lon },
    zoom
  }),

  // Add tracking session
  addTrackingSession: (sessionId, wsConnection) => set((state) => {
    const sessions = new Map(state.tracking.sessions);
    sessions.set(sessionId, wsConnection);
    return {
      tracking: {
        ...state.tracking,
        sessions
      }
    };
  }),

  // Update location for session
  updateLocation: (sessionId, locationData) => set((state) => {
    const locations = new Map(state.tracking.locations);
    const existing = locations.get(sessionId) || [];
    locations.set(sessionId, [...existing, locationData]);
    return {
      tracking: {
        ...state.tracking,
        locations
      }
    };
  }),

  // Remove tracking session
  removeTrackingSession: (sessionId) => set((state) => {
    const sessions = new Map(state.tracking.sessions);
    const ws = sessions.get(sessionId);
    if (ws) {
      ws.disconnect();
      sessions.delete(sessionId);
    }
    const locations = new Map(state.tracking.locations);
    locations.delete(sessionId);
    return {
      tracking: {
        sessions,
        locations
      }
    };
  })
}));