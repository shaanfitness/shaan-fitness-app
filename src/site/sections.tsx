import { useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { addressLines, googlePlace, justdialPlace, siteHours, telLink, whatsappLink, prettyPhone, mapsLink, type SiteInfo, type SiteOffer } from '../db/site'
import { useQuery } from '@tanstack/react-query'
import { bookingCatalog } from '../db/booking'
import { publicRpc } from '../lib/rest'
import { GLYPHS, Ic, PAGE_ART, Squad, cosd, sind } from './art'
import { PATHS, fill, type PageId } from './content'
import { addressText, amenities, clock, cycle, liveStatus, offerTier, offers, openSpans, publicBatches, services, slotKind, type SlotKind, type Tier } from './data'
import { canUseDom, prefersReducedMotion, useCountUp, useInView, useNow } from './motion'
import { BookLink } from './book/modal'
import { useCopy } from './layout'
import { guideById, isGuideId } from './guides'

// The website's sections. Data comes from the CRM's public summary (site); copy from content.ts.

// Live status ---------------------------------------------------------------------------------------------------------
export function LiveChip({ site }: { site: SiteInfo }) {
  const { c } = useCopy()
  const now = useNow()
  if (!now) return <span className="sf-live" aria-hidden="true" style={{ visibility: 'hidden' }}><span className="sf-dot" />&nbsp;</span>
  const st = liveStatus(site, now, c)
  return <span className="sf-live" role="status"><span className={`sf-dot ${st.open ? 'is-open' : ''}`} />{st.text}</span>
}

// The home hero's SHAAN wordmark and the studio's numbers under it (24 Oct) ------------------------------------------
const useIsoLayoutEffect = canUseDom ? useLayoutEffect : useEffect

// ---------------------------------------------------------------------------------------------------------------
/** SHAAN, edge to edge. Letters widen near the pointer (desktop) and condense as you scroll away (phones). */
export function KineticWord({ hostRef }: { hostRef: React.RefObject<HTMLElement | null> }) {
  const ref = useRef<HTMLDivElement>(null)
  useIsoLayoutEffect(() => {
    const el = ref.current
    if (!el) return
    // Measure "SHAAN" at rest (no animation, normal width) with a hidden copy, so a letter that is mid-animation
    // or a font still loading never throws the size off. The stylesheet has a close first guess for the static page.
    const fit = () => {
      const cs = getComputedStyle(el)
      const probe = document.createElement('span')
      probe.textContent = 'SHAAN'
      probe.style.cssText = 'position:absolute;left:-9999px;top:0;visibility:hidden;white-space:nowrap;font-size:100px;font-stretch:100%;line-height:1'
      probe.style.fontFamily = cs.fontFamily
      probe.style.fontWeight = cs.fontWeight
      probe.style.letterSpacing = '0px'
      document.body.appendChild(probe)
      const used = probe.getBoundingClientRect().width
      probe.remove()
      if (used > 0 && el.clientWidth > 0) el.style.setProperty('--word-size', `${Math.floor((el.clientWidth / used) * 100 * 0.97)}px`)
    }
    fit()
    const ro = new ResizeObserver(fit)
    ro.observe(el)
    const fonts = document.fonts
    fonts?.load(`${getComputedStyle(el).fontWeight} 100px Lovelo`).then(fit).catch(() => {})
    fonts?.addEventListener?.('loadingdone', fit)
    return () => { ro.disconnect(); fonts?.removeEventListener?.('loadingdone', fit) }
  }, [])
  useEffect(() => {
    const host = hostRef.current
    const el = ref.current
    if (!host || !el || prefersReducedMotion()) return
    const letters = [...el.children] as HTMLElement[]
    const fine = window.matchMedia('(hover: hover) and (pointer: fine)').matches
    const reset = () => letters.forEach((l) => { l.style.setProperty('--w', '100%'); l.classList.remove('is-hot') })
    if (fine) {
      const onMove = (e: PointerEvent) => {
        let best = -1, bestD = Infinity
        letters.forEach((l, i) => {
          const r = l.getBoundingClientRect()
          const d = (e.clientX - (r.left + r.width / 2)) / r.width
          const w = 74 + 51 * Math.exp(-(d * d) / 0.9)
          l.style.setProperty('--w', `${w.toFixed(1)}%`)
          if (Math.abs(d) < bestD) { bestD = Math.abs(d); best = i }
        })
        letters.forEach((l, i) => l.classList.toggle('is-hot', i === best && bestD < .6))
      }
      host.addEventListener('pointermove', onMove)
      host.addEventListener('pointerleave', reset)
      return () => { host.removeEventListener('pointermove', onMove); host.removeEventListener('pointerleave', reset) }
    }
    let raf = 0
    const onScroll = () => {
      cancelAnimationFrame(raf)
      raf = requestAnimationFrame(() => {
        const p = Math.min(1, Math.max(0, window.scrollY / Math.max(1, host.clientHeight * .8)))
        letters.forEach((l, i) => l.style.setProperty('--w', `${(100 - p * (26 + i * 4)).toFixed(1)}%`))
      })
    }
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => { window.removeEventListener('scroll', onScroll); cancelAnimationFrame(raf) }
  }, [hostRef])
  return (
    <div ref={ref} className="sf-word" aria-hidden="true">
      {'SHAAN'.split('').map((ch, i) => <span key={i} style={{ '--i': i } as CSSProperties}>{ch}</span>)}
    </div>
  )
}

/** Start times a day: every start time the website sells (Day Club, coaching, 5AM Club), from the live booking catalog.
 *  The batch list also holds older timetables, so counting batches overstated it ("66 coached batches a day").
 *  undefined while loading, null when unknown. */
function useStartTimes(): number | null | undefined {
  const q = useQuery({ queryKey: ['booking-catalog'], queryFn: bookingCatalog, staleTime: 60_000 })
  if (q.isError) return null
  if (q.data === undefined) return undefined
  const n = q.data ? new Set(q.data.slots.map((s) => s.start)).size : 0
  return n || null
}

function Fact({ value, label, run, box }: { value: number; label: string; run: boolean; box: React.RefObject<HTMLDivElement | null> }) {
  const n = useCountUp(value, run, 1200, box)
  return <div><b>{n}</b><span>{label}</span></div>
}
export function Facts({ site }: { site: SiteInfo }) {
  const { c } = useCopy()
  const ref = useRef<HTMLDivElement>(null)
  const seen = useInView(ref)
  const spans = openSpans(site)
  const days = [1, 2, 3, 4, 5, 6, 7].filter((d) => spans[d].length).length
  const cy = cycle(site)
  const tiers = new Set(offers(site).map(offerTier)).size
  const starts = useStartTimes()
  // A start-times cell that is still loading keeps its place, so nothing below it moves when the number arrives.
  const items: [number | undefined, string][] = []
  if (days) items.push([days, c.facts.days])
  if (starts !== null) items.push([starts, c.facts.starts])
  if (cy?.sessions) items.push([cy.sessions, c.facts.sessions])
  if (tiers) items.push([tiers, c.facts.ways])
  if (!items.length) return null
  return (
    <div ref={ref} className="sf-facts">
      {items.map(([v, l]) => (v === undefined
        ? <div key={l}><b style={{ visibility: 'hidden' }}>0</b><span>{l}</span></div>
        : <Fact key={l} value={v} label={l} run={seen} box={ref} />))}
    </div>
  )
}

export function Marquee({ site }: { site: SiteInfo }) {
  const list = [...services(site), ...site.studio.facilities.filter((f) => /steam|sauna|nutrition|transformation|calisthenics/i.test(f))]
  const uniq = [...new Set(list)].slice(0, 14)
  if (uniq.length < 4) return null
  const ul = (hidden: boolean) => <ul aria-hidden={hidden || undefined}>{uniq.map((x) => <li key={x}>{x}</li>)}</ul>
  return (
    <div className="sf-marquee" aria-label="Training at Shaan Fitness">
      <div className="sf-marquee-track">{ul(false)}{ul(true)}</div>
    </div>
  )
}

// Manifesto ------------------------------------------------------------------------------------------------------------
export function Manifesto() {
  const { c } = useCopy()
  const ref = useRef<HTMLDivElement>(null)
  const words = c.manifesto.text.split(' ')
  const [lit, setLit] = useState(words.length)
  const [still, setStill] = useState(true)
  useEffect(() => {
    const el = ref.current
    if (!el || prefersReducedMotion()) return
    setStill(false)
    let raf = 0
    const on = () => {
      cancelAnimationFrame(raf)
      raf = requestAnimationFrame(() => {
        const r = el.getBoundingClientRect()
        const vh = window.innerHeight
        const p = Math.min(1, Math.max(0, (vh * .85 - r.top) / (r.height + vh * .35)))
        setLit(Math.round(p * words.length))
      })
    }
    on()
    window.addEventListener('scroll', on, { passive: true })
    window.addEventListener('resize', on)
    return () => { window.removeEventListener('scroll', on); window.removeEventListener('resize', on); cancelAnimationFrame(raf) }
  }, [words.length])
  const key = /^(pride|గర్వం)/i
  return (
    <section className="sf-section is-deep" aria-label="Shaan">
      <div ref={ref} className={`sf-wrap sf-manifesto ${still ? 'is-still' : ''}`}>
        <p>{words.map((w, i) => <span key={i} className={`${i < lit ? 'is-lit' : ''} ${key.test(w) ? 'is-key' : ''}`}>{w}{i < words.length - 1 ? ' ' : ''}</span>)}</p>
        {c.manifesto.sign && <footer>{c.manifesto.sign}</footer>}
      </div>
    </section>
  )
}

// Subscriptions -------------------------------------------------------------------------------------------------------
/** The owner's one-line note, in Telugu when it is one of the studio's standard lines. */
export const offerNote = (o: SiteOffer, c: ReturnType<typeof useCopy>['c']) => (o.note ? c.subs.notes[o.note] ?? o.note : null)
/** "One coach, about 8 people": only when the owner shows group sizes. */
export const sizeLine = (o: SiteOffer, c: ReturnType<typeof useCopy>['c']) =>
  o.size == null ? null : o.size <= 1 ? c.subs.size.one : o.size === 2 ? c.subs.size.two : fill(c.subs.size.many, { n: o.size })
/** The program the booking flow sells for a kind of coaching. */
const TIER_PROGRAM: Record<Tier, string> = { group: 'advanced', semi: 'elite', elite: 'vip' }

function SubCard({ o }: { o: SiteOffer }) {
  const { c } = useCopy()
  const ref = useRef<HTMLElement>(null)
  const seen = useInView(ref)
  const tier = offerTier(o)
  const note = offerNote(o, c)
  const size = sizeLine(o, c)
  return (
    <article ref={ref} className={`sf-sub ${seen ? 'is-in' : ''}`}>
      <header>
        <h3>{o.name}</h3>
        {note && <p className="sf-sub-note">{note}</p>}
      </header>
      {o.size != null && <div className="sf-sub-people"><Squad size={o.size} label={size!} coach={c.subs.coach} /><span>{size}</span></div>}
      <p className="sf-sub-text">{c.subs.text[tier]}</p>
      <footer>
        <BookLink plan={TIER_PROGRAM[tier]} className="sf-btn sf-btn-red sf-magnet" data-plan={o.name} data-tier={tier}>{fill(c.subs.choose, { name: o.name })}</BookLink>
      </footer>
    </article>
  )
}

/** The studio's subscriptions, from the dashboard: names and people per coach (drawn as figures). Prices are shown
 *  only in the booking flow, once the program that fits has been worked out. */
export function Subscriptions({ site, only, title, sub, more = true }: { site: SiteInfo; only?: Tier[]; title?: string; sub?: string; more?: boolean }) {
  const { c } = useCopy()
  const list = offers(site).filter((o) => !only || only.includes(offerTier(o)))
  if (!list.length) return null
  return (
    <section className="sf-section" id="subscriptions" aria-labelledby="sf-subs">
      <div className="sf-wrap">
        <div className="sf-head-split">
          <h2 id="sf-subs" className="sf-h2">{title ?? c.subs.title}</h2>
          <p className="sf-lede">{sub ?? c.subs.sub}</p>
        </div>
        <div className={`sf-subs is-${Math.min(list.length, 3)}`}>{list.map((o) => <SubCard key={o.name} o={o} />)}</div>
        <p className="sf-subs-foot">{c.subs.foot}{more && <> <Link to={PATHS.plans} viewTransition className="sf-link">{c.common.allPlans}</Link></>}</p>
      </div>
    </section>
  )
}

// Method: a filmstrip. On a computer the strip slides sideways as you scroll down; on a phone you swipe it. -----------
export function Method() {
  const { c } = useCopy()
  const [open, setOpen] = useState(0)
  return (
    <section className="sf-section is-ink" aria-labelledby="sf-method">
      <div className="sf-wrap">
        <div className="sf-head-split">
          <h2 id="sf-method" className="sf-h2">{c.method.title}</h2>
          <p className="sf-lede">{c.method.sub}</p>
        </div>
        <div className="sf-pillars">
          {c.method.pillars.map((p, i) => (
            <div key={p.name} className={`sf-pillar ${open === i ? 'is-open' : ''}`}>
              <h3 style={{ margin: 0 }}>
                <button type="button" aria-expanded={open === i} aria-controls={`sf-pillar-${i}`} onClick={() => setOpen(i)}>
                  <span className="sf-pillar-word">{p.name}</span><span className="sf-pillar-label">{p.label}</span>
                </button>
              </h3>
              <div className="sf-pillar-body" id={`sf-pillar-${i}`} role="region" aria-label={p.name}>
                <div><div className="sf-pillar-inner">{GLYPHS[p.name]}<p>{p.text}</p></div></div>
              </div>
            </div>
          ))}
        </div>
      </div>
    </section>
  )
}

// The studio, drawn as an isometric floor with five zones that light up in turn. -------------------------------------
const ISO = (x: number, y: number, z = 0) => [(x - y) * 0.866 + 60, (x + y) * 0.5 - z + 8] as const
const ZONES: [number, number, number, number][] = [[0, 0, 46, 38], [46, 0, 100, 26], [46, 26, 76, 64], [76, 26, 100, 64], [0, 38, 46, 64]]
const pts = (list: (readonly [number, number])[]) => list.map(([x, y]) => `${Math.round(x * 100) / 100},${Math.round(y * 100) / 100}`).join(' ')
function StudioArt() {
  const H = 5, g = 1.4
  return (
    <svg className="sf-iso" viewBox="0 0 150 104" aria-hidden="true" focusable="false">
      <defs>
        <linearGradient id="sf-zone-lit" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stopColor="#FF4659" /><stop offset="1" stopColor="#7A1020" /></linearGradient>
        <linearGradient id="sf-zone-rim" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stopColor="#5C7DFF" /><stop offset="1" stopColor="#14246E" /></linearGradient>
      </defs>
      <polygon points={pts([ISO(-2, -2), ISO(102, -2), ISO(102, 66), ISO(-2, 66)])} fill="#0E0E16" stroke="rgba(242,239,233,.16)" strokeWidth=".4" />
      {ZONES.map(([x0, y0, x1, y1], i) => {
        const a = x0 + g, b = y0 + g, cx = x1 - g, cy = y1 - g
        return (
          <g key={i} className={`sf-zone ${i % 2 ? 'is-rim' : ''}`} style={{ '--z': i } as CSSProperties}>
            <polygon className="sf-zone-side" points={pts([ISO(a, cy, H), ISO(cx, cy, H), ISO(cx, cy, 0), ISO(a, cy, 0)])} />
            <polygon className="sf-zone-side is-r" points={pts([ISO(cx, b, H), ISO(cx, cy, H), ISO(cx, cy, 0), ISO(cx, b, 0)])} />
            <polygon className="sf-zone-top" points={pts([ISO(a, b, H), ISO(cx, b, H), ISO(cx, cy, H), ISO(a, cy, H)])} />
            <polygon className="sf-zone-glow" points={pts([ISO(a, b, H), ISO(cx, b, H), ISO(cx, cy, H), ISO(a, cy, H)])} />
          </g>
        )
      })}
    </svg>
  )
}

export function Studio({ site }: { site: SiteInfo }) {
  const { c } = useCopy()
  const ref = useRef<HTMLElement>(null)
  const seen = useInView(ref)
  const spans = openSpans(site)
  const days = [1, 2, 3, 4, 5, 6, 7].filter((d) => spans[d].length).length
  const facts: [string, string][] = [['5', c.studio.zones]]
  // What a visitor cares about; everyday items (toilet, wifi, the biometric reader) stay off the list.
  const rooms = amenities(site).slice(0, 10)
  const starts = useStartTimes()
  if (days) facts.push([String(days), c.facts.days])
  if (starts) facts.push([String(starts), c.facts.starts])
  return (
    <section ref={ref} className={`sf-section sf-studio ${seen ? 'is-in' : ''}`} aria-labelledby="sf-studio">
      <div className="sf-wrap sf-studio-grid">
        <div className="sf-studio-copy">
          <h2 id="sf-studio" className="sf-h2">{c.studio.title}</h2>
          <p className="sf-lede">{c.studio.text}</p>
          <dl className="sf-stats">{facts.map(([v, l]) => <div key={l}><dt>{l}</dt><dd>{v}</dd></div>)}</dl>
          {rooms.length > 0 && <ul className="sf-tags sf-tags-lg">{rooms.map((f) => <li key={f}>{f}</li>)}</ul>}
        </div>
        <StudioArt />
      </div>
    </section>
  )
}

// Absolute Athleticism: 18 weeks, three phases, drawn as three rising steps. ---------------------------------------------
export function Athletic() {
  const { c } = useCopy()
  const ref = useRef<HTMLElement>(null)
  const seen = useInView(ref)
  const a = c.athletic
  return (
    <section ref={ref} className={`sf-section sf-athletic ${seen ? 'is-in' : ''}`} aria-labelledby="sf-athletic">
      <div className="sf-wrap sf-athletic-grid">
        <div className="sf-athletic-copy">
          <h2 id="sf-athletic" className="sf-h2">{a.title}</h2>
          <p className="sf-lede">{a.sub}</p>
          <p className="sf-athletic-weeks"><b>18</b><span>{a.weeks}</span></p>
          <p className="sf-small">{a.note}</p>
          <div><a href="#assessment" className="sf-btn sf-btn-red sf-magnet" data-plan="Absolute Athleticism" data-tier="elite">{a.cta}</a></div>
        </div>
        <ol className="sf-phases">
          {a.phases.map((p, i) => (
            <li key={p.t} style={{ '--k': i } as CSSProperties}>
              <div className="sf-phase-bar" />
              <h3>{p.t}</h3>
              <p>{p.d}</p>
            </li>
          ))}
        </ol>
      </div>
    </section>
  )
}

// A day at Shaan --------------------------------------------------------------------------------------------------------------
export function DayRail({ site, only, title, sub, link = true }: { site: SiteInfo; only?: Tier[]; title?: string; sub?: string; link?: boolean }) {
  const { c } = useCopy()
  const now = useNow()
  const spans = openSpans(site)
  const open = [1, 2, 3, 4, 5, 6, 7].filter((d) => spans[d].length)
  const day = now && spans[now.day]?.length ? now.day : open[0] ?? 1
  const shifts = spans[day] ?? []
  const toMin = (t: string) => { const [h, m] = t.split(':').map(Number); return h * 60 + (m || 0) }
  const catalog = useQuery({ queryKey: ['booking-catalog'], queryFn: bookingCatalog, staleTime: 60_000 })
  const batches = publicBatches(site, catalog.data?.slots).filter((b) => (!only || (only as SlotKind[]).includes(slotKind(b))) && (!b.days.length || b.days.includes(day)))
    .sort((a, b) => a.start_time.localeCompare(b.start_time))
  if (!batches.length && !shifts.length) return null
  // Overlapping batches stack into lanes, so every slot stays readable.
  const laneEnds: number[] = []
  const placed = batches.map((b) => {
    const a = toMin(b.start_time), e = toMin(b.end_time)
    let lane = laneEnds.findIndex((end) => end <= a)
    if (lane < 0) { lane = laneEnds.length; laneEnds.push(e) } else laneEnds[lane] = e
    return { b, a, e, lane }
  })
  const lanes = Math.max(1, laneEnds.length)
  const all = [...shifts.flat(), ...placed.flatMap((x) => [x.a, x.e])]
  const lo = Math.floor((Math.min(...all) - 30) / 60) * 60
  const hi = Math.ceil((Math.max(...all) + 30) / 60) * 60
  const pct = (m: number) => `${((m - lo) / (hi - lo)) * 100}%`
  const hours = Array.from({ length: (hi - lo) / 60 + 1 }, (_, i) => lo + i * 60)
  const showNow = now && now.day === day && now.min >= lo && now.min <= hi
  const named = offers(site)
  const label = (t: SlotKind) => t === 'self' ? c.day.self : named.find((o) => offerTier(o) === t)?.name ?? (t === 'elite' ? c.day.elite : t === 'semi' ? c.day.semi : c.day.group)
  const slotH = lanes > 3 ? 48 : 66, gap = 8, top = 40
  const height = top + lanes * (slotH + gap) + 44
  return (
    <section className="sf-section is-deep" aria-labelledby="sf-day">
      <div className="sf-wrap">
        <div className="sf-head-split">
          <h2 id="sf-day" className="sf-h2">{title ?? c.day.title}</h2>
          <p className="sf-lede">{sub ?? c.day.sub}</p>
        </div>
        <div className="sf-rail-scroll" tabIndex={0} role="group" aria-label={title ?? c.day.title}>
          <div className={`sf-rail ${placed.length > 12 ? 'is-dense' : ''}`} style={{ height, minWidth: Math.max(860, hours.length * 70, placed.length * 64) }}>
            {shifts.map(([a, b]) => <div key={a} className="sf-rail-shift" style={{ left: pct(a), width: `calc(${pct(b)} - ${pct(a)})`, top: top - 12, bottom: 34 }} />)}
            {placed.map(({ b, a, e, lane }) => {
              const t = slotKind(b)
              const live = now && now.day === day && now.min >= a && now.min < e
              return (
                <div key={b.id} className={`sf-slot is-${t} ${live ? 'is-live' : ''}`} style={{ left: `calc(${pct(a)} + 3px)`, width: `calc(${pct(e)} - ${pct(a)} - 6px)`, top: top + lane * (slotH + gap), height: slotH }}
                  title={`${clock(a)} – ${clock(e)}, ${label(t)}`}>
                  <b>{clock(a)}</b>{slotH > 50 && <span>{label(t)}</span>}
                </div>
              )
            })}
            {showNow && <div className="sf-now" style={{ left: pct(now.min) }} data-label={`${c.day.now} ${clock(now.min)}`} />}
            {hours.filter((_, i) => i % 2 === 0).map((m) => <span key={m} className="sf-rail-tick" style={{ left: pct(m) }}>{clock(m)}</span>)}
          </div>
        </div>
        <div className="sf-legend">
          {(['group', 'semi', 'elite', 'self'] as SlotKind[]).filter((t) => placed.some((x) => slotKind(x.b) === t)).map((t) => <span key={t}><i className={t === 'group' ? '' : `is-${t}`} />{label(t)}</span>)}
          {link && <Link to={PATHS.timings} viewTransition className="sf-link sf-tap">{c.day.fullTimings}</Link>}
        </div>
      </div>
    </section>
  )
}

// How joining works ---------------------------------------------------------------------------------------------------------
export function JoinSteps() {
  const { c } = useCopy()
  return (
    <section className="sf-section" aria-labelledby="sf-join">
      <div className="sf-wrap">
        <div className="sf-head-block"><h2 id="sf-join" className="sf-h2">{c.join.title}</h2></div>
        <ol className="sf-steps">{c.join.steps.map((s) => <li key={s.t} className="sf-step"><h3>{s.t}</h3><p>{s.d}</p></li>)}</ol>
      </div>
    </section>
  )
}

// The member app ----------------------------------------------------------------------------------------------------------------
export function AppShowcase() {
  const { c } = useCopy()
  const ref = useRef<HTMLDivElement>(null)
  const seen = useInView(ref)
  const [i, setI] = useState(0)
  const [paused, setPaused] = useState(false)
  useEffect(() => {
    if (!seen || paused || prefersReducedMotion()) return
    const id = window.setInterval(() => setI((x) => (x + 1) % 4), 3400)
    return () => window.clearInterval(id)
  }, [seen, paused])
  const a = c.app
  const screens: ReactNode[] = [
    <><h3>{a.screens[0]}</h3><span className="muted">{a.done}</span><div className="bar"><i style={{ width: '75%' }} /></div>
      {[a.w1, a.w2, a.w3, a.w4].map((w, k) => <div key={w} className="row"><span className={`tick ${k < 3 ? 'is-done' : ''}`}>{k < 3 && Ic.check(14)}</span>{w}</div>)}</>,
    <><h3>{a.screens[1]}</h3><span className="muted">1,240 / 1,800 kcal</span><div className="bar"><i style={{ width: '69%' }} /></div>
      {['Moong dal chilla', 'Curd', 'Phulka, dal', 'Roasted chana'].map((w, k) => <div key={w} className="row"><span className={`tick ${k < 3 ? 'is-done' : ''}`}>{k < 3 && Ic.check(14)}</span>{w}</div>)}</>,
    <><h3>{a.screens[2]}</h3><span className="muted">{a.glasses}</span><div className="sf-glasses">{Array.from({ length: 12 }, (_, k) => <i key={k} className={k < 6 ? 'is-full' : ''} />)}</div></>,
    <><h3>{a.screens[3]}</h3><span className="muted">{a.lost}</span>
      <svg viewBox="0 0 240 140" style={{ width: '100%' }} aria-hidden="true"><polyline points="0,30 40,40 80,52 120,66 160,80 200,96 240,104" fill="none" stroke="#E8283B" strokeWidth="3" /><polyline points="0,30 40,40 80,52 120,66 160,80 200,96 240,104 240,140 0,140" fill="rgba(232,40,59,.15)" stroke="none" /></svg>
      <div className="row">82.0 kg <span className="muted" style={{ marginLeft: 'auto' }}>78.4 kg</span></div></>,
  ]
  return (
    <section className="sf-section" aria-labelledby="sf-app">
      <div ref={ref} className="sf-wrap sf-app">
        <div>
          <h2 id="sf-app" className="sf-h2">{a.title}</h2>
          <p className="sf-lede" style={{ marginTop: 18 }}>{a.sub}</p>
          <div className="sf-app-tabs" role="group" aria-label={a.title}>
            {a.screens.map((s, k) => <button key={s} type="button" aria-pressed={i === k} onClick={() => { setI(k); setPaused(true) }}>{s}</button>)}
            <button type="button" className="sf-tap" aria-label={paused ? 'Play' : 'Pause'} onClick={() => setPaused((p) => !p)}>{paused ? Ic.play(16) : Ic.pause(16)}</button>
          </div>
        </div>
        <div className="sf-phone-stage" aria-hidden="true">
          <div className="sf-phone"><div className="sf-phone-screen"><span className="sf-phone-notch" />
            {screens.map((s, k) => <div key={k} className={`sf-screen ${i === k ? 'is-on' : ''}`}>{s}</div>)}
          </div></div>
        </div>
      </div>
    </section>
  )
}

// Coaches -------------------------------------------------------------------------------------------------------------------------
export function CoachGrid({ site, limit, heading = true }: { site: SiteInfo; limit?: number; heading?: boolean }) {
  const { c } = useCopy()
  if (site.website.show_trainers === false || !site.trainers.length) return null
  const list = [...site.trainers].sort((a, b) => Number(b.star) - Number(a.star)).slice(0, limit ?? 99)
  const initials = (n: string) => n.split(/\s+/).filter(Boolean).slice(0, 2).map((x) => x[0]).join('').toUpperCase()
  return (
    <section className="sf-section" aria-labelledby="sf-coaches">
      <div className="sf-wrap">
        {!heading && <h2 id="sf-coaches" className="sf-sr">{c.coaches.title}</h2>}
        {heading && (
          <div className="sf-head-split">
            <h2 id="sf-coaches" className="sf-h2">{c.coaches.title}</h2>
            <p className="sf-lede">{c.coaches.sub}</p>
          </div>
        )}
        <div className={`sf-coaches ${list.length === 1 ? 'is-one' : ''}`}>
          {list.map((t, i) => (
            <article key={t.id} className="sf-coach sf-spot">
              <div className="sf-coach-pic">
                {t.photo_url ? <img src={t.photo_url} alt={t.name} loading="lazy" /> : <span className="sf-coach-mono" aria-hidden="true">{initials(t.name)}</span>}
              </div>
              <div className="sf-coach-body">
                <h3>{t.name}</h3>
                <span className="sf-coach-role">{t.title || t.designation || (i === 0 && t.star ? c.common.headCoach : c.common.coach)}</span>
                {t.years_experience ? <p>{fill(t.years_experience === 1 ? c.common.yearsExp_one : c.common.yearsExp_other, { count: t.years_experience })}</p> : null}
                {t.services.length > 0 && <ul className="sf-tags">{t.services.slice(0, 4).map((x) => <li key={x}>{x}</li>)}</ul>}
              </div>
            </article>
          ))}
        </div>
        {limit && site.trainers.length > 0 && <p className="sf-small" style={{ marginTop: 22 }}><Link to={PATHS.coaches} viewTransition className="sf-link">{c.coaches.all}</Link></p>}
      </div>
    </section>
  )
}

export function ResultsGrid({ site, empty }: { site: SiteInfo; empty?: boolean }) {
  const { c } = useCopy()
  const list = site.website.show_results === false ? [] : site.results
  if (!list.length && !empty) return null
  return (
    <section className="sf-section is-deep" aria-label={c.results.title}>
      <div className="sf-wrap">
        {!empty && <div className="sf-head-split"><h2 className="sf-h2">{c.results.title}</h2><p className="sf-lede">{c.results.sub}</p></div>}
        {!list.length ? <p className="sf-lede">{c.results.empty}</p> : (
          <div className="sf-results">
            {list.map((r) => (
              <article key={r.id} className="sf-result">
                {r.image_url && <img src={r.image_url} alt={`${r.client_name}: ${r.title}`} loading="lazy" />}
                <div>
                  <h3>{r.title}</h3>
                  <span className="sf-small">{r.client_name}, {fill(c.common.inPeriod, { value: r.period_value, unit: r.period_unit })}{r.trainer ? `, ${r.trainer}` : ''}</span>
                  {r.description && <blockquote>{r.description}</blockquote>}
                </div>
              </article>
            ))}
          </div>
        )}
      </div>
    </section>
  )
}

// BMI check ---------------------------------------------------------------------------------------------------------------------------
export function BmiCheck() {
  const { c } = useCopy()
  const [h, setH] = useState(168)
  const [w, setW] = useState(72)
  const bmi = w / (h / 100) ** 2
  const band = bmi < 18.5 ? 'under' : bmi < 25 ? 'healthy' : bmi < 30 ? 'over' : 'obese'
  const low = Math.round(18.5 * (h / 100) ** 2), high = Math.round(24.9 * (h / 100) ** 2)
  const angle = ((Math.min(40, Math.max(12, bmi)) - 12) / 28) * 180 - 90
  const arc = (a0: number, a1: number) => {
    const p = (a: number) => [200 + cosd(a - 180) * 160, 200 + sind(a - 180) * 160]
    const [x0, y0] = p(a0), [x1, y1] = p(a1)
    return `M${x0} ${y0} A160 160 0 0 1 ${x1} ${y1}`
  }
  const deg = (b: number) => ((b - 12) / 28) * 180
  return (
    <section className="sf-section" aria-labelledby="sf-check">
      <div className="sf-wrap sf-check">
        <div>
          <h2 id="sf-check" className="sf-h2">{c.check.title}</h2>
          <p className="sf-lede" style={{ marginTop: 18 }}>{c.check.sub}</p>
          <div className="sf-check-panel sf-spot" style={{ marginTop: 28 }}>
            <div className="sf-slider">
              <label htmlFor="sf-h">{c.check.height}<output htmlFor="sf-h">{h}</output></label>
              <input id="sf-h" type="range" min={130} max={210} value={h} onChange={(e) => setH(Number(e.target.value))} style={{ '--p': `${((h - 130) / 80) * 100}%` } as CSSProperties} />
            </div>
            <div className="sf-slider">
              <label htmlFor="sf-w">{c.check.weight}<output htmlFor="sf-w">{w}</output></label>
              <input id="sf-w" type="range" min={35} max={160} value={w} onChange={(e) => setW(Number(e.target.value))} style={{ '--p': `${((w - 35) / 125) * 100}%` } as CSSProperties} />
            </div>
          </div>
        </div>
        <div>
          <svg className="sf-gauge" viewBox="0 0 400 230" role="img" aria-label={`${c.check.your} ${bmi.toFixed(1)}, ${c.check.band[band]}`}>
            <path d={arc(0, deg(18.5))} stroke="#3B5BFF" strokeWidth="22" fill="none" />
            <path d={arc(deg(18.5) + 1, deg(25))} stroke="#F2B84B" strokeWidth="22" fill="none" />
            <path d={arc(deg(25) + 1, deg(30))} stroke="#FF8A5B" strokeWidth="22" fill="none" />
            <path d={arc(deg(30) + 1, 180)} stroke="#E8283B" strokeWidth="22" fill="none" />
            <g className="sf-gauge-needle" style={{ transform: `rotate(${angle}deg)` }}>
              <line x1="200" y1="200" x2="200" y2="62" stroke="#EEF0F7" strokeWidth="4" strokeLinecap="round" />
            </g>
            <circle cx="200" cy="200" r="12" fill="#EEF0F7" />
          </svg>
          <div className="sf-bmi" aria-live="polite">
            <span className="sf-small">{c.check.your}</span>
            <b>{bmi.toFixed(1)}</b>
            <strong>{c.check.band[band]}</strong>
            <p className="sf-small">{fill(c.check.healthy, { low, high })}</p>
            <p style={{ marginTop: 8 }}>{c.check.advice[band]}</p>
            <div style={{ marginTop: 18 }}><BookLink className="sf-btn sf-btn-red sf-magnet">{c.check.cta}</BookLink></div>
          </div>
        </div>
      </div>
    </section>
  )
}

// Assessment form, inside the closing call to action -------------------------------------------------------------------------------------
type Interest = 'trial' | 'personal' | 'group' | 'weight_loss' | 'strength'
const PAGE_INTEREST: Partial<Record<PageId, Interest>> = { personal: 'personal', group: 'group', weightLoss: 'weight_loss' }

function LeadForm({ site, page }: { site: SiteInfo | null; page: PageId }) {
  const { c } = useCopy()
  const [f, setF] = useState({ name: '', phone: '', interest: PAGE_INTEREST[page] ?? 'trial' as Interest, time: 'any', message: '', website: '' })
  const [state, setState] = useState<'idle' | 'sending' | 'sent' | 'already'>('idle')
  const [error, setError] = useState<string | null>(null)
  /** Which field the error belongs to; the message then sits under that field, which gets the focus. */
  const [bad, setBad] = useState<'name' | 'phone' | null>(null)
  const [sentName, setSentName] = useState('')
  // One question a step: name, mobile, what for, when, anything else. A choice moves on by itself.
  const STEPS = ['name', 'phone', 'interest', 'time', 'message'] as const
  const [at, setAt] = useState(0)
  const [dir, setDir] = useState<'fwd' | 'back'>('fwd')
  const moved = useRef(false)
  const timer = useRef<number | undefined>(undefined)
  const stepBox = useRef<HTMLDivElement>(null)
  useEffect(() => () => window.clearTimeout(timer.current), [])
  useEffect(() => {
    if (!moved.current) return
    stepBox.current?.querySelector<HTMLElement>('input:not([tabindex="-1"]), textarea')?.focus({ preventScroll: true })
  }, [at])
  const go = (to: number) => { window.clearTimeout(timer.current); moved.current = true; setDir(to > at ? 'fwd' : 'back'); setError(null); setBad(null); setAt(to) }
  const flag = (field: 'name' | 'phone', msg: string) => {
    const k = STEPS.indexOf(field)
    if (k !== at) { moved.current = true; setDir('back'); setAt(k) }
    setBad(field); setError(msg)
    requestAnimationFrame(() => document.getElementById(field === 'name' ? 'sf-l-name' : 'sf-l-phone')?.focus())
  }
  const nameOk = () => f.name.trim().length >= 2
  const phoneOk = () => /^[6-9]\d{9}$/.test(f.phone.replace(/\D/g, '').slice(-10)) && f.phone.replace(/\D/g, '').length >= 10
  const onNext = () => {
    const step = STEPS[at]
    if (step === 'name' && !nameOk()) return flag('name', c.lead.errName)
    if (step === 'phone' && !phoneOk()) return flag('phone', c.lead.errPhone)
    if (at < STEPS.length - 1) return go(at + 1)
    void submit()
  }
  const pickThenNext = () => { window.clearTimeout(timer.current); timer.current = window.setTimeout(() => go(Math.min(at + 1, STEPS.length - 1)), 380) }
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, c.lead.waText)
  // A plan chosen higher up the page ("Choose 1:1 Elite") fills the interest.
  useEffect(() => {
    const on = (e: MouseEvent) => {
      const a = (e.target as Element | null)?.closest?.('a[data-plan]')
      if (!a) return
      const name = a.getAttribute('data-plan') ?? ''
      const t = (a.getAttribute('data-tier') as Tier | null) ?? 'group'
      setF((x) => ({ ...x, interest: t === 'group' ? 'group' : 'personal', message: x.message || name }))
    }
    document.addEventListener('click', on)
    return () => document.removeEventListener('click', on)
  }, [])
  const submit = async () => {
    setError(null); setBad(null)
    if (f.name.trim().length < 2) return flag('name', c.lead.errName)
    if (!/^[6-9]\d{9}$/.test(f.phone.replace(/\D/g, '').slice(-10)) || f.phone.replace(/\D/g, '').length < 10) return flag('phone', c.lead.errPhone)
    setState('sending')
    let data: string | null = null
    try {
      data = await publicRpc<string>('site_enquiry', { p: { ...f, studio: site?.studio.slug ?? null, page: PATHS[page] } })
    } catch (e) {
      // Our own checks explain themselves; anything else (no connection, the server not ready) offers a call or WhatsApp.
      const m = (e as Error).message
      setState('idle')
      if (/10-digit/.test(m)) return flag('phone', c.lead.errPhone)
      if (/Enter your name/.test(m)) return flag('name', c.lead.errName)
      setError(/Too many/.test(m) ? c.lead.busy : c.lead.failed)
      return
    }
    setSentName(f.name.trim().split(/\s+/)[0])
    setState(data === 'already' ? 'already' : 'sent')
  }
  if (state === 'sent' || state === 'already') {
    return (
      <div className="sf-form" role="status">
        <div className="sf-form-ok">
          <svg viewBox="0 0 64 64" aria-hidden="true"><circle cx="32" cy="32" r="30" fill="#E8283B" /><path className="sf-draw" d="m19 33 9 9 17-19" fill="none" stroke="#fff" strokeWidth="5" strokeLinecap="round" strokeLinejoin="round" /></svg>
          <p>{state === 'sent' ? fill(c.lead.sent, { name: sentName }) : c.lead.already}</p>
          {wa && <a href={wa} target="_blank" rel="noreferrer" className="sf-btn" style={{ color: 'var(--sf-ink)', borderColor: '#C9CDE0' }}>{Ic.whatsapp(18)}{c.lead.whatsappIt}</a>}
        </div>
      </div>
    )
  }
  const step = STEPS[at]
  const last = at === STEPS.length - 1
  const q = { name: c.lead.d.nameQ, phone: c.lead.d.phoneQ, interest: c.lead.d.interestQ, time: c.lead.d.timeQ, message: c.lead.d.messageQ }[step]
  return (
    <form className="sf-form sf-lq" noValidate aria-labelledby="sf-lead-h" data-lead-step={step} onSubmit={(e) => { e.preventDefault(); if (state !== 'sending') onNext() }}>
      <div className="sf-lq-top">
        <h3 id="sf-lead-h" className="sf-h3" style={{ color: 'var(--sf-ink)' }}>{c.lead.title}</h3>
        <ol className="sf-lq-bar" aria-label={fill(c.lead.d.progress, { n: at + 1, total: STEPS.length })}>
          {STEPS.map((k, n) => <li key={k} data-state={n < at ? 'done' : n === at ? 'now' : 'todo'} />)}
        </ol>
      </div>
      <div key={step} ref={stepBox} className="sf-lq-card" data-dir={dir}>
        <p className="sf-lq-n" aria-hidden="true">{at + 1}<span>/{STEPS.length}</span></p>
        {step === 'name' && (
          <div className="sf-field">
            <label htmlFor="sf-l-name" className="sf-lq-q">{q}</label>
            <input id="sf-l-name" type="text" autoComplete="name" value={f.name} onChange={(e) => { setF({ ...f, name: e.target.value }); if (bad === 'name') setBad(null) }} maxLength={80}
              aria-invalid={bad === 'name' || undefined} aria-describedby={bad === 'name' ? 'sf-l-err' : undefined} />
            {bad === 'name' && <p id="sf-l-err" className="sf-field-err" role="alert">{error}</p>}
          </div>
        )}
        {step === 'phone' && (
          <div className="sf-field">
            <label htmlFor="sf-l-phone" className="sf-lq-q">{q}</label>
            <p className="sf-small" style={{ margin: 0 }}>{c.lead.d.phoneH}</p>
            <input id="sf-l-phone" type="tel" inputMode="tel" autoComplete="tel" value={f.phone} onChange={(e) => { setF({ ...f, phone: e.target.value }); if (bad === 'phone') setBad(null) }} maxLength={16} placeholder="98480 12345"
              aria-invalid={bad === 'phone' || undefined} aria-describedby={bad === 'phone' ? 'sf-l-err' : undefined} />
            {bad === 'phone' && <p id="sf-l-err" className="sf-field-err" role="alert">{error}</p>}
          </div>
        )}
        {step === 'interest' && (
          <fieldset>
            <legend className="sf-lq-q">{q}</legend>
            <div className="sf-chips">
              {(Object.keys(c.lead.interests) as Interest[]).map((k) => (
                <label key={k}><input type="radio" name="sf-interest" value={k} checked={f.interest === k} onChange={() => { setF({ ...f, interest: k }); pickThenNext() }} />{c.lead.interests[k]}</label>
              ))}
            </div>
          </fieldset>
        )}
        {step === 'time' && (
          <fieldset>
            <legend className="sf-lq-q">{q}</legend>
            <div className="sf-chips">
              {(Object.keys(c.lead.times) as (keyof typeof c.lead.times)[]).map((k) => (
                <label key={k}><input type="radio" name="sf-time" value={k} checked={f.time === k} onChange={() => { setF({ ...f, time: k }); pickThenNext() }} />{c.lead.times[k]}</label>
              ))}
            </div>
          </fieldset>
        )}
        {step === 'message' && (
          <div className="sf-field">
            <label htmlFor="sf-l-msg" className="sf-lq-q">{q}</label>
            <p className="sf-small" style={{ margin: 0 }}>{c.lead.d.messageH}</p>
            <textarea id="sf-l-msg" value={f.message} onChange={(e) => setF({ ...f, message: e.target.value })} maxLength={500} />
          </div>
        )}
      </div>
      <div className="sf-hp" aria-hidden="true"><label htmlFor="sf-l-web">Website</label><input id="sf-l-web" type="text" tabIndex={-1} autoComplete="off" value={f.website} onChange={(e) => setF({ ...f, website: e.target.value })} /></div>
      {error && !bad && <p className="sf-form-err" role="alert">{error}</p>}
      <div className="sf-lq-nav">
        <button type="button" className="sf-lq-back" onClick={() => go(at - 1)} disabled={at === 0 || state === 'sending'} aria-label={c.lead.d.back}>
          <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="M15 5l-7 7 7 7" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" /></svg>
        </button>
        <button type="submit" className="sf-btn sf-btn-red sf-lq-next" disabled={state === 'sending'} data-lead-next>
          {last ? (state === 'sending' ? c.lead.sending : c.lead.send) : c.lead.d.next}
        </button>
      </div>
      <p className="sf-small">{c.lead.privacy}{wa && <> {c.lead.orWhatsapp} <a href={wa} target="_blank" rel="noreferrer" className="sf-link" style={{ color: 'var(--sf-ink)' }}>{c.lead.whatsappIt}</a></>}</p>
    </form>
  )
}

