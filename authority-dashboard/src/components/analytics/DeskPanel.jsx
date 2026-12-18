import { useQuery } from '@tanstack/react-query';
import { Link } from 'react-router-dom';
import { motion } from 'framer-motion';
import { AlertTriangle, Bot, CheckCircle2, MapPin, Newspaper, ShieldAlert, UserCheck } from 'lucide-react';
import { deskAPI } from '../../api/desk';

const ago = (ms) => {
  if (!ms) return '';
  const m = Math.round((Date.now() - ms) / 60000);
  if (m < 1) return 'just now';
  if (m < 60) return `${m} min ago`;
  if (m < 48 * 60) return `${Math.round(m / 60)} h ago`;
  return `${Math.round(m / 1440)} days ago`;
};

const Tile = ({ icon: Icon, label, value, tone }) => (
  <div className={`flex items-center gap-3 rounded-xl px-4 py-3 ${tone}`}>
    <Icon className="w-5 h-5 shrink-0" />
    <div>
      <div className="text-2xl font-bold leading-none">{value}</div>
      <div className="text-xs font-semibold mt-1 opacity-80">{label}</div>
    </div>
  </div>
);

const NeedRow = ({ item }) => {
  const isSos = item.kind === 'sos';
  const Icon = isSos ? ShieldAlert : Newspaper;
  const to = isSos ? '/alerts' : '/review';
  return (
    <Link
      to={to}
      className="flex items-start gap-3 p-3 rounded-xl border border-red-100 dark:border-red-900/40 bg-red-50/60 dark:bg-red-900/10 hover:bg-red-50 dark:hover:bg-red-900/20 transition-colors"
    >
      <Icon className="w-5 h-5 mt-0.5 text-red-600 dark:text-red-400 shrink-0" />
      <div className="min-w-0 flex-1">
        <div className="font-semibold text-gray-900 dark:text-white truncate">{item.title}</div>
        <div className="text-xs text-gray-600 dark:text-slate-300 mt-0.5">{item.why}</div>
        {item.lat != null && (
          <div className="text-[11px] text-gray-500 dark:text-slate-400 mt-1 flex items-center gap-1">
            <MapPin size={11} />{item.lat.toFixed(4)}, {item.lng.toFixed(4)}
          </div>
        )}
      </div>
      <span className="text-[11px] font-semibold text-red-700 dark:text-red-300 shrink-0">{isSos ? 'SOS' : 'Report'}</span>
    </Link>
  );
};

const LogRow = ({ e }) => (
  <div className="flex items-start gap-3 py-2 border-b last:border-0 border-gray-100 dark:border-slate-800">
    {e.needs
      ? <AlertTriangle className="w-4 h-4 mt-0.5 text-red-500 shrink-0" />
      : <CheckCircle2 className="w-4 h-4 mt-0.5 text-emerald-500 shrink-0" />}
    <div className="min-w-0 flex-1">
      <div className="text-sm text-gray-800 dark:text-slate-200">
        <span className="font-semibold capitalize">{e.action}</span>
        <span className="text-gray-500 dark:text-slate-400"> {e.kind === 'sos' ? 'SOS' : 'report'} #{e.ref}</span>
      </div>
      {e.reason && <div className="text-xs text-gray-500 dark:text-slate-400 truncate">{e.reason}</div>}
    </div>
    <span className="text-[11px] text-gray-400 shrink-0">{ago(e.at)}</span>
  </div>
);

// Saarthi runs the desk by itself; this panel shows what it did and the few things that need a person.
export const DeskPanel = () => {
  const { data, isLoading, isError } = useQuery({
    queryKey: ['desk'],
    queryFn: () => deskAPI.view(40),
    refetchInterval: 30000,
    staleTime: 15000,
  });
  const needs = data?.needs || [];
  const log = data?.log || [];
  return (
    <motion.div
      initial={{ opacity: 0, y: 10 }}
      animate={{ opacity: 1, y: 0 }}
      className="relative z-10 bg-white dark:bg-slate-900 rounded-2xl border border-gray-100 dark:border-slate-800 shadow-sm p-6"
    >
      <div className="flex items-center gap-3 mb-4">
        <div className="p-2 rounded-xl bg-teal-50 dark:bg-teal-900/30"><Bot className="w-5 h-5 text-teal-600 dark:text-teal-400" /></div>
        <div>
          <h2 className="text-lg font-bold text-gray-900 dark:text-white">Desk on autopilot</h2>
          <p className="text-xs text-gray-500 dark:text-slate-400">Saarthi follows up every SOS and settles reports itself. Only unclear ones wait for you.</p>
        </div>
      </div>

      <div className="grid grid-cols-2 md:grid-cols-3 gap-3 mb-5">
        <Tile icon={CheckCircle2} label="Handled today" value={data?.today?.handled ?? 0}
          tone="bg-emerald-50 text-emerald-700 dark:bg-emerald-900/20 dark:text-emerald-300" />
        <Tile icon={UserCheck} label="Needs you now" value={needs.length}
          tone={needs.length ? 'bg-red-50 text-red-700 dark:bg-red-900/20 dark:text-red-300' : 'bg-gray-50 text-gray-600 dark:bg-slate-800 dark:text-slate-300'} />
        <Tile icon={AlertTriangle} label="Handed over today" value={data?.today?.needs ?? 0}
          tone="bg-amber-50 text-amber-700 dark:bg-amber-900/20 dark:text-amber-300" />
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div>
          <h3 className="text-sm font-bold text-gray-700 dark:text-slate-200 mb-2">Needs you</h3>
          {isLoading && <div className="text-sm text-gray-400">Loading</div>}
          {isError && <div className="text-sm text-gray-500">The desk is not reachable right now.</div>}
          {!isLoading && !isError && needs.length === 0 && (
            <div className="flex items-center gap-2 text-sm text-gray-500 dark:text-slate-400 p-3 rounded-xl bg-gray-50 dark:bg-slate-800/60">
              <CheckCircle2 className="w-4 h-4 text-emerald-500" />Nothing waiting. Saarthi has it covered.
            </div>
          )}
          <div className="space-y-2">{needs.map((n) => <NeedRow key={`${n.kind}-${n.id}`} item={n} />)}</div>
        </div>
        <div>
          <h3 className="text-sm font-bold text-gray-700 dark:text-slate-200 mb-2">Recent decisions</h3>
          {log.length === 0 && !isLoading && (
            <div className="text-sm text-gray-500 dark:text-slate-400">No decisions yet.</div>
          )}
          <div className="max-h-72 overflow-y-auto pr-1">{log.slice(0, 25).map((e, i) => <LogRow key={`${e.at}-${i}`} e={e} />)}</div>
        </div>
      </div>
    </motion.div>
  );
};
