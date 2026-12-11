import { useAlertsStore } from '../../store/alertsStore';
import { useMapStore } from '../../store/mapStore';
import { AlertCard } from './AlertCard';
import { AlertTriangle, Filter } from 'lucide-react';
import { ALERT_SEVERITY } from '../../utils/constants';

export const SOSPanel = () => {
  const alerts = useAlertsStore((state) => state.getFilteredAlerts());
  const filter = useAlertsStore((state) => state.filter);
  const setFilter = useAlertsStore((state) => state.setFilter);
  const panTo = useMapStore((state) => state.panTo);

  const sosAlerts = alerts.filter(a => a.type === 'SOS');
  const otherAlerts = alerts.filter(a => a.type !== 'SOS');

  const handleAlertClick = (alert) => {
    if (alert.location_lat && alert.location_lon) {
      panTo(parseFloat(alert.location_lat), parseFloat(alert.location_lon));
    }
  };

  return (
    <div className="flex flex-col h-full bg-white dark:bg-slate-800 transition-colors duration-300">
      {/* Header */}
      <div className="p-4 border-b border-gray-100 dark:border-slate-700">
        <div className="flex items-center justify-between mb-4">
          <div className="flex items-center gap-2">
            <AlertTriangle className="w-5 h-5 text-red-600 dark:text-red-500" />
            <h2 className="text-lg font-semibold text-gray-900 dark:text-white">Active Alerts</h2>
          </div>
          <span className="px-2 py-1 bg-red-50 dark:bg-red-900/20 text-red-600 dark:text-red-400 text-sm font-bold rounded">
            {alerts.length}
          </span>
        </div>

        {/* Filter */}
        <div className="flex items-center gap-2">
          <Filter className="w-4 h-4 text-gray-400 dark:text-slate-500" />
          <select
            value={filter.severity || ''}
            onChange={(e) => setFilter({ severity: e.target.value || null })}
            className="flex-1 bg-gray-50 dark:bg-slate-700 border border-gray-200 dark:border-slate-600 rounded px-2 py-1 text-sm text-gray-700 dark:text-slate-200 outline-none"
          >
            <option value="">All Severities</option>
            {Object.keys(ALERT_SEVERITY).map(sev => (
              <option key={sev} value={sev}>{sev}</option>
            ))}
          </select>
        </div>
      </div>

      {/* Alerts List */}
      <div className="flex-1 overflow-y-auto bg-gray-50 dark:bg-slate-900 p-2">
        {/* SOS Alerts */}
        {sosAlerts.length > 0 && (
          <div className="mb-4">
            <h3 className="text-xs font-semibold text-red-600 dark:text-red-400 mb-3 uppercase tracking-wide px-2 mt-2">
              🚨 Emergency SOS ({sosAlerts.length})
            </h3>
            <div className="space-y-2">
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

        {/* Other Alerts */}
        {otherAlerts.length > 0 && (
          <div>
            <h3 className="text-xs font-semibold text-gray-500 dark:text-slate-400 mb-3 uppercase tracking-wide px-2 mt-2">
              Other Alerts ({otherAlerts.length})
            </h3>
            <div className="space-y-2">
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

        {/* Empty State */}
        {alerts.length === 0 && (
          <div className="flex flex-col items-center justify-center h-full text-gray-400 dark:text-slate-600">
            <AlertTriangle className="w-12 h-12 mb-2 opacity-30" />
            <p>No active alerts</p>
          </div>
        )}
      </div>
    </div>
  );
};