export function Cta({ site, page }: { site: SiteInfo | null; page: PageId }) {
  const { c } = useCopy()
  const phone = site?.studio.mobile
  const waNo = site?.website.whatsapp || null
  const wa = whatsappLink(waNo, c.lead.waText)
  return (
    <section id="assessment" className="sf-cta" aria-labelledby="sf-cta-h">
      <div className="sf-wrap sf-cta-row">
        <div style={{ display: 'grid', gap: 24, alignSelf: 'center' }}>
          <h2 id="sf-cta-h">{c.cta.title}</h2>
          <p>{c.cta.text}</p>
          <p style={{ fontSize: 16 }}>{c.lead.sub}</p>
          {(phone || wa) && (
            // Both numbers written out and named: the call number is not on WhatsApp.
            <div className="sf-ctas">
              {phone && <a href={telLink(phone) ?? undefined} className="sf-btn sf-magnet">{Ic.phone(18)}{c.nav.call} {prettyPhone(phone)}</a>}
              {wa && <a href={wa} target="_blank" rel="noreferrer" className="sf-btn sf-magnet">{Ic.whatsapp(18)}{c.nav.whatsapp} {prettyPhone(waNo)}</a>}
            </div>
          )}
        </div>
        <LeadForm site={site} page={page} />
      </div>
    </section>
  )
}

