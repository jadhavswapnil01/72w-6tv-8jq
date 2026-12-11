import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { touristsAPI } from '../api/tourists';
import { Search, User, Activity, Shield, AlertTriangle, X } from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { useNavigate } from 'react-router-dom';

const TouristsPage = () => {
  const [searchTerm, setSearchTerm] = useState('');
  const [statusFilter, setStatusFilter] = useState('ACTIVE');
  const [selectedTourist, setSelectedTourist] = useState(null);
  const [showAccessModal, setShowAccessModal] = useState(false);
  const navigate = useNavigate();

  const { data, isLoading, refetch } = useQuery({
    queryKey: ['tourists-list', statusFilter],
    queryFn: () => touristsAPI.getTourists({ status: statusFilter, limit: 100 }),
    refetchInterval: 30000,
  });

  const tourists = data?.tokens || [];
  const filteredTourists = tourists.filter(tourist =>
    tourist.token_id.toLowerCase().includes(searchTerm.toLowerCase())
  );

  const handleViewDetails = (tourist) => {
    setSelectedTourist(tourist);
    setShowAccessModal(true);
  };

  const handleBreakGlass = () => {
    // Redirect to Data Access page with pre-filled DTID
    // The EmergencyAccess component will automatically handle fetching the profile photo
    navigate('/access', { 
        state: { 
            dtid: selectedTourist.token_id, 
            reason: "Manual check from Tourist Registry" 
        } 
    });
  };

  const getStatusColor = (status) => {
    const colors = {
      ACTIVE: { bg: 'bg-green-100 dark:bg-green-900/30', text: 'text-green-700 dark:text-green-400', border: 'border-green-200 dark:border-green-800' },
      SUSPENDED: { bg: 'bg-amber-100 dark:bg-amber-900/30', text: 'text-amber-700 dark:text-amber-400', border: 'border-amber-200 dark:border-amber-800' },
      REVOKED: { bg: 'bg-red-100 dark:bg-red-900/30', text: 'text-red-700 dark:text-red-400', border: 'border-red-200 dark:border-red-800' },
    };
    return colors[status] || { bg: 'bg-gray-100 dark:bg-slate-800', text: 'text-gray-700 dark:text-slate-400', border: 'border-gray-200 dark:border-slate-700' };
  };

  if (isLoading) return (
    <div className="flex justify-center items-center h-full bg-gray-50 dark:bg-slate-900">
        <div className="w-12 h-12 border-4 border-teal-500 border-t-transparent rounded-full animate-spin"></div>
    </div>
  );

  return (
    <div className="min-h-screen bg-gray-50 dark:bg-slate-900 p-6 space-y-6 transition-colors duration-300">
      {/* Header */}
      <div className="flex flex-col md:flex-row md:items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold text-gray-900 dark:text-white">Tourist Registry</h1>
          <p className="text-gray-500 dark:text-slate-400 text-sm mt-1">Monitor active digital identities</p>
        </div>
        <button 
          onClick={() => refetch()} 
          className="px-4 py-2 bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 text-gray-700 dark:text-slate-300 rounded-xl hover:bg-gray-50 dark:hover:bg-slate-700 transition-colors shadow-sm flex items-center gap-2 font-medium"
        >
            <Activity className="w-4 h-4" /> Refresh
        </button>
      </div>

      {/* Table & Filters */}
      <div className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl overflow-hidden shadow-sm transition-colors duration-300">
        <div className="p-4 border-b border-gray-100 dark:border-slate-700 flex flex-col md:flex-row gap-4">
            <div className="relative flex-1">
                <Search className="absolute left-4 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400 dark:text-slate-500" />
                <input 
                    type="text" 
                    placeholder="Search Token ID..." 
                    value={searchTerm}
                    onChange={(e) => setSearchTerm(e.target.value)}
                    className="w-full pl-11 pr-4 py-2.5 bg-gray-50 dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-sm focus:ring-2 focus:ring-teal-500 outline-none text-gray-900 dark:text-white placeholder-gray-500 dark:placeholder-slate-500 transition-colors"
                />
            </div>
            <select 
                value={statusFilter} 
                onChange={(e) => setStatusFilter(e.target.value)}
                className="px-4 py-2.5 bg-gray-50 dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-sm text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-teal-500 cursor-pointer transition-colors"
            >
                <option value="ACTIVE">Active</option>
                <option value="SUSPENDED">Suspended</option>
                <option value="REVOKED">Revoked</option>
            </select>
        </div>
        
        <div className="overflow-x-auto">
          <table className="w-full text-left">
            <thead className="bg-gray-50 dark:bg-slate-900/50 text-gray-500 dark:text-slate-400 border-b border-gray-100 dark:border-slate-700">
              <tr>
                <th className="px-6 py-4 text-xs font-semibold uppercase tracking-wider">Token ID</th>
                <th className="px-6 py-4 text-xs font-semibold uppercase tracking-wider">Status</th>
                <th className="px-6 py-4 text-xs font-semibold uppercase tracking-wider">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-50 dark:divide-slate-700">
              {filteredTourists.map((tourist, idx) => {
                const statusStyles = getStatusColor(tourist.status);
                return (
                  <motion.tr 
                    key={tourist.token_id} 
                    initial={{ opacity: 0 }}
                    animate={{ opacity: 1 }}
                    transition={{ delay: idx * 0.05 }}
                    className="hover:bg-gray-50 dark:hover:bg-slate-700/30 transition-colors"
                  >
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-3">
                        <div className="w-10 h-10 rounded-full bg-teal-50 dark:bg-teal-900/20 flex items-center justify-center text-teal-600 dark:text-teal-400">
                          <User className="w-5 h-5" />
                        </div>
                        <span className="font-mono text-sm text-gray-900 dark:text-white font-medium">{tourist.token_id}</span>
                      </div>
                    </td>
                    <td className="px-6 py-4">
                      <span className={`px-3 py-1 rounded-full text-xs font-bold border ${statusStyles.bg} ${statusStyles.text} ${statusStyles.border}`}>
                        {tourist.status}
                      </span>
                    </td>
                    <td className="px-6 py-4">
                      <button 
                        onClick={() => handleViewDetails(tourist)} 
                        className="text-sm font-semibold text-teal-600 dark:text-teal-400 hover:text-teal-700 dark:hover:text-teal-300 hover:underline"
                      >
                        View Details
                      </button>
                    </td>
                  </motion.tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </div>

      {/* Access Modal */}
      <AnimatePresence>
        {showAccessModal && selectedTourist && (
          <motion.div 
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/60 backdrop-blur-sm"
          >
            <motion.div 
              initial={{ scale: 0.95, y: 20 }}
              animate={{ scale: 1, y: 0 }}
              exit={{ scale: 0.95, y: 20 }}
              className="relative bg-white dark:bg-slate-800 rounded-3xl max-w-md w-full shadow-2xl border border-gray-200 dark:border-slate-700 overflow-hidden"
            >
              <div className="p-8 text-center">
                  <div className="w-20 h-20 bg-gray-100 dark:bg-slate-700 rounded-full mx-auto mb-6 flex items-center justify-center shadow-inner">
                      <User className="w-10 h-10 text-gray-400 dark:text-slate-400" />
                  </div>
                  <h3 className="text-2xl font-bold text-gray-900 dark:text-white mb-1">Confidential Identity</h3>
                  <p className="text-gray-500 dark:text-slate-400 text-sm font-mono mb-8 bg-gray-100 dark:bg-slate-900 py-1 px-3 rounded-lg inline-block">
                    {selectedTourist.token_id}
                  </p>

                  <div className="bg-amber-50 dark:bg-amber-900/20 border border-amber-100 dark:border-amber-900/30 p-5 rounded-2xl text-left mb-8">
                      <div className="flex gap-4">
                          <div className="p-2 bg-amber-100 dark:bg-amber-900/40 rounded-lg h-fit">
                            <AlertTriangle className="w-6 h-6 text-amber-600 dark:text-amber-400 flex-shrink-0" />
                          </div>
                          <div>
                              <p className="text-sm font-bold text-amber-800 dark:text-amber-200 mb-1">Restricted Access</p>
                              <p className="text-xs text-amber-700 dark:text-amber-300 leading-relaxed">
                                  PII and Medical data are encrypted. Viewing requires a logged "Break Glass" request via the Data Access Protocol.
                              </p>
                          </div>
                      </div>
                  </div>

                  <div className="flex gap-3">
                      <button 
                        onClick={() => setShowAccessModal(false)} 
                        className="flex-1 py-3 bg-gray-100 dark:bg-slate-700 hover:bg-gray-200 dark:hover:bg-slate-600 text-gray-700 dark:text-slate-200 rounded-xl font-bold transition-colors"
                      >
                          Cancel
                      </button>
                      <button 
                        onClick={handleBreakGlass} 
                        className="flex-1 py-3 bg-red-600 hover:bg-red-700 text-white rounded-xl font-bold shadow-lg shadow-red-500/20 transition-all flex items-center justify-center gap-2"
                      >
                          <Shield className="w-4 h-4" /> Request Access
                      </button>
                  </div>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
};

export default TouristsPage;