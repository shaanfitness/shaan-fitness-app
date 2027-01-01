import { useEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import { useNavigate } from 'react-router-dom'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  bookingAvailability, bookingCatalog, bookingConfirm, bookingRelease, bookingRequest, bookingStart, defaultTerm, flexRange, flexTerm, groupInfo, newGroupStart,
  groupRoom, groupStarts, leadTerm, onSale,
  payWithRazorpay, slotPrice, termOf, type BookingCatalog, type BookingProgram, type BookingTerm, type PayPayload, type SlotAvailability,
  bookingFailed, bookingPayLater, depositFor, failKind, type PayFailure,
} from '../../db/booking'
import { useSite, whatsappLink, type SiteInfo } from '../../db/site'
import { publicRpc } from '../../lib/rest'
import { Ic, Squad } from '../art'
import { fill, PATHS } from '../content'
import { rupees } from '../data'
import { useCopy } from '../layout'
import { BOOK_COPY, type BookCopy } from './copy'
import { clockOf, consultSummary, dateOf, fmtDate, isoOf, sessionMins } from './format'
import { rememberRef, session, source, track } from './track'
import { pixelCheckout, pixelLead } from '../pixel'
import { bookingOtpState } from '../../db/access'
import { CodeCheck, type Proof } from './CodeCheck'
import {
  EMPTY, PLAN_STYLE, QUESTIONS, recommend, whenOf,
  type Answers, type Blocker, type Body, type QuestionKey, type Reason, type Recommendation, type When,
} from './consult'

/** Programs with their own tab next to coaching: straight to their times. */
const TAB_PROGRAMS = ['dayclub', 'club5am'] as const
type TabProgram = typeof TAB_PROGRAMS[number]

// The booking pop-up's contents: one question at a time, the program the answers point to and why, the start times
// laid out like a ticket counter (live seats in colour, price on every time), then details and Razorpay. Prices appear
// only once a program is chosen. Answers and choices are kept in the tab, so closing and reopening picks up again.

export type FlowStep = `q${number}` | 'lead' | 'plan' | 'times' | 'pay'
interface Choice { program: string | null; term: string | null; start: string | null; slot: string | null }
/** Who they are, from "where should we send your plan" after the questions (kept for the details step). */
interface Lead { name: string; phone: string }
interface Saved { answers: Answers; choice: Choice; lead?: Lead | null }
/** A coached group's next group (part 89): the first day the pop-up leads with (Mon 4 Jan 2027, then Mon 5 Apr): its 12
 *  weeks start only then, booked and paid before. */
const KEY = 'sf-book'
const NO_CHOICE: Choice = { program: null, term: null, start: null, slot: null }
const SIZE: Record<string, number> = { advanced: 8, elite: 2, vip: 1 }

const load = (): Saved | null => { try { const raw = sessionStorage.getItem(KEY); return raw ? JSON.parse(raw) as Saved : null } catch { return null } }
const save = (s: Saved) => { try { sessionStorage.setItem(KEY, JSON.stringify(s)) } catch { /* private mode: progress isn't kept */ } }
const months = (days: number) => Math.round(days / 28)
const termName = (t: BookingTerm, general: boolean, b: BookCopy) => !general ? t.label
  : t.days >= 28 ? (months(t.days) === 1 ? b.months.one : fill(b.months.many, { n: months(t.days) }))
  : t.days === 1 ? b.len.day : t.days === 7 && !t.flexible ? b.len.week : fill(b.len.days, { n: t.days })
/** "1 month · 28 days"; a day pass or a few days needs no second part. */
const termFull = (t: BookingTerm, general: boolean, b: BookCopy) => general && t.days < 28 ? termName(t, general, b) : `${termName(t, general, b)} · ${fill(b.times.days, { n: t.days })}`
const joinList = (items: string[], b: BookCopy) => items.length <= 1 ? items.join('') : items.slice(0, -1).join(', ') + b.rec.and + items[items.length - 1]

export interface FlowProps {
  step: FlowStep
  go: (step: FlowStep, replace?: boolean) => void
  close: () => void
  plan: string | null
  program: string | null
  /** A plan length from a shared link (?length=1m, 1d, 1w, 3m, own, d10, m2). */
  length?: string | null
}

// Server and network errors a customer can't act on: they get the plain "couldn't book" message instead.
const TECHNICAL = /HTTP|fetch|SSL|curl|errno|socket|statement|timeout|extension|function|relation|syntax|violates|permission/i

