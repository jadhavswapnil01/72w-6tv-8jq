import { useQuery } from '@tanstack/react-query';
import { analyticsAPI } from '../api/analytics';
import { Activity, Users, AlertTriangle, Shield, Zap, TrendingUp, MapPin, Eye } from 'lucide-react';
import { motion } from 'framer-motion';
import Tilt from 'react-parallax-tilt'; // 3D Tilt Library
import { SafetyGauge } from '../components/analytics/SafetyGauge';
import { useSSEStatus } from '../hooks/useSSEStatus';
import { DeskPanel } from '../components/analytics/DeskPanel';
import { deskAPI } from '../api/desk';

const containerVariants = {
  hidden: { opacity: 0 },
  visible: {
    opacity: 1,
    transition: {
      staggerChildren: 0.1
    }
  }
};

const itemVariants = {
  hidden: { y: 20, opacity: 0 },
  visible: {
    y: 0,
    opacity: 1,
    transition: { type: "spring", stiffness: 100 }
  }
};

const DashboardPage = () => {
  const sseConnected = useSSEStatus();

  const { data: stats, isLoading: statsLoading } = useQuery({
    queryKey: ['system-stats'],
    queryFn: analyticsAPI.getSystemStats,
    enabled: !sseConnected,
    refetchInterval: sseConnected ? false : 30000,
    staleTime: 60000,
  });

  const { data: overview, isLoading: overviewLoading } = useQuery({
    queryKey: ['dashboard-overview'],
    queryFn: analyticsAPI.getDashboardOverview,
    enabled: !sseConnected,
    refetchInterval: sseConnected ? false : 10000,
    staleTime: 30000,
  });

  const { data: desk } = useQuery({
    queryKey: ['desk'],
    queryFn: () => deskAPI.view(40),
    refetchInterval: 30000,
    staleTime: 15000,
  });

  const isLoading = statsLoading || overviewLoading;

  if (isLoading) {
    return (
      <div className="flex items-center justify-center h-full bg-gray-50 dark:bg-slate-900">
        <div className="relative">
          <div className="w-12 h-12 border-4 border-teal-500 border-t-transparent rounded-full animate-spin" />
        </div>
      </div>
    );
  }

  const widgets = [
    {
      icon: Users,
      label: 'Active Tourists',
      value: stats?.users?.total || 0,
      change: 'Registered',
      trend: 'up',
      color: 'text-blue-600 dark:text-blue-400',
      bg: 'bg-blue-50/80 dark:bg-blue-900/20', // Glassmorphism
      border: 'border-blue-100 dark:border-blue-800/30',
      iconBg: 'bg-blue-100 dark:bg-blue-900/40'
    },
    {
      icon: AlertTriangle,
      label: 'Active Alerts',
      value: overview?.overview?.active_sos || 0,
      change: overview?.overview?.active_sos > 5 ? 'HIGH' : 'NORMAL',
      trend: 'critical',
      color: 'text-red-600 dark:text-red-400',
      bg: 'bg-red-50/80 dark:bg-red-900/20',
      border: 'border-red-100 dark:border-red-800/30',
      iconBg: 'bg-red-100 dark:bg-red-900/40'
    },
    {
      icon: Activity,
      label: 'Desk handled today',
      value: desk?.today?.handled ?? 0,
      change: desk?.needs?.length ? `${desk.needs.length} need you` : 'Automatic',
      trend: 'up',
      color: 'text-emerald-600 dark:text-emerald-400',
      bg: 'bg-emerald-50/80 dark:bg-emerald-900/20',
      border: 'border-emerald-100 dark:border-emerald-800/30',
      iconBg: 'bg-emerald-100 dark:bg-emerald-900/40'
    },
    {
      icon: Shield,
      label: 'Verified Entities',
      value: overview?.overview?.verified_entities || 0,
      change: 'Verified',
      trend: 'up',
      color: 'text-teal-600 dark:text-teal-400',
      bg: 'bg-teal-50/80 dark:bg-teal-900/20',
      border: 'border-teal-100 dark:border-teal-800/30',
      iconBg: 'bg-teal-100 dark:bg-teal-900/40'
    }
  ];

  const alertsBySeverity = overview?.overview?.alerts_by_severity || {};
  const totalAlerts = Object.values(alertsBySeverity).reduce((sum, count) => sum + count, 0);

  return (
    <div className="min-h-screen bg-gray-50 dark:bg-slate-900 p-6 space-y-6 transition-colors duration-300">
      
      {/* Header */}
      <motion.div 
        initial={{ opacity: 0, y: -20 }}
        animate={{ opacity: 1, y: 0 }}
        className="relative z-10"
      >
        <div className="flex items-center justify-between mb-2">
          <div>
            <h1 className="text-3xl font-bold text-gray-900 dark:text-white">
              Command Center
            </h1>
            <p className="text-gray-500 dark:text-slate-400 text-sm flex items-center gap-2 mt-1">
              <Zap className="w-4 h-4 text-teal-600 dark:text-teal-400" />
              Real-time Tactical Intelligence System
            </p>
          </div>
          <div className="flex items-center gap-3">
            <div className="px-4 py-2 bg-emerald-50 dark:bg-emerald-900/20 border border-emerald-200 dark:border-emerald-800/30 rounded-lg backdrop-blur-sm">
              <div className="flex items-center gap-2">
                <div className="w-2 h-2 bg-emerald-500 rounded-full animate-pulse" />
                <span className="text-emerald-700 dark:text-emerald-400 text-sm font-semibold">SYSTEMS ONLINE</span>
              </div>
            </div>
          </div>
        </div>
      </motion.div>

      <DeskPanel />

      {/* Stats Grid - 3D Tilt Enabled */}
      <motion.div 
        className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-6 relative z-10"
        variants={containerVariants}
        initial="hidden"
        animate="visible"
      >
        {widgets.map((widget, i) => (
          <motion.div key={i} variants={itemVariants}>
            <Tilt 
                tiltMaxAngleX={5} 
                tiltMaxAngleY={5} 
                glareEnable={true} 
                glareMaxOpacity={0.2} 
                scale={1.02}
                className="h-full"
            >
                <div className={`relative overflow-hidden rounded-2xl bg-white/80 dark:bg-slate-800/80 backdrop-blur-xl border border-gray-200 dark:border-slate-700 shadow-sm hover:shadow-lg transition-all h-full`}>
                    <div className="relative p-6">
                    <div className="flex items-start justify-between mb-4">
                        <div className={`p-3 rounded-xl ${widget.iconBg} ${widget.color}`}>
                        <widget.icon className={`w-6 h-6`} />
                        </div>
                        <div className={`px-3 py-1 rounded-full text-xs font-bold bg-gray-100 dark:bg-slate-700 text-gray-600 dark:text-slate-300`}>
                        {widget.change}
                        </div>
                    </div>
                    <p className="text-gray-500 dark:text-slate-400 text-sm mb-2 uppercase tracking-wider">{widget.label}</p>
                    <p className="text-4xl font-bold text-gray-900 dark:text-white mb-1">{widget.value}</p>
                    </div>
                </div>
            </Tilt>
          </motion.div>
        ))}
      </motion.div>

      {/* Charts Row */}
      <motion.div 
        className="grid grid-cols-1 lg:grid-cols-2 gap-6 relative z-10"
        variants={containerVariants}
        initial="hidden"
        animate="visible"
      >
        {/* Safety Gauge */}
        <motion.div 
          variants={itemVariants}
          className="relative overflow-hidden rounded-2xl bg-white/80 dark:bg-slate-800/80 backdrop-blur-xl border border-gray-200 dark:border-slate-700 shadow-sm p-6"
        >
          <div className="relative">
            <h3 className="text-xl font-bold text-gray-800 dark:text-white mb-4 flex items-center gap-2">
              <Shield className="w-5 h-5 text-teal-600 dark:text-teal-400" />
              Regional Safety Index
            </h3>
            <SafetyGauge score={85} />
            <div className="mt-4 grid grid-cols-3 gap-2">
              <div className="p-2 bg-emerald-50 dark:bg-emerald-900/20 rounded-lg text-center backdrop-blur-sm">
                <p className="text-xs text-emerald-600 dark:text-emerald-400">Low Risk</p>
                <p className="text-lg font-bold text-emerald-700 dark:text-emerald-300">42%</p>
              </div>
              <div className="p-2 bg-amber-50 dark:bg-amber-900/20 rounded-lg text-center backdrop-blur-sm">
                <p className="text-xs text-amber-600 dark:text-amber-400">Medium</p>
                <p className="text-lg font-bold text-amber-700 dark:text-amber-300">35%</p>
              </div>
              <div className="p-2 bg-red-50 dark:bg-red-900/20 rounded-lg text-center backdrop-blur-sm">
                <p className="text-xs text-red-600 dark:text-red-400">High Risk</p>
                <p className="text-lg font-bold text-red-700 dark:text-red-300">23%</p>
              </div>
            </div>
          </div>
        </motion.div>

        {/* Alert Severity Matrix */}
        <motion.div 
          variants={itemVariants}
          className="relative overflow-hidden rounded-2xl bg-white/80 dark:bg-slate-800/80 backdrop-blur-xl border border-gray-200 dark:border-slate-700 shadow-sm p-6"
        >
          <div className="relative">
            <h3 className="text-xl font-bold text-gray-800 dark:text-white mb-4 flex items-center gap-2">
              <Activity className="w-5 h-5 text-teal-600 dark:text-teal-400" />
              Alert Severity Matrix
            </h3>
            <div className="space-y-4">
              {Object.entries(alertsBySeverity).map(([severity, count]) => {
                const percentage = totalAlerts > 0 ? (count / totalAlerts) * 100 : 0;
                const colors = {
                  CRITICAL: { bg: 'bg-red-500', text: 'text-red-600 dark:text-red-400' },
                  HIGH: { bg: 'bg-orange-500', text: 'text-orange-600 dark:text-orange-400' },
                  MEDIUM: { bg: 'bg-yellow-500', text: 'text-yellow-600 dark:text-yellow-400' },
                  LOW: { bg: 'bg-blue-500', text: 'text-blue-600 dark:text-blue-400' }
                };
                const color = colors[severity] || colors.LOW;

                return (
                  <div key={severity} className="group">
                    <div className="flex items-center justify-between mb-2">
                      <span className={`text-sm font-semibold ${color.text} uppercase tracking-wider`}>
                        {severity}
                      </span>
                      <div className="flex items-center gap-2">
                        <span className="text-gray-900 dark:text-white font-bold">{count}</span>
                        <span className="text-xs text-gray-500 dark:text-slate-400">{percentage.toFixed(0)}%</span>
                      </div>
                    </div>
                    <div className="relative h-3 bg-gray-100 dark:bg-slate-700 rounded-full overflow-hidden">
                      <motion.div 
                        initial={{ width: 0 }}
                        animate={{ width: `${percentage}%` }}
                        transition={{ duration: 1, delay: 0.5 }}
                        className={`h-full ${color.bg}`}
                      />
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
        </motion.div>
      </motion.div>

      {/* Quick Actions */}
      <motion.div 
        variants={itemVariants}
        initial="hidden"
        animate="visible"
        className="relative overflow-hidden rounded-2xl bg-white/80 dark:bg-slate-800/80 backdrop-blur-xl border border-gray-200 dark:border-slate-700 shadow-sm p-6"
      >
        <div className="relative">
          <h3 className="text-xl font-bold text-gray-800 dark:text-white mb-6 flex items-center gap-2">
            <Zap className="w-5 h-5 text-teal-600 dark:text-teal-400" />
            Mission Control
          </h3>
          <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
            {[
              { label: 'Tactical Map', icon: MapPin, route: '/map', color: 'text-blue-600 dark:text-blue-400', bg: 'bg-blue-50 dark:bg-blue-900/20 hover:bg-blue-100 dark:hover:bg-blue-900/40' },
              { label: 'Active Alerts', icon: AlertTriangle, route: '/alerts', color: 'text-red-600 dark:text-red-400', bg: 'bg-red-50 dark:bg-red-900/20 hover:bg-red-100 dark:hover:bg-red-900/40' },
              { label: 'Intelligence', icon: Eye, route: '/analytics', color: 'text-purple-600 dark:text-purple-400', bg: 'bg-purple-50 dark:bg-purple-900/20 hover:bg-purple-100 dark:hover:bg-purple-900/40' },
              { label: 'Data Access', icon: Shield, route: '/access', color: 'text-teal-600 dark:text-teal-400', bg: 'bg-teal-50 dark:bg-teal-900/20 hover:bg-teal-100 dark:hover:bg-teal-900/40' }
            ].map((action, idx) => (
              <motion.button
                key={idx}
                onClick={() => window.location.href = action.route}
                whileHover={{ scale: 1.02 }}
                whileTap={{ scale: 0.98 }}
                className={`relative p-6 rounded-xl ${action.bg} border border-transparent hover:border-current shadow-sm transition-all group`}
              >
                <div className="relative flex flex-col items-center gap-3">
                  <action.icon className={`w-8 h-8 ${action.color}`} />
                  <span className={`font-bold text-sm ${action.color}`}>{action.label}</span>
                </div>
              </motion.button>
            ))}
          </div>
        </div>
      </motion.div>

      {/* System Status Footer */}
      <motion.div 
        initial={{ opacity: 0 }}
        animate={{ opacity: 1 }}
        transition={{ delay: 0.8 }}
        className="relative z-10 flex items-center justify-between p-4 rounded-xl bg-white/80 dark:bg-slate-800/80 backdrop-blur-xl border border-gray-200 dark:border-slate-700 text-sm"
      >
        <div className="flex items-center gap-6">
          <div className="flex items-center gap-2">
            <div className="w-2 h-2 bg-emerald-500 rounded-full animate-pulse" />
            <span className="text-gray-500 dark:text-slate-400">Database: <span className="text-emerald-600 dark:text-emerald-400 font-semibold">ACTIVE</span></span>
          </div>
          <div className="flex items-center gap-2">
            <div className="w-2 h-2 bg-emerald-500 rounded-full animate-pulse" />
            <span className="text-gray-500 dark:text-slate-400">Blockchain: <span className="text-emerald-600 dark:text-emerald-400 font-semibold">SYNCED</span></span>
          </div>
        </div>
        <span className="text-gray-400 dark:text-slate-500">Last updated: {new Date().toLocaleTimeString()}</span>
      </motion.div>
    </div>
  );
};

export default DashboardPage;