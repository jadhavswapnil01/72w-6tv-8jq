export const SafetyGauge = ({ score }) => {
  const radius = 70;
  const circumference = 2 * Math.PI * radius;
  const offset = circumference - (score / 100) * circumference;
  
  const getColor = (score) => {
    if (score >= 80) return '#10b981'; // Emerald 500
    if (score >= 60) return '#f59e0b'; // Amber 500
    return '#ef4444'; // Red 500
  };

  return (
    <div className="relative flex items-center justify-center">
      <svg width="180" height="180" className="transform -rotate-90">
        {/* Background track - Lighter in light mode, Darker/Slate in dark mode */}
        <circle
          cx="90"
          cy="90"
          r={radius}
          fill="none"
          className="stroke-gray-100 dark:stroke-slate-700 transition-colors duration-300"
          strokeWidth="12"
          strokeLinecap="round"
        />
        {/* Progress Value */}
        <circle
          cx="90"
          cy="90"
          r={radius}
          fill="none"
          stroke={getColor(score)}
          strokeWidth="12"
          strokeDasharray={circumference}
          strokeDashoffset={offset}
          strokeLinecap="round"
          className="transition-all duration-1000 ease-out shadow-lg"
        />
      </svg>
      
      <div className="absolute inset-0 flex flex-col items-center justify-center">
        {/* Score Text - Gray-900 in Light Mode, White in Dark Mode */}
        <span className="text-5xl font-bold text-gray-900 dark:text-white transition-colors duration-300">
          {score}
        </span>
        
        {/* Label Text */}
        <span className="text-sm font-medium text-gray-400 dark:text-slate-400 uppercase tracking-wider mt-1">
          Safety Score
        </span>
        
        <div className={`mt-2 px-3 py-1 rounded-full text-xs font-bold ${
          score >= 80 ? 'bg-green-100 dark:bg-green-900/30 text-green-700 dark:text-green-400' :
          score >= 60 ? 'bg-yellow-100 dark:bg-yellow-900/30 text-yellow-700 dark:text-yellow-400' :
          'bg-red-100 dark:bg-red-900/30 text-red-700 dark:text-red-400'
        }`}>
          {score >= 80 ? 'EXCELLENT' : score >= 60 ? 'GOOD' : 'POOR'}
        </div>
      </div>
    </div>
  );
};