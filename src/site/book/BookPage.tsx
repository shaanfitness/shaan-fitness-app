import { useEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  bookingAvailability, bookingCatalog, bookingConfirm, bookingStart, payWithRazorpay, slotPrice,
  type BookingCatalog, type BookingProgram, type BookingTerm, type PayPayload, type SlotAvailability,
} from '../../db/booking'
import { whatsappLink, type SiteInfo } from '../../db/site'
import { Ic, Squad } from '../art'
import { Cta } from '../sections'
import { fill, PATHS } from '../content'
import { rupees } from '../data'
import { useCopy } from '../layout'
import { BOOK_COPY, type BookCopy } from './copy'
import { clockOf, consultSummary, dateOf, fmtDate, isoOf } from './format'
import {
  EMPTY, PLAN_STYLE, QUESTIONS, recommend,
  type Answers, type Blocker, type Body, type QuestionKey, type Reason, type Recommendation, type When,
} from './consult'

// Booking online, as a consultation: one question at a time while the coach's notes fill in beside it, then the
// program those answers point to and why, then live times and prices, then details and Razorpay. Prices appear only
// once a program is chosen. Progress is kept in the tab (sessionStorage), and the browser's Back goes back a step.

type Step = 'intro' | `q${number}` | 'plan' | 'times' | 'pay'
interface Choice { program: string | null; term: string | null; start: string | null; slot: string | null }
interface Saved { answers: Answers; choice: Choice }
const KEY = 'sf-book'
const NO_CHOICE: Choice = { program: null, term: null, start: null, slot: null }
const SIZE: Record<string, number> = { advanced: 8, elite: 2, vip: 1 }

const load = (): Saved | null => {
  try { const raw = sessionStorage.getItem(KEY); return raw ? JSON.parse(raw) as Saved : null } catch { return null }
}
const save = (s: Saved) => { try { sessionStorage.setItem(KEY, JSON.stringify(s)) } catch { /* private mode: progress isn't kept */ } }

const months = (days: number) => Math.round(days / 28)
/** "4 weeks" for coaching, "3 months" for general membership (a month is 28 days). */
const termName = (t: BookingTerm, general: boolean, b: BookCopy) =>
  general ? (months(t.days) === 1 ? b.months.one : fill(b.months.many, { n: months(t.days) })) : t.label

function joinList(items: string[], b: BookCopy) {
  if (items.length <= 1) return items.join('')
  return items.slice(0, -1).join(', ') + b.rec.and + items[items.length - 1]
}

export function BookPage({ site }: { site: SiteInfo | null }) {
  const { lang } = useCopy()
  const b = BOOK_COPY[lang]
  const [params, setParams] = useSearchParams()
  const step = (params.get('step') ?? 'intro') as Step
  const [answers, setAnswers] = useState<Answers>(EMPTY)
  const [choice, setChoice] = useState<Choice>(NO_CHOICE)
  const [ready, setReady] = useState(false)
  const stageRef = useRef<HTMLDivElement>(null)
  const catalog = useQuery({ queryKey: ['booking-catalog'], queryFn: bookingCatalog, staleTime: 60_000 })

  // Progress from earlier in this tab; a program chosen on another page ("Choose Elite Coaching") answers how they train.
  useEffect(() => {
    const s = load()
    const plan = params.get('plan')
    let a = s?.answers ?? EMPTY
    if (plan && PLAN_STYLE[plan] && !a.style) a = { ...a, style: PLAN_STYLE[plan] }
    setAnswers(a)
    setChoice(s?.choice ?? NO_CHOICE)
    setReady(true)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])
  useEffect(() => { if (ready) save({ answers, choice }) }, [answers, choice, ready])

  const go = (to: Step, replace = false) => {
    const next = new URLSearchParams(params)
    if (to === 'intro') next.delete('step'); else next.set('step', to)
    next.delete('plan')
    setParams(next, { replace, preventScrollReset: true })
    requestAnimationFrame(() => {
      const el = stageRef.current
      if (!el) return
      const top = el.getBoundingClientRect().top + window.scrollY - 96
      if (Math.abs(window.scrollY - top) > 40) window.scrollTo({ top, behavior: 'smooth' })
      el.querySelector<HTMLElement>('[data-focus]')?.focus({ preventScroll: true })
    })
  }

  const rec = useMemo(() => recommend(answers), [answers])
  const cat = catalog.data ?? null
  const program = cat?.programs.find((p) => p.code === choice.program) ?? null

  // A step that needs earlier answers goes back to the start (an old link, a new tab).
  useEffect(() => {
    if (!ready || !cat) return
    if ((step === 'times' || step === 'pay') && !program) go('intro', true)
    else if (step === 'pay' && !choice.slot) go('times', true)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ready, cat, step])

  const choose = (code: string, term?: string | null) => {
    const p = cat?.programs.find((x) => x.code === code)
    const t = term && p?.terms.some((x) => x.code === term) ? term : p?.terms.find((x) => x.code === rec.term)?.code ?? p?.terms[0]?.code ?? null
    setChoice({ program: code, term: t, start: null, slot: null })
    go('times')
  }

  const qIndex = step.startsWith('q') ? Number(step.slice(1)) : -1
  // The start renders before anything loads (it is also the page search engines see); the other steps need the catalog.
  const stage: ReactNode = step === 'intro' && !catalog.isError && cat?.enabled !== false ? <Intro b={b} cat={cat} onStart={() => go('q0')} onPick={(code) => choose(code)} />
    : !ready || catalog.isLoading ? <p className="sf-book-wait" role="status">{b.loading}</p>
    : catalog.isError || !cat ? <LoadFailed b={b} soon={/could not find the function/i.test(String((catalog.error as Error | null)?.message))} onRetry={() => void catalog.refetch()} site={site} />
    : !cat.enabled ? <Closed b={b} site={site} />
    : qIndex >= 0 && qIndex < QUESTIONS.length ? (
      <Question key={qIndex} b={b} index={qIndex} answers={answers} setAnswers={setAnswers}
        onBack={() => go(qIndex === 0 ? 'intro' : `q${qIndex - 1}`)}
        onNext={() => go(qIndex + 1 < QUESTIONS.length ? `q${qIndex + 1}` : 'plan')} />
    )
    : step === 'plan' ? <Plan b={b} lang={lang} cat={cat} rec={rec} answers={answers} onChoose={choose} onEdit={() => go('q1')} />
    : step === 'times' && program ? (
      <Times b={b} lang={lang} cat={cat} program={program} choice={choice} setChoice={setChoice} suggested={program.code === rec.pick ? rec.term : null}
        onChange={() => go(answers.goal ? 'plan' : 'intro')} onNext={() => go('pay')} site={site} />
    )
    : step === 'pay' && program ? (
      <Pay b={b} lang={lang} cat={cat} program={program} choice={choice} answers={answers} rec={rec} site={site}
        onBack={() => go('times')} />
    )
    : <p className="sf-book-wait">{b.loading}</p>

  const phase = step === 'intro' ? 0 : qIndex >= 0 ? 1 : step === 'plan' ? 2 : step === 'times' ? 3 : 4
  return (
    <>
    <section className={`sf-book is-${step === 'intro' ? 'intro' : qIndex >= 0 ? 'q' : step}`} aria-labelledby="sf-h1">
      <div className="sf-hero-bg" />
      <div className="sf-wrap sf-book-grid">
        <div className="sf-book-stage" ref={stageRef}>
          {phase > 0 && <Phases b={b} phase={phase} qIndex={qIndex} />}
          <div className="sf-book-step" key={step}>{stage}</div>
        </div>
        {phase > 0 && <Notes b={b} answers={answers} stamp={phase >= 2 ? cat?.programs.find((p) => p.code === (program?.code ?? rec.pick))?.name ?? null : null} />}
      </div>
    </section>
    {/* If booking can't load (no connection, or the database not updated yet), the call-back form still takes the request. */}
    {(catalog.isError || cat?.enabled === false) && <Cta site={site} page="book" />}
    </>
  )
}

