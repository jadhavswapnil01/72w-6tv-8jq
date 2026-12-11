import { AlertsList } from '../components/alerts/AlertsList';
import { motion } from 'framer-motion';
import { Zap } from 'lucide-react';

const AlertsPage = () => {
  return (
    <div className="h-full bg-gray-50 flex flex-col">
      {/* Header */}
      <motion.div 
        initial={{ opacity: 0, y: -20 }}
        animate={{ opacity: 1, y: 0 }}
        className="p-6 bg-white border-b border-gray-200 z-10 shadow-sm"
      >
        <div className="max-w-7xl mx-auto">
          <h1 className="text-3xl font-bold text-gray-900">
            Alert Command Center
          </h1>
          <p className="text-gray-500 text-sm flex items-center gap-2 mt-1">
            <Zap className="w-4 h-4 text-red-500" />
            Real-time incident monitoring and emergency response
          </p>
        </div>
      </motion.div>

      {/* Content */}
      <div className="flex-1 overflow-hidden">
        <AlertsList />
      </div>
    </div>
  );
};

export default AlertsPage;