export default function BookingFlow({ step, go, close, plan, program: programParam, length: lengthParam }: FlowProps) {
  const { lang } = useCopy()
  const b = BOOK_COPY[lang]
  const site = useSite().data ?? null
  const [answers, setAnswers] = useState<Answers>(EMPTY)
  const [choice, setChoice] = useState<Choice>(NO_CHOICE)
  const [lead, setLead] = useState<Lead | null>(null)
  const [ready, setReady] = useState(false)
  const bodyRef = useRef<HTMLDivElement>(null)
  const fromTab = useRef(false)
  // Part 91: the coaching questions start with their name and WhatsApp number. A link straight to a coaching program's
  // times asks for them first too, then goes on to the times.
  const afterLead = useRef<FlowStep | null>(null)
  const planSent = useRef('')
  const catalog = useQuery({ queryKey: ['booking-catalog'], queryFn: bookingCatalog, staleTime: 60_000 })
  const cat = catalog.data ?? null
  // Whether online payment is on can change while the pop-up is open: ask again when the details step opens.
  useEffect(() => { if (step === 'pay') void catalog.refetch() }, [step])   // eslint-disable-line react-hooks/exhaustive-deps
  const rec = useMemo(() => recommend(answers), [answers])
  const program = cat?.programs.find((p) => p.code === choice.program) ?? null
  // A link that chose how they train ("Choose Advanced Training", ?plan=) skips that question.
  const preset = !!(plan && PLAN_STYLE[plan])
  const order = useMemo(() => QUESTIONS.map((_, i) => i).filter((i) => !(preset && QUESTIONS[i].key === 'style')), [preset])
  const lastQ = order[order.length - 1]
  // They pressed "Choose Elite Coaching": the first question says so, and why there are questions.
  const chosenName = preset ? cat?.programs.find((p) => p.code === plan)?.name ?? null : null
  // The new group the pop-up leads with (Advanced Training's 12 weeks from Mon 4 Jan 2027), if there is one.
  const group = cat?.programs.find((p) => newGroupStart(p)) ?? null
  const groupStart = newGroupStart(group)
  const groupLen = group ? leadTerm(group)?.label ?? '' : ''
  const dateText = (d: string | null, style: 'long' | 'short') => d ? fmtDate(d, lang, style === 'long' ? { weekday: 'long', day: 'numeric', month: 'long' } : { weekday: 'short', day: 'numeric', month: 'short' }) : ''
  const pickStart = newGroupStart(cat?.programs.find((p) => p.code === rec.pick))
  // In a small group, the time question offers the group's own times (Advanced Training's start times).
  const groupTimes = answers.style === 'group' && cat
    ? [...new Map(cat.slots.filter((x) => x.program === 'advanced').sort((x, y) => x.start.localeCompare(y.start)).map((x) => [x.start, { time: x.start, label: x.label }])).values()]
    : null

  // Progress from earlier in this tab; "Choose Elite Coaching" on the website answers how they want to train.
  useEffect(() => {
    const s = load()
    let a: Answers = { ...EMPTY, ...(s?.answers ?? {}) }
    if (plan && PLAN_STYLE[plan]) a = { ...a, style: PLAN_STYLE[plan] }
    setAnswers(a)
    setChoice(s?.choice ?? NO_CHOICE)
    setLead(s?.lead ?? null)
    setReady(true)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])
  useEffect(() => { if (ready) save({ answers, choice, lead }) }, [answers, choice, lead, ready])

  const choose = (code: string, term?: string | null, replace = false, then: FlowStep = 'times') => {
    const p = cat?.programs.find((x) => x.code === code)
    const t = !p ? null : term && (p.terms.some((x) => x.code === term && onSale(x)) || flexTerm(p, term)) ? term : defaultTerm(p, rec.term)?.code ?? null
    const slot = answers.slot && answers.slot !== 'none' ? cat?.slots.find((x) => x.program === code && x.start === answers.slot)?.id ?? null : null
    setChoice({ program: code, term: t, start: newGroupStart(p), slot })
    go(then, replace)
  }

  // A program picked straight from the website ("go to times"), or a step that needs earlier choices.
  useEffect(() => {
    if (!ready || !cat) return
    const linked = programParam ? cat.programs.find((p) => p.code === programParam) : undefined
    if (linked && (choice.program !== programParam || lengthParam)) {
      // "own" opens the client's own length at 10 days (or 1 month where a program has no days).
      const len = lengthParam === 'own' ? (flexTerm(linked, 'd10') ? 'd10' : flexTerm(linked, 'm1') ? 'm1' : null) : lengthParam ?? null
      if (linked.family === 'coaching' && !lead) { afterLead.current = 'times'; choose(linked.code, len, true, 'q0'); return }
      choose(linked.code, len, true); return
    }
    if ((step === 'times' || step === 'pay') && !program) go('q0', true)
    else if (step === 'pay' && !choice.slot) go('times', true)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ready, cat, step])

  // Each step starts at its top, with its heading focused for screen readers; the funnel counts the step.
  useEffect(() => {
    const el = bodyRef.current
    el?.scrollTo({ top: 0 })
    el?.querySelector<HTMLElement>('[data-focus]')?.focus({ preventScroll: true })
    if (step === 'plan') track('consult', rec.pick)
    // Their plan on WhatsApp, once for each plan picked (they gave their number at the start).
    if (step === 'plan' && lead && planSent.current !== rec.pick) {
      planSent.current = rec.pick
      void publicRpc('booking_plan_lead', { p: { name: lead.name || answers.full || answers.name, phone: lead.phone, recommended: rec.pick,
        consult: { summary: consultSummary(answers) }, session: session(), source: source() } }).catch(() => undefined)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [step])
  // The times and details steps count once the program is known: a link straight to a program's times (the Day Club
  // page, ads) opens before the catalog has loaded.
  const counted = useRef('')
  useEffect(() => {
    if (!program || (step !== 'times' && step !== 'pay')) return
    const key = `${step}:${program.code}`
    if (counted.current === key) return
    counted.current = key
    track(step === 'times' ? 'times' : 'details', program.code)
  }, [step, program?.code])   // eslint-disable-line react-hooks/exhaustive-deps

  const qIndex = step.startsWith('q') ? Number(step.slice(1)) : -1
  // The tab showing: Day Club or the 5AM Club when their times are open, otherwise coaching.
  const onTab = step === 'times' && program && (TAB_PROGRAMS as readonly string[]).includes(program.code) ? (program.code as TabProgram) : null
  const qPos = order.indexOf(qIndex)
  const back = () => {
    if (qIndex > 0) go(qPos === 1 ? 'lead' : `q${order[Math.max(0, qPos - 1)] ?? qIndex - 1}`)
    else if (step === 'lead') go('q0')
    else if (step === 'plan') go(`q${lastQ}`)
    else if (step === 'times') { if (answers.goal) go('plan'); else if (fromTab.current) go('q0'); else close() }
    else if (step === 'pay') go('times')
    else close()
  }

  const body: ReactNode = !ready || catalog.isLoading ? <p className="sf-bk-wait" role="status"><span className="sf-spinner" aria-hidden="true" />{b.loading}</p>
    : catalog.isError || !cat ? <Problem b={b} site={site} soon={/could not find the function/i.test(String((catalog.error as Error | null)?.message))} onRetry={() => void catalog.refetch()} onClose={close} />
    : !cat.enabled ? <Problem b={b} site={site} closed onClose={close} />
    : qIndex >= 0 && qIndex < QUESTIONS.length ? (
      <Question key={qIndex} b={b} index={qIndex} answers={answers} setAnswers={setAnswers} groupTimes={groupTimes?.length ? groupTimes : null}
        kicker={qIndex === 0 && !onTab && chosenName ? fill(b.camp.chosen, { name: chosenName }) : groupStart && qIndex === 0 && !onTab ? fill(groupLen ? b.camp.kicker : b.camp.kickerNoLen, { len: groupLen, date: dateText(groupStart, 'long') }) : null}
        onNext={() => { const n = order[qPos + 1]; go(qPos === 0 ? 'lead' : qPos >= 0 && n != null ? `q${n}` : 'plan') }} />
    )
    : step === 'lead' ? (
      <LeadStep b={b} answers={answers} setAnswers={setAnswers} lead={lead}
        plan={program /* set only when they came through a program's link: the plan isn't chosen yet otherwise */}
        onDone={(l) => { setLead(l); const next = afterLead.current ?? `q${order[1]}`; afterLead.current = null; go(next as FlowStep) }} />
    )
    : step === 'plan' ? <Plan b={b} lang={lang} cat={cat} rec={rec} answers={answers} onChoose={choose} onEdit={() => go('q1')}
        group={pickStart ? { date: dateText(pickStart, 'short') } : null} sent={!!lead} />
    : step === 'times' && program ? (
      <Showtimes b={b} lang={lang} cat={cat} program={program} choice={choice} setChoice={setChoice} suggested={program.code === rec.pick ? rec.term : leadTerm(program)?.code ?? null} forGoal={!!answers.goal}
        onChange={() => (answers.goal ? go('plan') : go('q0'))} onNext={() => go('pay')} onProgram={(c) => { fromTab.current = true; choose(c, null) }} />
    )
    : step === 'pay' && program ? <Pay b={b} lang={lang} cat={cat} program={program} choice={choice} answers={answers} rec={rec} site={site} lead={lead} />
    : <p className="sf-bk-wait">{b.loading}</p>

  const total = order.length - 1
  const pos = qPos >= 0 ? qPos : qIndex
  const pct = qIndex === 0 ? 3 : qIndex > 0 ? 10 + ((pos - 0.5) / total) * 42 : step === 'lead' ? 7 : step === 'plan' ? 60 : step === 'times' ? 78 : 94
  const label = qIndex > 0 ? fill(b.step, { n: pos, total }) : qIndex === 0 ? b.modal.title : step === 'lead' ? b.camp.step : step === 'plan' ? b.rec.kickerNoName : step === 'times' ? b.times.slots : b.pay.title
  return (
    <div className={`sf-bk-flow is-${qIndex >= 0 ? 'q' : step}`}>
      <header className="sf-bk-head">
        <button type="button" className="sf-bk-icon" onClick={back} aria-label={b.modal.back} disabled={qIndex === 0}><svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="m15 18-6-6 6-6" /></svg></button>
        <div className="sf-bk-meter">
          <span className="sf-bk-label" aria-live="polite">{label}</span>
          <div className="sf-bk-bar" role="progressbar" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(pct)} aria-label={label}><i style={{ width: `${pct}%` }} /></div>
        </div>
        <button type="button" className="sf-bk-icon" onClick={close} aria-label={b.modal.close}>{Ic.close(20)}</button>
      </header>
      {cat && TAB_PROGRAMS.some((c) => cat.programs.some((p) => p.code === c)) && (qIndex === 0 || step === 'times') && (
        <div className="sf-bk-tabs" role="tablist" aria-label={b.tabs.label}>
          <button type="button" role="tab" aria-selected={!onTab} onClick={() => { if (step !== 'q0') go('q0') }}>{b.tabs.coaching}</button>
          {TAB_PROGRAMS.filter((c) => cat.programs.some((p) => p.code === c)).map((c) => (
            <button key={c} type="button" role="tab" aria-selected={onTab === c} className={c === 'club5am' ? 'is-5am' : undefined} data-bk-tab={c}
              onClick={() => { if (onTab !== c) { fromTab.current = true; choose(c, null) } }}>{c === 'club5am' && Ic.sunrise(17)}{b.tabs[c]}</button>
          ))}
        </div>
      )}
      {qIndex > 0 && <Trail b={b} answers={answers} upTo={qIndex} />}
      <div className="sf-bk-body" ref={bodyRef}>
        <div className="sf-bk-step" key={step}>{body}</div>
      </div>
    </div>
  )
}

// The answers so far, as a line of chips (a quick look back while answering) -------------------------------------
function Trail({ b, answers, upTo }: { b: BookCopy; answers: Answers; upTo: number }) {
  const chips: string[] = []
  if (answers.name) chips.push(answers.name)
  if (upTo > 1 && answers.goal) chips.push(b.opt.goal[answers.goal][0])
  if (upTo > 2 && answers.level) chips.push(b.opt.level[answers.level][0])
  if (upTo > 3 && answers.body.length) chips.push(answers.body.map((x) => b.opt.body[x][0]).join(', '))
  if (upTo > 4 && answers.blockers.length) chips.push(answers.blockers.map((x) => b.opt.blockers[x][0]).join(', '))
  if (upTo > 5 && answers.style) chips.push(b.opt.style[answers.style][0])
  if (!chips.length) return null
  return <p className="sf-bk-trail" aria-label={b.notes.title}>{chips.map((c, i) => <span key={i}>{c}</span>)}</p>
}

// One question ---------------------------------------------------------------------------------------------------------
function Question({ b, index, answers, setAnswers, onNext, kicker, groupTimes }: {
  b: BookCopy; index: number; answers: Answers; setAnswers: (a: Answers) => void; onNext: () => void; kicker?: string | null
  /** In a small group: the group's times, offered instead of the times of day (with "None of these times"). */
  groupTimes?: { time: string; label: string }[] | null
}) {
  const q = QUESTIONS[index]
  const key = q.key as QuestionKey
  const qc = b.q[key]
  const title = key === 'goal' && answers.name ? fill(b.q.goal.named, { name: answers.name }) : qc.t
  const [name, setName] = useState(answers.full || answers.name)
  const [nameError, setNameError] = useState<string | null>(null)
  const timer = useRef<number | null>(null)
  const pointer = useRef(false)
  useEffect(() => () => { if (timer.current) window.clearTimeout(timer.current) }, [])

  if (q.kind === 'text') {
    // Part 91: their name is needed (with their number next, it's the lead the desk calls).
    const submit = () => {
      const full = name.trim().replace(/\s+/g, ' ').slice(0, 40)
      if (full.replace(/[^\p{L}]/gu, '').length < 2) { setNameError((qc as typeof b.q.name).need); return }
      setAnswers({ ...answers, name: full.split(' ')[0].slice(0, 24), full }); onNext()
    }
    return (
      <form className="sf-q" onSubmit={(e) => { e.preventDefault(); submit() }}>
        {kicker && <p className="sf-camp-kicker" data-campaign>{kicker}</p>}
        <p className="sf-q-who">{b.coach}</p>
        <h2 id="sf-bk-title" className="sf-q-title" tabIndex={-1} data-focus>{title}</h2>
        <p className="sf-q-sub">{b.intro}</p>
        <label className="sf-sr" htmlFor="sf-q-name">{qc.t}</label>
        <input id="sf-q-name" className="sf-q-input" type="text" autoComplete="name" maxLength={40} placeholder={(qc as typeof b.q.name).ph}
          value={name} onChange={(e) => { setName(e.target.value); setNameError(null) }} aria-invalid={!!nameError || undefined} aria-describedby={nameError ? 'sf-q-name-err' : undefined} />
        {nameError && <p id="sf-q-name-err" className="sf-field-err" role="alert">{nameError}</p>}
        <ul className="sf-bk-facts">{b.facts.map((f) => <li key={f}>{Ic.check(15)}{f}</li>)}</ul>
        <div className="sf-bk-foot"><button type="submit" className="sf-btn sf-btn-red sf-bk-go">{b.next}</button></div>
      </form>
    )
  }

  const group = key === 'when' && groupTimes?.length ? groupTimes : null
  const opts = group ? [...group.map((g) => `t${g.time}`), 'none'] : q.options as readonly string[]
  const labels = group
    ? Object.fromEntries([...group.map((g) => [`t${g.time}`, [clockOf(g.time), g.label]]), ['none', b.q.when.none]]) as Record<string, string[]>
    : b.opt[key as Exclude<QuestionKey, 'name'>] as Record<string, string[]>
  if (q.kind === 'one') {
    const value = group ? (answers.slot === 'none' ? 'none' : answers.slot ? `t${answers.slot}` : null) : answers[key as 'goal'] as string | null
    // A tap moves on by itself; arrow keys only choose (Next moves on), so keyboard users can look at every option.
    const pick = (v: string) => {
      if (group) setAnswers({ ...answers, slot: v === 'none' ? 'none' : v.slice(1), when: v === 'none' ? null : whenOf(v.slice(1)) })
      else setAnswers({ ...answers, [key]: v, ...(key === 'when' || (key === 'style' && v !== 'group') ? { slot: null } : {}) })
      if (timer.current) window.clearTimeout(timer.current)
      if (pointer.current) timer.current = window.setTimeout(onNext, 280)
      pointer.current = false
    }
    return (
      <fieldset className="sf-q">
        <legend className="sf-q-legend"><span className="sf-q-who">{b.coach}</span><h2 id="sf-bk-title" className="sf-q-title" tabIndex={-1} data-focus>{title}</h2></legend>
        {(group ? b.q.when.groupSub : qc.sub) && <p className="sf-q-sub">{group ? b.q.when.groupSub : qc.sub}</p>}
        <div className={`sf-q-opts is-${opts.length}`} data-group-times={group ? true : undefined}>
          {opts.map((o, i) => (
            <label key={o} className="sf-opt" style={{ '--i': i } as CSSProperties} onPointerDown={() => { pointer.current = true }}>
              <input type="radio" name={`sf-q-${key}`} value={o} checked={value === o} onChange={() => pick(o)} onClick={() => value === o && pick(o)} />
              <span className="sf-opt-t">{labels[o][0]}</span>
              {labels[o][1] && <span className="sf-opt-s">{labels[o][1]}</span>}
              <span className="sf-opt-tick" aria-hidden="true">{Ic.check(15)}</span>
            </label>
          ))}
        </div>
        {value && <div className="sf-bk-foot"><button type="button" className="sf-btn sf-btn-red sf-bk-go" onClick={onNext}>{b.next}</button></div>}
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
      <legend className="sf-q-legend"><span className="sf-q-who">{b.coach}</span><h2 id="sf-bk-title" className="sf-q-title" tabIndex={-1} data-focus>{title}</h2></legend>
      {qc.sub && <p className="sf-q-sub">{qc.sub}</p>}
      <div className="sf-q-opts is-multi">
        {opts.map((o, i) => (
          <label key={o} className={`sf-opt is-check ${o === multi.none ? 'is-none' : ''}`} style={{ '--i': i } as CSSProperties}>
            <input type="checkbox" value={o} checked={list.includes(o)} onChange={() => toggle(o)} />
            <span className="sf-opt-t">{labels[o][0]}</span>
            {labels[o][1] && <span className="sf-opt-s">{labels[o][1]}</span>}
            <span className="sf-opt-tick" aria-hidden="true">{Ic.check(15)}</span>
          </label>
        ))}
      </div>
      <div className="sf-bk-foot"><button type="button" className="sf-btn sf-btn-red sf-bk-go" onClick={onNext} disabled={!list.length}>{b.next}</button></div>
    </fieldset>
  )
}

// The recommendation ---------------------------------------------------------------------------------------------------
function reasonText(r: Reason, b: BookCopy, lang: string): string {
  const R = b.rec.reasons
  const range = (w: When) => b.opt.when[w][0]
  const lower = (s: string) => (lang === 'te' ? s : s.toLowerCase())
  switch (r.k) {
    case 'safety': return fill(R.safety, { what: joinList(r.what.map((x) => lower(b.opt.body[x][0])), b) })
    case 'styleUp': return fill(R.styleUp, { style: b.rec.style[r.style] })
    case 'coachingHours': return fill(R.coachingHours, { range: range(r.when) })
    case 'noGroupTime': return fill(R.noGroupTime, { range: range(r.when) })
    case 'noGroupFit': return R.noGroupFit
    case 'body': return fill(r.general ? R.bodyGeneral : R.body, { parts: joinList(r.parts.map((x) => lower(b.opt.body[x][0])), b) })
    case 'goal': return R.goal[r.goal]
    case 'level': return R.level[r.level]
    case 'blocker': return r.b === 'diet' ? (r.personal ? R.blocker.diet : R.blocker.dietAddon) : R.blocker[r.b as Exclude<Blocker, 'first' | 'diet'>]
    case 'self': return R.self
  }
}

function Notes({ b, answers, stamp }: { b: BookCopy; answers: Answers; stamp: string }) {
  const rows: [string, string][] = []
  if (answers.name) rows.push([b.notes.name, answers.name])
  if (answers.goal) rows.push([b.notes.goal, b.opt.goal[answers.goal][0]])
  if (answers.level) rows.push([b.notes.level, b.opt.level[answers.level][0]])
  if (answers.body.length) rows.push([b.notes.body, answers.body.map((x) => b.opt.body[x][0]).join(', ')])
  if (answers.blockers.length) rows.push([b.notes.blockers, answers.blockers.map((x) => b.opt.blockers[x][0]).join(', ')])
  if (answers.style) rows.push([b.notes.style, b.opt.style[answers.style].filter(Boolean).join(', ')])
  if (answers.slot) rows.push([b.notes.when, answers.slot === 'none' ? b.q.when.none[0] : clockOf(answers.slot)])
  else if (answers.when) rows.push([b.notes.when, b.opt.when[answers.when][0]])
  return (
    <aside className="sf-notes-card" aria-label={b.notes.title}>
      <p className="sf-notes-title">{b.notes.title}</p>
      <dl>{rows.map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>
      <p className="sf-stamp" aria-hidden="true">{stamp}</p>
    </aside>
  )
}

function Plan({ b, lang, cat, rec, answers, onChoose, onEdit, group, sent }: {
  b: BookCopy; lang: string; cat: BookingCatalog; rec: Recommendation; answers: Answers; onChoose: (code: string) => void; onEdit: () => void
  /** The pick is a new group ("Mon, 4 Jan"): it starts together that day, with the seats each time has. */
  group: { date: string } | null
  /** Their WhatsApp number came in before the plan (the plan is on its way). */
  sent: boolean
}) {
  const [showAll, setShowAll] = useState(false)
  const byCode = (c: string | null) => cat.programs.find((p) => p.code === c) ?? null
  const pick = byCode(rec.pick) ?? cat.programs[0]
  const alt = byCode(rec.alt)
  const pc = b.programs[pick.code]
  const reasons = rec.reasons.map((r) => reasonText(r, b, lang)).filter(Boolean)
  // A new group is the plan to sell now: the other plans stay out of the way (see all programs is still there).
  const seats = Math.max(0, ...cat.slots.filter((s) => s.program === pick.code).map((s) => s.capacity || 0))
  return (
    <div className="sf-rec">
      <div className="sf-rec-main">
        <p className="sf-rec-kicker">{answers.name ? fill(b.rec.kicker, { name: answers.name }) : b.rec.kickerNoName}</p>
        <h2 id="sf-bk-title" className="sf-rec-name" tabIndex={-1} data-focus>{pick.name}</h2>
        <p className="sf-rec-tag">{pc?.tag ?? pick.format}</p>
        {SIZE[pick.code] && <div className="sf-rec-squad"><Squad size={SIZE[pick.code]} label={pc?.ratio ?? ''} coach={b.coach} /><span>{pc?.ratio}</span></div>}
        {cat.booked_week >= 3 && <p className="sf-proof"><span className="sf-dot is-open" />{fill(b.proof, { n: cat.booked_week })}</p>}
        <h3 className="sf-rec-h">{b.rec.why}</h3>
        <ol className="sf-reasons">{reasons.map((t) => <li key={t}>{t}</li>)}</ol>
        {group && <p className="sf-camp-together" data-new-group>{fill(b.camp.together, { date: group.date })}{seats > 0 && <> {fill(b.camp.seats, { n: seats })}</>}</p>}
        <h3 className="sf-rec-h">{b.rec.includes}</h3>
        <ul className="sf-checks sf-checks-sm">{(pc?.includes ?? pick.includes).map((x) => <li key={x}>{Ic.check(17)}<span>{x}</span></li>)}</ul>
        {alt && !group && (
          <div className="sf-rec-alt">
            <p className="sf-rec-h">{b.rec.alt}</p>
            <p><b>{alt.name}</b>: {b.programs[alt.code]?.tag ?? alt.format}. {b.programs[alt.code]?.ratio}</p>
            <button type="button" className="sf-link sf-tap" onClick={() => onChoose(alt.code)}>{fill(b.rec.altCta, { name: alt.name })}</button>
          </div>
        )}
        <div className="sf-rec-all">
          <button type="button" className="sf-link sf-tap" aria-expanded={showAll} onClick={() => setShowAll(!showAll)}>{b.rec.all}</button>
          {showAll && <div className="sf-bk-pills">{cat.programs.map((p) => <button key={p.code} type="button" className="sf-pill" onClick={() => onChoose(p.code)}>{p.name}</button>)}</div>}
          <button type="button" className="sf-link sf-tap" onClick={onEdit}>{b.rec.edit}</button>
        </div>
      </div>
      <div className="sf-rec-side">
        <Notes b={b} answers={answers} stamp={pick.name} />
        {sent ? <p className="sf-planlead-done" role="status">{Ic.check(18)}{b.camp.sent}</p> : <PlanLead b={b} answers={answers} code={pick.code} />}
      </div>
      <div className="sf-bk-foot"><button type="button" className="sf-btn sf-btn-red sf-bk-go" onClick={() => onChoose(pick.code)}>{group ? fill(b.camp.cta, { date: group.date }) : b.rec.cta}</button></div>
    </div>
  )
}

/** Right after their name (part 91): their WhatsApp number, kept at once as a lead for the front desk
 *  (booking_start_lead: an enquiry, a follow-up to call them if they don't go on, a partner's referral). Their plan comes
 *  to this number once they've answered the questions. */
function LeadStep({ b, answers, setAnswers, lead, plan, onDone }: {
  b: BookCopy; answers: Answers; setAnswers: (a: Answers) => void; lead: Lead | null
  /** The plan they came for (a program's link), when known: it goes with Meta's Lead. */
  plan: { code: string; name: string } | null
  onDone: (l: Lead) => void
}) {
  const askName = !answers.name
  const [name, setName] = useState(answers.full || answers.name || lead?.name || '')
  const [phone, setPhone] = useState(lead?.phone ?? '')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  // Part 92: a referral partner's code, for someone who heard of us from them but didn't come through their link.
  const fromLink = !!source()?.staff
  const [askCode, setAskCode] = useState(false)
  const [code, setCode] = useState('')
  const [codeError, setCodeError] = useState<string | null>(null)
  const send = async () => {
    setError(null); setCodeError(null)
    const d = phone.replace(/\D/g, '')
    const ten = d.length === 12 && d.startsWith('91') ? d.slice(2) : d.length === 11 && d.startsWith('0') ? d.slice(1) : d
    if (!/^[6-9]\d{9}$/.test(ten)) { setError(b.pay.errors.phone); return }
    const full = name.trim().replace(/\s+/g, ' ').slice(0, 40)
    if (askName && full.replace(/[^\p{L}]/gu, '').length < 2) { setError(b.q.name.need); return }
    setBusy(true)
    if (code.trim()) {
      try {
        const r = await publicRpc<{ ok: boolean }>('booking_referral_code', { p: { code: code.trim() } })
        if (!r?.ok) { setCodeError(b.camp.codeBad); setBusy(false); return }
      } catch { /* an older database: the code goes along and counts once it can */ }
      rememberRef(code)
    }
    const go = () => { if (askName) setAnswers({ ...answers, name: full.split(' ')[0].slice(0, 24), full }); onDone({ name: full, phone: ten }) }
    try {
      const r = await publicRpc<{ ok: boolean; meta_id?: string }>('booking_start_lead',
        { p: { name: full, phone: ten, session: session(), source: source(), ...(plan ? { program: plan.code } : {}) } })
      if (r?.meta_id) pixelLead(r.meta_id, plan ? { code: plan.code, name: plan.name } : undefined)   // Meta: the same Lead as the database's
      go()
    } catch (e) {
      const msg = (e as Error).message || ''
      // A database without part 91 yet (the website went live first): they go on, and their number is kept with their
      // plan at the end, as before. Never a dead end for the visitor.
      if (/could not find the function|schema cache/i.test(msg)) { go(); return }
      setError(!msg || TECHNICAL.test(msg) ? b.pay.failed : msg)
    } finally { setBusy(false) }
  }
  return (
    <form className="sf-q sf-camp-lead" onSubmit={(e) => { e.preventDefault(); void send() }} noValidate data-lead-first>
      <p className="sf-q-who">{b.coach}</p>
      <h2 id="sf-bk-title" className="sf-q-title" tabIndex={-1} data-focus>{answers.name ? fill(b.camp.leadTitle, { name: answers.name }) : b.camp.leadTitleNoName}</h2>
      <p className="sf-q-sub">{b.camp.leadText}</p>
      {askName && <>
        <label className="sf-camp-label" htmlFor="sf-camp-name">{b.camp.name}</label>
        <input id="sf-camp-name" className="sf-q-input" type="text" autoComplete="name" maxLength={40} value={name} onChange={(e) => setName(e.target.value)} />
      </>}
      <label className="sf-camp-label" htmlFor="sf-camp-phone">{b.camp.phone}</label>
      <input id="sf-camp-phone" className="sf-q-input" type="tel" inputMode="tel" autoComplete="tel" maxLength={16} value={phone} onChange={(e) => { setPhone(e.target.value); setError(null) }}
        aria-invalid={!!error || undefined} aria-describedby={error ? 'sf-camp-err' : undefined} />
      {error && <p id="sf-camp-err" className="sf-field-err" role="alert">{error}</p>}
      {!fromLink && (askCode ? <>
        <label className="sf-camp-label" htmlFor="sf-camp-code">{b.camp.code}</label>
        <input id="sf-camp-code" className="sf-q-input" type="text" autoComplete="off" autoCapitalize="characters" maxLength={24} value={code}
          onChange={(e) => { setCode(e.target.value.toUpperCase()); setCodeError(null) }} aria-invalid={!!codeError || undefined} aria-describedby={codeError ? 'sf-camp-code-err' : undefined} />
        {codeError && <p id="sf-camp-code-err" className="sf-field-err" role="alert">{codeError}</p>}
      </> : <button type="button" className="sf-link sf-camp-codeask" onClick={() => setAskCode(true)} data-code-ask>{b.camp.codeAsk}</button>)}
      <div className="sf-bk-foot"><button type="submit" className="sf-btn sf-btn-red sf-bk-go" disabled={busy}>{busy ? b.camp.sending : b.camp.show}</button></div>
    </form>
  )
}

/** "Get this plan on WhatsApp": a lead for the front desk at the moment interest is highest, with value first. */
function PlanLead({ b, answers, code }: { b: BookCopy; answers: Answers; code: string }) {
  const [phone, setPhone] = useState('')
  const [state, setState] = useState<'idle' | 'sending' | 'sent'>('idle')
  const [error, setError] = useState<string | null>(null)
  const send = async () => {
    setError(null)
    const d = phone.replace(/\D/g, '')
    if (!/^[6-9]\d{9}$/.test(d.slice(-10)) || d.length < 10) { setError(b.pay.errors.phone); return }
    setState('sending')
    try {
      await publicRpc('booking_plan_lead', { p: { name: answers.name, phone, recommended: code, consult: { summary: consultSummary(answers) }, session: session(), source: source() } })
      setState('sent')
    } catch (e) { setState('idle'); setError((e as Error).message || b.pay.failed) }
  }
  if (state === 'sent') return <p className="sf-planlead-done" role="status">{Ic.check(18)}{b.lead.sent}</p>
  return (
    <form className="sf-planlead" onSubmit={(e) => { e.preventDefault(); void send() }}>
      <p className="sf-rec-h">{b.lead.title}</p>
      <p className="sf-small">{b.lead.text}</p>
      <div className="sf-planlead-row">
        <label className="sf-sr" htmlFor="sf-lead-phone">{b.lead.phone}</label>
        <input id="sf-lead-phone" type="tel" inputMode="tel" autoComplete="tel" maxLength={16} placeholder={b.lead.phone} value={phone}
          onChange={(e) => setPhone(e.target.value)} aria-invalid={!!error || undefined} aria-describedby={error ? 'sf-lead-err' : undefined} />
        <button type="submit" className="sf-btn sf-btn-sm" disabled={state === 'sending'}>{Ic.whatsapp(16)}{state === 'sending' ? b.lead.sending : b.lead.send}</button>
      </div>
      {error && <p id="sf-lead-err" className="sf-field-err" role="alert">{error}</p>}
    </form>
  )
}

// Start times, like a ticket counter -------------------------------------------------------------------------------------
function openDates(min: string, max: string, n = 14) {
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
/** Seats as a colour: plenty, filling fast, almost full, sold out. */
const seatTone = (left: number, cap: number) =>
  left <= 0 ? 'sold' : left <= Math.max(1, Math.ceil(cap * 0.2)) ? 'red' : left <= Math.ceil(cap * 0.5) ? 'yellow' : 'green'
const groupOf = (start: string) => { const h = Number(start.slice(0, 2)); return h < 12 ? 'morning' : h < 16 ? 'afternoon' : h < 19 ? 'evening' : 'night' }

function Showtimes({ b, lang, cat, program, choice, setChoice, suggested, forGoal, onChange, onNext, onProgram }: {
  b: BookCopy; lang: string; cat: BookingCatalog; program: BookingProgram; choice: Choice; setChoice: (c: Choice) => void
  suggested: string | null; forGoal: boolean; onChange: () => void; onNext: () => void; onProgram: (code: string) => void
}) {
  const win = program.window!
  const picked = termOf(program, choice.term)
  // A group calendar (part 89): each length starts only on its dates (12 weeks on a group's first day, 4 weeks at a
  // block, a day, a week or own length inside a running group); a length with no date open now isn't offered.
  const g = groupInfo(program)
  const startsFor = (t: BookingTerm) => groupStarts(program, t, cat.today)
  const fits = (t: BookingTerm) => !g || (startsFor(t)?.length ?? 0) > 0
  const term = picked && onSale(picked) && fits(picked) ? picked : defaultTerm(program)
  const allowed = startsFor(term)
  const fixedStart = allowed && allowed.length === 1 ? allowed[0] : null
  const start = allowed
    ? (choice.start && allowed.includes(choice.start) ? choice.start : allowed[0] ?? win.min)
    : (choice.start && choice.start >= win.min && choice.start <= win.max ? choice.start : win.min)
  const lastDay = (() => { const d = dateOf(start); d.setDate(d.getDate() + term.days - 1); return isoOf(d) })()
  const general = program.family === 'general'
  const four = program.terms.find((t) => t.days === 28)
  const flex = flexRange(program)
  const [lastFlex, setLastFlex] = useState(() => (term.flexible ? term.code : 'd10'))
  // Before booking opens the board is shown all the same: a time chosen then is a request the front desk confirms.
  const preview = !win.open
  const avail = useQuery({
    queryKey: ['booking-avail', program.code, term.code, start],
    queryFn: () => bookingAvailability({ program: program.code, term: term.code, start }),
    refetchInterval: 15_000, refetchOnWindowFocus: true, retry: 2,
  })
  const slots = avail.data?.slots ?? []
  const chosen = slots.find((s) => s.id === choice.slot) ?? null
  const dates = useMemo(() => allowed ?? openDates(win.min, win.max), [allowed?.join(','), win.min, win.max])   // eslint-disable-line react-hooks/exhaustive-deps
  const founding = cat.founding.active && cat.founding.program === program.code ? (avail.data?.founding ?? cat.founding) : null
  // "Best price" only means something when the times anyone can book are priced differently.
  const open = slots.filter((s) => s.left > 0 && !s.restricted)
  const best = open.length && Math.max(...open.map((s) => s.price)) > Math.min(...open.map((s) => s.price)) ? Math.min(...open.map((s) => s.price)) : null
  const set = (p: Partial<Choice>) => setChoice({ ...choice, program: program.code, term: term.code, start, ...p })
  const setTerm = (code: string) => { if (flexTerm(program, code)) setLastFlex(code); set({ term: code, slot: null }) }
  // Priced by the system: the price a day, and when a standard length is only a little more, a nudge towards it.
  const shown = chosen ? (chosen.left > 0 || chosen.restricted ? chosen : null) : null
  const nowPrice = shown?.price ?? (open.length ? Math.min(...open.map((s) => s.price)) : null)
  const next = term.auto ? program.terms.filter((t) => onSale(t) && !t.auto && t.days > term.days).sort((x, y) => x.days - y.days)[0] ?? null : null
  const catSlot = chosen ? cat.slots.find((s) => s.id === chosen.id) : null
  const nextPrice = next ? (catSlot ? slotPrice(catSlot, next) : termFrom(program, cat, next)) : null
  const upsell = next && nowPrice != null && nextPrice != null && nextPrice > nowPrice && nowPrice >= nextPrice * 0.85 ? { term: next, more: nextPrice - nowPrice } : null
  const asks = !!chosen && (chosen.restricted || preview)
  // A program with one start time (the 5AM Club) lists every length's price, actual and offered, to choose from.
  const ownSlots = cat.slots.filter((s) => s.program === program.code)
  const single = general && ownSlots.length === 1 ? ownSlots[0] : null
  const priceRows = single ? program.terms.filter(onSale).map((t) => {
    const now = slotPrice(single, t)
    const was = single.list_prices?.[t.code] ?? t.general_price ?? null
    return { t, now, was: was != null && now != null && was > now ? was : null }
  }).filter((r) => r.now != null) : []
  // From Day Club, the 5AM Club's tab is one tap away, with its 1-month price.
  const five = program.code === 'dayclub' ? cat.programs.find((p) => p.code === 'club5am') ?? null : null
  const fiveSlot = five ? cat.slots.find((s) => s.program === 'club5am') ?? null : null
  const fiveMonth = five?.terms.find((t) => t.code === '1m' && onSale(t)) ?? null
  const fivePrice = fiveSlot && fiveMonth ? slotPrice(fiveSlot, fiveMonth) : null
  const byGroup: Record<string, SlotAvailability[]> = {}
  for (const s of slots) (byGroup[groupOf(s.start)] ??= []).push(s)
  const groups = Object.entries(byGroup)

  // A time chosen before that has since sold out is unchosen.
  useEffect(() => {
    if (choice.slot && avail.data && !avail.data.slots.some((s) => s.id === choice.slot && s.left > 0)) set({ slot: null })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [avail.data])

  return (
    <div className={`sf-show ${program.code === 'club5am' ? 'is-5am' : ''}`}>
      {five && (
        <button type="button" className="sf-5am-cta" onClick={() => onProgram('club5am')} data-five-am-cta>
          <span className="sf-5am-sun" aria-hidden="true">{Ic.sunrise(24)}</span>
          <span className="sf-5am-cta-text">
            <span className="sf-5am-kicker">{b.five.kicker}</span>
            <b>{five.name}</b>
            <span className="sf-5am-sub">{fill(b.five.sub, { price: fivePrice != null ? rupees(fivePrice) : '' })}</span>
          </span>
          <span className="sf-5am-go">{b.five.cta}<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="m9 6 6 6-6 6" /></svg></span>
        </button>
      )}
      <div className="sf-show-head">
        <div>
          <p className="sf-rec-kicker">{b.programs[program.code]?.tag ?? program.format}</p>
          <h2 id="sf-bk-title" className="sf-show-name" tabIndex={-1} data-focus>{program.name}</h2>
        </div>
        <button type="button" className="sf-link sf-tap" onClick={onChange}>{b.times.change}</button>
      </div>

      {(
        <>
          {preview && <p className="sf-founding">{Ic.star(18)}<span>{fill(b.times.presale, { date: fmtDate(win.opens!, lang, { day: 'numeric', month: 'long' }) })}</span></p>}
          {founding && !preview && <p className="sf-founding">{Ic.star(18)}<span>{fill(b.times.founding, { left: founding.left ?? 0, limit: founding.limit ?? 0 })}</span></p>}

          {single && priceRows.length > 0 && (
            <section className="sf-5am-prices" aria-label={fill(b.five.prices, { name: program.name })} data-price-list>
              <h3>{fill(b.five.prices, { name: program.name })}</h3>
              <ul>
                {priceRows.map(({ t, now, was }) => (
                  <li key={t.code}>
                    <button type="button" aria-pressed={t.code === term.code} onClick={() => setTerm(t.code)} data-price-row={t.code}>
                      <span className="sf-5am-len"><b>{termName(t, general, b)}</b>{t.days >= 28 && <small>{fill(b.times.days, { n: t.days })}</small>}</span>
                      <span className="sf-5am-was">{was != null && <><s aria-label={`${b.five.was} ${rupees(was)}`}>{rupees(was)}</s><em>{fill(b.five.off, { pct: Math.round(((was - now!) / was) * 100) })}</em></>}</span>
                      <span className="sf-5am-now">{rupees(now!)}</span>
                    </button>
                  </li>
                ))}
              </ul>
              <p className="sf-small">{b.five.pick}</p>
            </section>
          )}
          {(!single || flex) && <div className="sf-show-terms" role="radiogroup" aria-label={b.times.length}>
            {program.terms.filter((t) => !single && fits(t)).map((t) => {
              const sold = onSale(t)
              const from = sold ? termFrom(program, cat, t) : null
              const save = !general && four && t.days > 28 && four.price && t.price ? four.price * (t.days / 28) - t.price : 0
              const price = from != null ? (general ? fill(b.times.from, { price: rupees(from) }) : rupees(from)) : ''
              return (
                <label key={t.code} className={`sf-seg ${sold ? '' : 'is-off'}`}>
                  <input type="radio" name="sf-term" checked={t.code === term.code} disabled={!sold} onChange={() => setTerm(t.code)} />
                  <b>{termName(t, general, b)}</b>
                  <span>{!sold ? b.len.notNow : general && t.days < 28 ? price : `${fill(b.times.days, { n: t.days })}${price ? ` · ${price}` : ''}`}</span>
                  {sold && save > 0 && <em>{fill(b.times.save, { amount: rupees(save) })}</em>}
                  {sold && suggested === t.code && <i className="sf-seg-tag">{forGoal ? b.times.suggested : b.times.recommended}</i>}
                </label>
              )
            })}
            {flex && (!g || fits(flexTerm(program, lastFlex) ?? term)) && (
              <label className="sf-seg">
                <input type="radio" name="sf-term" checked={!!term.flexible} onChange={() => setTerm(flexTerm(program, lastFlex) ? lastFlex : 'd10')} />
                <b>{b.len.flexible}</b>
                <span>{b.len.flexNote}</span>
              </label>
            )}
          </div>}
          {flex && term.flexible && <FlexPicker b={b} flex={g ? { min_days: flex.min_days, max_days: Math.max(flex.min_days, Math.min(flex.max_days, groupRoom(g, start))) } : flex} term={term} onPick={setTerm} />}
          {term.auto && nowPrice != null && (
            <p className="sf-small sf-flex-note" aria-live="polite">
              <span>{fill(b.len.perDay, { price: rupees(Math.round(nowPrice / term.days)) })}{!shown ? ` · ${fill(b.times.from, { price: rupees(nowPrice) })}` : ''}</span>
              {upsell && <> · <button type="button" className="sf-link sf-tap" onClick={() => setTerm(upsell.term.code)}>
                {fill(b.len.upsell, { amount: rupees(upsell.more), len: termName(upsell.term, general, b) })}</button></>}
            </p>
          )}

          {fixedStart ? (
            <p className="sf-show-fixed" data-fixed-start={fixedStart}>
              <b>{fill(b.camp.starts, { date: fmtDate(fixedStart, lang, { weekday: 'long', day: 'numeric', month: 'long' }) })}</b>
              <span>{fill(b.camp.runs, { len: termName(term, general, b), start: fmtDate(fixedStart, lang, { day: 'numeric', month: 'short' }), end: fmtDate(lastDay, lang, { day: 'numeric', month: 'short', year: 'numeric' }) })}</span>
              <span>{fill(b.camp.payNote, { date: fmtDate(fixedStart, lang, { weekday: 'short', day: 'numeric', month: 'short' }) })}</span>
            </p>
          ) : <div className="sf-show-dates" role="radiogroup" aria-label={b.times.start}>
            {dates.map((d) => (
              <label key={d} className="sf-day">
                <input type="radio" name="sf-date" checked={d === start} onChange={() => set({ start: d, slot: null })} />
                <span>{fmtDate(d, lang, { weekday: 'short' })}</span><b>{fmtDate(d, lang, { day: 'numeric' })}</b><span>{fmtDate(d, lang, { month: 'short' })}</span>
              </label>
            ))}
            {!allowed && <label className="sf-day is-other">
              <span>{b.times.other}</span>
              <input type="date" min={win.min} max={win.max} value={start} onChange={(e) => { const v = e.target.value; if (v && dateOf(v).getDay() !== 0) set({ start: v, slot: null }) }} />
            </label>}
          </div>}

          <div className="sf-show-legend" aria-hidden="true">
            {(['green', 'yellow', 'red', 'sold'] as const).map((k) => <span key={k} className={`is-${k}`}><i />{b.show.legend[k]}</span>)}
            <span className="sf-show-live"><span className={`sf-dot ${avail.isError ? '' : 'is-open'}`} />{avail.isError ? b.times.refreshFailed : b.times.live}</span>
          </div>
          {program.kind === 'pt' && <p className="sf-small sf-show-pt">{b.times.pt}</p>}

          {avail.isLoading ? <p className="sf-bk-wait"><span className="sf-spinner" aria-hidden="true" />{b.loading}</p> : !slots.length ? (
            <p className="sf-bk-note">{b.times.noSlots}</p>
          ) : (
            <fieldset className="sf-show-groups">
              <legend className="sf-sr">{b.times.slots}</legend>
              {groups.map(([g, list]) => (
                <div key={g} className="sf-show-group">
                  <p className="sf-show-g">{b.show.groups[g]}</p>
                  <div className="sf-show-grid">
                    {list.map((s, i) => <Ticket key={s.id} b={b} s={s} i={i} general={general} best={s.price === best} chosen={s.id === choice.slot} onPick={() => { set({ slot: s.id }); track('slot', program.code) }} />)}
                  </div>
                </div>
              ))}
            </fieldset>
          )}
          <p className="sf-small sf-show-terms-note">
            {term.extension_days > 0 && <span>{fill(b.times.ext, { n: term.extension_days })}. </span>}
            {program.code === 'advanced' && <span>{b.times.daily}. </span>}
            {term.steam && <span>{fill(b.times.steam, { steam: term.steam })}. </span>}
            <span>{b.times.sunday}</span>
          </p>

          <div className="sf-bk-foot is-bar">
            <p aria-live="polite">{chosen
              ? <><b>{clockOf(chosen.start)}</b> · {fmtDate(start, lang)} · {termName(term, general, b)}</>
              : b.times.pickTime}</p>
            <button type="button" className="sf-btn sf-btn-red sf-bk-go" disabled={!chosen} onClick={onNext}>
              {!chosen ? b.continue : asks ? (chosen.restricted ? b.times.request : b.times.reserve) : fill(b.show.pay, { price: rupees(chosen.price) })}
            </button>
          </div>
        </>
      )}
    </div>
  )
}

/** Days or months, one step at a time or with the slider. */
function FlexPicker({ b, flex, term, onPick }: { b: BookCopy; flex: { min_days: number; max_days: number }; term: BookingTerm; onPick: (code: string) => void }) {
  const unit = term.code.startsWith('m') ? 'm' : 'd'
  const n = Number(term.code.slice(1))
  const min = unit === 'm' ? 1 : flex.min_days
  const max = unit === 'm' ? Math.floor(flex.max_days / 28) : flex.max_days
  const pick = (u: 'd' | 'm', v: number) => onPick(`${u}${Math.min(Math.max(v, u === 'm' ? 1 : flex.min_days), u === 'm' ? Math.floor(flex.max_days / 28) : flex.max_days)}`)
  const top = flex.max_days % 28 === 0 ? (flex.max_days / 28 === 1 ? b.months.one : fill(b.months.many, { n: flex.max_days / 28 })) : fill(b.len.days, { n: flex.max_days })
  return (
    <div className="sf-flex">
      <div className="sf-flex-units" role="group" aria-label={b.len.flexNote}>
        <button type="button" aria-pressed={unit === 'd'} onClick={() => unit !== 'd' && pick('d', term.days)}>{b.len.inDays}</button>
        {Math.floor(flex.max_days / 28) >= 1 && (
          <button type="button" aria-pressed={unit === 'm'} onClick={() => unit !== 'm' && pick('m', Math.max(1, Math.round(term.days / 28)))}>{b.len.inMonths}</button>
        )}
      </div>
      <div className="sf-flex-step">
        <button type="button" aria-label={b.len.fewer} disabled={n <= min} onClick={() => pick(unit, n - 1)}>−</button>
        <output aria-live="polite">{unit === 'm' ? (n === 1 ? b.months.one : fill(b.months.many, { n })) : fill(b.len.days, { n })}</output>
        <button type="button" aria-label={b.len.more} disabled={n >= max} onClick={() => pick(unit, n + 1)}>+</button>
      </div>
      <input type="range" className="sf-flex-range" min={min} max={max} value={n} aria-label={b.len.flexNote}
        onChange={(e) => pick(unit, Number(e.target.value))} />
      <span className="sf-small">{fill(b.len.upTo, { len: top })}</span>
    </div>
  )
}

function Ticket({ b, s, i, general, best, chosen, onPick }: { b: BookCopy; s: SlotAvailability; i: number; general: boolean; best: boolean; chosen: boolean; onPick: () => void }) {
  const tone = seatTone(s.left, s.capacity)
  const struck = general && s.general_price && s.general_price > s.price ? s.general_price : null
  const left = s.passed ? b.show.started : tone === 'sold' ? b.show.soldOut : fill(b.show.left, { n: s.left })
  const ask = !!s.restricted && tone !== 'sold'
  return (
    <label className={`sf-ticket is-${tone} ${ask ? 'is-ask' : ''} ${chosen ? 'is-chosen' : ''}`} style={{ '--i': i } as CSSProperties}
      aria-label={fill(b.show.seat, { time: clockOf(s.start), end: clockOf(s.end), price: rupees(s.price), left }) + (ask ? `. ${b.show.restricted}` : '') + (s.note ? `. ${s.note}` : '')}>
      <input type="radio" name="sf-slot" checked={chosen} disabled={tone === 'sold'} onChange={onPick} />
      {best && tone !== 'sold' && <span className="sf-ticket-best">{b.show.best}</span>}
      <span className="sf-ticket-time">{clockOf(s.start)}</span>
      <span className="sf-ticket-till">{s.label !== 'Day Club' && s.label !== '5AM Club' ? `${s.label} · ` : ''}{fill(b.show.till, { time: clockOf(s.end) })}</span>
      <span className="sf-ticket-price">{struck && <s>{rupees(struck)}</s>}<b>{rupees(s.price)}</b></span>
      <span className="sf-ticket-left">{ask ? <>{Ic.lock(12)} {b.show.restricted}</> : tone === 'green' ? (struck ? fill(b.show.off, { n: Math.round((1 - s.price / struck) * 100) }) : b.show.legend.green) : left}</span>
      {chosen && <span className="sf-ticket-tick" aria-hidden="true">{Ic.check(14)}</span>}
    </label>
  )
}

// Details and payment ----------------------------------------------------------------------------------------------------
function Pay({ b, lang, cat, program, choice, answers, rec, site, lead }: {
  b: BookCopy; lang: string; cat: BookingCatalog; program: BookingProgram; choice: Choice; answers: Answers; rec: Recommendation; site: SiteInfo | null
  lead: Lead | null
}) {
  const navigate = useNavigate()
  const qc = useQueryClient()
  const term = termOf(program, choice.term) ?? defaultTerm(program)
  const slot = cat.slots.find((s) => s.id === choice.slot) ?? null
  // A flexible length's price comes from the server (the same answer the start times showed).
  const live = useQuery({
    queryKey: ['booking-avail', program.code, term.code, choice.start ?? program.window?.min ?? ''],
    queryFn: () => bookingAvailability({ program: program.code, term: term.code, start: choice.start ?? program.window?.min ?? '' }),
    enabled: !!term.flexible, staleTime: 15_000, retry: 2,
  }).data?.slots.find((s) => s.id === choice.slot)
  const price = term.flexible ? live?.price ?? null : slot ? slotPrice(slot, term) : null
  const actual = term.flexible ? live?.general_price ?? null : slot?.list_prices?.[term.code] ?? term.general_price
  const general = program.family === 'general'
  // A by-request time, or a time chosen before booking opens: details only, no payment; the front desk calls.
  const ask: 'restricted' | 'presale' | null = slot?.restricted ? 'restricted' : program.window && !program.window.open ? 'presale' : null
  const start = choice.start ?? program.window?.min ?? ''
  const end = start ? isoOf(new Date(dateOf(start).getTime() + (term.days - 1) * 86400000)) : ''
  // Part now, the rest by a date (part 68): offered for some plans and start dates; paying the part holds the seat.
  const dep = !ask && cat.pay ? depositFor(cat, program.code, term.code, start, price) : null
  const [part, setPart] = useState(true)
  const usePart = !!dep && part
  const payAmount = usePart && dep ? dep.amount : price
  const dueText = dep ? fmtDate(dep.due, lang, { weekday: 'short', day: 'numeric', month: 'long' }) : ''
  const [f, setF] = useState(() => ({ name: lead?.name || answers.name, phone: lead?.phone ?? '', email: '', agree: false, website: '' }))
  const [bad, setBad] = useState<'name' | 'phone' | 'email' | 'agree' | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [state, setState] = useState<'idle' | 'starting' | 'paying' | 'confirming'>('idle')
  const [hold, setHold] = useState<string | null>(null)
  const [now, setNow] = useState(() => Date.now())
  // The bank stopped the payment (part 53): say what happened, keep the seat, offer another way or paying at the studio.
  const [failed, setFailed] = useState<{ token: string; kind: ReturnType<typeof failKind> } | null>(null)
  const [later, setLater] = useState<{ until: string } | null>(null)
  // Bring the explanation into view (it appears below the rules, where the Pay button would cover it).
  useEffect(() => {
    if (!failed) return
    const still = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches
    requestAnimationFrame(() => document.querySelector('[data-pay-failed]')?.scrollIntoView({ block: 'center', behavior: still ? 'auto' : 'smooth' }))
  }, [failed])
  // Once the gym's WhatsApp is connected, the mobile number is confirmed with a code before paying; the email may be.
  const otp = useQuery({ queryKey: ['booking-otp'], queryFn: bookingOtpState, staleTime: 60_000, retry: false })
  const [phoneProof, setPhoneProof] = useState<Proof | null>(null)
  const [emailProof, setEmailProof] = useState<Proof | null>(null)
  const phone10 = (() => { const d = f.phone.replace(/\D/g, ''); const t = d.length === 12 && d.startsWith('91') ? d.slice(2) : d.length === 11 && d.startsWith('0') ? d.slice(1) : d; return /^[6-9]\d{9}$/.test(t) ? t : null })()
  const email1 = /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(f.email.trim()) ? f.email.trim().toLowerCase() : null
  const needCode = !!otp.data?.mobile
  // The gym's WhatsApp can't send codes (its plan used up, say): the form stops asking for one once the database agrees;
  // with an older database it still asks, so the client is offered WhatsApp to book with the gym instead.
  const [waDown, setWaDown] = useState(false)
  const waBook = whatsappLink(site?.website.whatsapp || site?.studio.mobile, b.pay.otp.waText)
  useEffect(() => { if (!hold) return; const t = window.setInterval(() => setNow(Date.now()), 1000); return () => window.clearInterval(t) }, [hold])
  const holdLeft = hold ? Math.max(0, Math.floor((new Date(hold).getTime() - now) / 1000)) : null

  const rules = [
    general ? b.pay.rules.entry : null,
    // The session's real length, from the chosen time (Day Club's early-morning times are 1 hour, the rest 90 minutes).
    general && slot ? fill(b.pay.rules.session, { mins: sessionMins(slot.start, slot.end), end: clockOf(slot.end) }) : null,
    term.sessions ? fill(b.pay.rules.pt, { sessions: term.sessions, days: term.days, ext: term.extension_days }) : null,
    !general ? b.pay.rules.coaching : null,
    b.pay.rules.change, b.pay.rules.missed, b.pay.rules.refund,
  ].filter((x): x is string => !!x)

  const flag = (k: NonNullable<typeof bad>, msg: string) => { setBad(k); setError(msg); requestAnimationFrame(() => document.getElementById(`sf-p-${k}`)?.focus()) }
  const submit = async () => {
    setError(null); setBad(null)
    const digits = f.phone.replace(/\D/g, '')
    if (f.name.trim().length < 2) return flag('name', b.pay.errors.name)
    if (!/^[6-9]\d{9}$/.test(digits.slice(-10)) || digits.length < 10) return flag('phone', b.pay.errors.phone)
    if (f.email.trim() && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(f.email.trim())) return flag('email', b.pay.errors.email)
    if (needCode && (!phoneProof || phoneProof.for !== phone10)) return flag('phone', b.pay.otp.needed)
    const proofs = { phone_proof: phoneProof?.token ?? null, email_proof: emailProof && emailProof.for === email1 ? emailProof.token : null }
    if (ask) {
      setState('starting')
      try {
        const r = await bookingRequest({
          slot_id: choice.slot, term: term.code, start, name: f.name, phone: f.phone, email: f.email || null, website: f.website,
          page: program.code === 'dayclub' ? PATHS.dayclub : PATHS.book, session: session(), source: source(), ...proofs,
        })
        try { sessionStorage.removeItem(KEY) } catch { /* nothing kept */ }
        if (r.token) navigate(`/booking/receipt/${r.token}`); else { setState('idle'); setError(b.pay.failed) }
      } catch (e) {
        const m = (e as Error).message
        setState('idle')
        setError(/10-digit/.test(m) ? b.pay.errors.phone : /Enter your name/.test(m) ? b.pay.errors.name : m && !TECHNICAL.test(m) ? m : b.pay.failed)
      }
      return
    }
    if (!f.agree) return flag('agree', b.pay.errors.agree)
    setState('starting')
    let res
    try {
      res = await bookingStart({
        slot_id: choice.slot, term: term.code, start, name: f.name, phone: f.phone, email: f.email || null, agree: f.agree, website: f.website,
        consult: { answers, summary: consultSummary(answers) }, recommended: rec.pick, page: PATHS.book, session: session(), source: source(), ...proofs,
        deposit: usePart,
      })
    } catch (e) {
      const m = (e as Error).message
      setState('idle')
      if (/filled up|no longer offered/.test(m)) void qc.invalidateQueries({ queryKey: ['booking-avail'] })
      if (/Paying part now/.test(m)) setPart(false)
      setError(/10-digit/.test(m) ? b.pay.errors.phone : /Enter your name/.test(m) ? b.pay.errors.name : m && !TECHNICAL.test(m) ? m : b.pay.failed)
      return
    }
    if (res.mode === 'request') {
      setState('idle')
      if (res.token) navigate(`/booking/receipt/${res.token}`); else setError(b.pay.failed)
      return
    }
    const p: PayPayload = res
    setHold(p.hold_until)
    setState('paying')
    // Meta: the payment starts now (the database sends the same event, under the same ID).
    void pixelCheckout(p.token, { value: p.amount / 100, currency: 'INR', content_name: `${program.name} · ${term.label}`,
      content_ids: [`${program.code}-${term.code}`], content_type: 'product', content_category: program.code, num_items: 1 })
    let paid
    const fail: { e: PayFailure | null } = { e: null }
    setFailed(null)
    try {
      paid = await payWithRazorpay(p, { color: '#E8283B', onFail: (_msg, e) => {
        fail.e = e
        void bookingFailed(p.token, e).then((r) => { if (r.hold_until) setHold(r.hold_until) }).catch(() => null)
      } })
    } catch { setState('idle'); setError(b.pay.noScript); return }
    if (!paid && fail.e) {
      // The bank said no: the seat stays theirs while they try a card, net banking or another UPI app, or pay at the studio.
      setState('idle'); setError(null); setFailed({ token: p.token, kind: failKind(fail.e) })
      return
    }
    if (!paid) {
      setState('idle'); setHold(null); setError(b.pay.dismissed)
      void bookingRelease(p.token).catch(() => null).then(() => qc.invalidateQueries({ queryKey: ['booking-avail'] }))
      return
    }
    setState('confirming'); setError(null)
    try { await bookingConfirm({ token: p.token, order_id: paid.razorpay_order_id, payment_id: paid.razorpay_payment_id, signature: paid.razorpay_signature }) } catch { /* the receipt page keeps checking with Razorpay */ }
    try { sessionStorage.removeItem(KEY); sessionStorage.setItem('sf-auto-pdf', p.token) } catch { /* nothing kept */ }
    navigate(`/booking/receipt/${p.token}`)
  }

  const payLater = async () => {
    if (!failed) return
    setState('starting'); setError(null)
    try {
      const r = await bookingPayLater(failed.token)
      if (r.status === 'paid') { navigate(`/booking/receipt/${r.token}`); return }
      setLater({ until: r.hold_until ?? '' }); setFailed(null); setHold(null)
    } catch (e) {
      const m = (e as Error).message
      setError(m && !TECHNICAL.test(m) ? m : b.pay.failed)
    } finally { setState('idle') }
  }

  if (!slot || price == null) return <p className="sf-bk-wait">{b.loading}</p>
  const busy = state !== 'idle'
  const mm = holdLeft != null ? `${Math.floor(holdLeft / 60)}:${String(holdLeft % 60).padStart(2, '0')}` : ''
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, `Hi Shaan Fitness, I'm booking ${program.name}.`)
  const field = (k: 'name' | 'phone' | 'email') => ({
    'aria-invalid': bad === k || undefined, 'aria-describedby': bad === k ? 'sf-p-err' : k === 'email' ? 'sf-p-email-hint' : undefined,
  })
  return (
    <div className="sf-pay">
      <form className="sf-pay-form" noValidate onSubmit={(e) => { e.preventDefault(); if (!busy) void submit() }}>
        <h2 id="sf-bk-title" className="sf-pay-h" tabIndex={-1} data-focus>{later ? b.pay.fail.laterTitle : ask === 'restricted' ? b.pay.requestTitle : ask === 'presale' ? b.pay.reserveTitle : b.pay.title}</h2>
        {later ? (
          <div className="sf-fail" role="status" data-pay-later-done>
            <p>{fill(b.pay.fail.laterDone, { time: later.until ? new Date(later.until).toLocaleString(lang === 'te' ? 'te-IN' : 'en-IN', { hour: 'numeric', minute: '2-digit', weekday: 'short', day: 'numeric', month: 'short' }) : '', phone: f.phone })}</p>
            {wa && <a className="sf-btn" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}WhatsApp</a>}
          </div>
        ) : <>
        {ask && <p className="sf-founding">{Ic.lock(18)}<span>{ask === 'restricted' ? b.pay.requestInfo
          : fill(b.pay.presaleInfo, { date: program.window?.opens ? fmtDate(program.window.opens, lang, { day: 'numeric', month: 'long' }) : '' })}</span></p>}
        <div className="sf-gfield">
          <label htmlFor="sf-p-name">{b.pay.name}</label>
          <input id="sf-p-name" type="text" autoComplete="name" maxLength={80} value={f.name} onChange={(e) => { setF({ ...f, name: e.target.value }); if (bad === 'name') setBad(null) }} {...field('name')} />
          {bad === 'name' && <p id="sf-p-err" className="sf-field-err" role="alert">{error}</p>}
        </div>
        <div className="sf-gfield">
          <label htmlFor="sf-p-phone">{b.pay.phone}</label>
          <input id="sf-p-phone" type="tel" inputMode="tel" autoComplete="tel" maxLength={16} placeholder="98480 12345" value={f.phone} onChange={(e) => { setF({ ...f, phone: e.target.value }); if (bad === 'phone') setBad(null) }} {...field('phone')} />
          {bad === 'phone' && <p id="sf-p-err" className="sf-field-err" role="alert">{error}</p>}
          {needCode && <CodeCheck b={b} channel="whatsapp" value={f.phone} valid={phone10} proof={phoneProof} onProof={(x) => { setPhoneProof(x); if (x && bad === 'phone') setBad(null) }}
            onDown={() => { setWaDown(true); void otp.refetch() }} />}
          {waDown && !otp.isFetching && (needCode
            ? <p className="sf-field-err" role="alert" data-wa-down>{b.pay.otp.downBlocked}{waBook && <> <a href={waBook} target="_blank" rel="noreferrer">{b.pay.otp.waUs}</a></>}</p>
            : <p className="sf-gfield-hint" role="status" data-wa-down>{b.pay.otp.skipped}</p>)}
        </div>
        <div className="sf-gfield">
          <label htmlFor="sf-p-email">{b.pay.email}</label>
          <input id="sf-p-email" type="email" inputMode="email" autoComplete="email" maxLength={120} value={f.email} onChange={(e) => { setF({ ...f, email: e.target.value }); if (bad === 'email') setBad(null) }} {...field('email')} />
          {bad === 'email' ? <p id="sf-p-err" className="sf-field-err" role="alert">{error}</p> : <p id="sf-p-email-hint" className="sf-gfield-hint">{b.pay.emailHint}</p>}
          {otp.data?.email && email1 && <CodeCheck b={b} channel="email" value={f.email} valid={email1} proof={emailProof} onProof={setEmailProof} optional />}
        </div>
        {!ask && <div className="sf-rules">
          <p className="sf-rules-t">{b.pay.rulesTitle}</p>
          <ul>{rules.map((r) => <li key={r}>{r}</li>)}</ul>
          <label className={`sf-agree ${bad === 'agree' ? 'is-bad' : ''}`}>
            <input id="sf-p-agree" type="checkbox" checked={f.agree} onChange={(e) => { setF({ ...f, agree: e.target.checked }); if (bad === 'agree') setBad(null) }}
              aria-invalid={bad === 'agree' || undefined} aria-describedby={bad === 'agree' ? 'sf-p-err' : undefined} />
            <span>{b.pay.agree}</span>
          </label>
          {bad === 'agree' && <p id="sf-p-err" className="sf-field-err" role="alert">{error}</p>}
        </div>}
        <div className="sf-hp" aria-hidden="true"><label htmlFor="sf-p-web">Website</label><input id="sf-p-web" type="text" tabIndex={-1} autoComplete="off" value={f.website} onChange={(e) => setF({ ...f, website: e.target.value })} /></div>
        {error && !bad && <p className="sf-form-err" role="alert">{error}</p>}
        {failed && (
          <div className="sf-fail" role="alert" data-pay-failed={failed.kind}>
            <p className="sf-fail-t">{b.pay.fail[failed.kind].title}</p>
            <p>{b.pay.fail[failed.kind].body}</p>
            <p>{b.pay.fail.money}</p>
            <p>{b.pay.fail.how}</p>
            <div className="sf-fail-alt">
              <button type="button" className="sf-btn" disabled={busy} onClick={() => void payLater()} data-pay-later>{b.pay.fail.later}</button>
              {wa && <a className="sf-btn" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}WhatsApp</a>}
            </div>
            <p className="sf-small">{b.pay.fail.laterNote}</p>
          </div>
        )}
        {dep && (
          <fieldset className="sf-part" data-deposit disabled={busy}>
            <legend className="sf-rules-t">{b.pay.part.title}</legend>
            {([true, false] as const).map((x) => (
              <label key={String(x)} className={`sf-part-opt ${part === x ? 'is-on' : ''}`} data-deposit-opt={x ? 'part' : 'full'}>
                <input type="radio" name="sf-part" checked={part === x} onChange={() => setPart(x)} />
                <span className="sf-part-t">{fill(x ? b.pay.part.now : b.pay.part.full, { amount: rupees(x ? dep.amount : dep.amount + dep.balance) })}</span>
                <span className="sf-part-n">{x ? fill(b.pay.part.nowNote, { balance: rupees(dep.balance), date: dueText }) : b.pay.part.fullNote}</span>
              </label>
            ))}
          </fieldset>
        )}
        {holdLeft != null && state !== 'confirming' && <p className="sf-hold" role="status">{holdLeft > 0 ? fill(b.pay.held, { time: mm }) : b.pay.heldOut}</p>}
        <div className="sf-bk-foot">
          <button type="submit" className="sf-btn sf-btn-red sf-bk-go" disabled={busy} data-pay>
            {ask ? (state === 'starting' ? b.pay.sending : b.pay.send)
              : state === 'starting' || state === 'paying' ? b.pay.paying : state === 'confirming' ? b.pay.confirming
              : cat.pay ? fill(failed ? b.pay.fail.again : b.pay.pay, { amount: rupees(payAmount ?? price) }) : b.pay.request}
          </button>
        </div>
        {!ask && <p className="sf-small sf-pay-note">{Ic.check(14)}{cat.pay ? b.pay.secure : b.pay.requestNote}</p>}
        {!ask && cat.pay && cat.mode === 'test' && <p className="sf-test-mode">{b.pay.test}</p>}
        <p className="sf-small sf-pay-note">{b.pay.privacy}{wa && <> <a className="sf-link" href={wa} target="_blank" rel="noreferrer">WhatsApp</a></>}</p>
        </>}
      </form>

      <aside className="sf-summary" aria-label={b.pay.summary}>
        <p className="sf-rec-h">{b.pay.summary}</p>
        <p className="sf-summary-name">{program.name}</p>
        <dl>
          <div><dt>{b.pay.length}</dt><dd>{termFull(term, general, b)}</dd></div>
          <div><dt>{b.pay.time}</dt><dd>{slot.label} · {clockOf(slot.start)}–{clockOf(slot.end)}</dd></div>
          <div><dt>{b.pay.starts}</dt><dd>{fmtDate(start, lang, { weekday: 'short', day: 'numeric', month: 'long', year: 'numeric' })}</dd></div>
          <div><dt>{b.pay.ends}</dt><dd>{fmtDate(end, lang, { day: 'numeric', month: 'long', year: 'numeric' })}</dd></div>
          {term.steam && <div><dt>{b.pay.steam}</dt><dd>{term.steam}</dd></div>}
        </dl>
        <p className="sf-summary-total"><span>{b.pay.total}</span>
          <span>{general && actual && actual > price && <s>{rupees(actual)}</s>}<b>{rupees(price)}</b></span>
        </p>
        {usePart && dep && (
          <dl className="sf-summary-part" data-deposit-summary>
            <div><dt>{b.pay.part.payNow}</dt><dd>{rupees(dep.amount)}</dd></div>
            <div><dt>{fill(b.pay.part.balanceBy, { date: dueText })}</dt><dd>{rupees(dep.balance)}</dd></div>
          </dl>
        )}
      </aside>
    </div>
  )
}

function Problem({ b, site, soon, closed, onRetry, onClose }: { b: BookCopy; site: SiteInfo | null; soon?: boolean; closed?: boolean; onRetry?: () => void; onClose: () => void }) {
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, BOOK_COPY.en.h1)
  return (
    <div className="sf-q">
      <h2 id="sf-bk-title" className="sf-q-title" tabIndex={-1} data-focus>{b.h1}</h2>
      <p className="sf-q-sub" role="alert">{closed ? b.closed : soon ? b.soon : b.loadFailed}</p>
      <div className="sf-bk-foot">
        {soon || closed ? <a className="sf-btn sf-btn-red" href="#assessment" onClick={onClose}>{b.soonCta}</a> : <button type="button" className="sf-btn sf-btn-red" onClick={onRetry}>{b.retry}</button>}
        {wa && <a className="sf-btn" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}WhatsApp</a>}
      </div>
    </div>
  )
}
