import './pulse.css'
import { useEffect, useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { Link } from 'react-router-dom'
import { AlertsBell } from '../screens/staff/Alerts'
import { fmtClock, fmtDay } from '../lib/dates'
import { LookPicker } from './LookPicker'
import { useDay } from './day'
import { NextPerson, inr, many, moneyLine, still } from './parts'

// The Pulse look: the day as one ring. Each spoke is a start time and each dot a person: hollow when they're due, gold
// when they came, a square when they didn't. The gold heart is how many are training.

const CX = 350, CY = 330
const pt = (a: number, r: number) => [Math.round((CX + Math.cos(a) * r) * 10) / 10, Math.round((CY + Math.sin(a) * r) * 10) / 10]
const clock = (m: number) => fmtClock(`${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`)

export default function Pulse({ studioId, place, canMonth, children }: { studioId: string; place: string; canMonth: boolean; children: ReactNode }) {
  const { today, now, slots, batches, summary, growth } = useDay(studioId)
  const [at, setAt] = useState<number | null>(null)
  const [playing, setPlaying] = useState(false)
  const first = slots.length ? slots[0].start - 15 : 300, last = slots.length ? Math.max(...slots.map((s) => s.end)) : 1260
  useEffect(() => {
    if (!playing) return
    const iv = setInterval(() => setAt((v) => { const n = (v ?? first) + 10; if (n >= last) { setPlaying(false); return null } return n }), 90)
    return () => clearInterval(iv)
  }, [playing, first, last])

  const s = summary.data, g = growth.data
  const counted = (s?.checkins_today ?? 0) > 0 || slots.some((x) => x.came > 0)
  const t = at ?? Math.max(first, Math.min(last, now))
  const ang = (m: number) => (130 + ((m - first) / Math.max(1, last - first)) * 280) * Math.PI / 180
  // A moment already past shows who came; one still to come shows who is due.
  const inAt = slots.filter((x) => t >= x.start && t < x.end).reduce((a, x) => a + (x.state === 'ahead' || !counted ? x.expected : x.came), 0)
  const inside = at === null ? s?.present_checkins ?? 0 : inAt
  const due = slots.filter((x) => x.start > t).reduce((a, x) => a + x.expected, 0)
  const next = slots.find((x) => x.start > t)
  const step = 145 / Math.max(10, ...slots.map((x) => x.expected))
  const headline = batches.isLoading || summary.isLoading ? 'Opening the day…' : batches.error ? 'Today’s times couldn’t load.' : !slots.length ? 'No one is down to train today.'
    : inside > 0 ? `${many(inside, 'person is', 'people are')} training${at === null ? '' : ` at ${clock(t)}`}, with ${due} still to come.` : next ? `It’s quiet. ${due} still to come.` : 'The day is done. Well coached.'
  const plate = g ? Math.max(1000, Math.round(g.target / 16 / 1000) * 1000) : 1, plates = g ? Math.min(16, Math.floor(g.collected / plate)) : 0
  const px = (i: number) => 52 + i * 21
  const backdrop = document.getElementById('page-backdrop')
  const labels = slots.filter((_, i) => slots.length <= 9 || i % Math.ceil(slots.length / 8) === 0)

  return (
    <div data-look="pulse" className="pu">
      {backdrop && createPortal(<div className="absolute inset-0 bg-[#0C0B0A]" />, backdrop)}
      <header className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 px-4 pt-5 lg:px-8">
        <div className="min-w-0"><h1 className="m-0 text-[17px] font-bold">Dashboard</h1><p className="m-0 text-[14px] text-muted">{place}{place ? ', ' : ''}{fmtDay(today, 'EEEE d MMMM')}</p></div>
        <div className="flex items-center gap-2"><LookPicker look="pulse" /><AlertsBell /></div>
      </header>
      <div className="flex flex-wrap gap-x-14 gap-y-8 px-4 pt-7 lg:px-8">
        <section aria-label="The day" className="min-w-0 flex-[999_1_540px]">
          <p className="pu-big m-0 max-w-[15em] text-balance" style={{ fontSize: 'clamp(34px, 4.2vw, 58px)', lineHeight: 1.08 }} aria-live={playing ? 'off' : 'polite'} data-look-headline>{headline}</p>
          {slots.length > 0 && <>
            <svg viewBox="20 20 660 560" role="img" aria-label={`${many(inside, 'person', 'people')} training at ${clock(t)}, ${due} still to come`} className="mx-auto block w-full max-w-[760px] overflow-visible" data-pulse-ring>
              <circle cx={CX} cy={CY} r={112} fill="none" stroke="#2B2722" />
              {slots.map((x) => {
                const a = ang(x.start), past = t >= x.start && x.state !== 'ahead' && counted, on = past && t < x.end
                return Array.from({ length: x.expected }, (_, k) => {
                  const [cx, cy] = pt(a, 138 + k * step), miss = past && k >= x.came && (x.state === 'done'), came = past && k < x.came
                  const r = Math.min(step * .42, on ? 6.2 : 5), c = miss ? '#FF8A66' : came ? (on ? '#E8CF97' : '#9C8657') : '#D6B878'
                  return <rect key={`${x.start}-${k}`} className="pu-dot" x={cx - r} y={cy - r} width={r * 2} height={r * 2} rx={miss ? 1 : r} fill={came || miss ? c : '#0C0B0A'} stroke={c} strokeWidth={1.4} />
                })
              })}
              {labels.map((x) => { const [lx, ly] = pt(ang(x.start), 304); return <text key={x.start} x={lx} y={ly} className="pu-lab" fill="#B3AA9B" fontSize={15} textAnchor="middle" dominantBaseline="middle">{x.label.replace(':00', '')}</text> })}
              {(() => { const a = ang(t), [x1, y1] = pt(a, 112), [x2, y2] = pt(a, 284); return <line x1={x1} y1={y1} x2={x2} y2={y2} stroke="#F4EFE6" strokeWidth={2} strokeLinecap="round" /> })()}
              <g className="pu-core"><circle cx={CX} cy={CY} r={64 + Math.min(inside, 32)} fill="#D6B878" /></g>
              <text x={CX} y={322} className="pu-big" fill="#15130F" fontSize={58} textAnchor="middle" dominantBaseline="middle">{inside}</text>
              <text x={CX} y={370} className="pu-lab" fill="#15130F" fontSize={15} fontWeight={700} textAnchor="middle">training</text>
            </svg>
            <div className="mx-auto flex max-w-[700px] flex-wrap items-center gap-x-4 gap-y-2">
              <button type="button" className="btn btn-sm min-h-11" onClick={() => { if (playing) { setPlaying(false); setAt(null) } else if (still()) setAt(last - 10); else { setAt(first); setPlaying(true) } }} data-look-play>{playing ? 'Stop' : 'Play the day'}</button>
              <label htmlFor="pu-t" className="min-w-[76px] tabular-nums">{clock(t)}</label>
              <input id="pu-t" type="range" className="pu-range h-11 min-w-0 flex-[1_1_200px]" min={first} max={last} step={5} value={t} onChange={(e) => { setPlaying(false); setAt(Number(e.target.value)) }} aria-valuetext={clock(t)} data-look-range />
              {at !== null && !playing && <button type="button" className="min-h-11 border-0 bg-transparent p-0 font-semibold text-gold underline underline-offset-4" onClick={() => setAt(null)}>Back to now</button>}
            </div>
            <p className="mx-auto mt-2 mb-0 flex max-w-[700px] flex-wrap gap-x-5 gap-y-1 text-[14px] text-muted">
              <span><span aria-hidden className="mr-2 inline-block h-[11px] w-[11px] rounded-full bg-[#D6B878]" />Came</span>
              <span><span aria-hidden className="mr-2 inline-block h-[10px] w-[10px] rounded-full border-[1.5px] border-[#D6B878]" />Due</span>
              <span><span aria-hidden className="mr-2 inline-block h-[10px] w-[10px] rounded-[1px] bg-[#FF8A66]" />Didn’t come</span>
              <span>{counted ? `${many(s?.checkins_today ?? 0, 'person', 'people')} checked in today.` : 'No check-ins recorded today yet.'}</span>
            </p>
          </>}
        </section>
        {canMonth && g && (
          <aside className="flex min-w-0 flex-[1_1_340px] flex-col gap-9">
            <section aria-label="Do this next" className="pu-task rounded-[28px] p-7" data-look-next><NextPerson g={g} enter="pu-in" titleClass="pu-big m-0 text-[34px] leading-[1.12]" /></section>
            <section aria-label={`${g.month}’s money`} data-look-money>
              <h2 className="m-0 text-[16px] font-semibold text-muted">{g.month}’s bar</h2>
              <p className="pu-big m-0 text-[44px] leading-tight">{inr(g.collected)}</p>
              <p className="m-0 mb-2 text-muted">{moneyLine(g)}</p>
              <svg viewBox="0 0 420 190" aria-hidden className="block w-full overflow-visible">
                <rect x={0} y={90} width={410} height={10} rx={5} fill="#6B6254" /><rect x={34} y={68} width={12} height={54} rx={4} fill="#B3AA9B" />
                {Array.from({ length: 16 }, (_, i) => <rect key={i} x={px(i)} y={25} width={17} height={140} rx={6} fill="none" stroke="#3A342B" strokeWidth={1.5} />)}
                {Array.from({ length: plates }, (_, i) => <rect key={i} className="pu-plate" style={{ animationDelay: `${i * .05}s` }} x={px(i)} y={25} width={17} height={140} rx={6} fill={i === plates - 1 ? '#E8CF97' : '#D6B878'} />)}
                <line x1={px(Math.min(16, g.breakeven / plate)) - 2} x2={px(Math.min(16, g.breakeven / plate)) - 2} y1={8} y2={180} stroke="#F4EFE6" strokeWidth={2} strokeDasharray="3 5" />
              </svg>
              <div className="flex flex-wrap items-center justify-between gap-3"><span className="text-[14px] text-muted">One plate is {inr(plate)}. The dashed line covers the bills.</span><Link to="/quick-billing" className="btn-gold">Take a payment</Link></div>
            </section>
          </aside>
        )}
      </div>
      {children}
    </div>
  )
}