function Phases({ b, phase, qIndex }: { b: BookCopy; phase: number; qIndex: number }) {
  // The name is a greeting, not one of the six questions.
  const total = QUESTIONS.length - 1
  const pct = phase === 1 ? ((qIndex + 0.5) / (total + 1)) * 40 : phase === 2 ? 55 : phase === 3 ? 75 : 92
  return (
    <div className="sf-book-progress">
      <div className="sf-book-bar" role="progressbar" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(pct)} aria-label={phase === 1 && qIndex > 0 ? fill(b.step, { n: qIndex, total }) : undefined}>
        <i style={{ width: `${pct}%` }} />
      </div>
      {phase === 1 && qIndex > 0 && <p className="sf-book-count">{fill(b.step, { n: qIndex, total })}</p>}
    </div>
  )
}

// Start -------------------------------------------------------------------------------------------------------------------
function Intro({ b, cat, onStart, onPick }: { b: BookCopy; cat: BookingCatalog | null; onStart: () => void; onPick: (code: string) => void }) {
  return (
    <div className="sf-book-intro">
      <h1 id="sf-h1" className="sf-h1">{b.h1}</h1>
      <p className="sf-lede">{b.intro}</p>
      <div className="sf-ctas">
        <button type="button" className="sf-btn sf-btn-red sf-magnet" onClick={onStart} data-focus>{b.start}</button>
      </div>
      <ul className="sf-book-facts">{b.facts.map((f) => <li key={f}>{Ic.check(16)}{f}</li>)}</ul>
      {cat && cat.programs.length > 0 && (
        <div className="sf-book-renew">
          <p><b>{b.renew}</b> {b.renewText}</p>
          <div className="sf-book-renew-list">
            {cat.programs.map((p) => <button key={p.code} type="button" className="sf-pill" onClick={() => onPick(p.code)}>{p.name}</button>)}
          </div>
        </div>
      )}
    </div>
  )
}

