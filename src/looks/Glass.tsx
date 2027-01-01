import '@fontsource-variable/instrument-sans'
import './glass.css'
import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { Link } from 'react-router-dom'
import { AlertsBell } from '../screens/staff/Alerts'
import { fmtDay } from '../lib/dates'
import { money, telLink, waLink } from '../lib/format'
import { LookPicker } from './LookPicker'
import { useDay, type Slot } from './day'

// The Glass look: the studio's day over the sea. The sky is the time of day, each bar is a start time, and the lens reads
// the one under it. Everything on it is the studio's own data (src/looks/day.ts).

const SKIES: [number, string][] = [
  [300, 'linear-gradient(180deg,#141B4D 0%,#4A3A7C 50%,#B5557A 80%,#F09A6E 100%)'],
  [450, 'linear-gradient(180deg,#1E5FA8 0%,#3F80B8 70%,#E8B583 100%)'],
  [690, 'linear-gradient(180deg,#0B5CAD 0%,#2C80C9 72%,#7DB8E0 100%)'],
  [1030, 'linear-gradient(180deg,#3A2A6E 0%,#A8447A 46%,#DE5F52 80%,#FF9A4A 100%)'],
  [1170, 'linear-gradient(180deg,#050B22 0%,#0E1E4A 60%,#2B3F78 100%)'],
]
const still = () => window.matchMedia('(prefers-reduced-motion: reduce)').matches
const lite = () => {
  const n = navigator as Navigator & { deviceMemory?: number }
  return (n.deviceMemory ?? 8) <= 3 || (n.hardwareConcurrency ?? 8) <= 3
}
const many = (n: number, one: string, more = `${one}s`) => `${n} ${n === 1 ? one : more}`

/** The sky, the sun or the moon, the boat and the sea, drawn behind the page (in AppShell's #page-backdrop). */
function Scene({ t, boat }: { t: number; boat: number }) {
  const at = document.getElementById('page-backdrop')
  if (!at) return null
  const night = t >= 1125 || t < 285
  const clamped = Math.max(300, Math.min(1170, t))
  const k = Math.max(0, SKIES.filter((s) => clamped >= s[0]).length - 1), next = SKIES[Math.min(k + 1, SKIES.length - 1)]
  const f = next === SKIES[k] ? 0 : (clamped - SKIES[k][0]) / (next[0] - SKIES[k][0])
  const day = Math.max(0, Math.min(1, (t - 300) / 820))
  const x = night ? 74 : 63 + day * 25, up = night ? .8 : Math.sin(day * Math.PI)
  const disc = night ? '#E9EEFF' : t < 450 || t > 960 ? '#FFD08A' : '#FFF4CF'
  const sea = night ? ['#1B2C5E', '#0B1A40', '#060F28'] : t < 375 || t > 1000 ? ['#B4536A', '#5C2F66', '#22153F'] : ['#3D8CC6', '#0A4A86', '#06294F']
  return createPortal(
    <div className="gl absolute inset-0" data-glass-scene>
      {SKIES.map((s, i) => <div key={s[0]} className="gl-sky absolute inset-x-0 top-0" style={{ height: 'var(--hz)', background: s[1], opacity: night ? (i === 4 ? 1 : 0) : i === k ? 1 : i === k + 1 ? f : 0 }} />)}
      <div className="gl-move absolute rounded-full" style={{ left: `${x}%`, top: `calc(var(--hz) * (1.03 - var(--arc) * ${up.toFixed(3)}))`, width: 'clamp(76px, 10vw, 140px)', aspectRatio: 1, transform: 'translate(-50%, -50%)', background: disc, boxShadow: `0 0 90px 30px ${night ? 'rgba(200,215,255,.25)' : 'rgba(255,214,140,.42)'}` }} />
      <div className="absolute inset-x-0 bottom-0 overflow-hidden" style={{ top: 'var(--hz)', background: `linear-gradient(180deg, ${sea[0]} 0, ${sea[1]} 240px, ${sea[2]} 900px)` }}>
        {Array.from({ length: 14 }, (_, j) => <div key={j} className="gl-glint gl-move absolute h-[3px] rounded-full opacity-40" style={{ left: `calc(${x}% + ${((j * 53) % 11 - 5) * (4 + j)}px)`, top: 10 + j * 26, width: 40 + j * 5 + ((j * 29) % 50), background: disc, animationDelay: `${(j % 5) * .5}s` }} />)}
      </div>
      <div className="gl-move absolute" style={{ left: `${boat}%`, top: 'calc(var(--hz) - clamp(44px, 4.6vw, 62px))', width: 'clamp(76px, 8vw, 110px)' }}>
        <svg viewBox="0 0 150 90" className="gl-bob block w-full"><path d="M4 58 Q75 92 146 54 L128 78 Q75 90 22 78 Z" fill="#071426" /><path d="M72 62 V6 L116 52 Z" fill="#F4F7FF" opacity=".9" /><path d="M66 60 V16 L36 54 Z" fill="#F4F7FF" opacity=".65" /></svg>
      </div>
    </div>, at)
}

