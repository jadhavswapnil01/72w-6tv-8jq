export const StatsWidget = ({ title, value, icon }) => {
  return (
    <div className="glass-panel p-4 rounded-lg">
      <h3 className="text-sm text-gray-400 mb-1">{title}</h3>
      <p className="text-2xl font-bold text-white">{value}</p>
    </div>
  );
};