// FAQ ------------------------------------------------------------------------------------------------------------------------------------
export function Faq({ items }: { items: { q: string; a: string }[] }) {
  const { c } = useCopy()
  if (!items.length) return null
  return (
    <section className="sf-section" aria-labelledby="sf-faq">
      <div className="sf-wrap">
        <div className="sf-head-block"><h2 id="sf-faq" className="sf-h2">{c.faq.title}</h2></div>
        <div className="sf-faq">
          {items.map((x, i) => (
            <details key={x.q} open={i === 0}>
              <summary>{x.q}<i aria-hidden="true" /></summary>
              <div><p>{x.a}</p></div>
            </details>
          ))}
        </div>
      </div>
    </section>
  )
}

// Inner page hero ---------------------------------------------------------------------------------------------------------------------------
export function PageHero({ id, title, intro, site }: { id: PageId; title: string; intro: string; site?: SiteInfo | null }) {
  const { c, lang } = useCopy()
  const crumb = isGuideId(id) ? guideById(id).copy[lang].nav : c.nav[navKey(id)]
  return (
    <section className="sf-page-hero" aria-labelledby="sf-h1">
      <div className="sf-hero-bg" />
      <div className="sf-wrap sf-page-hero-grid sf-enter">
        <div>
          <nav aria-label={c.common.breadcrumb}>
            <ol className="sf-crumbs"><li><Link to="/" viewTransition>Shaan Fitness</Link></li><li aria-current="page">{title.length > 32 ? crumb : title}</li></ol>
          </nav>
          {site && <div style={{ marginBottom: 18 }}><LiveChip site={site} /></div>}
          <h1 id="sf-h1" className="sf-h1">{title}</h1>
          <p className="sf-lede">{intro}</p>
          <div className="sf-ctas" style={{ marginTop: 28 }}>
            <BookLink className="sf-btn sf-btn-red sf-magnet">{c.nav.trial}</BookLink>
            {id !== 'plans' && <Link to={PATHS.plans} viewTransition className="sf-btn sf-magnet">{c.common.seePlans}</Link>}
          </div>
        </div>
        {PAGE_ART[id] ?? null}
      </div>
    </section>
  )
}
const navKey = (id: PageId) => (id === 'results' ? 'results' : id === 'weightLoss' ? 'weightLoss' : id) as keyof ReturnType<typeof useCopy>['c']['nav']