function headlineOf(slots: Slot[], sel: number | null, inNow: number, now: number, counted: boolean): string {
  if (!slots.length) return 'No one is down to train today.'
  const s = sel === null ? null : slots[sel]
  if (s) {
    if (s.state === 'ahead') return `${many(s.expected, 'person is', 'people are')} expected at ${s.label}.`
    return counted ? `${s.came} of ${s.expected} came at ${s.label}.` : `${s.expected} were expected at ${s.label}.`
  }
  if (inNow > 0) return `${many(inNow, 'person is', 'people are')} training now.`
  const next = slots.find((x) => x.start > now)
  if (next) return `It’s quiet. ${many(next.expected, 'person is', 'people are')} due at ${next.label}.`
  return slots.some((x) => x.state === 'on') ? 'The last hour is on.' : 'The day is done. Well coached.'
}

/** A bar for each start time, and a lens you slide over them. */
function DayStrip({ slots, i, counted, onPick }: { slots: Slot[]; i: number; counted: boolean; onPick: (i: number) => void }) {
  const top = Math.max(...slots.map((s) => s.expected), 1), s = slots[i]
  const shown = s.state === 'ahead' || !counted ? s.expected : s.came
  const note = s.state === 'ahead' || !counted ? 'expected' : s.state === 'on' ? `of ${s.expected} so far` : s.came >= s.expected ? 'all came' : `${s.expected - s.came} didn’t come`
  const say = `${s.label}, ${s.expected} expected${s.state === 'ahead' || !counted ? '' : `, ${s.came} came`}`
  return (
    <section aria-label="Today’s start times" className="gl-pane gl-strip mt-5" style={{ padding: '26px clamp(66px, 7vw, 96px) 22px' }} data-glass-strip>
      <div className="relative h-[200px]">
        <div aria-hidden className="flex h-full items-end">
          {slots.map((x, j) => {
            const near = 1 + .3 * Math.exp(-((j - i) ** 2) / 3)
            return (
              <div key={x.start} className="flex h-full flex-1 items-end justify-center">
                <div className="relative w-[62%] max-w-[30px] overflow-hidden rounded-full bg-white/20" style={{ height: `${Math.max(7, Math.min(100, (x.expected / top) * 74 * near))}%`, transition: 'height .45s cubic-bezier(.2,.9,.2,1.1)' }}>
                  <div className="absolute inset-x-0 bottom-0 rounded-full bg-white" style={{ height: x.state === 'ahead' || !counted ? 0 : `${(x.came / x.expected) * 100}%`, transition: 'height .45s' }} />
                </div>
              </div>
            )
          })}
        </div>
        <input type="range" className="gl-range" min={0} max={slots.length - 1} step={1} value={i} onChange={(e) => onPick(Number(e.target.value))} aria-label="Start time" aria-valuetext={say} disabled={slots.length < 2} data-glass-range />
        <div className="gl-lens pointer-events-none absolute flex flex-col items-center justify-between rounded-full px-2 py-5 text-center" style={{ left: `${((i + .5) / slots.length) * 100}%`, top: -40, bottom: -36, width: 132, marginLeft: -66 }} data-glass-lens>
          <span className="font-semibold">{s.label}</span>
          <span className="text-[72px] leading-none font-medium tracking-[-.05em]">{shown}</span>
          <span className="text-[13.5px] leading-tight">{note}</span>
        </div>
      </div>
    </section>
  )
}

const full = (cc: string | null, phone: string) => `${(cc ?? '+91').replace(/\D/g, '')}${phone.replace(/\D/g, '')}`

