import { useEffect, useState, useRef } from 'react';
import { useQuery } from '@tanstack/react-query';
import { useLocation } from 'react-router-dom';
import { TacticalMap } from '../components/map/TacticalMap';
import { alertsAPI } from '../api/alerts';
import { useAlertsStore } from '../store/alertsStore';
import { useMapStore } from '../store/mapStore'; // NEW: Import map store
import { SOSPanel } from '../components/alerts/SOSPanel';
import { PanelRightClose, PanelRightOpen, AlertTriangle } from 'lucide-react';

const MapPage = () => {
  const setAlerts = useAlertsStore((state) => state.setAlerts);
  const selectAlert = useAlertsStore((state) => state.selectAlert);
  const panTo = useMapStore((state) => state.panTo); // NEW: Get panTo action
  const [isPanelOpen, setIsPanelOpen] = useState(true);
  const location = useLocation();
  const hasHandledSSENav = useRef(false); // NEW: Track if we've handled SSE navigation
  const sseConnected = sessionStorage.getItem('sse_connected') === 'true';


  const { data: alertsData } = useQuery({
  queryKey: ['active-alerts'],
  queryFn: () => alertsAPI.getActiveAlerts(),

  enabled: !sseConnected,          // 👈 only fetch if SSE NOT connected
  refetchInterval: false,          // 👈 no polling at all
  staleTime: Infinity,             // 👈 treat as always fresh
  cacheTime: Infinity,             // 👈 keep cached forever
});


  // Handle SSE-triggered navigation
  useEffect(() => {
    if (alertsData?.alerts) {
      setAlerts(alertsData.alerts);
      
      // Check if this is from SSE navigation
      const isFromSSE = location.state?.fromSSE;
      const focusAlertId = location.state?.focusAlertId;
      const focusGeofenceId = location.state?.focusGeofence;
      
      // Only process once per navigation
      if (isFromSSE && !hasHandledSSENav.current) {
        hasHandledSSENav.current = true;
        
        if (focusAlertId) {
          // Find and focus on alert
          const targetAlert = alertsData.alerts.find(a => a.alert_id === focusAlertId);
          
          if (targetAlert && targetAlert.location_lat && targetAlert.location_lon) {
            const lat = parseFloat(targetAlert.location_lat);
            const lng = parseFloat(targetAlert.location_lon);
            
            // Select the alert
            selectAlert(targetAlert);
            
            // Pan to location with zoom
            setTimeout(() => {
              panTo(lat, lng, 18);
            }, 100);
            
            // Open panel
            setIsPanelOpen(true);
            
            console.log('[MapPage] Focused on SSE alert:', focusAlertId);
          }
        } else if (focusGeofenceId) {
          // Handle geofence focus
          console.log('[MapPage] Focused on SSE geofence:', focusGeofenceId);
          // The geofence will be visible on map automatically
        }
        
        // Clear state to prevent re-focusing
        window.history.replaceState({}, document.title);
      } else if (!isFromSSE) {
        // Reset flag for non-SSE navigation
        hasHandledSSENav.current = false;
      }
    }
  }, [alertsData, setAlerts, location.state, selectAlert, panTo, setIsPanelOpen]);

  // Reset flag when location changes
  useEffect(() => {
    hasHandledSSENav.current = false;
  }, [location.pathname]);

  return (
    <div className="h-full flex relative overflow-hidden bg-gray-50 dark:bg-slate-900">
      {/* Main Map Area */}
      <div className={`flex-1 relative z-0 h-full transition-all duration-300 ${isPanelOpen ? 'mr-96' : 'mr-0'}`}>
        <TacticalMap isPanelOpen={isPanelOpen} />
      </div>
      
      {/* Side Panel - Collapsible */}
      <div 
        className={`
          fixed right-0 top-14 bottom-0 z-20 bg-white dark:bg-slate-800 border-l border-gray-200 dark:border-slate-700 shadow-2xl transition-all duration-300 ease-in-out
          ${isPanelOpen ? 'translate-x-0 w-96' : 'translate-x-full w-96'}
        `}
      >
        {/* Toggle Button */}
        <button
          onClick={() => setIsPanelOpen(!isPanelOpen)}
          className="absolute -left-10 top-5 bg-white dark:bg-slate-800 p-2 rounded-l-xl shadow-md border-y border-l border-gray-200 dark:border-slate-700 text-gray-600 dark:text-slate-300 hover:text-teal-600 z-30"
          title={isPanelOpen ? "Close Panel" : "Show Alerts"}
        >
          {isPanelOpen ? <PanelRightClose size={20} /> : <div className="flex items-center gap-1"><AlertTriangle size={16} className="text-red-500 animate-pulse" /><PanelRightOpen size={20} /></div>}
        </button>

        <div className="w-full h-full flex flex-col overflow-hidden">
           <SOSPanel />
        </div>
      </div>
    </div>
  );
};

export default MapPage;