// One question --------------------------------------------------------------------------------------------------------
function Question({ b, index, answers, setAnswers, onBack, onNext }: {
  b: BookCopy; index: number; answers: Answers; setAnswers: (a: Answers) => void; onBack: () => void; onNext: () => void
}) {
  const q = QUESTIONS[index]
  const key = q.key as QuestionKey
  const qc = b.q[key]
  const title = key === 'goal' && answers.name ? fill(b.q.goal.named, { name: answers.name }) : qc.t
  const [name, setName] = useState(answers.name)
  const timer = useRef<number | null>(null)
  const pointer = useRef(false)
  useEffect(() => () => { if (timer.current) window.clearTimeout(timer.current) }, [])

  if (q.kind === 'text') {
    const submit = () => { setAnswers({ ...answers, name: name.trim().split(/\s+/)[0]?.slice(0, 24) ?? '' }); onNext() }
    return (
      <form className="sf-q" onSubmit={(e) => { e.preventDefault(); submit() }}>
        <p className="sf-q-who">{b.coach}</p>
        <h1 id="sf-h1" className="sf-q-title">{title}</h1>
        <p className="sf-q-sub">{qc.sub}</p>
        <label className="sf-sr" htmlFor="sf-q-name">{qc.t}</label>
        <input id="sf-q-name" className="sf-q-input" type="text" autoComplete="given-name" maxLength={40} placeholder={(qc as typeof b.q.name).ph}
          value={name} onChange={(e) => setName(e.target.value)} data-focus />
        <div className="sf-q-nav">
          <button type="button" className="sf-btn" onClick={onBack}>{b.back}</button>
          <button type="submit" className="sf-btn sf-btn-red">{name.trim() ? b.next : b.skip}</button>
        </div>
      </form>
    )
  }

  const opts = q.options as readonly string[]
  const labels = b.opt[key as Exclude<QuestionKey, 'name'>] as Record<string, string[]>
  if (q.kind === 'one') {
    const value = answers[key as 'goal'] as string | null
    // A tap or click moves on by itself; arrow keys only choose (Next moves on), so keyboard users can look at every option.
    const pick = (v: string) => {
      setAnswers({ ...answers, [key]: v })
      if (timer.current) window.clearTimeout(timer.current)
      if (pointer.current) timer.current = window.setTimeout(onNext, 260)
      pointer.current = false
    }
    return (
      <fieldset className="sf-q">
        <p className="sf-q-who">{b.coach}</p>
        <legend className="sf-q-legend"><h1 id="sf-h1" className="sf-q-title">{title}</h1></legend>
        {qc.sub && <p className="sf-q-sub">{qc.sub}</p>}
        <div className={`sf-q-opts is-${opts.length}`}>
          {opts.map((o, i) => (
            <label key={o} className="sf-opt" style={{ '--i': i } as CSSProperties} onPointerDown={() => { pointer.current = true }}>
              <input type="radio" name={`sf-q-${key}`} value={o} checked={value === o} onChange={() => pick(o)} onClick={() => value === o && pick(o)} data-focus={i === 0 ? '' : undefined} />
              <span className="sf-opt-t">{labels[o][0]}</span>
              {labels[o][1] && <span className="sf-opt-s">{labels[o][1]}</span>}
              <span className="sf-opt-tick" aria-hidden="true">{Ic.check(16)}</span>
            </label>
          ))}
        </div>
        <div className="sf-q-nav">
          <button type="button" className="sf-btn" onClick={onBack}>{b.back}</button>
          {value && <button type="button" className="sf-btn sf-btn-red" onClick={onNext}>{b.next}</button>}
        </div>
      </fieldset>
    )
  }

  // Several answers: "nothing" clears the others and the others clear "nothing".
  const multi = q as Extract<(typeof QUESTIONS)[number], { kind: 'multi' }>
  const list = answers[key as 'body'] as string[]
  const max = 'max' in multi ? multi.max : 99
  const toggle = (v: string) => {
    let next: string[]
    if (v === multi.none) next = list.includes(v) ? [] : [v]
    else {
      next = list.filter((x) => x !== multi.none)
      next = next.includes(v) ? next.filter((x) => x !== v) : [...next, v].slice(-max)
    }
    setAnswers({ ...answers, [key]: next as Body[] & Blocker[] })
  }
  return (
    <fieldset className="sf-q">
      <p className="sf-q-who">{b.coach}</p>
      <legend className="sf-q-legend"><h1 id="sf-h1" className="sf-q-title">{title}</h1></legend>
      {qc.sub && <p className="sf-q-sub">{qc.sub}</p>}
      <div className="sf-q-opts is-multi">
        {opts.map((o, i) => (
          <label key={o} className={`sf-opt is-check ${o === multi.none ? 'is-none' : ''}`} style={{ '--i': i } as CSSProperties}>
            <input type="checkbox" value={o} checked={list.includes(o)} onChange={() => toggle(o)} data-focus={i === 0 ? '' : undefined} />
            <span className="sf-opt-t">{labels[o][0]}</span>
            {labels[o][1] && <span className="sf-opt-s">{labels[o][1]}</span>}
            <span className="sf-opt-tick" aria-hidden="true">{Ic.check(16)}</span>
          </label>
        ))}
      </div>
      <div className="sf-q-nav">
        <button type="button" className="sf-btn" onClick={onBack}>{b.back}</button>
        <button type="button" className="sf-btn sf-btn-red" onClick={onNext} disabled={!list.length}>{b.next}</button>
      </div>
    </fieldset>
  )
}