// Small building blocks for inner pages ----------------------------------------------------------------------------------------------------
export function Section({ title, sub, children, tone, id }: { title?: string; sub?: string; children: ReactNode; tone?: 'deep' | 'ink'; id?: string }) {
  const hid = useMemo(() => `sf-s-${Math.abs([...(title ?? id ?? 'x')].reduce((a, ch) => (a * 31 + ch.charCodeAt(0)) | 0, 7))}`, [title, id])
  return (
    <section id={id} className={`sf-section ${tone === 'deep' ? 'is-deep' : tone === 'ink' ? 'is-ink' : ''}`} aria-labelledby={title ? hid : undefined}>
      <div className="sf-wrap">
        {title && <div className={sub ? 'sf-head-split' : 'sf-head-block'}><h2 id={hid} className="sf-h2">{title}</h2>{sub && <p className="sf-lede">{sub}</p>}</div>}
        {children}
      </div>
    </section>
  )
}
export const Checks = ({ items }: { items: string[] }) => <ul className="sf-checks">{items.map((x) => <li key={x}>{Ic.check(20)}<span>{x}</span></li>)}</ul>
export const Cards = ({ items, cols = 3 }: { items: { t: string; d: string }[]; cols?: 2 | 3 }) => (
  <div className={cols === 2 ? 'sf-grid-2' : 'sf-grid-3'}>{items.map((x) => <article key={x.t} className="sf-card sf-spot"><h3>{x.t}</h3><p>{x.d}</p></article>)}</div>
)

