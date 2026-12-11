import { AlertTriangle, Lock } from 'lucide-react';

export const BreakGlassPanel = () => {
  return (
    <div className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl p-6 shadow-sm transition-all duration-300">
      <div className="flex items-center gap-3 mb-6 pb-4 border-b border-gray-100 dark:border-slate-700">
        <div className="p-2 bg-red-50 dark:bg-red-900/20 rounded-xl">
          <AlertTriangle className="w-6 h-6 text-red-600 dark:text-red-400" />
        </div>
        <div>
          <h2 className="text-xl font-bold text-gray-900 dark:text-white">Emergency Data Access</h2>
          <p className="text-sm text-gray-500 dark:text-slate-400">Break glass protocol implementation</p>
        </div>
      </div>

      <div className="bg-red-50 dark:bg-red-900/10 border border-red-100 dark:border-red-900/30 rounded-2xl p-6">
        <div className="flex items-start gap-4">
           <Lock className="w-5 h-5 text-red-500 mt-1" />
           <div>
             <h3 className="font-bold text-red-800 dark:text-red-300 mb-1">Restricted Access Zone</h3>
             <p className="text-sm text-red-600 dark:text-red-400 leading-relaxed">
               This area allows overriding standard privacy protocols in life-threatening situations. All actions are cryptographically signed and logged on the public ledger.
             </p>
           </div>
        </div>
      </div>
    </div>
  );
};