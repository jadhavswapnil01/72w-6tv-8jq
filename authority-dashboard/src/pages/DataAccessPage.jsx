import { useState } from 'react';
import { Shield, AlertTriangle, QrCode } from 'lucide-react';
import { motion } from 'framer-motion';

// Import the new components
import { EmergencyAccess } from '../components/emergency/EmergencyAccess';
import { QRMedicalAccess } from '../components/medical/QRMedicalAccess';

const DataAccessPage = () => {
  const [activeTab, setActiveTab] = useState('emergency'); // 'emergency' or 'medical'

  const tabs = [
    {
      id: 'emergency',
      label: 'Emergency Access',
      icon: AlertTriangle,
      description: 'Rapid identification for critical situations',
      color: 'red'
    },
    {
      id: 'medical',
      label: 'Medical Records (QR)',
      icon: QrCode,
      description: 'Authorized healthcare access via QR',
      color: 'blue'
    }
  ];

  return (
    <div className="min-h-screen bg-gray-50 dark:bg-slate-900 p-6 transition-colors duration-300">
      <div className="max-w-5xl mx-auto">
        {/* Header */}
        <motion.div 
          initial={{ opacity: 0, y: -20 }}
          animate={{ opacity: 1, y: 0 }}
          className="flex items-center justify-between mb-8"
        >
          <div>
            <h1 className="text-3xl font-bold text-gray-900 dark:text-white">
              Data Access Control
            </h1>
            <p className="text-gray-500 dark:text-slate-400 text-sm flex items-center gap-2 mt-1">
              <Shield className="w-4 h-4 text-teal-600 dark:text-teal-400" />
              Multi-layered access protocols with audit trails
            </p>
          </div>
        </motion.div>

        {/* Tab Navigation */}
        <motion.div 
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.1 }}
          className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl p-2 mb-8 shadow-sm"
        >
          <div className="grid grid-cols-2 gap-2">
            {tabs.map((tab) => (
              <button
                key={tab.id}
                onClick={() => setActiveTab(tab.id)}
                className={`relative p-4 rounded-2xl transition-all duration-300 text-left group ${
                  activeTab === tab.id
                    ? 'bg-gray-50 dark:bg-slate-700 shadow-inner'
                    : 'hover:bg-gray-50 dark:hover:bg-slate-700/50'
                }`}
              >
                {activeTab === tab.id && (
                  <motion.div
                    layoutId="activeTab"
                    className={`absolute inset-0 rounded-2xl border-2 ${
                        tab.color === 'red' ? 'border-red-100 dark:border-red-900 bg-red-50/50 dark:bg-red-900/10' : 'border-blue-100 dark:border-blue-900 bg-blue-50/50 dark:bg-blue-900/10'
                    }`}
                    transition={{ type: "spring", bounce: 0.2, duration: 0.6 }}
                  />
                )}
                
                <div className="relative z-10 flex items-center gap-4">
                  <div className={`p-3 rounded-xl transition-colors ${
                    activeTab === tab.id
                      ? tab.color === 'red' ? 'bg-red-100 dark:bg-red-900/30 text-red-600 dark:text-red-400' : 'bg-blue-100 dark:bg-blue-900/30 text-blue-600 dark:text-blue-400'
                      : 'bg-gray-100 dark:bg-slate-700 text-gray-500 dark:text-slate-400 group-hover:bg-gray-200 dark:group-hover:bg-slate-600'
                  }`}>
                    <tab.icon className="w-6 h-6" />
                  </div>
                  <div>
                    <h3 className={`font-bold text-lg ${
                      activeTab === tab.id ? 'text-gray-900 dark:text-white' : 'text-gray-600 dark:text-slate-400'
                    }`}>
                      {tab.label}
                    </h3>
                    <p className={`text-sm ${
                      activeTab === tab.id ? 'text-gray-600 dark:text-slate-300' : 'text-gray-400 dark:text-slate-500'
                    }`}>
                      {tab.description}
                    </p>
                  </div>
                </div>
              </button>
            ))}
          </div>
        </motion.div>

        {/* Important Notice */}
        <motion.div 
          initial={{ opacity: 0, scale: 0.95 }}
          animate={{ opacity: 1, scale: 1 }}
          transition={{ delay: 0.2 }}
          className="mb-8 relative overflow-hidden rounded-2xl bg-amber-50 dark:bg-amber-900/10 border border-amber-200 dark:border-amber-900/30 p-6"
        >
          <div className="flex items-start gap-4">
            <div className="p-2 bg-amber-100 dark:bg-amber-900/30 rounded-lg">
                <Shield className="w-6 h-6 text-amber-600 dark:text-amber-400" />
            </div>
            <div>
              <h3 className="font-bold text-amber-800 dark:text-amber-200 mb-2 text-lg">
                Protocol Notice
              </h3>
              <div className="text-amber-700 dark:text-amber-300 text-sm leading-relaxed space-y-2">
                <p>
                  <strong>Emergency Access:</strong> Provides immediate profile data, 
                  emergency contacts, and itinerary. Medical records are <span className="underline decoration-amber-500 decoration-2">NOT</span> included.
                </p>
                <p>
                  <strong>Medical QR Access:</strong> Full medical history access requires QR verification or authorized token.
                </p>
                <p className="text-xs text-amber-600/80 dark:text-amber-400/80 mt-2 font-medium">
                  • All access attempts are permanently logged on the blockchain.
                </p>
              </div>
            </div>
          </div>
        </motion.div>

        {/* Tab Content */}
        <motion.div
          key={activeTab}
          initial={{ opacity: 0, x: 20 }}
          animate={{ opacity: 1, x: 0 }}
          exit={{ opacity: 0, x: -20 }}
          transition={{ duration: 0.3 }}
        >
          {activeTab === 'emergency' && <EmergencyAccess />}
          {activeTab === 'medical' && <QRMedicalAccess />}
        </motion.div>

        {/* Footer Info */}
        <motion.div 
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          transition={{ delay: 0.5 }}
          className="mt-12 text-center text-gray-400 dark:text-slate-500 text-xs"
        >
          <p>🔒 Access secured by Ethereum signature verification</p>
          <p className="mt-1">⚖️ Immutable audit trail maintained on blockchain</p>
        </motion.div>
      </div>
    </div>
  );
};

export default DataAccessPage;