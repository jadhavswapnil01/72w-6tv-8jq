import { useState } from 'react';
import { Layers, Users, Activity, Building2, Thermometer, ChevronDown, EyeOff, Eye } from 'lucide-react';
import { useMapStore } from '../../store/mapStore';
import { motion, AnimatePresence } from 'framer-motion';

export const MapControls = () => {
  const { layers, toggleLayer } = useMapStore();
  const [isOpen, setIsOpen] = useState(false);

  const layerControls = [
    { key: 'tourists', icon: Users, label: 'Tourists', color: 'text-blue-600 dark:text-blue-400' },
    { key: 'activeSOS', icon: Activity, label: 'Active SOS', color: 'text-red-600 dark:text-red-400' },
    { key: 'entities', icon: Building2, label: 'Places', color: 'text-purple-600 dark:text-purple-400' },
    { key: 'heatmap', icon: Thermometer, label: 'Density', color: 'text-orange-600 dark:text-orange-400' }, 
  ];

  return (
    <div className="absolute top-4 left-4 z-10">
      <div className="relative">
        <button 
          onClick={() => setIsOpen(!isOpen)}
          className="flex items-center gap-2 px-4 py-2.5 bg-white dark:bg-slate-800 rounded-xl shadow-lg border border-gray-100 dark:border-slate-700 text-sm font-semibold text-gray-700 dark:text-slate-200 hover:bg-gray-50 dark:hover:bg-slate-700 transition-all"
        >
          <Layers className="w-4 h-4 text-teal-600 dark:text-teal-400" />
          Map Layers
          <ChevronDown className={`w-4 h-4 text-gray-400 dark:text-slate-500 transition-transform ${isOpen ? 'rotate-180' : ''}`} />
        </button>

        <AnimatePresence>
          {isOpen && (
            <motion.div 
              initial={{ opacity: 0, y: -10 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -10 }}
              className="absolute top-full left-0 mt-2 w-56 bg-white dark:bg-slate-800 rounded-xl shadow-xl border border-gray-100 dark:border-slate-700 overflow-hidden p-2"
            >
               <div className="space-y-1">
                 {layerControls.map((layer) => (
                    <button
                      key={layer.key}
                      onClick={() => toggleLayer(layer.key)}
                      className={`w-full flex items-center justify-between p-2.5 rounded-lg transition-colors text-sm ${
                        layers[layer.key] 
                          ? 'bg-teal-50 dark:bg-teal-900/30 text-teal-900 dark:text-teal-200 font-medium' 
                          : 'hover:bg-gray-50 dark:hover:bg-slate-700 text-gray-600 dark:text-slate-400'
                      }`}
                    >
                       <div className="flex items-center gap-3">
                          <layer.icon className={`w-4 h-4 ${layers[layer.key] ? layer.color : 'text-gray-400 dark:text-slate-500'}`} />
                          <span>{layer.label}</span>
                       </div>
                       {layers[layer.key] ? <Eye className="w-3.5 h-3.5 text-teal-600 dark:text-teal-400" /> : <EyeOff className="w-3.5 h-3.5 text-gray-300 dark:text-slate-600" />}
                    </button>
                 ))}
               </div>
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </div>
  );
};