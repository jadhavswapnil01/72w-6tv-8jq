import { format, formatDistanceToNow } from 'date-fns';

// Format timestamp to human readable
export const formatTimestamp = (timestamp) => {
  if (!timestamp) return 'N/A';
  return format(new Date(timestamp), 'MMM dd, yyyy HH:mm:ss');
};

// Format relative time
export const formatRelativeTime = (timestamp) => {
  if (!timestamp) return 'N/A';
  return formatDistanceToNow(new Date(timestamp), { addSuffix: true });
};

// Format alert severity color
export const getSeverityColor = (severity) => {
  const colors = {
    CRITICAL: 'text-neon-red',
    HIGH: 'text-orange-500',
    MEDIUM: 'text-neon-amber',
    LOW: 'text-blue-400'
  };
  return colors[severity] || 'text-gray-400';
};

// Format alert status badge
export const getStatusBadge = (status) => {
  const badges = {
    ACTIVE: 'bg-red-500/20 text-red-400 border-red-500/50',
    ACKNOWLEDGED: 'bg-yellow-500/20 text-yellow-400 border-yellow-500/50',
    RESOLVED: 'bg-green-500/20 text-green-400 border-green-500/50',
    FALSE_POSITIVE: 'bg-gray-500/20 text-gray-400 border-gray-500/50'
  };
  return badges[status] || badges.ACTIVE;
};

// Truncate text
export const truncate = (text, length = 50) => {
  if (!text || text.length <= length) return text;
  return text.substring(0, length) + '...';
};

// Format coordinates
export const formatCoordinates = (lat, lon) => {
  if (!lat || !lon) return 'N/A';
  return `${lat.toFixed(6)}, ${lon.toFixed(6)}`;
};