// The coach's notes -----------------------------------------------------------------------------------------------------
function Notes({ b, answers, stamp }: { b: BookCopy; answers: Answers; stamp: string | null }) {
  const [open, setOpen] = useState(false)
  const rows: [string, string][] = []
  if (answers.name) rows.push([b.notes.name, answers.name])
  if (answers.goal) rows.push([b.notes.goal, b.opt.goal[answers.goal][0]])
  if (answers.level) rows.push([b.notes.level, b.opt.level[answers.level][0]])
  if (answers.body.length) rows.push([b.notes.body, answers.body.map((x) => b.opt.body[x][0]).join(', ')])
  if (answers.blockers.length) rows.push([b.notes.blockers, answers.blockers.map((x) => b.opt.blockers[x][0]).join(', ')])
  if (answers.style) rows.push([b.notes.style, b.opt.style[answers.style].filter(Boolean).join(', ')])
  if (answers.when) rows.push([b.notes.when, b.opt.when[answers.when][0]])
  return (
    <aside className={`sf-notes ${open ? 'is-open' : ''}`} aria-label={b.notes.title}>
      <button type="button" className="sf-notes-toggle" aria-expanded={open} onClick={() => setOpen(!open)} hidden={!rows.length}>
        {fill(b.notes.show, { n: rows.length })}{Ic.down(16)}
      </button>
      <div className="sf-notes-card">
        <p className="sf-notes-title">{b.notes.title}</p>
        {rows.length ? (
          <dl>{rows.map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>
        ) : <p className="sf-notes-empty">{b.notes.empty}</p>}
        {stamp && <p className="sf-stamp" aria-hidden="true">{stamp}</p>}
      </div>
    </aside>
  )
}

// The recommendation -------------------------------------------------------------------------------------------------
function reasonText(r: Reason, b: BookCopy, lang: string): string {
  const R = b.rec.reasons
  const range = (w: When) => b.opt.when[w][0]
  switch (r.k) {
    case 'safety': return fill(R.safety, { what: joinList(r.what.map((x) => b.opt.body[x][0].toLowerCase()), b) })
    case 'styleUp': return fill(R.styleUp, { style: b.rec.style[r.style] })
    case 'coachingHours': return fill(R.coachingHours, { range: range(r.when) })
    case 'noGroupTime': return fill(R.noGroupTime, { range: range(r.when) })
    case 'body': return fill(r.general ? R.bodyGeneral : R.body, { parts: joinList(r.parts.map((x) => lang === 'te' ? b.opt.body[x][0] : b.opt.body[x][0].toLowerCase()), b) })
    case 'goal': return R.goal[r.goal]
    case 'level': return R.level[r.level]
    case 'blocker': return r.b === 'diet' ? (r.personal ? R.blocker.diet : R.blocker.dietAddon) : R.blocker[r.b as Exclude<Blocker, 'first' | 'diet'>]
    case 'self': return R.self
  }
}

function Plan({ b, lang, cat, rec, answers, onChoose, onEdit }: {
  b: BookCopy; lang: string; cat: BookingCatalog; rec: Recommendation; answers: Answers; onChoose: (code: string) => void; onEdit: () => void
}) {
  const [showAll, setShowAll] = useState(false)
  const byCode = (c: string | null) => cat.programs.find((p) => p.code === c) ?? null
  const pick = byCode(rec.pick) ?? cat.programs[0]
  const alt = byCode(rec.alt)
  const pc = b.programs[pick.code]
  const reasons = rec.reasons.map((r) => reasonText(r, b, lang)).filter(Boolean)
  return (
    <div className="sf-rec">
      <p className="sf-rec-kicker">{answers.name ? fill(b.rec.kicker, { name: answers.name }) : b.rec.kickerNoName}</p>
      <h1 id="sf-h1" className="sf-rec-name" tabIndex={-1} data-focus>{pick.name}</h1>
      <p className="sf-rec-tag">{pc?.tag ?? pick.format}</p>
      {SIZE[pick.code] && <div className="sf-rec-squad"><Squad size={SIZE[pick.code]} label={pc?.ratio ?? ''} coach={b.coach} /><span>{pc?.ratio}</span></div>}
      <div className="sf-rec-grid">
        <div>
          <h2 className="sf-rec-h">{b.rec.why}</h2>
          <ol className="sf-reasons">{reasons.map((t) => <li key={t}>{t}</li>)}</ol>
        </div>
        <div>
          <h2 className="sf-rec-h">{b.rec.includes}</h2>
          <ul className="sf-checks sf-checks-sm">{(pc?.includes ?? pick.includes).map((x) => <li key={x}>{Ic.check(18)}<span>{x}</span></li>)}</ul>
        </div>
      </div>
      <div className="sf-ctas">
        <button type="button" className="sf-btn sf-btn-red sf-magnet" onClick={() => onChoose(pick.code)}>{b.rec.cta}</button>
        <button type="button" className="sf-btn" onClick={onEdit}>{b.rec.edit}</button>
      </div>
      {alt && (
        <div className="sf-rec-alt">
          <p className="sf-rec-h">{b.rec.alt}</p>
          <p><b>{alt.name}</b>: {b.programs[alt.code]?.tag ?? alt.format}. {b.programs[alt.code]?.ratio}</p>
          <button type="button" className="sf-link sf-tap" onClick={() => onChoose(alt.code)}>{fill(b.rec.altCta, { name: alt.name })}</button>
        </div>
      )}
      <div className="sf-rec-all">
        <button type="button" className="sf-link sf-tap" aria-expanded={showAll} onClick={() => setShowAll(!showAll)}>{b.rec.all}</button>
        {showAll && (
          <div className="sf-book-renew-list">
            {cat.programs.map((p) => <button key={p.code} type="button" className="sf-pill" onClick={() => onChoose(p.code)}>{p.name}</button>)}
          </div>
        )}
      </div>
    </div>
  )
}

// Length, date and time ------------------------------------------------------------------------------------------------
function openDates(min: string, max: string, n = 12) {
  const out: string[] = []
  const d = dateOf(min)
  const end = dateOf(max)
  while (d <= end && out.length < n) { if (d.getDay() !== 0) out.push(isoOf(d)); d.setDate(d.getDate() + 1) }
  return out
}

function termFrom(program: BookingProgram, cat: BookingCatalog, t: BookingTerm) {
  if (t.price != null) return t.price
  const prices = cat.slots.filter((s) => s.program === program.code).map((s) => slotPrice(s, t)).filter((x): x is number => x != null)
  return prices.length ? Math.min(...prices) : null
}

function Times({ b, lang, cat, program, choice, setChoice, suggested, onChange, onNext, site }: {
  b: BookCopy; lang: string; cat: BookingCatalog; program: BookingProgram; choice: Choice; setChoice: (c: Choice) => void
  suggested: string | null; onChange: () => void; onNext: () => void; site: SiteInfo | null
}) {
  const win = program.window!
  const term = program.terms.find((t) => t.code === choice.term) ?? program.terms[0]
  const start = choice.start && choice.start >= win.min && choice.start <= win.max ? choice.start : win.min
  const general = program.family === 'general'
  const four = program.terms.find((t) => t.days === 28)
  const avail = useQuery({
    queryKey: ['booking-avail', program.code, term.code, start],
    queryFn: () => bookingAvailability({ program: program.code, term: term.code, start }),
    enabled: win.open, refetchInterval: 20_000, refetchOnWindowFocus: true, retry: 2,
  })
  const slots = avail.data?.slots ?? []
  const chosen = slots.find((s) => s.id === choice.slot) ?? null
  const dates = useMemo(() => openDates(win.min, win.max), [win.min, win.max])
  const founding = cat.founding.active && cat.founding.program === program.code ? (avail.data?.founding ?? cat.founding) : null
  const set = (p: Partial<Choice>) => setChoice({ ...choice, program: program.code, term: term.code, start, ...p })
  const updated = avail.dataUpdatedAt ? new Date(avail.dataUpdatedAt).toLocaleTimeString(lang === 'te' ? 'te-IN' : 'en-IN', { hour: 'numeric', minute: '2-digit', second: '2-digit' }) : null
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, `Hi Shaan Fitness, I'd like to book ${program.name}.`)

  // A seat chosen before that has since gone is unchosen.
  useEffect(() => {
    if (choice.slot && avail.data && !avail.data.slots.some((s) => s.id === choice.slot && s.left > 0)) set({ slot: null })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [avail.data])

  return (
    <div className="sf-times">
      <div className="sf-times-head">
        <div>
          <p className="sf-rec-kicker">{b.programs[program.code]?.tag ?? program.format}</p>
          <h1 id="sf-h1" className="sf-times-name" tabIndex={-1} data-focus>{program.name}</h1>
        </div>
        <button type="button" className="sf-link sf-tap" onClick={onChange}>{b.times.change}</button>
      </div>

      {!win.open ? (
        <div className="sf-book-note">
          <p>{fill(b.times.opens, { name: program.name, date: fmtDate(win.opens!, lang, { day: 'numeric', month: 'long' }) })}</p>
          <a className="sf-btn sf-btn-red" href="#assessment">{b.times.opensCta}</a>
        </div>
      ) : (
        <>
          {founding && <p className="sf-founding">{Ic.star(18)}<span>{fill(b.times.founding, { left: founding.left ?? 0, limit: founding.limit ?? 0 })}</span></p>}

          <fieldset className="sf-times-block">
            <legend className="sf-rec-h">{b.times.length}</legend>
            <div className={`sf-terms is-${program.terms.length}`}>
              {program.terms.map((t) => {
                const from = termFrom(program, cat, t)
                const save = !general && four && t.days > 28 && four.price && t.price ? four.price * (t.days / 28) - t.price : 0
                return (
                  <label key={t.code} className="sf-term">
                    <input type="radio" name="sf-term" checked={t.code === term.code} onChange={() => set({ term: t.code, slot: null })} />
                    <span className="sf-term-l">{termName(t, general, b)}</span>
                    <span className="sf-term-d">{fill(b.times.days, { n: t.days })}{t.sessions ? ` · ${fill(b.times.sessions, { n: t.sessions })}` : ''}</span>
                    {from != null && <span className="sf-term-p">{general ? fill(b.times.from, { price: rupees(from) }) : rupees(from)}</span>}
                    {save > 0 && <span className="sf-term-save">{fill(b.times.save, { amount: rupees(save) })}</span>}
                    {suggested === t.code && <span className="sf-term-tag">{b.times.suggested}</span>}
                  </label>
                )
              })}
            </div>
            <p className="sf-small sf-times-terms">
              {term.extension_days > 0 && <span>{fill(b.times.ext, { n: term.extension_days })}. </span>}
              {program.code === 'advanced' && <span>{b.times.daily}. </span>}
              {term.steam && <span>{fill(b.times.steam, { steam: term.steam })}.</span>}
            </p>
          </fieldset>

          <fieldset className="sf-times-block">
            <legend className="sf-rec-h">{b.times.start}</legend>
            <div className="sf-dates" role="radiogroup" aria-label={b.times.start}>
              {dates.map((d) => (
                <label key={d} className="sf-date">
                  <input type="radio" name="sf-date" checked={d === start} onChange={() => set({ start: d, slot: null })} />
                  <span>{fmtDate(d, lang, { weekday: 'short' })}</span><b>{fmtDate(d, lang, { day: 'numeric' })}</b><span>{fmtDate(d, lang, { month: 'short' })}</span>
                </label>
              ))}
              <label className="sf-date is-other">
                <span>{b.times.other}</span>
                <input type="date" min={win.min} max={win.max} value={start}
                  onChange={(e) => { const v = e.target.value; if (v && dateOf(v).getDay() !== 0) set({ start: v, slot: null }) }} />
              </label>
            </div>
            <p className="sf-small">{fill(b.times.firstDate, { date: fmtDate(win.min, lang, { weekday: 'long', day: 'numeric', month: 'long' }) })}. {b.times.sunday}</p>
          </fieldset>

          <fieldset className="sf-times-block">
            <legend className="sf-rec-h sf-slots-h">
              <span>{b.times.slots}</span>
              <span className="sf-live-seats" role="status"><span className={`sf-dot ${avail.isError ? '' : 'is-open'}`} />{avail.isError ? b.times.refreshFailed : `${b.times.live}${updated ? ` · ${fill(b.times.updated, { time: updated })}` : ''}`}</span>
            </legend>
            {program.kind === 'pt' && <p className="sf-small">{b.times.pt}</p>}
            {avail.isLoading ? <p className="sf-book-wait">{b.loading}</p> : !slots.length ? (
              <p className="sf-book-note">{b.times.noSlots}{wa && <> <a className="sf-link" href={wa} target="_blank" rel="noreferrer">WhatsApp</a></>}</p>
            ) : (
              <ul className="sf-slots">
                {slots.map((s) => <SlotRow key={s.id} b={b} s={s} term={term} general={general} chosen={s.id === choice.slot} onPick={() => set({ slot: s.id })} />)}
              </ul>
            )}
          </fieldset>

          <div className="sf-times-go">
            <p className="sf-small" aria-live="polite">{chosen ? `${program.name} · ${termName(term, general, b)} · ${clockOf(chosen.start)} · ${rupees(chosen.price)}` : b.times.pickTime}</p>
            <button type="button" className="sf-btn sf-btn-red sf-magnet" disabled={!chosen} onClick={onNext}>{b.continue}</button>
          </div>
        </>
      )}
    </div>
  )
}

function Seats({ b, left, cap }: { b: BookCopy; left: number; cap: number }) {
  const text = left <= 0 ? b.times.left.none : left === 1 ? b.times.left.one : fill(b.times.left.many, { n: left, cap })
  return (
    <span className={`sf-seats ${left <= 0 ? 'is-full' : left <= Math.max(1, Math.floor(cap / 4)) ? 'is-low' : ''}`}>
      {cap <= 16 && <span className="sf-seat-dots" aria-hidden="true">{Array.from({ length: cap }, (_, i) => <i key={i} className={i < left ? 'is-free' : ''} />)}</span>}
      <span>{text}</span>
    </span>
  )
}

function SlotRow({ b, s, term, general, chosen, onPick }: { b: BookCopy; s: SlotAvailability; term: BookingTerm; general: boolean; chosen: boolean; onPick: () => void }) {
  const full = s.left <= 0
  const save = general && s.general_price && s.general_price > s.price ? s.general_price - s.price : 0
  // The price in the unit people compare: a month for longer general plans, a day for one month, a session for coaching.
  const sessions = term.sessions ?? Math.round((term.days / 7) * 6)
  const unit = general
    ? term.days > 28 ? fill(b.times.perMonth, { price: rupees(Math.round(s.price / months(term.days))) }) : fill(b.times.perDay, { price: rupees(Math.round(s.price / term.days)) })
    : fill(b.times.perSession, { price: rupees(Math.round(s.price / sessions)) })
  return (
    <li>
      <label className={`sf-bslot ${chosen ? 'is-chosen' : ''} ${full ? 'is-full' : ''}`}>
        <input type="radio" name="sf-bslot" checked={chosen} disabled={full} onChange={onPick} />
        <span className="sf-bslot-time"><b>{clockOf(s.start)}</b><span>– {clockOf(s.end)}</span></span>
        <span className="sf-bslot-info">
          <span className="sf-bslot-label">{s.label}</span>
          {s.note && <span className="sf-bslot-note">{s.note}</span>}
          <Seats b={b} left={s.left} cap={s.capacity} />
        </span>
        <span className="sf-bslot-side">
          <span className="sf-bslot-price">
            {save > 0 && <s title={b.times.general}>{rupees(s.general_price!)}</s>}
            <b>{rupees(s.price)}</b>
            <span>{unit}</span>
          </span>
          <span className="sf-bslot-pick" aria-hidden="true">{full ? b.times.full : chosen ? b.times.chosen : b.times.choose}</span>
        </span>
      </label>
    </li>
  )
}

// Details and payment ----------------------------------------------------------------------------------------------------
function Pay({ b, lang, cat, program, choice, answers, rec, site, onBack }: {
  b: BookCopy; lang: string; cat: BookingCatalog; program: BookingProgram; choice: Choice; answers: Answers; rec: Recommendation
  site: SiteInfo | null; onBack: () => void
}) {
  const navigate = useNavigate()
  const qc = useQueryClient()
  const term = program.terms.find((t) => t.code === choice.term) ?? program.terms[0]
  const slot = cat.slots.find((s) => s.id === choice.slot) ?? null
  const price = slot ? slotPrice(slot, term) : null
  const general = program.family === 'general'
  const start = choice.start ?? program.window?.min ?? ''
  const end = start ? isoOf(new Date(dateOf(start).getTime() + (term.days - 1) * 86400000)) : ''
  const [f, setF] = useState({ name: '', phone: '', email: '', agree: false, website: '' })
  const [bad, setBad] = useState<'name' | 'phone' | 'email' | 'agree' | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [state, setState] = useState<'idle' | 'starting' | 'paying' | 'confirming'>('idle')
  const [hold, setHold] = useState<string | null>(null)
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => { setF((x) => ({ ...x, name: x.name || answers.name })) }, [answers.name])
  useEffect(() => { if (!hold) return; const t = window.setInterval(() => setNow(Date.now()), 1000); return () => window.clearInterval(t) }, [hold])
  const holdLeft = hold ? Math.max(0, Math.floor((new Date(hold).getTime() - now) / 1000)) : null

  const rules = [
    general ? b.pay.rules.entry : null,
    general ? b.pay.rules.session : null,
    term.sessions ? fill(b.pay.rules.pt, { sessions: term.sessions, days: term.days, ext: term.extension_days }) : null,
    !general ? b.pay.rules.coaching : null,
    b.pay.rules.change, b.pay.rules.missed, b.pay.rules.refund,
  ].filter((x): x is string => !!x)

  const flag = (k: NonNullable<typeof bad>, msg: string) => {
    setBad(k); setError(msg)
    requestAnimationFrame(() => document.getElementById(`sf-p-${k}`)?.focus())
  }
  const submit = async () => {
    setError(null); setBad(null)
    const digits = f.phone.replace(/\D/g, '')
    if (f.name.trim().length < 2) return flag('name', b.pay.errors.name)
    if (!/^[6-9]\d{9}$/.test(digits.slice(-10)) || digits.length < 10) return flag('phone', b.pay.errors.phone)
    if (f.email.trim() && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(f.email.trim())) return flag('email', b.pay.errors.email)
    if (!f.agree) return flag('agree', b.pay.errors.agree)
    setState('starting')
    let res
    try {
      res = await bookingStart({
        slot_id: choice.slot, term: term.code, start, name: f.name, phone: f.phone, email: f.email || null, agree: f.agree, website: f.website,
        consult: { answers, summary: consultSummary(answers) }, recommended: rec.pick, page: PATHS.book,
      })
    } catch (e) {
      const m = (e as Error).message
      setState('idle')
      if (/filled up|no longer offered/.test(m)) void qc.invalidateQueries({ queryKey: ['booking-avail'] })
      setError(/10-digit/.test(m) ? b.pay.errors.phone : /Enter your name/.test(m) ? b.pay.errors.name : m && !/HTTP|fetch/i.test(m) ? m : b.pay.failed)
      return
    }
    if (res.mode === 'request') {
      setState('idle')
      if (res.token) navigate(`/booking/receipt/${res.token}`)
      else setError(b.pay.failed)
      return
    }
    const p: PayPayload = res
    setHold(p.hold_until)
    setState('paying')
    let paid
    try {
      paid = await payWithRazorpay(p, { color: '#E8283B', onFail: (msg) => setError(msg) })
    } catch {
      setState('idle'); setError(b.pay.noScript); return
    }
    if (!paid) { setState('idle'); setError(b.pay.dismissed); return }
    setState('confirming'); setError(null)
    try {
      await bookingConfirm({ token: p.token, order_id: paid.razorpay_order_id, payment_id: paid.razorpay_payment_id, signature: paid.razorpay_signature })
    } catch { /* the receipt page keeps checking with Razorpay */ }
    try { sessionStorage.removeItem(KEY) } catch { /* nothing kept */ }
    navigate(`/booking/receipt/${p.token}`)
  }

  if (!slot || price == null) return <p className="sf-book-wait">{b.loading}</p>
  const busy = state !== 'idle'
  const mm = holdLeft != null ? `${Math.floor(holdLeft / 60)}:${String(holdLeft % 60).padStart(2, '0')}` : ''
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, BOOK_COPY.en.pay.title)
  return (
    <div className="sf-pay">
      <form className="sf-form sf-pay-form" noValidate onSubmit={(e) => { e.preventDefault(); if (!busy) void submit() }}>
        <h1 id="sf-h1" className="sf-h3" style={{ color: 'var(--sf-ink)' }} tabIndex={-1} data-focus>{b.pay.title}</h1>
        <div className="sf-field">
          <label htmlFor="sf-p-name">{b.pay.name}</label>
          <input id="sf-p-name" type="text" autoComplete="name" maxLength={80} value={f.name} onChange={(e) => { setF({ ...f, name: e.target.value }); if (bad === 'name') setBad(null) }}
            aria-invalid={bad === 'name' || undefined} aria-describedby={bad === 'name' ? 'sf-p-err' : undefined} />
          {bad === 'name' && <p id="sf-p-err" className="sf-field-err" role="alert">{error}</p>}
        </div>
        <div className="sf-field">
          <label htmlFor="sf-p-phone">{b.pay.phone}</label>
          <input id="sf-p-phone" type="tel" inputMode="tel" autoComplete="tel" maxLength={16} placeholder="98480 12345" value={f.phone}
            onChange={(e) => { setF({ ...f, phone: e.target.value }); if (bad === 'phone') setBad(null) }}
            aria-invalid={bad === 'phone' || undefined} aria-describedby={bad === 'phone' ? 'sf-p-err' : undefined} />
          {bad === 'phone' && <p id="sf-p-err" className="sf-field-err" role="alert">{error}</p>}
        </div>
        <div className="sf-field">
          <label htmlFor="sf-p-email">{b.pay.email}</label>
          <input id="sf-p-email" type="email" inputMode="email" autoComplete="email" maxLength={120} value={f.email}
            onChange={(e) => { setF({ ...f, email: e.target.value }); if (bad === 'email') setBad(null) }}
            aria-invalid={bad === 'email' || undefined} aria-describedby={bad === 'email' ? 'sf-p-err' : 'sf-p-email-hint'} />
          {bad === 'email' ? <p id="sf-p-err" className="sf-field-err" role="alert">{error}</p> : <p id="sf-p-email-hint" className="sf-field-hint">{b.pay.emailHint}</p>}
        </div>
        <div className="sf-rules">
          <p className="sf-rules-t">{b.pay.rulesTitle}</p>
          <ul>{rules.map((r) => <li key={r}>{r}</li>)}</ul>
          <label className={`sf-agree ${bad === 'agree' ? 'is-bad' : ''}`}>
            <input id="sf-p-agree" type="checkbox" checked={f.agree} onChange={(e) => { setF({ ...f, agree: e.target.checked }); if (bad === 'agree') setBad(null) }}
              aria-invalid={bad === 'agree' || undefined} aria-describedby={bad === 'agree' ? 'sf-p-err' : undefined} />
            <span>{b.pay.agree}</span>
          </label>
          {bad === 'agree' && <p id="sf-p-err" className="sf-field-err" role="alert">{error}</p>}
        </div>
        <div className="sf-hp" aria-hidden="true"><label htmlFor="sf-p-web">Website</label><input id="sf-p-web" type="text" tabIndex={-1} autoComplete="off" value={f.website} onChange={(e) => setF({ ...f, website: e.target.value })} /></div>
        {error && !bad && <p className="sf-form-err" role="alert">{error}</p>}
        {holdLeft != null && state !== 'confirming' && <p className="sf-hold" role="status">{holdLeft > 0 ? fill(b.pay.held, { time: mm }) : b.pay.heldOut}</p>}
        <button type="submit" className="sf-btn sf-btn-red" disabled={busy} data-pay>
          {state === 'starting' || state === 'paying' ? b.pay.paying : state === 'confirming' ? b.pay.confirming : cat.pay ? fill(b.pay.pay, { amount: rupees(price) }) : b.pay.request}
        </button>
        <p className="sf-small" style={{ color: '#4A5070' }}>{cat.pay ? b.pay.secure : b.pay.requestNote}</p>
        {cat.pay && cat.mode === 'test' && <p className="sf-test-mode">{b.pay.test}</p>}
        <p className="sf-small" style={{ color: '#4A5070' }}>{b.pay.privacy}{wa && <> <a className="sf-link" style={{ color: 'var(--sf-ink)' }} href={wa} target="_blank" rel="noreferrer">WhatsApp</a></>}</p>
      </form>

      <aside className="sf-summary" aria-label={b.pay.summary}>
        <p className="sf-rec-h">{b.pay.summary}</p>
        <p className="sf-summary-name">{program.name}</p>
        <dl>
          <div><dt>{b.pay.length}</dt><dd>{termName(term, general, b)} · {fill(b.times.days, { n: term.days })}</dd></div>
          <div><dt>{b.pay.time}</dt><dd>{slot.label} · {clockOf(slot.start)}–{clockOf(slot.end)}</dd></div>
          <div><dt>{b.pay.starts}</dt><dd>{fmtDate(start, lang, { weekday: 'short', day: 'numeric', month: 'long', year: 'numeric' })}</dd></div>
          <div><dt>{b.pay.ends}</dt><dd>{fmtDate(end, lang, { day: 'numeric', month: 'long', year: 'numeric' })}</dd></div>
          {term.steam && <div><dt>{b.pay.steam}</dt><dd>{term.steam}</dd></div>}
        </dl>
        <p className="sf-summary-total"><span>{b.pay.total}</span>
          <span>{general && term.general_price && term.general_price > price && <s>{rupees(term.general_price)}</s>}<b>{rupees(price)}</b></span>
        </p>
        <button type="button" className="sf-link sf-tap" onClick={onBack} disabled={busy}>{b.back}</button>
      </aside>
    </div>
  )
}

