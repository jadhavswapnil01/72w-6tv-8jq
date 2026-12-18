import { useMemo, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { motion } from 'framer-motion';
import {
  CheckCircle2, Clock, ExternalLink, HelpCircle, MapPin, Newspaper, RefreshCw, Search, ShieldCheck, XCircle,
} from 'lucide-react';
import { reviewAPI } from '../api/review';

const pct = (v) => `${Math.round((v || 0) * 100)}%`;

const since = (iso) => {
  if (!iso) return '';
  const m = Math.round((Date.now() - new Date(iso).getTime()) / 60000);
  if (m < 1) return 'just now';
  if (m < 60) return `${m} min ago`;
  if (m < 48 * 60) return `${Math.round(m / 60)} h ago`;
  return `${Math.round(m / 1440)} days ago`;
};

const severityLook = (s) =>
  s >= 0.8 ? ['Critical', 'bg-red-100 text-red-700 dark:bg-red-900/40 dark:text-red-300']
    : s >= 0.6 ? ['High', 'bg-orange-100 text-orange-700 dark:bg-orange-900/40 dark:text-orange-300']
      : s >= 0.4 ? ['Medium', 'bg-amber-100 text-amber-700 dark:bg-amber-900/40 dark:text-amber-300']
        : ['Low', 'bg-slate-100 text-slate-600 dark:bg-slate-800 dark:text-slate-300'];

const Meter = ({ label, value, color }) => (
  <div className="flex-1 min-w-[110px]">
    <div className="flex justify-between text-[11px] font-semibold text-gray-500 dark:text-slate-400">
      <span>{label}</span><span>{pct(value)}</span>
    </div>
    <div className="h-1.5 mt-1 rounded-full bg-gray-100 dark:bg-slate-800 overflow-hidden">
      <div className={`h-full rounded-full ${color}`} style={{ width: pct(value) }} />
    </div>
  </div>
);

const EventCard = ({ ev, onAct, busy }) => {
  const [note, setNote] = useState('');
  const [sevLabel, sevClass] = severityLook(ev.severity);
  const check = ev.check;
  return (
    <motion.div
      layout
      initial={{ opacity: 0, y: 8 }}
      animate={{ opacity: 1, y: 0 }}
      exit={{ opacity: 0, x: 40 }}
      className="bg-white dark:bg-slate-900 rounded-2xl border border-gray-100 dark:border-slate-800 shadow-sm p-5"
    >
      <div className="flex items-start gap-3">
        <div className="flex-1 min-w-0">
          <div className="flex flex-wrap items-center gap-2 mb-1">
            <span className={`text-[11px] font-bold px-2 py-0.5 rounded-full ${sevClass}`}>{sevLabel}</span>
            {ev.needs_person && (
              <span className="text-[11px] font-bold px-2 py-0.5 rounded-full bg-red-600 text-white">Needs you</span>
            )}
            <span className="text-[11px] font-semibold uppercase tracking-wide text-gray-400">
              {(ev.category || '').replace(/_/g, ' ')}
            </span>
          </div>
          <h3 className="font-bold text-gray-900 dark:text-white leading-snug">{ev.title}</h3>
          <div className="flex flex-wrap gap-x-4 gap-y-1 mt-1 text-xs text-gray-500 dark:text-slate-400">
            {(ev.place || ev.city) && (
              <span className="flex items-center gap-1"><MapPin size={12} />{[ev.place, ev.city].filter(Boolean).join(', ')}</span>
            )}
            {ev.starts && <span className="flex items-center gap-1"><Clock size={12} />{since(ev.starts)}</span>}
            <span className="flex items-center gap-1"><Newspaper size={12} />{ev.n_sources} sources</span>
          </div>
        </div>
      </div>

      {ev.summary && <p className="text-sm text-gray-600 dark:text-slate-300 mt-3 line-clamp-3">{ev.summary}</p>}

      <div className="flex flex-wrap gap-4 mt-4">
        <Meter label="Severity" value={ev.severity} color="bg-orange-500" />
        <Meter label="Confidence" value={ev.confidence} color="bg-teal-500" />
      </div>

      {check && (check.known?.length > 0 || check.unknown?.length > 0) && (
        <div className="grid sm:grid-cols-2 gap-3 mt-4">
          <div className="rounded-xl bg-emerald-50 dark:bg-emerald-900/20 p-3">
            <p className="text-[11px] font-bold uppercase text-emerald-700 dark:text-emerald-300 mb-1">What we know</p>
            {(check.known || []).slice(0, 4).map((k, i) => (
              <p key={i} className="text-xs text-gray-700 dark:text-slate-300 flex gap-1.5"><CheckCircle2 size={12} className="mt-0.5 shrink-0 text-emerald-600" />{k}</p>
            ))}
          </div>
          <div className="rounded-xl bg-amber-50 dark:bg-amber-900/20 p-3">
            <p className="text-[11px] font-bold uppercase text-amber-700 dark:text-amber-300 mb-1">Not known yet</p>
            {(check.unknown || []).slice(0, 4).map((k, i) => (
              <p key={i} className="text-xs text-gray-700 dark:text-slate-300 flex gap-1.5"><HelpCircle size={12} className="mt-0.5 shrink-0 text-amber-600" />{k}</p>
            ))}
          </div>
        </div>
      )}

      {ev.sources?.length > 0 && (
        <div className="mt-3 space-y-1">
          {ev.sources.slice(-3).map((s, i) => (
            <a key={i} href={s.url} target="_blank" rel="noreferrer"
              className="flex items-center gap-1.5 text-xs text-teal-700 dark:text-teal-300 hover:underline truncate">
              <ExternalLink size={12} className="shrink-0" />{s.outlet ? `${s.outlet}: ` : ''}{s.title || s.url}
            </a>
          ))}
        </div>
      )}

      <div className="flex flex-col sm:flex-row gap-2 mt-4">
        <input
          value={note}
          onChange={(e) => setNote(e.target.value)}
          placeholder="Note (optional): what you checked"
          className="flex-1 text-sm px-3 py-2 rounded-xl border border-gray-200 dark:border-slate-700 bg-gray-50 dark:bg-slate-800 dark:text-white"
        />
        <div className="flex gap-2">
          <button disabled={busy} onClick={() => onAct('confirm', ev.id, note)}
            className="flex items-center gap-1.5 px-3 py-2 rounded-xl bg-teal-600 hover:bg-teal-700 text-white text-sm font-semibold disabled:opacity-50">
            <ShieldCheck size={16} />Confirm
          </button>
          <button disabled={busy} onClick={() => onAct('refuted', ev.id, note)}
            className="flex items-center gap-1.5 px-3 py-2 rounded-xl bg-red-50 hover:bg-red-100 text-red-700 dark:bg-red-900/30 dark:text-red-300 text-sm font-semibold disabled:opacity-50">
            <XCircle size={16} />Not true
          </button>
          <button disabled={busy} onClick={() => onAct('over', ev.id, note)}
            className="px-3 py-2 rounded-xl bg-gray-100 hover:bg-gray-200 dark:bg-slate-800 dark:text-slate-200 text-sm font-semibold disabled:opacity-50">
            Over
          </button>
          <button disabled={busy} onClick={() => onAct('investigate', ev.id)} title="Ask Saarthi to check again now"
            className="p-2 rounded-xl bg-gray-100 hover:bg-gray-200 dark:bg-slate-800 dark:text-slate-200 disabled:opacity-50">
            <RefreshCw size={16} />
          </button>
        </div>
      </div>
    </motion.div>
  );
};

const ReviewPage = () => {
  const qc = useQueryClient();
  const [filter, setFilter] = useState('');
  const [toast, setToast] = useState(null);
  const { data = [], isLoading, isError, refetch, isFetching } = useQuery({
    queryKey: ['review-queue'],
    queryFn: () => reviewAPI.queue(80),
    refetchInterval: 60000,
  });
  const act = useMutation({
    mutationFn: ({ kind, id, note }) =>
      kind === 'confirm' ? reviewAPI.confirm(id, note)
        : kind === 'investigate' ? reviewAPI.investigate(id)
          : reviewAPI.close(id, kind, note),
    onSuccess: (_, { kind }) => {
      setToast({ confirm: 'Confirmed: phones see it as verified at their next sync',
        refuted: 'Marked not true: its zone leaves phones at their next sync',
        over: 'Marked over: its zone leaves phones at their next sync',
        investigate: 'Saarthi is checking it again' }[kind]);
      setTimeout(() => setToast(null), 3500);
      qc.invalidateQueries({ queryKey: ['review-queue'] });
    },
    onError: (e) => setToast(e?.response?.data?.detail || 'That did not work; try again'),
  });

  const shown = useMemo(() => {
    const f = filter.trim().toLowerCase();
    return f ? data.filter((e) => [e.title, e.place, e.city, e.category].join(' ').toLowerCase().includes(f)) : data;
  }, [data, filter]);
  const urgent = data.filter((e) => e.severity >= 0.6).length;

  return (
    <div className="h-full bg-gray-50 dark:bg-slate-950 flex flex-col">
      <div className="p-6 bg-white dark:bg-slate-900 border-b border-gray-200 dark:border-slate-800 shadow-sm">
        <div className="max-w-5xl mx-auto flex flex-col md:flex-row md:items-end gap-4">
          <div className="flex-1">
            <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Needs review</h1>
            <p className="text-gray-500 dark:text-slate-400 text-sm mt-1">
              Reports and news Saarthi is still checking. Travellers see these as "Checking" until you or the evidence decide.
            </p>
          </div>
          <div className="flex gap-3">
            <div className="px-4 py-2 rounded-xl bg-gray-100 dark:bg-slate-800 text-center">
              <p className="text-2xl font-extrabold text-gray-900 dark:text-white">{data.length}</p>
              <p className="text-[11px] text-gray-500">waiting</p>
            </div>
            <div className="px-4 py-2 rounded-xl bg-orange-50 dark:bg-orange-900/30 text-center">
              <p className="text-2xl font-extrabold text-orange-600">{urgent}</p>
              <p className="text-[11px] text-orange-700 dark:text-orange-300">high or critical</p>
            </div>
          </div>
        </div>
        <div className="max-w-5xl mx-auto mt-4 flex gap-2">
          <div className="flex-1 flex items-center gap-2 px-3 rounded-xl border border-gray-200 dark:border-slate-700 bg-gray-50 dark:bg-slate-800">
            <Search size={16} className="text-gray-400" />
            <input value={filter} onChange={(e) => setFilter(e.target.value)} placeholder="Filter by place, city or kind"
              className="flex-1 py-2 bg-transparent text-sm outline-none dark:text-white" />
          </div>
          <button onClick={() => refetch()} className="px-3 rounded-xl bg-gray-100 dark:bg-slate-800 dark:text-slate-200" title="Refresh">
            <RefreshCw size={16} className={isFetching ? 'animate-spin' : ''} />
          </button>
        </div>
      </div>

      <div className="flex-1 overflow-y-auto p-6">
        <div className="max-w-5xl mx-auto space-y-4">
          {isLoading && [0, 1, 2].map((i) => <div key={i} className="h-40 rounded-2xl bg-white dark:bg-slate-900 animate-pulse" />)}
          {isError && <p className="text-center text-red-600 py-10">Could not load the queue. Check the connection and refresh.</p>}
          {!isLoading && !isError && shown.length === 0 && (
            <div className="text-center py-16">
              <ShieldCheck size={40} className="mx-auto text-teal-500" />
              <p className="mt-3 font-semibold text-gray-800 dark:text-slate-200">Nothing waiting for review</p>
              <p className="text-sm text-gray-500">New reports and news appear here while Saarthi checks them.</p>
            </div>
          )}
          {shown.map((ev) => (
            <EventCard key={ev.id} ev={ev} busy={act.isPending}
              onAct={(kind, id, note) => act.mutate({ kind, id, note })} />
          ))}
        </div>
      </div>

      {toast && (
        <div className="fixed bottom-6 left-1/2 -translate-x-1/2 px-4 py-2 rounded-xl bg-gray-900 text-white text-sm shadow-lg">{toast}</div>
      )}
    </div>
  );
};

export default ReviewPage;
