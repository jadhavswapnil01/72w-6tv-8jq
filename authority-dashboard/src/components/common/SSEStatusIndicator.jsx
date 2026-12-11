// src/components/common/SSEStatusIndicator.jsx
// NEW FILE - Shows SSE connection status in the UI
// Location: Create this file at src/components/common/SSEStatusIndicator.jsx

import { useState, useEffect } from 'react';
import { Wifi, WifiOff, RefreshCw } from 'lucide-react';
import { useSSEStore } from '../../store/sseStore';

export const SSEStatusIndicator = () => {
  const [isConnected, setIsConnected] = useState(false);
  const [showStatus, setShowStatus] = useState(false);

  // Monitor SSE connection by checking if events are flowing
  useEffect(() => {
    // Create a simple heartbeat checker
    const checkConnection = () => {
      // You can check localStorage or a global flag set by SSE
      const sseActive = sessionStorage.getItem('sse_connected') === 'true';
      setIsConnected(sseActive);
    };

    // Check immediately
    checkConnection();

    // Check periodically
    const interval = setInterval(checkConnection, 3000);

    return () => clearInterval(interval);
  }, []);

  // Auto-hide status after 5 seconds when connected
  useEffect(() => {
    if (isConnected) {
      const timer = setTimeout(() => setShowStatus(false), 5000);
      return () => clearTimeout(timer);
    } else {
      setShowStatus(true);
    }
  }, [isConnected]);

  // Always show if disconnected, otherwise show on hover
  return (
    <div 
      className="relative"
      onMouseEnter={() => setShowStatus(true)}
      onMouseLeave={() => !isConnected ? setShowStatus(true) : setShowStatus(false)}
    >
      {/* Status Icon */}
      <button
        className={`
          p-2 rounded-lg transition-all duration-200
          ${isConnected 
            ? 'text-emerald-600 dark:text-emerald-400 hover:bg-emerald-50 dark:hover:bg-emerald-900/20' 
            : 'text-red-600 dark:text-red-400 hover:bg-red-50 dark:hover:bg-red-900/20 animate-pulse'
          }
        `}
        title={isConnected ? 'Real-time updates active' : 'Reconnecting...'}
      >
        {isConnected ? (
          <Wifi className="w-5 h-5" />
        ) : (
          <RefreshCw className="w-5 h-5 animate-spin" />
        )}
      </button>

      {/* Status Tooltip */}
      {showStatus && (
        <div className={`
          absolute top-full right-0 mt-2 px-3 py-2 rounded-lg shadow-lg border text-sm font-medium whitespace-nowrap z-50
          ${isConnected 
            ? 'bg-emerald-50 dark:bg-emerald-900/30 border-emerald-200 dark:border-emerald-800 text-emerald-700 dark:text-emerald-300' 
            : 'bg-red-50 dark:bg-red-900/30 border-red-200 dark:border-red-800 text-red-700 dark:text-red-300'
          }
        `}>
          <div className="flex items-center gap-2">
            <div className={`w-2 h-2 rounded-full ${isConnected ? 'bg-emerald-500 animate-pulse' : 'bg-red-500'}`} />
            {isConnected ? 'Live Updates Active' : 'Reconnecting...'}
          </div>
        </div>
      )}
    </div>
  );
};