export default function Glass({ studioId, place, canMonth, children }: { studioId: string; place: string; canMonth: boolean; children: ReactNode }) {
  const { today, now, slots, batches, summary, growth } = useDay(studioId)
  const [sel, setSel] = useState<number | null>(null)
  const [move, setMove] = useState(0)
  const [playing, setPlaying] = useState(false)
  const [plain] = useState(lite)
  const root = useRef<HTMLDivElement>(null)
  const raf = useRef(0)

  // The day plays from the first start time to the last, then comes back to now.
  useEffect(() => {
    if (!playing) return
    const iv = setInterval(() => setSel((s) => { const n = (s ?? -1) + 1; if (n >= slots.length) { setPlaying(false); return null } return n }), 520)
    return () => clearInterval(iv)
  }, [playing, slots.length])
  useEffect(() => () => cancelAnimationFrame(raf.current), [])

  const s = summary.data, g = growth.data
  const counted = (s?.checkins_today ?? 0) > 0 || slots.some((x) => x.came > 0)
  const here = Math.max(0, slots.filter((x) => x.start <= now).length - 1)
  const i = Math.min(sel ?? here, Math.max(0, slots.length - 1))
  const t = sel === null ? now : slots[i]?.start ?? now
  const moves = g?.moves ?? [], m = moves.length ? moves[move % moves.length] : null
  const seats = (g?.seats ?? []).map((x) => ({ ...x, free: Math.max(0, x.capacity - x.taken) })).filter((x) => x.free > 0).slice(0, 3)
  const level = g ? 8 + Math.min(1, g.collected / Math.max(1, g.target)) * 50 : 0
  const inr = (v: number) => money(Math.round(v))

  // The glass leans towards the mouse. Set straight on the element, so the page doesn't redraw.
  const lean = (e: React.PointerEvent) => {
    if (e.pointerType !== 'mouse' || plain || still()) return
    const x = e.clientX / window.innerWidth, y = e.clientY / window.innerHeight
    cancelAnimationFrame(raf.current)
    raf.current = requestAnimationFrame(() => {
      const st = root.current?.style
      st?.setProperty('--a', `${Math.round(100 + x * 90)}deg`); st?.setProperty('--rx', `${((.5 - y) * 2.4).toFixed(2)}deg`); st?.setProperty('--ry', `${((x - .5) * 3).toFixed(2)}deg`)
    })
  }

  return (
    <div ref={root} data-look="glass" className={`gl ${plain ? 'gl-lite' : ''}`} onPointerMove={lean}>
      <Scene t={t} boat={44 + (slots.length > 1 ? (i / (slots.length - 1)) * 26 : 10)} />
      <div className="px-4 lg:px-8">
        <header className="flex flex-col" style={{ minHeight: 'var(--hz)' } as CSSProperties}>
          <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 pt-5">
            <div className="min-w-0"><h1 className="m-0 text-[17px] font-semibold">Dashboard</h1><p className="m-0 text-[14px] text-white">{place}{place ? ', ' : ''}{fmtDay(today, 'EEEE d MMMM')}</p></div>
            <div className="flex items-center gap-2">
              {slots.length > 1 && <button type="button" className="btn btn-sm" onClick={() => { if (playing) { setPlaying(false); setSel(null) } else if (still()) setSel(slots.length - 1); else { setSel(0); setPlaying(true) } }} data-glass-play>{playing ? 'Stop' : 'Play the day'}</button>}
              <LookPicker look="glass" />
              <AlertsBell />
            </div>
          </div>
          <p className="m-0 mt-7 max-w-[10.5em] font-medium text-balance" style={{ fontSize: 'clamp(36px, 5vw, 72px)', lineHeight: 1.03, letterSpacing: '-.035em', textShadow: '0 2px 24px rgba(6,18,40,.45)' }} aria-live={playing ? 'off' : 'polite'} data-glass-headline>
            {batches.isLoading || summary.isLoading ? 'Opening the day…' : batches.error ? 'Today’s times couldn’t load.' : headlineOf(slots, sel, s?.present_checkins ?? 0, now, counted)}
          </p>
        </header>

        {slots.length > 0 && <DayStrip slots={slots} i={i} counted={counted} onPick={(n) => { setPlaying(false); setSel(n) }} />}
        {slots.length > 0 && (
          <p className="m-0 mt-11 flex flex-wrap items-center gap-x-4 text-[14px]">
            <span>{counted ? `${many(s?.checkins_today ?? 0, 'person', 'people')} checked in today.` : 'No check-ins recorded today yet.'}</span>
            {sel !== null && !playing && <button type="button" className="min-h-11 border-0 bg-transparent p-0 font-semibold text-white underline underline-offset-4" onClick={() => setSel(null)}>Back to now</button>}
          </p>
        )}

        {canMonth && g && (
          <div className="mt-5 flex flex-wrap gap-5">
            <section aria-label="Do this next" className="gl-pane flex min-w-0 flex-[2_1_320px] flex-col p-6" data-glass-next>
              {m ? (
                <div key={`${m.member_id}-${move}`} className="gl-in flex h-full flex-col">
                  <h2 className="m-0 text-[28px] leading-[1.12] font-medium tracking-[-.02em]"><Link to={`/clients/${m.member_id}`} className="text-white no-underline hover:underline">{m.name}</Link></h2>
                  <p className="m-0 mt-2 mb-5 text-[16px]">{m.text}. {inr(m.amount)}.</p>
                  <div className="mt-auto flex flex-wrap gap-2.5">
                    {m.phone && <a className="btn-gold min-h-[52px] flex-[1_1_130px]" href={telLink(`+${full(m.country_code, m.phone)}`)}>Call</a>}
                    {m.phone && <a className="btn min-h-[52px] flex-[1_1_130px]" href={waLink(full(m.country_code, m.phone))} target="_blank" rel="noreferrer">WhatsApp</a>}
                    {moves.length > 1 && <button type="button" className="btn min-h-[52px]" onClick={() => setMove((v) => v + 1)} data-glass-next-person>Next ({(move % moves.length) + 1} of {moves.length})</button>}
                  </div>
                </div>
              ) : <><h2 className="m-0 text-[28px] leading-[1.12] font-medium">No payment needs you today.</h2><p className="m-0 mt-2">Your follow-ups are below.</p></>}
            </section>

            <section aria-label={`${g.month}’s money`} className="gl-pane relative min-h-[240px] min-w-0 flex-[1_1_270px] overflow-hidden" data-glass-money>
              <div aria-hidden className="absolute inset-x-0 bottom-0 bg-[#0E6FC9]" style={{ height: `${level}%`, transition: 'height 1.1s cubic-bezier(.3,1.3,.5,1)' }}>
                <svg viewBox="0 0 800 30" preserveAspectRatio="none" className="gl-wave absolute top-[-17px] left-0 h-[18px] w-[200%]"><path d="M0 15 Q50 0 100 15 T200 15 T300 15 T400 15 T500 15 T600 15 T700 15 T800 15 V30 H0 Z" fill="#0E6FC9" /></svg>
              </div>
              <div className="relative flex h-full flex-col p-6">
                <h2 className="m-0 text-[16px] font-semibold">{g.month} so far</h2>
                <p className="m-0 text-[36px] leading-tight font-medium tracking-[-.03em]">{inr(g.collected)}</p>
                <p className="m-0 mb-4">{g.collected < g.breakeven ? `${inr(g.breakeven - g.collected)} more covers the bills.` : g.collected < g.target ? `Bills are covered. ${inr(g.target - g.collected)} to the target.` : 'Target reached.'}</p>
                <Link to="/quick-billing" className="btn-gold mt-auto self-start">Take a payment</Link>
              </div>
            </section>

            <section aria-label="Free coaching seats" className="gl-pane min-w-0 flex-[1_1_270px] p-6" data-glass-seats>
              <h2 className="m-0 mb-2 text-[16px] font-semibold">Free coaching seats</h2>
              {seats.length === 0 && <p className="m-0">Every coaching seat is taken.</p>}
              <ul className="m-0 list-none p-0">
                {seats.map((x) => (
                  <li key={x.program + x.time} className="flex min-h-[56px] items-center justify-between gap-3 border-b border-white/20 last:border-0">
                    <span><span className="block text-[20px] leading-tight font-medium">{x.time}</span><span className="text-[14px]">{x.name}</span></span><span className="flex-none">{many(x.free, 'seat')}</span>
                  </li>
                ))}
              </ul>
            </section>
          </div>
        )}
      </div>
      {children}
    </div>
  )
}
