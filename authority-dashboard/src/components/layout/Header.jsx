// authority-dashboard/src/components/layout/Header.jsx - COMPLETE REPLACEMENT
import { Bell, LogOut, User, Moon, Sun, Menu, X } from 'lucide-react';
import { useAuth } from '../../hooks/useAuth';
import { useAlertsStore } from '../../store/alertsStore';
import { useThemeStore } from '../../store/themeStore';
import { SSEStatusIndicator } from '../common/SSEStatusIndicator';

export const Header = ({ onToggleSidebar, sidebarOpen }) => {
  const { authority, logout } = useAuth();
  const alerts = useAlertsStore((state) => state.alerts);
  const activeCount = alerts.filter(a => a.status === 'ACTIVE').length;
  const { isDarkMode, toggleTheme } = useThemeStore();

  return (
    <header className="h-14 flex items-center justify-between px-6 z-30 sticky top-0 bg-white/70 dark:bg-slate-800/80 backdrop-blur-xl border-b border-white/50 dark:border-slate-700/50 shadow-sm transition-all">
      {/* Left - Hamburger + Title */}
      <div className="flex items-center gap-3">
        {/* Hamburger Menu */}
        <button
          onClick={onToggleSidebar}
          className="p-2 hover:bg-gray-100 dark:hover:bg-slate-700 rounded-lg transition-all text-gray-600 dark:text-slate-300 lg:hidden"
          aria-label="Toggle sidebar"
        >
          {sidebarOpen ? <X className="w-5 h-5" /> : <Menu className="w-5 h-5" />}
        </button>

        <div>
          <h2 className="text-lg font-bold text-gray-800 dark:text-white tracking-tight">
            Dashboard
          </h2>
          <p className="text-[10px] text-gray-500 dark:text-slate-400 font-medium">
            Welcome, {authority?.name?.split(' ')[0] || 'Officer'}
          </p>
        </div>
      </div>

      {/* Right - Actions */}
      <div className="flex items-center gap-3">
        {/* SSE Status Indicator - NEW */}
        <SSEStatusIndicator />
        {/* Theme Toggle */}
        <button 
          onClick={toggleTheme}
          className="p-2 hover:bg-white dark:hover:bg-slate-700 rounded-xl transition-all text-gray-500 dark:text-slate-400 hover:shadow-sm"
          aria-label="Toggle theme"
        >
          {isDarkMode ? <Sun className="w-4 h-4 text-amber-400" /> : <Moon className="w-4 h-4" />}
        </button>

        {/* Notifications */}
        <button 
          className="relative p-2 hover:bg-white dark:hover:bg-slate-700 rounded-xl transition-all text-gray-500 dark:text-slate-400 hover:text-gray-700 dark:hover:text-slate-200 group"
          aria-label="Notifications"
        >
          <Bell className="w-4 h-4 group-hover:scale-110 transition-transform" />
          {activeCount > 0 && (
            <span className="absolute top-1.5 right-1.5 w-2 h-2 bg-red-500 border-2 border-white dark:border-slate-800 rounded-full animate-pulse shadow-sm"></span>
          )}
        </button>

        {/* User Info */}
        <div className="flex items-center gap-2 pl-3 border-l border-gray-200/60 dark:border-slate-700">
          <div className="text-right hidden md:block">
            <p className="font-semibold text-xs text-gray-900 dark:text-white">{authority?.name || 'Authority'}</p>
            <p className="text-[9px] font-bold text-teal-600 dark:text-teal-400 uppercase tracking-wide bg-teal-50 dark:bg-teal-900/30 px-1.5 py-0.5 rounded inline-block">
              {authority?.role || 'ADMIN'}
            </p>
          </div>
          <div className="w-8 h-8 bg-gradient-to-br from-gray-100 to-gray-200 dark:from-slate-700 dark:to-slate-600 rounded-xl border border-white dark:border-slate-500 shadow-sm flex items-center justify-center">
            <User className="w-4 h-4 text-gray-600 dark:text-slate-200" />
          </div>
        </div>

        {/* Logout */}
        <button
          onClick={logout}
          className="p-2 hover:bg-red-50 dark:hover:bg-red-900/20 text-gray-400 dark:text-slate-500 hover:text-red-500 dark:hover:text-red-400 rounded-xl transition-all"
          title="Logout"
          aria-label="Logout"
        >
          <LogOut className="w-4 h-4" />
        </button>
      </div>
    </header>
  );
};