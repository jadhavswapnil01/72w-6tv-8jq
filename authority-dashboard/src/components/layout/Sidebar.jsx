// authority-dashboard/src/components/layout/Sidebar.jsx
import React, { useState } from 'react'; // <--- PATCH: Added React and useState import
import { NavLink } from 'react-router-dom';
import { 
  LayoutDashboard, AlertTriangle, Users, Map, BarChart3, Shield, Database, 
  ChevronLeft, ChevronRight, ShieldCheck
} from 'lucide-react';

const navItems = [
  { path: '/', icon: LayoutDashboard, label: 'Overview' },
  { path: '/map', icon: Map, label: 'Tactical Map' },
  { path: '/alerts', icon: AlertTriangle, label: 'Active Alerts' },
  { path: '/review', icon: ShieldCheck, label: 'Needs review' },
  { path: '/tourists', icon: Users, label: 'Tourists' },
  { path: '/analytics', icon: BarChart3, label: 'Analytics' },
  { path: '/access', icon: Database, label: 'Data Access' },
];

export const Sidebar = ({ isOpen, onClose, isMobile }) => {
  const [isCollapsed, setIsCollapsed] = useState(false);

  return (
    <>
      <div 
        className={`
          ${isMobile ? 'fixed' : 'relative'} 
          ${isOpen ? 'translate-x-0' : '-translate-x-full'} 
          ${isMobile ? 'z-50' : 'z-40'} /* PATCH: Increased z-index */
          ${isCollapsed && !isMobile ? 'w-20' : 'w-72'} 
          bg-white/80 dark:bg-slate-900/90 backdrop-blur-2xl 
          border-r border-gray-100/80 dark:border-slate-800/80 
          flex flex-col shadow-[4px_0_24px_rgba(0,0,0,0.02)] 
          h-screen transition-all duration-300 ease-in-out
        `}
      >
        {/* PATCH: Adjusted top position to not overlap with header if header is z-20 */}
        {!isMobile && (
          <button 
            onClick={() => setIsCollapsed(!isCollapsed)}
            className="absolute -right-4 top-6 bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-full w-8 h-8 flex items-center justify-center shadow-lg z-50 text-teal-600 dark:text-teal-400 hover:scale-110 hover:bg-teal-50 dark:hover:bg-slate-700 transition-all duration-200"
            title={isCollapsed ? "Expand Sidebar" : "Collapse Sidebar"}
          >
            {isCollapsed ? <ChevronRight size={18} strokeWidth={2.5} /> : <ChevronLeft size={18} strokeWidth={2.5} />}
          </button>
        )}

        {/* Brand Logo Area */}
        <div className={`p-6 ${isCollapsed ? 'items-center' : ''} flex flex-col transition-all`}>
          <div className="flex items-center gap-4">
            <div className="w-10 h-10 bg-gradient-to-br from-teal-500 to-emerald-600 rounded-xl flex-shrink-0 flex items-center justify-center text-white shadow-lg">
              <Shield className="w-6 h-6" />
            </div>
            {!isCollapsed && (
              <div className="whitespace-nowrap overflow-hidden">
                <h1 className="font-extrabold text-xl text-gray-900 dark:text-white tracking-tight">Rakshatra</h1>
                <p className="text-[10px] text-gray-500 dark:text-slate-400 font-bold tracking-wide uppercase">Authority</p>
              </div>
            )}
          </div>
        </div>

        {/* Navigation Links */}
        <nav className="flex-1 px-3 py-4 space-y-2 overflow-y-auto overflow-x-hidden">
          {navItems.map((item) => (
            <NavLink
              key={item.path}
              to={item.path}
              onClick={() => isMobile && onClose()}
              title={isCollapsed ? item.label : ''} // Tooltip when collapsed
              className={({ isActive }) =>
                `flex items-center gap-3.5 px-3 py-3 rounded-xl transition-all duration-200 font-medium text-sm group ${
                  isActive
                    ? 'bg-gradient-to-r from-teal-50/80 to-emerald-50/80 dark:from-teal-900/30 dark:to-emerald-900/30 text-teal-700 dark:text-teal-400 border border-teal-100/50 dark:border-teal-800/30 shadow-sm'
                    : 'text-gray-500 dark:text-slate-400 hover:bg-white/60 dark:hover:bg-slate-800/60 hover:text-gray-900 dark:hover:text-slate-200'
                } ${isCollapsed ? 'justify-center' : ''}`
              }
            >
              {({ isActive }) => (
                <>
                  <item.icon className={`w-5 h-5 flex-shrink-0 transition-transform group-hover:scale-110 ${isActive ? 'text-teal-600 dark:text-teal-400' : 'text-gray-400 dark:text-slate-500'}`} />
                  {!isCollapsed && <span>{item.label}</span>}
                  {isActive && !isCollapsed && (
                    <div className="ml-auto w-1.5 h-1.5 rounded-full bg-teal-500 shadow-[0_0_8px_rgba(20,184,166,0.6)]" />
                  )}
                </>
              )}
            </NavLink>
          ))}
        </nav>
        
        {/* Footer removed or simplified for collapsed state */}
      </div>
    </>
  );
};