export function HoursTable({ site }: { site: SiteInfo }) {
  const { c } = useCopy()
  const now = useNow()
  const rows = siteHours(site)
  return (
    <dl className="sf-hours">
      {rows.map((r) => {
        const label = r.days.length === 1 ? c.common.daysLong[r.days[0] - 1] : `${c.common.daysLong[r.days[0] - 1]} – ${c.common.daysLong[r.days[r.days.length - 1] - 1]}`
        return (
          <div key={r.days.join()} className={now && r.days.includes(now.day) ? 'is-today' : ''}>
            <dt>{label}</dt><dd>{r.spans.length ? r.spans.map((x) => <span key={x}>{x}</span>) : c.common.closed}</dd>
          </div>
        )
      })}
    </dl>
  )
}

/** Google's map with the studio's own pin and listing card. It loads only when asked, so the page stays light and
 *  Google sets no cookies until then. */
function MapFrame({ site }: { site: SiteInfo }) {
  const { c } = useCopy()
  const [map, setMap] = useState(false)
  const s = site.studio
  const src = googlePlace(s)?.embed ?? `https://www.google.com/maps?q=${encodeURIComponent(addressText(site))}&output=embed`
  return (
    <div className="sf-map">
      {map ? <iframe title={`Map: ${s.name}`} src={src} loading="lazy" referrerPolicy="no-referrer-when-downgrade" />
        : <div className="sf-map-cover">{PAGE_ART.contact}<button type="button" className="sf-btn" onClick={() => setMap(true)}>{c.common.showMap}</button></div>}
    </div>
  )
}

