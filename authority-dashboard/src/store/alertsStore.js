// PATCH for src/store/alertsStore.js
// Update the store to properly track selected alert ID

// === UPDATED STORE ===

import { create } from 'zustand';

export const useAlertsStore = create((set, get) => ({
  alerts: [],
  selectedAlert: null,
  selectedAlertId: null, // NEW: Track selected alert ID
  filter: {
    type: null,
    severity: null,
    status: 'ACTIVE'
  },

  // Set alerts
  setAlerts: (alerts) => set({ alerts }),

  // Add new alert
  addAlert: (alert) => set((state) => ({
    alerts: [alert, ...state.alerts]
  })),

  // Update alert
  updateAlert: (alertId, updates) => set((state) => ({
    alerts: state.alerts.map(alert =>
      alert.alert_id === alertId ? { ...alert, ...updates } : alert
    ),
    // If updating the selected alert, update it too
    selectedAlert: state.selectedAlert?.alert_id === alertId 
      ? { ...state.selectedAlert, ...updates } 
      : state.selectedAlert
  })),

  // Remove alert
  removeAlert: (alertId) => set((state) => ({
    alerts: state.alerts.filter(alert => alert.alert_id !== alertId),
    // Clear selection if removed alert was selected
    selectedAlert: state.selectedAlert?.alert_id === alertId ? null : state.selectedAlert,
    selectedAlertId: state.selectedAlertId === alertId ? null : state.selectedAlertId
  })),

  // Select alert - UPDATED to track ID
  selectAlert: (alert) => set({ 
    selectedAlert: alert,
    selectedAlertId: alert?.alert_id || null
  }),

  // Select alert by ID only - NEW
  selectAlertById: (alertId) => {
    const alert = get().alerts.find(a => a.alert_id === alertId);
    if (alert) {
      set({ selectedAlert: alert, selectedAlertId: alertId });
    }
  },

  // Clear selection
  clearSelection: () => set({ 
    selectedAlert: null,
    selectedAlertId: null
  }),

  // Set filter
  setFilter: (filter) => set((state) => ({
    filter: { ...state.filter, ...filter }
  })),

  // Get filtered alerts
  getFilteredAlerts: () => {
    const { alerts, filter } = get();
    return alerts.filter(alert => {
      if (filter.type && alert.type !== filter.type) return false;
      if (filter.severity && alert.severity !== filter.severity) return false;
      if (filter.status && alert.status !== filter.status) return false;
      return true;
    });
  }
}));