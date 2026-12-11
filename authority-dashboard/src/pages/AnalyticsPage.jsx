import { useQuery } from '@tanstack/react-query';
import { analyticsAPI } from '../api/analytics';
import { LineChart, Line, BarChart, Bar, PieChart, Pie, Cell, XAxis, YAxis, CartesianGrid, Tooltip, Legend, ResponsiveContainer, AreaChart, Area } from 'recharts';
import { Activity, Users, AlertTriangle, TrendingUp, TrendingDown, MapPin, Clock, Zap, Shield } from 'lucide-react';
import { motion } from 'framer-motion';
import { useSSEStatus } from '../hooks/useSSEStatus';

const COLORS = ['#ef4444', '#f59e0b', '#0d9488', '#10b981']; // Red, Amber, Teal, Emerald

const AnalyticsPage = () => {
  const sseConnected = useSSEStatus();

  const { data: stats, isLoading: statsLoading } = useQuery({
    queryKey: ['system-stats'],
    queryFn: analyticsAPI.getSystemStats,
    enabled: !sseConnected,                 // 👈 stop when SSE is live
    refetchInterval: sseConnected ? false : 30000,
    staleTime: 60000,                       // cache-friendly
  });

  const { data: overview, isLoading: overviewLoading } = useQuery({
    queryKey: ['dashboard-overview'],
    queryFn: analyticsAPI.getDashboardOverview,
    enabled: !sseConnected,
    refetchInterval: sseConnected ? false : 10000,
    staleTime: 30000,
  });

  if (statsLoading || overviewLoading) {
    return (
      <div className="flex items-center justify-center h-full bg-gray-50 dark:bg-slate-900">
        <div className="w-12 h-12 border-4 border-teal-500 border-t-transparent rounded-full animate-spin" />
      </div>
    );
  }

  // Mock data generator preserved
  const generateDailyTrends = () => {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const totalTourists = stats?.users?.total || 100;
    return days.map((day, idx) => ({
      date: day,
      tourists: Math.floor(totalTourists * (0.8 + Math.random() * 0.4)),
      alerts: Math.floor((overview?.overview?.active_sos || 5) * (0.5 + Math.random() * 1.5)),
      incidents: Math.floor(Math.random() * 8)
    }));
  };

  const dailyTrends = generateDailyTrends();

  const alertsBySeverity = overview?.overview?.alerts_by_severity || {};
  const alertDistribution = [
    { name: 'Critical', value: alertsBySeverity.CRITICAL || 0 },
    { name: 'High', value: alertsBySeverity.HIGH || 0 },
    { name: 'Medium', value: alertsBySeverity.MEDIUM || 0 },
    { name: 'Low', value: alertsBySeverity.LOW || 0 },
  ];

  const totalAlerts = alertDistribution.reduce((sum, item) => sum + item.value, 0);

  const alertTypes = [
    { type: 'SOS', count: alertsBySeverity.CRITICAL || 0, change: +12 },
    { type: 'Geofence', count: alertsBySeverity.HIGH || 0, change: -5 },
    { type: 'Anomaly', count: alertsBySeverity.MEDIUM || 0, change: +3 },
    { type: 'Offline', count: alertsBySeverity.LOW || 0, change: -2 },
  ];

  const topLocations = [
    { name: 'City Center', incidents: Math.floor(totalAlerts * 0.3), risk: 'medium' },
    { name: 'Beach Area', incidents: Math.floor(totalAlerts * 0.25), risk: 'low' },
    { name: 'Mountain Trail', incidents: Math.floor(totalAlerts * 0.2), risk: 'high' },
    { name: 'Market District', incidents: Math.floor(totalAlerts * 0.15), risk: 'medium' },
  ];

  return (
    <div className="min-h-screen bg-gray-50 dark:bg-slate-900 p-6 space-y-6 transition-colors duration-300">
      
      {/* Header */}
      <motion.div 
        initial={{ opacity: 0, y: -20 }}
        animate={{ opacity: 1, y: 0 }}
        className="flex items-center justify-between"
      >
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">
            Analytics & Intelligence
          </h1>
          <p className="text-gray-500 dark:text-slate-400 text-sm flex items-center gap-2 mt-1">
            <Zap className="w-4 h-4 text-teal-600 dark:text-teal-400" />
            Predictive safety intelligence and metrics
          </p>
        </div>
        <div className="flex items-center gap-3">
          <select className="px-4 py-2 bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-lg text-gray-700 dark:text-slate-200 focus:outline-none focus:border-teal-500 shadow-sm cursor-pointer transition-colors">
            <option value="7d">Last 7 Days</option>
            <option value="30d">Last 30 Days</option>
            <option value="90d">Last 90 Days</option>
          </select>
          <button className="px-4 py-2 bg-teal-600 hover:bg-teal-700 text-white rounded-lg transition-all shadow-sm font-medium">
            Export Report
          </button>
        </div>
      </motion.div>

      {/* Key Metrics */}
      <motion.div 
        className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-6"
        initial={{ opacity: 0 }}
        animate={{ opacity: 1 }}
        transition={{ delay: 0.2 }}
      >
        {[
          { icon: Users, label: 'Active Tourists', value: stats?.users?.total || 0, change: '+12%', color: 'text-blue-600 dark:text-blue-400', bg: 'bg-blue-50 dark:bg-blue-900/20' },
          { icon: AlertTriangle, label: 'Total Alerts (7d)', value: totalAlerts, change: '+5%', color: 'text-red-600 dark:text-red-400', bg: 'bg-red-50 dark:bg-red-900/20' },
          { icon: Activity, label: 'Avg Response Time', value: '4.2m', change: '-8%', color: 'text-green-600 dark:text-green-400', bg: 'bg-green-50 dark:bg-green-900/20' },
          { icon: Shield, label: 'Safety Score', value: '87.5', change: '+15%', color: 'text-teal-600 dark:text-teal-400', bg: 'bg-teal-50 dark:bg-teal-900/20' }
        ].map((metric, i) => (
          <motion.div
            key={i}
            initial={{ opacity: 0, y: 20 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ delay: 0.1 * i }}
            className="relative overflow-hidden rounded-xl bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 shadow-sm p-6 hover:shadow-md transition-all"
          >
            <div className="flex items-start justify-between mb-4">
              <div className={`p-3 rounded-xl ${metric.bg} ${metric.color}`}>
                <metric.icon className="w-6 h-6" />
              </div>
              <span className="text-sm text-green-600 dark:text-green-400 font-semibold bg-green-50 dark:bg-green-900/30 px-2 py-1 rounded-lg">{metric.change}</span>
            </div>
            <p className="text-gray-500 dark:text-slate-400 text-xs mb-1 uppercase tracking-wider font-semibold">{metric.label}</p>
            <p className="text-3xl font-bold text-gray-900 dark:text-white">{metric.value}</p>
            <p className="text-xs text-gray-400 dark:text-slate-500 mt-2">vs last week</p>
          </motion.div>
        ))}
      </motion.div>

      {/* Charts Row 1 */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
        {/* Alert Trends */}
        <motion.div 
          initial={{ opacity: 0, x: -20 }}
          animate={{ opacity: 1, x: 0 }}
          transition={{ delay: 0.4 }}
          className="rounded-2xl bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 shadow-sm p-6"
        >
          <h3 className="text-lg font-bold text-gray-800 dark:text-white mb-6 flex items-center gap-2">
            <Activity className="w-5 h-5 text-teal-600 dark:text-teal-400" />
            Alert Trends (7 Days)
          </h3>
          <ResponsiveContainer width="100%" height={300}>
            <AreaChart data={dailyTrends}>
              <defs>
                <linearGradient id="colorAlerts" x1="0" y1="0" x2="0" y2="1">
                  <stop offset="5%" stopColor="#ef4444" stopOpacity={0.1}/>
                  <stop offset="95%" stopColor="#ef4444" stopOpacity={0}/>
                </linearGradient>
                <linearGradient id="colorIncidents" x1="0" y1="0" x2="0" y2="1">
                  <stop offset="5%" stopColor="#f59e0b" stopOpacity={0.1}/>
                  <stop offset="95%" stopColor="#f59e0b" stopOpacity={0}/>
                </linearGradient>
              </defs>
              <CartesianGrid strokeDasharray="3 3" stroke="#e5e7eb" strokeOpacity={0.3} vertical={false} />
              <XAxis dataKey="date" stroke="#9ca3af" tick={{fontSize: 12}} />
              <YAxis stroke="#9ca3af" tick={{fontSize: 12}} />
              {/* Updated Tooltip to look good in both modes (Dark tooltip is standard) */}
              <Tooltip 
                contentStyle={{ 
                  backgroundColor: '#1e293b', 
                  border: '1px solid #334155',
                  borderRadius: '12px',
                  boxShadow: '0 4px 6px -1px rgba(0, 0, 0, 0.1)',
                  color: '#f8fafc'
                }}
              />
              <Area type="monotone" dataKey="alerts" stroke="#ef4444" fillOpacity={1} fill="url(#colorAlerts)" strokeWidth={2} name="Alerts" />
              <Area type="monotone" dataKey="incidents" stroke="#f59e0b" fillOpacity={1} fill="url(#colorIncidents)" strokeWidth={2} name="Incidents" />
            </AreaChart>
          </ResponsiveContainer>
        </motion.div>

        {/* Alert Distribution */}
        <motion.div 
          initial={{ opacity: 0, x: 20 }}
          animate={{ opacity: 1, x: 0 }}
          transition={{ delay: 0.5 }}
          className="rounded-2xl bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 shadow-sm p-6"
        >
          <h3 className="text-lg font-bold text-gray-800 dark:text-white mb-6 flex items-center gap-2">
            <AlertTriangle className="w-5 h-5 text-teal-600 dark:text-teal-400" />
            Alert Distribution by Severity
          </h3>
          <ResponsiveContainer width="100%" height={300}>
            <PieChart>
              <Pie
                data={alertDistribution}
                cx="50%"
                cy="50%"
                innerRadius={60}
                outerRadius={100}
                paddingAngle={5}
                dataKey="value"
                stroke="none"
              >
                {alertDistribution.map((entry, index) => (
                  <Cell key={`cell-${index}`} fill={COLORS[index % COLORS.length]} />
                ))}
              </Pie>
              <Tooltip 
                contentStyle={{ 
                  backgroundColor: '#1e293b', 
                  border: '1px solid #334155',
                  borderRadius: '12px',
                  boxShadow: '0 4px 6px -1px rgba(0, 0, 0, 0.1)',
                  color: '#f8fafc'
                }}
              />
              <Legend verticalAlign="bottom" height={36} iconType="circle" />
            </PieChart>
          </ResponsiveContainer>
        </motion.div>
      </div>

      {/* Charts Row 2 */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        {/* Alert Types */}
        <motion.div 
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.6 }}
          className="rounded-2xl bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 shadow-sm p-6"
        >
          <h3 className="text-lg font-bold text-gray-800 dark:text-white mb-6">Alert Types Breakdown</h3>
          <div className="space-y-4">
            {alertTypes.map((type, idx) => (
              <div key={idx} className="flex items-center justify-between p-3 rounded-xl hover:bg-gray-50 dark:hover:bg-slate-700 transition-colors">
                <div className="flex items-center gap-3">
                  <div className="w-10 h-10 bg-orange-50 dark:bg-orange-900/20 rounded-lg flex items-center justify-center text-orange-600 dark:text-orange-400">
                    <AlertTriangle className="w-5 h-5" />
                  </div>
                  <div>
                    <p className="font-semibold text-gray-900 dark:text-white">{type.type}</p>
                    <p className="text-xs text-gray-500 dark:text-slate-400">{type.count} alerts</p>
                  </div>
                </div>
                <span className={`text-sm font-semibold flex items-center gap-1 ${
                  type.change > 0 ? 'text-red-600 dark:text-red-400' : 'text-green-600 dark:text-green-400'
                }`}>
                  {type.change > 0 ? <TrendingUp className="w-4 h-4" /> : <TrendingDown className="w-4 h-4" />}
                  {Math.abs(type.change)}
                </span>
              </div>
            ))}
          </div>
        </motion.div>

        {/* Top Locations */}
        <motion.div 
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.7 }}
          className="lg:col-span-2 rounded-2xl bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 shadow-sm p-6"
        >
          <h3 className="text-lg font-bold text-gray-800 dark:text-white mb-6 flex items-center gap-2">
            <MapPin className="w-5 h-5 text-teal-600 dark:text-teal-400" />
            High-Activity Zones
          </h3>
          <div className="space-y-3">
            {topLocations.map((loc, idx) => (
              <motion.div 
                key={idx}
                initial={{ opacity: 0, x: -20 }}
                animate={{ opacity: 1, x: 0 }}
                transition={{ delay: 0.8 + (idx * 0.1) }}
                className="flex items-center justify-between p-4 rounded-xl bg-gray-50 dark:bg-slate-700/50 border border-gray-100 dark:border-slate-600"
              >
                <div className="flex items-center gap-4">
                  <div className="w-10 h-10 bg-white dark:bg-slate-600 rounded-full flex items-center justify-center shadow-sm text-teal-600 dark:text-teal-400">
                    <MapPin className="w-5 h-5" />
                  </div>
                  <div>
                    <p className="font-bold text-gray-900 dark:text-white">{loc.name}</p>
                    <p className="text-xs text-gray-500 dark:text-slate-400">{loc.incidents} incidents this week</p>
                  </div>
                </div>
                <span className={`text-xs px-3 py-1 rounded-full font-bold uppercase ${
                  loc.risk === 'high' ? 'bg-red-100 dark:bg-red-900/30 text-red-700 dark:text-red-400' :
                  loc.risk === 'medium' ? 'bg-amber-100 dark:bg-amber-900/30 text-amber-700 dark:text-amber-400' :
                  'bg-green-100 dark:bg-green-900/30 text-green-700 dark:text-green-400'
                }`}>
                  {loc.risk} Risk
                </span>
              </motion.div>
            ))}
          </div>
        </motion.div>
      </div>
    </div>
  );
};

export default AnalyticsPage;