/** Directions and the Google listing, where people read and write reviews. */
function PlaceLinks({ site, light = true }: { site: SiteInfo; light?: boolean }) {
  const { c } = useCopy()
  const g = googlePlace(site.studio)
  const jd = justdialPlace(site.studio)
  return (
    <>
      <a href={mapsLink(site.studio, site.website)} target="_blank" rel="noreferrer" className={`sf-btn ${light ? 'sf-btn-light' : ''}`}>{Ic.pin(18)}{c.common.directions}</a>
      {g && <a href={g.listing} target="_blank" rel="noreferrer" className="sf-btn">{Ic.star(18)}{c.common.reviews}</a>}
      {jd && <a href={jd.listing} target="_blank" rel="noreferrer" className="sf-btn" data-justdial>{c.common.justdial}{Ic.external(16)}</a>}
    </>
  )
}

/** Home: where the studio is, with the map, directions and Google reviews. */
export function FindUs({ site }: { site: SiteInfo }) {
  const { c } = useCopy()
  return (
    <Section title={c.visit.title} sub={c.visit.sub} id="visit">
      <div className="sf-two">
        <div style={{ display: 'grid', gap: 22, alignContent: 'start' }}>
          <div><LiveChip site={site} /></div>
          <address className="sf-address">{addressLines(site.studio).map((l) => <span key={l} style={{ display: 'block' }}>{l}</span>)}</address>
          <div className="sf-ctas"><PlaceLinks site={site} /></div>
        </div>
        <MapFrame site={site} />
      </div>
    </Section>
  )
}

