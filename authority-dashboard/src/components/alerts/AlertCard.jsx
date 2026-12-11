
import { useState } from 'react';
import { MapPin, Clock, Send } from 'lucide-react';
import { formatRelativeTime, getStatusBadge } from '../../utils/formatting';
import { DispatchModal } from './DispatchModal';
import { useWebSocket } from '../../hooks/useWebSocket';

// Helper for icon (same as before) ...
const getAlertTypeIcon = (type) => { /* ... */ return '⚠️'; };

export const AlertCard = ({ alert, onClick }) => {
  const [showDispatch, setShowDispatch] = useState(false);
  useWebSocket(alert.live_session_id, alert.type === 'SOS' && alert.status === 'ACTIVE');

  return (
    <>
      <div
        onClick={onClick}
        className={`
          bg-white dark:bg-slate-800 p-4 rounded-xl cursor-pointer transition-all hover:shadow-md border mb-2
          ${alert.severity === 'CRITICAL' 
             ? 'border-l-4 border-l-red-500 border-t-gray-100 border-r-gray-100 border-b-gray-100 dark:border-t-slate-700 dark:border-r-slate-700 dark:border-b-slate-700' 
             : 'border-gray-100 dark:border-slate-700'}
        `}
      >
        {/* Header */}
        <div className="flex items-start justify-between mb-2">
          <div className="flex-1">
            <div className="flex items-center gap-2">
                <span className="text-xl">{getAlertTypeIcon(alert.alert_type || alert.type)}</span>
                <h4 className="font-semibold text-gray-900 dark:text-white flex-1 line-clamp-1">
                {alert.title}
                </h4>
            </div>
            <div className="flex items-center gap-2 flex-wrap mt-1">
              <span className={`text-[10px] px-2 py-0.5 rounded border ${getStatusBadge(alert.status).replace('text-red-400', 'text-red-600 dark:text-red-400').replace('bg-red-500/20', 'bg-red-50 dark:bg-red-900/20').replace('border-red-500/50', 'border-red-100 dark:border-red-800')}`}>
                {alert.status}
              </span>
              <span className={`text-[10px] font-semibold ${alert.severity === 'CRITICAL' ? 'text-red-600 dark:text-red-400' : alert.severity === 'HIGH' ? 'text-orange-600 dark:text-orange-400' : 'text-gray-500 dark:text-slate-400'}`}>
                {alert.severity}
              </span>
              {alert.type === 'SOS' && (
                <span className="text-[10px] px-2 py-0.5 rounded bg-red-500 text-white animate-pulse">
                  LIVE
                </span>
              )}
            </div>
          </div>
        </div>

        {/* Description */}
        <p className="text-sm text-gray-600 dark:text-slate-300 mb-2 line-clamp-2">
          {alert.description}
        </p>

        {/* Metadata */}
        <div className="flex items-center gap-3 text-xs text-gray-500 dark:text-slate-400 mb-2">
          <div className="flex items-center gap-1">
            <Clock className="w-3 h-3" />
            {formatRelativeTime(alert.created_at)}
          </div>
          {alert.location_lat && (
            <div className="flex items-center gap-1">
              <MapPin className="w-3 h-3" />
              Location available
            </div>
          )}
        </div>

        {/* Actions */}
        {alert.status === 'ACTIVE' && !alert.assigned_unit && (
          <button
            onClick={(e) => {
              e.stopPropagation();
              setShowDispatch(true);
            }}
            className="w-full mt-2 flex items-center justify-center gap-2 bg-teal-600 hover:bg-teal-700 text-white text-sm font-semibold py-2 rounded-lg transition-colors dark:bg-teal-700 dark:hover:bg-teal-600"
          >
            <Send className="w-4 h-4" />
            Dispatch Unit
          </button>
        )}

        {alert.assigned_unit && (
          <div className="mt-2 p-2 bg-green-50 dark:bg-green-900/20 border border-green-100 dark:border-green-900/30 rounded text-xs text-green-700 dark:text-green-400">
            Assigned to: {alert.assigned_unit}
          </div>
        )}
      </div>

      {/* Dispatch Modal */}
      {showDispatch && (
        <DispatchModal
          alert={alert}
          onClose={() => setShowDispatch(false)}
        />
      )}
    </>
  );
};