function Closed({ b, site }: { b: BookCopy; site: SiteInfo | null }) {
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, BOOK_COPY.en.h1)
  return (
    <div className="sf-book-intro">
      <h1 id="sf-h1" className="sf-h1">{b.h1}</h1>
      <p className="sf-lede">{b.closed}</p>
      {wa && <div className="sf-ctas"><a className="sf-btn sf-btn-red" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}WhatsApp</a></div>}
    </div>
  )
}

function LoadFailed({ b, soon, onRetry, site }: { b: BookCopy; soon: boolean; onRetry: () => void; site: SiteInfo | null }) {
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, BOOK_COPY.en.h1)
  return (
    <div className="sf-book-intro">
      <h1 id="sf-h1" className="sf-h1">{b.h1}</h1>
      <p className="sf-lede" role="alert">{soon ? b.soon : b.loadFailed}</p>
      <div className="sf-ctas">
        {soon ? <a className="sf-btn sf-btn-red" href="#assessment">{b.soonCta}</a> : <button type="button" className="sf-btn sf-btn-red" onClick={onRetry}>{b.retry}</button>}
        {wa && <a className="sf-btn" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}WhatsApp</a>}
      </div>
      <p><Link to="/" className="sf-link">Shaan Fitness</Link></p>
    </div>
  )
}