export function ContactBlock({ site }: { site: SiteInfo }) {
  const { c } = useCopy()
  const s = site.studio
  const waNo = site.website.whatsapp || null
  const wa = whatsappLink(waNo || s.mobile, c.lead.waText)
  const jd = justdialPlace(s)
  return (
    <div className="sf-two">
      <div style={{ display: 'grid', gap: 28 }}>
        <div>
          <h2 className="sf-h3" style={{ marginBottom: 12, color: 'var(--sf-champagne)' }}>{c.common.address}</h2>
          <address className="sf-address">{[s.street1, s.street2].filter(Boolean).join(', ')}<br />{[s.landmark, s.locality ?? s.branch].filter(Boolean).join(', ')}<br />{[s.city, s.state, s.pincode].filter(Boolean).join(', ')}</address>
        </div>
        <div className="sf-ctas">
          <PlaceLinks site={site} />
          {s.mobile && <a href={telLink(s.mobile) ?? undefined} className="sf-btn">{Ic.phone(18)}{c.nav.call} {prettyPhone(s.mobile)}</a>}
          {wa && <a href={wa} target="_blank" rel="noreferrer" className="sf-btn">{Ic.whatsapp(18)}{c.nav.whatsapp}{waNo ? ` ${prettyPhone(waNo)}` : ''}</a>}
        </div>
        {s.email && <p>{c.common.email}: <a className="sf-link" href={`mailto:${s.email}`}>{s.email}</a></p>}
        {jd && <p><a className="sf-link" href={jd.rate} target="_blank" rel="noreferrer">{c.common.jdRate}</a></p>}
        <div>
          <h2 className="sf-h3" style={{ marginBottom: 12, color: 'var(--sf-champagne)' }}>{c.common.hours}</h2>
          <HoursTable site={site} />
        </div>
      </div>
      <MapFrame site={site} />
    </div>
  )
}

// Community ------------------------------------------------------------------------------------------------------
/** What the studio does outside the training floor: real events and the weekly series. */
export function Community({ site }: { site: SiteInfo | null }) {
  const { c } = useCopy()
  const ig = site?.website.instagram || 'https://www.instagram.com/shaanfitness.in/'
  return (
    <Section title={c.community.title} sub={c.community.sub} tone="deep">
      <Cards items={c.community.items} />
      <p style={{ marginTop: 28 }}><a className="sf-btn sf-btn-glass" href={ig} target="_blank" rel="noreferrer">{Ic.instagram(18)}{c.community.follow}</a></p>
    </Section>
  )
}
