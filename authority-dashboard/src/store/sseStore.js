// src/store/sseStore.js
// NEW FILE - Global SSE state management

import { create } from 'zustand';

export const useSSEStore = create((set, get) => ({
  // Connection state
  isConnected: false,
  error: null,
  lastEvent: null,
  reconnectAttempts: 0,

  // Event handlers registry
  eventHandlers: new Map(),

  // Set connection state
  setConnected: (connected) => set({ isConnected: connected }),

  // Set error
  setError: (error) => set({ error }),

  // Set last event
  setLastEvent: (event) => set({ lastEvent: event }),

  // Increment reconnect attempts
  incrementReconnectAttempts: () => 
    set((state) => ({ reconnectAttempts: state.reconnectAttempts + 1 })),

  // Reset reconnect attempts
  resetReconnectAttempts: () => set({ reconnectAttempts: 0 }),

  // Register event handler
  registerHandler: (eventType, handler) => {
    const handlers = get().eventHandlers;
    if (!handlers.has(eventType)) {
      handlers.set(eventType, []);
    }
    handlers.get(eventType).push(handler);
    set({ eventHandlers: new Map(handlers) });
  },

  // Unregister event handler
  unregisterHandler: (eventType, handler) => {
    const handlers = get().eventHandlers;
    if (handlers.has(eventType)) {
      const filtered = handlers.get(eventType).filter(h => h !== handler);
      if (filtered.length === 0) {
        handlers.delete(eventType);
      } else {
        handlers.set(eventType, filtered);
      }
      set({ eventHandlers: new Map(handlers) });
    }
  },

  // Emit event to all registered handlers
  emitEvent: (eventType, data) => {
    const handlers = get().eventHandlers;
    if (handlers.has(eventType)) {
      handlers.get(eventType).forEach(handler => handler(data));
    }
  },

  // Clear all handlers
  clearHandlers: () => set({ eventHandlers: new Map() }),
}));