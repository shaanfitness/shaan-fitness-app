import { useMemo, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { bestsText, exerciseHistory, saveSets, setsText, type Bests, type ExStats, type HistoryDay, type LoggedSet } from '../db/sets'
import { fmtDay } from '../lib/dates'
import { haptic } from '../lib/haptics'
import { Notice } from './controls'
import { Icon, Sheet } from './ui'
import { useToast } from './toast'

// The workout logger's sheet (part 42): today's sets of one exercise as kg × reps (or seconds), with last time and the
// personal bests above, and a History tab drawing the heaviest set (or most reps) of every day it was done.
type Row = { kg: string; reps: string; secs: string }
const str = (n: number | null | undefined) => (n == null || Number(n) === 0 ? '' : String(Number(n)))
const numOrNull = (s: string) => { const n = Number(s.replace(',', '.')); return s.trim() === '' || !Number.isFinite(n) || n < 0 ? null : n }

export interface Planned { sets?: number | null; reps?: number | null; kg?: number | null; secs?: number | null }

function startRows(stats: ExStats | undefined, planned: Planned, timed: boolean): Row[] {
  if (stats?.today.length) return stats.today.map((s) => ({ kg: str(s.kg), reps: str(s.reps), secs: str(s.secs) }))
  const last = stats?.last?.sets ?? []
  const n = Math.min(Math.max(planned.sets || last.length || 3, 1), 12)
  return Array.from({ length: n }, (_, i) => {
    const l = last[i] ?? last[last.length - 1]
    return { kg: str(l?.kg ?? planned.kg), reps: timed ? '' : str(planned.reps ?? l?.reps), secs: timed ? str(planned.secs ?? l?.secs) : '' }
  })
}

export function ExerciseLine({ stats }: { stats: ExStats | undefined }) {
  const { t } = useTranslation()
  if (!stats) return null
  const today = stats.today.length ? t('log.today', { sets: setsText(stats.today) }) : ''
  const last = stats.last ? t('log.lastShort', { sets: setsText(stats.last.sets) }) : ''
  const best = bestsText(stats.best, t)
  const text = [today || last, best ? t('log.best', { what: best }) : ''].filter(Boolean).join(' · ')
  return text ? <div className="text-[12px] text-gold" data-ex-line>{text}</div> : null
}

export function SetLogger({ open, onClose, name, part, itemId, planned, timed, stats, onSaved }: {
  open: boolean; onClose: () => void; name: string; part?: string | null; itemId?: string | null; planned: Planned; timed: boolean
  stats: ExStats | undefined; onSaved?: () => void
}) {
  return (
    <Sheet open={open} onClose={onClose} title={name} wide>
      {open && <LoggerBody name={name} part={part} itemId={itemId} planned={planned} timed={timed} stats={stats} onDone={() => { onSaved?.(); onClose() }} />}
    </Sheet>
  )
}

function LoggerBody({ name, part, itemId, planned, timed, stats, onDone }: {
  name: string; part?: string | null; itemId?: string | null; planned: Planned; timed: boolean; stats: ExStats | undefined; onDone: () => void
}) {
  const { t } = useTranslation()
  const toast = useToast()
  const qc = useQueryClient()
  const [tab, setTab] = useState<'log' | 'history'>('log')
  const [rows, setRows] = useState<Row[]>(() => startRows(stats, planned, timed))
  const [error, setError] = useState<string | null>(null)
  const setRow = (i: number, k: keyof Row, v: string) => setRows((r) => r.map((x, j) => (j === i ? { ...x, [k]: v } : x)))
  const save = useMutation({
    mutationFn: () => {
      const sets: LoggedSet[] = rows.map((r) => ({ kg: numOrNull(r.kg), reps: timed ? null : numOrNull(r.reps), secs: timed ? numOrNull(r.secs) : null }))
      if (rows.some((r) => [r.kg, r.reps, r.secs].some((v) => v.trim() !== '' && numOrNull(v) === null))) throw new Error(t('log.badNumber'))
      return saveSets({ name, part, itemId, sets })
    },
    onSuccess: async (r) => {
      await Promise.all(['exercise-stats', 'workout-logs', 'muscle-week', 'today-rings', 'workout-analysis', 'my-bests', 'ex-history'].map((k) => qc.invalidateQueries({ queryKey: [k] })))
      const nb = bestsText(r.new, t)
      if (nb) { haptic('success'); toast(t('log.newBest', { what: nb })) } else { haptic('tap'); toast(t('log.saved')) }
      onDone()
    },
    onError: (e: Error) => { haptic('warning'); setError(e.message) },
  })
  const best = stats ? bestsText(stats.best, t) : ''
  return (
    <div className="flex flex-col gap-4" data-set-logger>
      <div className="flex flex-col gap-0.5 text-[13px]">
        {stats?.last ? <p className="m-0" data-last>{t('log.last', { date: fmtDay(stats.last.date, 'd MMM'), sets: setsText(stats.last.sets) })}</p>
          : <p className="m-0 text-muted">{t('log.first')}</p>}
        {best && <p className="m-0 font-semibold text-gold" data-best>{t('log.best', { what: best })}</p>}
      </div>
      <div className="flex gap-1 rounded-2xl border border-line bg-surface p-1" role="tablist">
        {(['log', 'history'] as const).map((k) => (
          <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setTab(k)}
            className={`flex-1 rounded-xl px-3 py-2 text-[13px] font-semibold ${tab === k ? 'bg-surface-3 text-gold' : 'text-muted'}`}>{t(k === 'log' ? 'log.tabLog' : 'log.tabHistory')}</button>
        ))}
      </div>
      {tab === 'log' ? (
        <>
          <ol className="m-0 flex list-none flex-col gap-2 p-0">
            {rows.map((r, i) => (
              <li key={i} className="flex items-center gap-2" data-set-row={i + 1}>
                <span className="w-12 shrink-0 text-[13px] font-semibold text-muted">{t('log.set', { n: i + 1 })}</span>
                <label className="flex flex-1 items-center gap-1.5">
                  <span className="sr-only">{t('log.kgFor', { n: i + 1 })}</span>
                  <input className="input text-center" inputMode="decimal" value={r.kg} placeholder="—" onChange={(e) => setRow(i, 'kg', e.target.value)} data-kg />
                  <span className="text-[12px] text-muted">kg</span>
                </label>
                <span className="text-muted">×</span>
                {timed ? (
                  <label className="flex flex-1 items-center gap-1.5">
                    <span className="sr-only">{t('log.secsFor', { n: i + 1 })}</span>
                    <input className="input text-center" inputMode="numeric" value={r.secs} onChange={(e) => setRow(i, 'secs', e.target.value)} data-secs />
                    <span className="text-[12px] text-muted">s</span>
                  </label>
                ) : (
                  <label className="flex flex-1 items-center gap-1.5">
                    <span className="sr-only">{t('log.repsFor', { n: i + 1 })}</span>
                    <input className="input text-center" inputMode="numeric" value={r.reps} onChange={(e) => setRow(i, 'reps', e.target.value)} data-reps />
                    <span className="text-[12px] text-muted">{t('log.reps')}</span>
                  </label>
                )}
                <button type="button" className="icon-btn shrink-0" aria-label={t('log.remove', { n: i + 1 })} disabled={rows.length === 1}
                  onClick={() => setRows((x) => x.filter((_, j) => j !== i))}><Icon name="close" size={16} /></button>
              </li>
            ))}
          </ol>
          <p className="m-0 text-[12px] text-muted">{t('log.weightHint')}</p>
          {error && <Notice tone="error">{error}</Notice>}
          <div className="flex flex-wrap gap-2">
            <button type="button" className="btn btn-sm" disabled={rows.length >= 30} data-add-set
              onClick={() => setRows((x) => [...x, { ...(x[x.length - 1] ?? { kg: '', reps: '', secs: '' }) }])}><Icon name="plus" size={16} />{t('log.addSet')}</button>
            <button type="button" className="btn-gold flex-1" disabled={save.isPending} onClick={() => { setError(null); save.mutate() }} data-save-sets>
              {save.isPending ? t('log.saving') : t('log.save')}
            </button>
          </div>
        </>
      ) : <History name={name} timed={timed} />}
    </div>
  )
}

