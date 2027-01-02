import './day.css'
import type { ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { AlertsBell } from '../screens/staff/Alerts'
import { fmtDay } from '../lib/dates'
import { useDay, type Slot } from './day'
import type { LookId } from './look'
import { LookPicker } from './LookPicker'
import { inr, many, moneyLine, NextPerson } from './parts'

// The dashboard in every style that has no scene of its own. The numbers are the same; how the day is drawn depends on the
// style: people stacked in columns, bubbles that fill as people come, planets on an arc, or a departure board.
type Figure = 'columns' | 'bubbles' | 'orbit' | 'board'
const FIGURE: Partial<Record<LookId, Figure>> = {
  clay: 'bubbles', bloom: 'bubbles', aurora: 'bubbles', ocean: 'bubbles', dawn: 'bubbles',
  orbit: 'orbit', night: 'orbit', violet: 'orbit',
  volt: 'board', ember: 'board', relief: 'board',
}
const short = (s: Slot) => s.label.replace(':00', '')
const said = (s: Slot) => s.state === 'ahead' ? `${s.expected} due` : `${s.came} of ${s.expected} came`

function Columns({ slots }: { slots: Slot[] }) {
  const most = Math.max(8, ...slots.map((s) => s.expected))
  return (
    <ul className="m-0 flex h-[300px] list-none items-end gap-1.5 overflow-x-auto p-0 pb-1 sm:gap-2.5" data-day-figure="columns">
      {slots.map((s, i) => (
        <li key={s.start} className="flex h-full min-w-[34px] flex-1 flex-col items-center justify-end gap-2" aria-label={`${s.label}: ${said(s)}`}>
          <span className="text-[14px] font-bold tabular-nums">{s.state === 'ahead' ? s.expected : `${s.came}/${s.expected}`}</span>
          <span className="dy-col relative w-full overflow-hidden rounded-[12px] border border-line-strong" style={{ height: `${Math.max(7, (s.expected / most) * 76)}%`, animationDelay: `${i * 35}ms` }}>
            <span className={`absolute inset-x-0 bottom-0 ${s.state === 'on' ? 'bg-stripe' : 'bg-gold'}`} style={{ height: `${(s.came / Math.max(1, s.expected)) * 100}%` }} />
          </span>
          <span className={`whitespace-nowrap text-[12px] ${s.state === 'on' ? 'font-bold text-ink' : 'text-muted'}`}>{short(s).replace(' ', '\u00a0')}</span>
        </li>
      ))}
    </ul>
  )
}
function Bubbles({ slots }: { slots: Slot[] }) {
  const most = Math.max(6, ...slots.map((s) => s.expected))
  return (
    <ul className="m-0 flex list-none flex-wrap items-center justify-center gap-3 p-0 py-3 sm:gap-4" data-day-figure="bubbles">
      {slots.map((s, i) => {
        const d = 76 + Math.sqrt(s.expected / most) * 78, part = s.came / Math.max(1, s.expected)
        return (
          <li key={s.start} className="dy-bub relative isolate flex flex-col items-center justify-center overflow-hidden rounded-full border-2 border-gold bg-surface text-center" style={{ width: d, height: d, animationDelay: `${i * 45}ms` }} aria-label={`${s.label}: ${said(s)}`}>
            {s.state !== 'ahead' && <span aria-hidden className={`absolute inset-x-0 bottom-0 -z-10 bg-accent-tint ${s.state === 'on' ? 'dy-rise' : ''}`} style={{ height: `${part * 100}%` }} />}
            <b className="text-[24px] leading-none tabular-nums">{s.state === 'ahead' ? s.expected : s.came}</b>
            <span className="mt-1 text-[12px] leading-tight text-ink-soft">{short(s)}</span>
          </li>
        )
      })}
    </ul>
  )
}
function Orbit({ slots, now }: { slots: Slot[]; now: number }) {
  const first = slots[0].start, span = Math.max(60, slots[slots.length - 1].start - first), most = Math.max(6, ...slots.map((s) => s.expected))
  // Three arcs, a planet for each start time, left to right through the day; neighbours sit on different arcs.
  const at = (m: number, ring: number) => { const a = Math.PI * (1 - Math.min(1, Math.max(0, (m - first) / span)) * .92 - .04), r = [236, 186, 136][ring]; return [300 + r * 1.12 * Math.cos(a), 290 - r * Math.sin(a)] as const }
  const sun = slots.reduce((n, s) => n + s.came, 0)
  return (
    <svg viewBox="0 0 600 330" className="block w-full overflow-visible" role="img" aria-label={slots.map((s) => `${s.label}, ${said(s)}`).join('; ')} data-day-figure="orbit">
      {[236, 186, 136].map((r, i) => <path key={r} d={`M${300 - r * 1.12} 290 A${r * 1.12} ${r} 0 0 1 ${300 + r * 1.12} 290`} fill="none" stroke="var(--color-line-strong)" strokeDasharray={i === 1 ? '3 10' : undefined} />)}
      <circle cx="300" cy="290" r="58" fill="var(--color-gold)" /><text x="300" y="288" textAnchor="middle" fontSize="38" fontWeight="700" fill="var(--color-on-gold)">{sun}</text><text x="300" y="312" textAnchor="middle" fontSize="14" fill="var(--color-on-gold)">came</text>
      {slots.map((s, i) => {
        const [x, y] = at(s.start, i % 3), r = 15 + Math.sqrt(s.expected / most) * 13
        return (
          <g key={s.start} className="dy-planet" style={{ animationDelay: `${i * 50}ms` }}>
            <circle cx={x} cy={y} r={r} fill={s.state === 'ahead' ? 'var(--color-surface)' : 'var(--color-gold)'} stroke="var(--color-gold)" strokeWidth="2" />
            {s.state === 'on' && <circle cx={x} cy={y} r={r + 6} fill="none" stroke="var(--color-stripe)" strokeWidth="2.5" />}
            <text x={x} y={y + 5} textAnchor="middle" fontSize="15" fontWeight="700" fill={s.state === 'ahead' ? 'var(--color-ink)' : 'var(--color-on-gold)'}>{s.state === 'ahead' ? s.expected : s.came}</text>
            <text x={x} y={y - r - 7} textAnchor="middle" fontSize="13" fill="var(--color-muted)">{short(s)}</text>
          </g>
        )
      })}
      {now >= first && now <= first + span && (() => { const a = Math.PI * (1 - ((now - first) / span) * .92 - .04), x = 300 + 84 * Math.cos(a), y = 290 - 84 * Math.sin(a); return <path d="M0 -7 L12 0 L0 7 Z" transform={`translate(${x} ${y}) rotate(${(-a * 180) / Math.PI})`} fill="var(--color-stripe)" data-now /> })()}
    </svg>
  )
}
function Board({ slots }: { slots: Slot[] }) {
  const from = Math.max(0, Math.min(slots.length - 7, slots.findIndex((s) => s.state !== 'done') - 2))
  const rows = slots.slice(from < 0 ? Math.max(0, slots.length - 7) : from).slice(0, 7)
  return (
    <ol className="m-0 flex list-none flex-col gap-1.5 p-0" data-day-figure="board">
      {rows.map((s, r) => (
        <li key={s.start} className="grid grid-cols-[auto_1fr_auto] items-center gap-4">
          <span className="flex gap-[3px]" aria-label={s.label}>{short(s).replace(' ', '').padEnd(6).slice(0, 7).split('').map((ch, i) => <span key={i} aria-hidden className="dy-flap" style={{ animationDelay: `${r * 60 + i * 30}ms` }}>{ch}</span>)}</span>
          <span className={`truncate text-[15px] ${s.state === 'on' ? 'font-bold' : 'text-muted'}`}>{s.state === 'on' ? 'Training now' : s.state === 'done' ? 'Done' : 'Next'}</span>
          <b className="text-[18px] tabular-nums">{s.state === 'ahead' ? `${s.expected} due` : `${s.came} of ${s.expected}`}</b>
        </li>
      ))}
    </ol>
  )
}

export default function Day({ look, studioId, place, canMonth, children }: { look: LookId; studioId: string; place: string; canMonth: boolean; children: ReactNode }) {
  const { today, now, slots, batches, summary, growth } = useDay(studioId)
  const g = growth.data, s = summary.data
  const on = slots.filter((x) => x.state === 'on'), ahead = slots.filter((x) => x.state === 'ahead')
  const inNow = on.reduce((n, x) => n + x.came, 0), due = ahead.reduce((n, x) => n + x.expected, 0)
  const fig = FIGURE[look] ?? 'columns'
  const headline = batches.isLoading ? 'Opening the day' : !slots.length ? 'Nobody is booked today.'
    : on.length ? `${many(inNow, 'person', 'people')} training now, ${due} still to come.` : ahead.length ? `${ahead[0].expected} due at ${short(ahead[0])}, ${due} still to come.` : `The day is done. ${many(s?.checkins_today ?? 0, 'person', 'people')} came.`
  return (
    <div className="relative" data-day-page={look}>
      <header className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 px-4 pt-5 lg:px-8">
        <div className="min-w-0"><h1 className="m-0 text-[17px] font-bold">Dashboard</h1><p className="m-0 text-[14px] text-muted">{place}{place ? ', ' : ''}{fmtDay(today, 'EEEE d MMMM')}</p></div>
        <div className="flex items-center gap-2"><LookPicker look={look} /><AlertsBell /></div>
      </header>
      <div className="flex flex-wrap gap-x-8 gap-y-6 px-4 pt-6 lg:px-8">
        <section aria-label="The day" className="min-w-0 flex-[999_1_540px]">
          <p className="m-0 mb-6 max-w-[16em] text-balance font-display text-[clamp(32px,4.4vw,58px)] leading-[1.06] font-semibold" aria-live="polite" data-look-headline>{headline}</p>
          {slots.length > 0 && (fig === 'bubbles' ? <Bubbles slots={slots} /> : fig === 'orbit' ? <Orbit slots={slots} now={now} /> : fig === 'board' ? <Board slots={slots} /> : <Columns slots={slots} />)}
          <p className="m-0 mt-3 text-[14px] text-muted">{s?.checkins_today ? `${many(s.checkins_today, 'person', 'people')} checked in today.` : 'No check-ins recorded today yet.'}</p>
        </section>
        {canMonth && g && (
          <aside className="flex min-w-0 flex-[1_1_330px] flex-col gap-5">
            <section aria-label="Do this next" className="card p-6" data-look-next><NextPerson g={g} enter="dy-in" titleClass="m-0 font-display text-[28px] leading-[1.15] font-semibold" /></section>
            <section aria-label={`${g.month}’s money`} className="card flex flex-col gap-3 p-6" data-look-money>
              <h2 className="m-0 text-[15px] font-semibold text-muted">{g.month}</h2>
              <p className="m-0 font-display text-[40px] leading-none font-semibold tabular-nums">{inr(g.collected)}</p>
              <span aria-hidden className="relative block h-3 rounded-full bg-surface-3">
                <span className="dy-fill absolute inset-y-0 left-0 rounded-full bg-gold" style={{ width: `${Math.min(100, (g.collected / Math.max(1, g.target)) * 100)}%` }} />
                <span className="absolute -inset-y-1.5 w-[2px] bg-ink" style={{ left: `${Math.min(100, (g.breakeven / Math.max(1, g.target)) * 100)}%` }} />
              </span>
              <p className="m-0 text-[14px] text-muted">{moneyLine(g)} The mark is where the bills are covered.</p>
              <Link to="/quick-billing" className="btn-gold self-start">Take a payment</Link>
            </section>
          </aside>
        )}
      </div>
      {children}
    </div>
  )
}
