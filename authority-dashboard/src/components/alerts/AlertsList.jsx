// ... (imports same as before) ...
import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { AlertTriangle, Filter, RefreshCw } from 'lucide-react';
import { alertsAPI } from '../../api/alerts';
import { AlertCard } from './AlertCard';
import { useMapStore } from '../../store/mapStore';
import { useAlertsStore } from '../../store/alertsStore';
import { ALERT_SEVERITY, ALERT_TYPES, ALERT_STATUS } from '../../utils/constants';

export const AlertsList = () => {
  // ... (state and logic same as before) ...
  const [severityFilter, setSeverityFilter] = useState('');
  const [typeFilter, setTypeFilter] = useState('');
  const [statusFilter, setStatusFilter] = useState('ACTIVE');
  const panTo = useMapStore((state) => state.panTo);
  const setAlerts = useAlertsStore((state) => state.setAlerts);

  const { data, isLoading, error, refetch } = useQuery({
    queryKey: ['active-alerts', severityFilter, typeFilter, statusFilter],
    queryFn: () => alertsAPI.getActiveAlerts({
      severity: severityFilter || undefined,
      alert_type: typeFilter || undefined,
      status: statusFilter || 'ACTIVE'
    }),
    refetchInterval: 10000,
    onSuccess: (data) => {
      if (data?.alerts) setAlerts(data.alerts);
    }
  });

  const alerts = data?.alerts || [];
  const sosAlerts = alerts.filter(a => a.type === 'SOS');
  const otherAlerts = alerts.filter(a => a.type !== 'SOS');

  const handleAlertClick = (alert) => {
    if (alert.location_lat && alert.location_lon) {
      panTo(parseFloat(alert.location_lat), parseFloat(alert.location_lon), 16);
    }
  };

  const clearFilters = () => {
    setSeverityFilter('');
    setTypeFilter('');
    setStatusFilter('ACTIVE');
  };

  return (
    <div className="flex flex-col h-full bg-gray-50 dark:bg-slate-900 transition-colors duration-300">
      {/* Header */}
      <div className="p-4 border-b border-gray-200 dark:border-slate-800 bg-white dark:bg-slate-800 sticky top-0 z-10 shadow-sm">
        <div className="flex items-center justify-between mb-4">
          <div className="flex items-center gap-2">
            <AlertTriangle className="w-5 h-5 text-red-600 dark:text-red-500" />
            <h2 className="text-lg font-bold text-gray-900 dark:text-white">Active Alerts</h2>
          </div>
          <div className="flex items-center gap-2">
            <button
              onClick={() => refetch()}
              disabled={isLoading}
              className="p-2 hover:bg-gray-100 dark:hover:bg-slate-700 rounded-lg transition-colors text-gray-600 dark:text-slate-400"
              title="Refresh alerts"
            >
              <RefreshCw className={`w-4 h-4 ${isLoading ? 'animate-spin' : ''}`} />
            </button>
            <span className="px-3 py-1 bg-red-50 dark:bg-red-900/30 text-red-600 dark:text-red-400 text-sm font-bold rounded-full border border-red-100 dark:border-red-900/50">
              {alerts.length}
            </span>
          </div>
        </div>

        {/* Filters */}
        <div className="space-y-2">
          {/* Severity Filter */}
          <div className="flex items-center gap-2">
            <Filter className="w-4 h-4 text-gray-400 dark:text-slate-500" />
            <select
              value={severityFilter}
              onChange={(e) => setSeverityFilter(e.target.value)}
              className="flex-1 bg-gray-50 dark:bg-slate-700 border border-gray-200 dark:border-slate-600 rounded-lg px-3 py-2 text-sm text-gray-700 dark:text-slate-200 focus:outline-none focus:ring-2 focus:ring-teal-500 outline-none transition-colors"
            >
              <option value="">All Severities</option>
              {Object.keys(ALERT_SEVERITY).map(sev => (
                <option key={sev} value={sev}>{sev}</option>
              ))}
            </select>
          </div>

          {/* Type Filter */}
          <div className="flex items-center gap-2 pl-6">
            <select
              value={typeFilter}
              onChange={(e) => setTypeFilter(e.target.value)}
              className="flex-1 bg-gray-50 dark:bg-slate-700 border border-gray-200 dark:border-slate-600 rounded-lg px-3 py-2 text-sm text-gray-700 dark:text-slate-200 focus:outline-none focus:ring-2 focus:ring-teal-500 outline-none transition-colors"
            >
              <option value="">All Types</option>
              {Object.keys(ALERT_TYPES).map(type => (
                <option key={type} value={type}>{ALERT_TYPES[type]}</option>
              ))}
            </select>
          </div>

          {/* Status Filter */}
          <div className="flex items-center gap-2 pl-6">
            <select
              value={statusFilter}
              onChange={(e) => setStatusFilter(e.target.value)}
              className="flex-1 bg-gray-50 dark:bg-slate-700 border border-gray-200 dark:border-slate-600 rounded-lg px-3 py-2 text-sm text-gray-700 dark:text-slate-200 focus:outline-none focus:ring-2 focus:ring-teal-500 outline-none transition-colors"
            >
              {Object.keys(ALERT_STATUS).map(status => (
                <option key={status} value={status}>{status}</option>
              ))}
            </select>
          </div>

          {/* Clear Filters Button */}
          {(severityFilter || typeFilter || statusFilter !== 'ACTIVE') && (
            <button
              onClick={clearFilters}
              className="w-full py-2 text-sm text-teal-600 dark:text-teal-400 hover:bg-teal-50 dark:hover:bg-teal-900/30 rounded-lg transition-colors font-medium mt-2"
            >
              Clear Filters
            </button>
          )}
        </div>
      </div>

      {/* Alerts List */}
      <div className="flex-1 overflow-y-auto p-4 space-y-4">
        {/* ... (Error/Empty states updated with dark classes) ... */}
        {isLoading ? (
          <div className="flex items-center justify-center h-full">
            <div className="w-8 h-8 border-4 border-teal-500 border-t-transparent rounded-full animate-spin" />
          </div>
        ) : error ? (
          <div className="flex flex-col items-center justify-center h-full text-red-500 p-4">
             <AlertTriangle className="w-12 h-12 mb-2 opacity-50" />
             <p>Failed to load alerts</p>
             <button onClick={() => refetch()} className="mt-4 text-sm bg-red-100 dark:bg-red-900/30 px-3 py-1 rounded">Try Again</button>
          </div>
        ) : alerts.length === 0 ? (
          <div className="flex flex-col items-center justify-center h-full text-gray-400 dark:text-slate-500">
            <AlertTriangle className="w-12 h-12 mb-2 opacity-30" />
            <p>No alerts matching filters</p>
             {(severityFilter || typeFilter || statusFilter !== 'ACTIVE') && (
              <button onClick={clearFilters} className="mt-2 text-sm text-teal-600 dark:text-teal-400 underline">Clear filters</button>
            )}
          </div>
        ) : (
          <>
            {/* SOS Alerts Section */}
            {sosAlerts.length > 0 && (
              <div className="mb-6">
                <div className="flex items-center gap-2 mb-3 px-1">
                  <div className="w-2 h-2 bg-red-500 rounded-full animate-pulse" />
                  <h3 className="text-sm font-bold text-red-600 dark:text-red-400 uppercase tracking-wide">
                    🚨 Emergency SOS ({sosAlerts.length})
                  </h3>
                </div>
                <div className="space-y-3">
                  {sosAlerts.map(alert => (
                    <AlertCard
                      key={alert.alert_id}
                      alert={alert}
                      onClick={() => handleAlertClick(alert)}
                    />
                  ))}
                </div>
              </div>
            )}

            {/* Other Alerts Section */}
            {otherAlerts.length > 0 && (
              <div>
                <h3 className="text-sm font-bold text-gray-500 dark:text-slate-400 mb-3 uppercase tracking-wide px-1">
                  Other Alerts ({otherAlerts.length})
                </h3>
                <div className="space-y-3">
                  {otherAlerts.map(alert => (
                    <AlertCard
                      key={alert.alert_id}
                      alert={alert}
                      onClick={() => handleAlertClick(alert)}
                    />
                  ))}
                </div>
              </div>
            )}
          </>
        )}
      </div>
    </div>
  );
};