function History({ name, timed }: { name: string; timed: boolean }) {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['ex-history', name], queryFn: () => exerciseHistory(name) })
  const days = q.data ?? []
  if (q.isLoading) return <p className="m-0 text-[13px] text-muted">{t('log.loading')}</p>
  if (q.error) return <Notice tone="error">{(q.error as Error).message}</Notice>
  if (!days.length) return <p className="m-0 text-[13px] text-muted">{t('log.noHistory')}</p>
  const weighted = days.some((d) => Number(d.top_kg) > 0)
  const metric = (d: HistoryDay) => (timed ? Number(d.secs ?? 0) : weighted ? Number(d.top_kg ?? 0) : Number(d.reps ?? 0))
  const label = timed ? t('log.chartSecs') : weighted ? t('log.chartTop') : t('log.chartReps')
  return (
    <div className="flex flex-col gap-3" data-ex-history>
      {days.length > 1 && <TrendLine days={[...days].reverse()} value={metric} label={label} unit={timed ? 's' : weighted ? 'kg' : ''} />}
      <ul className="m-0 flex list-none flex-col gap-1.5 p-0">
        {days.map((d) => (
          <li key={d.date} className="flex items-baseline justify-between gap-3 rounded-xl bg-surface-2 px-3 py-2 text-[13px]">
            <span className="font-semibold">{fmtDay(d.date, 'EEE d MMM')}</span>
            <span className="text-right">{setsText(d.sets)}{Number(d.volume) > 0 && <span className="block text-[11px] text-muted">{t('log.volume', { kg: Math.round(Number(d.volume)).toLocaleString('en-IN') })}</span>}</span>
          </li>
        ))}
      </ul>
    </div>
  )
}

function TrendLine({ days, value, label, unit }: { days: HistoryDay[]; value: (d: HistoryDay) => number; label: string; unit: string }) {
  const pts = useMemo(() => {
    const vs = days.map(value)
    const lo = Math.min(...vs); const hi = Math.max(...vs)
    const span = hi - lo || 1
    return vs.map((v, i) => ({ x: 12 + (i * 276) / Math.max(1, vs.length - 1), y: 96 - ((v - lo) / span) * 76, v }))
  }, [days, value])
  const last = pts[pts.length - 1]
  return (
    <figure className="m-0 rounded-2xl border border-line p-3">
      <figcaption className="mb-1 flex justify-between text-[12px] text-muted"><span>{label}</span><span className="font-semibold text-ink">{last.v} {unit}</span></figcaption>
      <svg viewBox="0 0 300 108" className="block h-auto w-full" role="img" aria-label={`${label}: ${pts.map((p) => p.v).join(', ')} ${unit}`}>
        <polyline points={pts.map((p) => `${p.x},${p.y}`).join(' ')} fill="none" stroke="var(--color-gold)" strokeWidth="2.5" strokeLinejoin="round" strokeLinecap="round" />
        {pts.map((p, i) => <circle key={i} cx={p.x} cy={p.y} r={i === pts.length - 1 ? 4.5 : 3} fill={i === pts.length - 1 ? 'var(--color-gold)' : 'var(--color-surface)'} stroke="var(--color-gold)" strokeWidth="2" />)}
      </svg>
    </figure>
  )
}

export type { Bests }
