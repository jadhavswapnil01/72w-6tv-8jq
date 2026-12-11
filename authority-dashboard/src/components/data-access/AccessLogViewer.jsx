import { FileText, Clock, Shield } from 'lucide-react';

export const AccessLogViewer = () => {
  return (
    <div className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl p-6 shadow-sm transition-all duration-300">
      <div className="flex items-center gap-3 mb-6 pb-4 border-b border-gray-100 dark:border-slate-700">
        <div className="p-2 bg-teal-50 dark:bg-teal-900/30 rounded-xl">
          <FileText className="w-6 h-6 text-teal-600 dark:text-teal-400" />
        </div>
        <div>
          <h2 className="text-xl font-bold text-gray-900 dark:text-white">Access Audit Logs</h2>
          <p className="text-sm text-gray-500 dark:text-slate-400">Immutable blockchain records of data access</p>
        </div>
      </div>
      
      {/* Placeholder for list content - styled for theme consistency */}
      <div className="flex flex-col items-center justify-center py-12 text-center border-2 border-dashed border-gray-100 dark:border-slate-700 rounded-2xl bg-gray-50/50 dark:bg-slate-900/50">
        <Shield className="w-12 h-12 text-gray-300 dark:text-slate-600 mb-3" />
        <p className="text-gray-500 dark:text-slate-400 font-medium">No recent access logs found</p>
        <p className="text-xs text-gray-400 dark:text-slate-500 mt-1">Logs will appear here when data is accessed</p>
      </div>
    </div>
  );
};