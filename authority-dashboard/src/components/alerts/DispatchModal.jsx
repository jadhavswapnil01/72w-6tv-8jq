import { useState, useEffect } from 'react';
import { X, MapPin, Navigation } from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { useMutation, useQuery } from '@tanstack/react-query';
import { alertsAPI } from '../../api/alerts';
import { entitiesAPI } from '../../api/entities';
import { findNearestEntity, formatDistance } from '../../utils/haversine';

export const DispatchModal = ({ alert, onClose }) => {
  const [selectedUnit, setSelectedUnit] = useState('');
  const [unitType, setUnitType] = useState('POLICE');

  // Fetch nearby entities
  const { data: entitiesData, isLoading } = useQuery({
    queryKey: ['nearby-entities', alert.location_lat, alert.location_lon],
    queryFn: () => entitiesAPI.getNearbyEntities(
      parseFloat(alert.location_lat),
      parseFloat(alert.location_lon),
      { type: unitType, verified_only: true, radius: 50000 }
    ),
    enabled: !!alert.location_lat && !!alert.location_lon
  });

  // Find nearest entity
  const nearestEntity = entitiesData?.entities?.length > 0
    ? findNearestEntity(
        parseFloat(alert.location_lat),
        parseFloat(alert.location_lon),
        entitiesData.entities
      )
    : null;

  // Dispatch mutation
  const dispatchMutation = useMutation({
    mutationFn: (unitData) => alertsAPI.dispatchUnit(alert.alert_id, unitData),
    onSuccess: () => {
      onClose();
    }
  });

  const handleDispatch = () => {
    if (!selectedUnit) return;
    
    dispatchMutation.mutate({
      unit_name: selectedUnit,
      unit_type: unitType,
      alert_id: alert.alert_id
    });
  };

  return (
    <AnimatePresence>
      <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/60 backdrop-blur-sm">
        <motion.div
          initial={{ opacity: 0, scale: 0.95 }}
          animate={{ opacity: 1, scale: 1 }}
          exit={{ opacity: 0, scale: 0.95 }}
          className="bg-white dark:bg-slate-800 rounded-2xl max-w-lg w-full p-6 shadow-2xl border border-gray-100 dark:border-slate-700"
        >
          {/* Header */}
          <div className="flex items-start justify-between mb-6">
            <div>
              <h3 className="text-xl font-bold text-gray-900 dark:text-white mb-1">
                Dispatch Unit
              </h3>
              <p className="text-sm text-gray-500 dark:text-slate-400">
                Alert #{alert.alert_id} - <span className="font-semibold text-red-600 dark:text-red-400">{alert.severity}</span>
              </p>
            </div>
            <button
              onClick={onClose}
              className="p-2 hover:bg-gray-100 dark:hover:bg-slate-700 rounded-lg transition-colors text-gray-500 dark:text-slate-400"
            >
              <X className="w-5 h-5" />
            </button>
          </div>

          {/* Alert Info */}
          <div className="mb-6 p-4 bg-gray-50 dark:bg-slate-700/50 rounded-xl border border-gray-200 dark:border-slate-600">
            <h4 className="font-semibold text-gray-900 dark:text-white mb-2">{alert.title}</h4>
            <p className="text-sm text-gray-600 dark:text-slate-300 mb-3">{alert.description}</p>
            {alert.location_lat && (
              <div className="flex items-center gap-2 text-sm text-gray-500 dark:text-slate-400">
                <MapPin className="w-4 h-4 text-teal-600 dark:text-teal-400" />
                {alert.location_lat.toFixed(4)}, {alert.location_lon.toFixed(4)}
              </div>
            )}
          </div>

          {/* Unit Type Selection */}
          <div className="mb-4">
            <label className="block text-sm font-medium text-gray-700 dark:text-slate-300 mb-2">
              Unit Type
            </label>
            <select
              value={unitType}
              onChange={(e) => setUnitType(e.target.value)}
              className="w-full bg-white dark:bg-slate-900 border border-gray-300 dark:border-slate-600 rounded-lg px-4 py-2 text-gray-900 dark:text-white focus:ring-2 focus:ring-teal-500 outline-none"
            >
              <option value="POLICE">Police</option>
              <option value="HOSPITAL">Medical</option>
              <option value="RESCUE">Rescue Team</option>
            </select>
          </div>

          {/* Nearest Entity */}
          {nearestEntity && (
            <div className="mb-4 p-3 bg-green-50 dark:bg-green-900/20 border border-green-200 dark:border-green-900/30 rounded-xl">
              <div className="flex items-start gap-3">
                <Navigation className="w-5 h-5 text-green-600 dark:text-green-400 mt-0.5" />
                <div className="flex-1">
                  <p className="text-sm font-semibold text-green-800 dark:text-green-300 mb-1">
                    Nearest Unit: {nearestEntity.name}
                  </p>
                  <p className="text-xs text-green-600 dark:text-green-400">
                    Distance: {formatDistance(nearestEntity.distance)}
                  </p>
                </div>
              </div>
            </div>
          )}

          {/* Available Units */}
          <div className="mb-6">
            <label className="block text-sm font-medium text-gray-700 dark:text-slate-300 mb-2">
              Select Unit
            </label>
            {isLoading ? (
              <div className="text-center py-4 text-gray-500 dark:text-slate-400">Loading units...</div>
            ) : entitiesData?.entities?.length > 0 ? (
              <div className="space-y-2 max-h-40 overflow-y-auto pr-1">
                {entitiesData.entities.map((entity) => (
                  <button
                    key={entity.entity_id}
                    onClick={() => setSelectedUnit(entity.name)}
                    className={`w-full text-left p-3 rounded-lg transition-all border ${
                      selectedUnit === entity.name
                        ? 'bg-teal-50 dark:bg-teal-900/30 border-teal-500 dark:border-teal-500 shadow-sm'
                        : 'bg-white dark:bg-slate-900 border-gray-200 dark:border-slate-700 hover:border-gray-300 dark:hover:border-slate-600 hover:bg-gray-50 dark:hover:bg-slate-800'
                    }`}
                  >
                    <p className={`font-medium ${selectedUnit === entity.name ? 'text-teal-900 dark:text-teal-200' : 'text-gray-900 dark:text-white'}`}>
                      {entity.name}
                    </p>
                    <p className={`text-xs ${selectedUnit === entity.name ? 'text-teal-700 dark:text-teal-400' : 'text-gray-500 dark:text-slate-400'}`}>
                      {formatDistance(entity.distance_km)} away
                    </p>
                  </button>
                ))}
              </div>
            ) : (
              <p className="text-sm text-gray-500 dark:text-slate-400 py-4 text-center bg-gray-50 dark:bg-slate-700/30 rounded-lg">
                No units available in this area
              </p>
            )}
          </div>

          {/* Actions */}
          <div className="flex gap-3">
            <button
              onClick={onClose}
              className="flex-1 px-4 py-2.5 bg-gray-100 dark:bg-slate-700 hover:bg-gray-200 dark:hover:bg-slate-600 text-gray-700 dark:text-slate-200 rounded-xl transition-colors font-medium"
            >
              Cancel
            </button>
            <button
              onClick={handleDispatch}
              disabled={!selectedUnit || dispatchMutation.isPending}
              className="flex-1 px-4 py-2.5 bg-teal-600 hover:bg-teal-700 dark:bg-teal-700 dark:hover:bg-teal-600 disabled:bg-gray-300 dark:disabled:bg-slate-700 disabled:text-gray-500 dark:disabled:text-slate-500 disabled:cursor-not-allowed text-white font-semibold rounded-xl transition-colors shadow-sm"
            >
              {dispatchMutation.isPending ? 'Dispatching...' : 'Dispatch Now'}
            </button>
          </div>
        </motion.div>
      </div>
    </AnimatePresence>
  );
};