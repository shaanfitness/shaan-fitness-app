import { useMemo, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { supabase } from '../lib/supabase'
import { fmtDay, plusDays } from '../lib/dates'
import { isoWeekday } from '../lib/format'
import { memberPhotos, photoLink, TEXT_MEASUREMENTS, measurementUnit, type Measurement } from '../db/training'
import { ColumnChart, LineChart } from '../screens/staff/analysis/kit'
import { mLabel } from '../screens/staff/training/progress'
import { ShareButton } from './ShareCard'

// Plan › Progress (stage 1): training streaks with daily, weekly and monthly views; a trend line for any measurement;
// and before-and-after photos side by side.

interface Day { d: string; gym: boolean; workout: boolean }
const n1 = (n: number) => Math.round(n * 10) / 10
const monday = (d: string) => plusDays(d, 1 - isoWeekday(d))

function Chips<T extends string>({ items, value, onChange, label }: { items: { v: T; label: string }[]; value: T; onChange: (v: T) => void; label: string }) {
  return (
    <div role="radiogroup" aria-label={label} className="flex flex-wrap gap-1.5">
      {items.map((x) => (
        <button key={x.v} type="button" role="radio" aria-checked={value === x.v} onClick={() => onChange(x.v)}
          className={`rounded-full border px-3 py-1.5 text-[12px] font-semibold ${value === x.v ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{x.label}</button>
      ))}
    </div>
  )
}

/** Day streak: training days in a row back from today; Sundays (the gym is closed) and today (still time) don't break it. */
export function dayStreak(trained: Set<string>, today: string) {
  let n = 0
  for (let d = today, i = 0; i < 800; i++, d = plusDays(d, -1)) {
    if (trained.has(d)) { n++; continue }
    if (d === today || isoWeekday(d) === 7) continue
    break
  }
  return n
}
/** Week streak: weeks in a row with at least `goal` training days; this week counts once it gets there. */
export function weekStreak(trained: Set<string>, today: string, goal = 3) {
  let n = 0
  for (let w = monday(today), i = 0; i < 120; i++, w = plusDays(w, -7)) {
    const days = Array.from({ length: 7 }, (_, k) => plusDays(w, k)).filter((d) => trained.has(d)).length
    if (days >= goal) { n++; continue }
    if (i === 0) continue
    break
  }
  return n
}
function bestRun(trained: Set<string>, from: string, today: string) {
  let best = 0; let run = 0
  for (let d = from; d <= today; d = plusDays(d, 1)) {
    if (trained.has(d)) { run++; best = Math.max(best, run) } else if (isoWeekday(d) !== 7) run = 0
  }
  return best
}

export function Streaks() {
  const { t } = useTranslation()
  const [view, setView] = useState<'daily' | 'weekly' | 'monthly'>('daily')
  const q = useQuery({
    queryKey: ['training-days'], retry: false,
    queryFn: async () => {
      const r = await supabase.rpc('my_training_days', { p_days: 400 })
      if (r.error) { if (/could not find the function|schema cache/i.test(r.error.message)) return null; throw new Error(r.error.message) }
      return r.data as { today: string | null; from: string; days: Day[] }
    },
  })
  const data = q.data
  const calc = useMemo(() => {
    if (!data?.today) return null
    const byDay = new Map(data.days.map((x) => [x.d, x]))
    const trained = new Set(byDay.keys())
    const today = data.today
    const month0 = today.slice(0, 8) + '01'
    const weeks = Array.from({ length: 12 }, (_, i) => plusDays(monday(today), -7 * (11 - i)))
    const y0 = Number(month0.slice(0, 4)); const m0 = Number(month0.slice(5, 7)) - 1
    const months = Array.from({ length: 6 }, (_, i) => { const k = y0 * 12 + m0 - (5 - i); return `${Math.floor(k / 12)}-${String((k % 12) + 1).padStart(2, '0')}-01` })
    return {
      byDay, today, month0,
      day: dayStreak(trained, today), week: weekStreak(trained, today), best: bestRun(trained, data.from, today),
      thisMonth: [...trained].filter((d) => d >= month0).length,
      weeks: weeks.map((w) => ({ w, n: Array.from({ length: 7 }, (_, k) => plusDays(w, k)).filter((d) => trained.has(d)).length })),
      months: months.map((m) => ({ m, n: [...trained].filter((d) => d.startsWith(m.slice(0, 7))).length })),
    }
  }, [data])
  if (q.isLoading || !calc) return null
  const first = isoWeekday(calc.month0)
  const daysInMonth = new Date(Number(calc.month0.slice(0, 4)), Number(calc.month0.slice(5, 7)), 0).getDate()
  return (
    <section className="card flex flex-col gap-3 p-4" data-streaks aria-labelledby="streak-h">
      <h2 id="streak-h" className="m-0 text-[16px] font-bold">{t('progress.streaks')}</h2>
      <dl className="m-0 grid grid-cols-3 gap-2 text-center">
        {([['day', calc.day, t('progress.dayStreak')], ['week', calc.week, t('progress.weekStreak')], ['best', calc.best, t('progress.bestStreak')]] as const).map(([k, v, l]) => (
          <div key={k} className="rounded-xl bg-surface-2 px-1 py-2.5" data-streak={k}>
            <dd className="m-0 text-[26px] leading-none font-bold tabular-nums text-gold">{v}</dd>
            <dt className="mt-1 text-[11px] leading-tight text-muted">{l}</dt>
          </div>
        ))}
      </dl>
      <p className="m-0 text-[12px] text-muted">{t('progress.streakNote')}</p>
      <Chips label={t('progress.view')} value={view} onChange={setView}
        items={[{ v: 'daily', label: t('progress.daily') }, { v: 'weekly', label: t('progress.weekly') }, { v: 'monthly', label: t('progress.monthly') }]} />
      {view === 'daily' && (
        <div data-month-grid>
          <p className="m-0 mb-2 text-[13px] font-semibold">{fmtDay(calc.month0, 'MMMM yyyy')} · {t('progress.daysTrained', { count: calc.thisMonth })}</p>
          <div className="grid grid-cols-7 gap-1 text-center text-[11px] text-muted" aria-hidden="true">
            {[1, 2, 3, 4, 5, 6, 7].map((d) => <span key={d}>{fmtDay(plusDays('2026-12-07', d - 1), 'EEEEE')}</span>)}
          </div>
          <ol className="m-0 mt-1 grid list-none grid-cols-7 gap-1 p-0">
            {Array.from({ length: first - 1 }, (_, i) => <li key={`x${i}`} aria-hidden="true" />)}
            {Array.from({ length: daysInMonth }, (_, i) => {
              const d = plusDays(calc.month0, i)
              const x = calc.byDay.get(d)
              const future = d > calc.today
              return (
                <li key={d} title={fmtDay(d, 'EEE d MMM')} data-day={d} data-trained={x ? 'yes' : 'no'}
                  className={`flex aspect-square items-center justify-center rounded-lg text-[12px] font-semibold tabular-nums ${
                    x?.gym ? 'bg-gold text-on-gold' : x ? 'border-2 border-gold text-gold' : future ? 'text-muted opacity-50' : 'bg-surface-2 text-muted'} ${d === calc.today ? 'ring-2 ring-ink/60' : ''}`}>
                  <span className="sr-only">{fmtDay(d, 'EEE d MMM')}: {x ? (x.gym ? t('progress.atGym') : t('progress.onOwn')) : t('progress.rest')}</span>
                  <span aria-hidden="true">{Number(d.slice(8))}</span>
                </li>
              )
            })}
          </ol>
          <p className="m-0 mt-2 flex flex-wrap gap-3 text-[11px] text-muted">
            <span><span className="mr-1 inline-block h-2.5 w-2.5 rounded-sm bg-gold align-middle" />{t('progress.atGym')}</span>
            <span><span className="mr-1 inline-block h-2.5 w-2.5 rounded-sm border-2 border-gold align-middle" />{t('progress.onOwn')}</span>
          </p>
        </div>
      )}
      {view === 'weekly' && (
        <ColumnChart caption={t('progress.weeklyCaption')} labels={calc.weeks.map((w) => fmtDay(w.w, 'd MMM'))} titles={calc.weeks.map((w) => t('progress.weekOf', { date: fmtDay(w.w, 'd MMM') }))}
          series={[{ name: t('progress.days'), values: calc.weeks.map((w) => w.n) }]} height={170} />
      )}
      {view === 'monthly' && (
        <ColumnChart caption={t('progress.monthlyCaption')} labels={calc.months.map((m) => fmtDay(m.m, 'MMM'))} titles={calc.months.map((m) => fmtDay(m.m, 'MMMM yyyy'))}
          series={[{ name: t('progress.days'), values: calc.months.map((m) => m.n) }]} height={170} />
      )}
    </section>
  )
}

/** A trend line for any measurement they have at least twice, over the last month, three months or everything. */
export function MeasurementTrend({ rows }: { rows: Measurement[] }) {
  const { t } = useTranslation()
  const keys = useMemo(() => {
    const count = new Map<string, number>()
    for (const m of rows) for (const [k, v] of Object.entries(m.vals)) if (!TEXT_MEASUREMENTS.has(k) && v !== '' && !Number.isNaN(Number(v))) count.set(k, (count.get(k) ?? 0) + 1)
    const ks = [...count].filter(([, n]) => n >= 2).map(([k]) => k)
    return ks.includes('weight_kg') ? ['weight_kg', ...ks.filter((k) => k !== 'weight_kg')] : ks
  }, [rows])
  const [key, setKey] = useState<string | null>(null)
  const [range, setRange] = useState<'1m' | '3m' | 'all'>('all')
  const k = key && keys.includes(key) ? key : keys[0]
  if (!k) return <p className="m-0 text-[13px] text-muted">{t('plan.chartLater')}</p>
  const since = range === 'all' ? '' : plusDays(rows[0]?.measured_on ?? '', range === '1m' ? -30 : -91)
  const pts = rows.filter((m) => m.vals[k] !== undefined && m.vals[k] !== '' && m.measured_on >= since).slice(0, 80).reverse()
  const unit = measurementUnit(k)
  const first = pts.length ? Number(pts[0].vals[k]) : 0
  const last = pts.length ? Number(pts[pts.length - 1].vals[k]) : 0
  return (
    <div className="flex flex-col gap-3" data-trend>
      <Chips label={t('progress.measure')} value={k} onChange={setKey} items={keys.map((x) => ({ v: x, label: mLabel(x) }))} />
      <Chips label={t('progress.range')} value={range} onChange={setRange}
        items={[{ v: '1m', label: t('progress.month1') }, { v: '3m', label: t('progress.month3') }, { v: 'all', label: t('progress.all') }]} />
      {pts.length < 2 ? <p className="m-0 text-[13px] text-muted">{t('progress.fewPoints')}</p> : (
        <>
          <p className="m-0 text-[13px]" data-trend-change>
            {t('progress.change', { from: fmtDay(pts[0].measured_on, 'd MMM'), change: `${last - first > 0 ? '+' : ''}${n1(last - first)}${unit === '%' ? '%' : unit ? ` ${unit}` : ''}` })}
          </p>
          <LineChart fit caption={mLabel(k)} labels={pts.map((m) => fmtDay(m.measured_on, 'd MMM'))} titles={pts.map((m) => fmtDay(m.measured_on))}
            series={[{ name: mLabel(k), values: pts.map((m) => Number(m.vals[k])) }]} format={(n) => `${n1(n)}${unit === '%' ? '%' : unit ? ` ${unit}` : ''}`} height={200} />
        </>
      )}
    </div>
  )
}

/** Two progress photos side by side (first and latest unless they pick others), with the weight change between them. */
export function BeforeAfter({ memberId, rows }: { memberId: string; rows: Measurement[] }) {
  const { t } = useTranslation()
  const photos = useQuery({ queryKey: ['progress-photos', memberId], queryFn: () => memberPhotos(memberId) })
  const list = useMemo(() => [...(photos.data ?? [])].sort((a, b) => a.created_at.localeCompare(b.created_at)), [photos.data])
  const [pick, setPick] = useState<{ a: string | null; b: string | null }>({ a: null, b: null })
  const a = list.find((p) => p.id === pick.a) ?? list[0]
  const b = list.find((p) => p.id === pick.b) ?? list[list.length - 1]
  const links = useQuery({
    queryKey: ['before-after', a?.path, b?.path], enabled: !!a && !!b && a.id !== b.id, staleTime: 50 * 60_000,
    queryFn: async () => ({ a: await photoLink(a!.path).catch(() => ''), b: await photoLink(b!.path).catch(() => '') }),
  })
  if (list.length < 2 || !a || !b) return <p className="m-0 text-[13px] text-muted">{t('progress.twoPhotos')}</p>
  // The weight measured with the photo, else the measurement nearest its date.
  const weightFor = (p: typeof a) => {
    const at = +new Date(p.created_at)
    const m = rows.find((r) => r.id === p.measurement_id && r.weight_kg != null)
      ?? [...rows].filter((r) => r.weight_kg != null).sort((x, y) => Math.abs(+new Date(x.measured_on) - at) - Math.abs(+new Date(y.measured_on) - at))[0]
    return m?.weight_kg != null ? Number(m.weight_kg) : null
  }
  const wa = weightFor(a); const wb = weightFor(b)
  const days = Math.round((+new Date(b.created_at) - +new Date(a.created_at)) / 86_400_000)
  const opts = list.map((p) => ({ value: p.id, label: fmtDay(p.created_at, 'd MMM yyyy') }))
  return (
    <div className="flex flex-col gap-3" data-before-after>
      <div className="grid grid-cols-2 gap-2">
        {([['a', a, wa, t('progress.before')], ['b', b, wb, t('progress.after')]] as const).map(([k, p, w, label]) => (
          <figure key={k} className="m-0 flex flex-col gap-1.5">
            <div className="relative overflow-hidden rounded-xl bg-surface-2">
              {links.data?.[k] ? <img src={links.data[k]} alt={`${label}: ${fmtDay(p.created_at, 'd MMM yyyy')}`} className="aspect-[3/4] w-full object-cover" />
                : <div className="aspect-[3/4] w-full" />}
              <span className="absolute top-2 left-2 rounded-full bg-black/60 px-2.5 py-1 text-[11px] font-semibold text-white">{label}</span>
            </div>
            <figcaption className="text-[12px]">
              <label className="sr-only" htmlFor={`ba-${k}`}>{label}</label>
              <select id={`ba-${k}`} className="input h-10 text-[13px]" value={p.id} onChange={(e) => setPick((x) => ({ ...x, [k]: e.target.value }))}>
                {opts.map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}
              </select>
              {w != null && <span className="mt-1 block text-muted">{n1(w)} kg</span>}
            </figcaption>
          </figure>
        ))}
      </div>
      {days > 0 && <p className="m-0 text-[13px] font-semibold" data-ba-change>
        {t('progress.between', { count: days })}{wa != null && wb != null && wa !== wb ? ` · ${wb - wa > 0 ? '+' : ''}${n1(wb - wa)} kg` : ''}
      </p>}
      {links.data?.a && links.data?.b && (
        <ShareButton card={{ kind: 'beforeAfter', a: links.data.a, b: links.data.b, aLabel: t('progress.before'), bLabel: t('progress.after'),
          change: `${t('progress.between', { count: days })}${wa != null && wb != null && wa !== wb ? ` · ${wb - wa > 0 ? '+' : ''}${n1(wb - wa)} kg` : ''}` }} />
      )}
    </div>
  )
}
