import { useEffect, useMemo, useRef, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { programByCode, type CoachProgram, type PDay } from '../../data/coachPrograms'
import type { LibExercise } from '../../data/exercises'
import {
  addDays, copyOf, dateOf, mondayOf, noteIdeas, personalProgram, planSession, weekOn, weekRule, type CalendarMoment, type Moment, type PersonalCopy, type PlanItem, type RunFlags, type SessionLog,
} from '../../lib/coachEngine'
import type { Kit, Measure, PItem } from '../../data/coachPrograms'
import { coachDecide, coachNote, coachProgram, coachPrograms, coachSeen, sendProgram, updateProgram, useRunView, viewOf, type ProgramRun, type RunView } from '../../db/programs'
import { AUDIENCE, coachLibrary, suits, type LibraryProgram } from '../../db/programsApi'
import { useMe } from '../../auth'
import { useLibrary } from '../../lib/library'
import { safeAlternative, unsafe, type Injury } from '../../lib/coaching'
import { fmtDay, studioToday } from '../../lib/dates'
import { MoveFigure } from '../../components/MoveFigure'
import { Notice } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading, Sheet } from '../../components/ui'

// The coach app › a client › Program (part 74): send one of the head coach's programs, then follow it. What the rules
// engine decided (loads up, reps added, recovery mode, intervals, a split superset, time over) shows with a button to
// change it; what needs the coach (pain, symptoms, low oxygen, a missed week, a review) comes first; every win comes
// with a note to send in one tap (no "sorry": thanks instead). The client's app pops each note up.

const WD = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
const num = (n: number | null | undefined) => (n == null ? '—' : Number.isInteger(n) ? String(n) : String(Math.round(n * 100) / 100))
export const useLibMap = () => {
  const q = useLibrary()
  return useMemo(() => new Map((q.data ?? []).map((e) => [e.id, e])), [q.data])
}
const itemOf = (p: CoachProgram, key: string | null | undefined) => {
  for (const d of p.days) { const it = d.items.find((i) => i.key === key); if (it) return { item: it, day: d } }
  return null
}

// Safe for the client (part 82) -------------------------------------------------------------------------------------------------
/** The move an item uses for this client: their variation, or the program's. */
const libOf = (it: PItem, choices: Record<string, string>) => (choices[it.key] && it.alts?.includes(choices[it.key]) ? choices[it.key] : it.lib)
/** A move that clashes with the client's brief, and the safe move it becomes (null: left out, nothing safe fits). */
export interface SafeSwap { key: string; day: PDay; from: LibExercise; why: string; to: LibExercise | null }
/** Every move in the program that the client's injuries or conditions rule out, each with the closest safe move of the
 *  same muscle (the coach's own variations first). picks: the coach's choice for a move ('skip' leaves it out). */
export function safeSwaps(p: CoachProgram, choices: Record<string, string>, lib: Map<string, LibExercise>, injuries: Injury[], conditions: Set<string>,
  o: { picks?: Record<string, string>; skip?: (it: PItem, ex: LibExercise) => boolean } = {}): SafeSwap[] {
  if (!lib.size || (!injuries.length && !conditions.size)) return []
  const all = [...lib.values()]
  const out: SafeSwap[] = []
  for (const d of p.days) {
    const used = new Set(d.items.map((i) => libOf(i, choices)).filter(Boolean) as string[])
    for (const it of d.items) {
      const ex = lib.get(libOf(it, choices) ?? '')
      const why = ex ? unsafe(ex, injuries, conditions) : null
      if (!ex || !why || o.skip?.(it, ex)) continue
      const pick = o.picks?.[it.key]
      const to = pick === 'skip' ? null : pick ? lib.get(pick) ?? null : safeAlternative(ex, all, injuries, conditions, { avoid: used, prefer: it.alts })
      if (to) used.add(to.id)
      out.push({ key: it.key, day: d, from: ex, why, to })
    }
  }
  return out
}
/** The client's copy with the swaps made: the safe move under a new key (its weight starts again), or left out. */
export function withSwaps(p: CoachProgram, swaps: SafeSwap[]): PersonalCopy {
  const copy = copyOf(p)
  const by = new Map(swaps.map((x) => [x.key, x]))
  for (const d of copy.days) d.items = d.items.flatMap((it) => {
    const x = by.get(it.key)
    if (!x) return [it]
    if (!x.to) return []
    return [{ ...it, key: `${it.key}-s`.slice(0, 40), lib: x.to.id, name: x.to.name, alts: undefined, kit: it.kit ? kitFor(x.to) : undefined, cue: x.to.cues[0] ?? it.cue }]
  })
  return copy
}
const swapLine = (x: SafeSwap) => (x.to ? `${x.from.name} → ${x.to.name} (${x.why})` : `${x.from.name} left out (${x.why})`)
/** Safe moves of the same muscle for a move, to choose from. */
const safeChoices = (from: LibExercise, lib: Map<string, LibExercise>, injuries: Injury[], conditions: Set<string>) =>
  [...lib.values()].filter((e) => e.part === from.part && e.id !== from.id && !unsafe(e, injuries, conditions)).sort((a, b) => a.name.localeCompare(b.name))

/** What a moment says to the coach. */
export function coachLine(p: CoachProgram, m: Moment | CalendarMoment, first: string): { title: string; body: string } {
  const v = m.vars as Record<string, string | number>
  const it = 'item' in m ? itemOf(p, m.item) : null
  switch (m.kind) {
    case 'raise': return { title: `${first} levelled up`, body: `${v.name}: ${v.from} → ${v.to} kg next time (every set at the top of the range).` }
    case 'top': return { title: `${first} hit the top`, body: `${v.name}: top of the range; the load goes up in Week ${v.week}.` }
    case 'back': return { title: 'Back to the previous load', body: `${v.name}: the step to ${v.from} kg dropped reps below the range; back to ${v.to} kg, building to ${v.reps} reps first.` }
    case 'down': return { title: 'Load down a step', body: `${v.name}: too heavy (reps well under the range or RIR missed); ${v.to} kg next time.` }
    case 'reps': return { title: `+${v.n} reps`, body: `${first} did ${v.n} more reps than last time on ${v.day}.` }
    case 'best': return { title: 'New best', body: `${v.name}: ${v.n} at ${v.kg} kg.` }
    case 'pain': return { title: `${first} stopped for pain`, body: `${v.name}${it ? ` (${it.day.title})` : ''}. Choose a pain-free alternative below.` }
    case 'split': return { title: 'Superset split', body: `${first} split pair ${v.pair} on ${v.day} into straight sets (technique or breathing).` }
    case 'deload': return { title: 'Recovery mode started', body: `Two sessions in a row showed ${v.why === 'performance' ? 'falling performance' : v.why === 'effort' ? 'the RIR target missed' : 'poor recovery'}. The next 3 sessions have about a third fewer sets and no intervals.` }
    case 'deload_end': return { title: 'Recovery mode ended', body: `${first} is back to building.` }
    case 'hiit_up': return { title: 'Intervals up a level', body: `Next time: ${v.level} (breathing settled and form held).` }
    case 'hiit_down': return { title: 'Intervals down a level', body: `Next time: ${v.level} (recovery or form wasn’t there).` }
    case 'over': return { title: `Over ${v.cap} minutes`, body: `${v.day} took ${v.minutes} min.${v.drop ? ` ${v.drop} comes out next time.` : ''}` }
    case 'symptoms': return { title: 'Symptoms before a session', body: `${first} reported pain, dizziness, chest discomfort or unusual breathlessness before ${v.day}. Call ${first} today.` }
    case 'spo2': return { title: `Oxygen ${v.spo2}%`, body: Number(v.spo2) <= 92 ? 'A resting SpO₂ of 92% or lower: urgent medical assessment. Intervals are paused.' : 'A resting SpO₂ of 93–94%: a clinician should review it soon. Intervals are paused.' }
    case 'stopped': return { title: 'Session stopped', body: `${first} stopped ${v.day} early.` }
    case 'lighter': return { title: 'Lighter day', body: `Poor sleep, very sore or low energy before ${v.day}: fewer sets, no load increases.` }
    case 'week_done': return { title: `Week ${v.week} complete`, body: `${first} did every planned session.` }
    case 'milestone': return { title: `${v.n} sessions`, body: `${first} has done ${v.n} sessions.` }
    case 'session': return { title: `${v.day} done`, body: `Week ${v.week}${v.minutes ? ` · ${v.minutes} min` : ''}.` }
    case 'review_due': return { title: `Week ${v.week} review due`, body: Number(v.end) ? 'The end-of-block review: compare with Week 1 and decide the next block.' : 'Check technique, attendance, energy, recovery and performance.' }
    case 'missed': return { title: `${v.n} sessions missed`, body: `${first} missed ${v.n} planned sessions in the last 7 days.` }
    case 'finished': return { title: 'Block finished', body: `${first} reached the end of ${p.name}.` }
    default: return { title: m.kind, body: '' }
  }
}
const ALERT = new Set(['pain', 'symptoms', 'spo2', 'stopped', 'deload', 'missed', 'review_due', 'split', 'over', 'finished'])
const toneChip = (tone: string) => (tone === 'alert' ? 'chip-red' : tone === 'care' ? 'chip-amber' : tone === 'win' ? 'chip-green' : 'chip-muted')

/** What needs the coach, newest first, and the rest of the coach's moments. */
function coachMoments(v: RunView) {
  const seen = new Set(v.run.coach_seen ?? [])
  const cal = v.calendar.filter((c) => c.coach).map((c) => ({ ...c, tone: c.kind === 'finished' ? 'win' as const : 'alert' as const, date: v.run.today }))
  const ms = v.state.moments.filter((m) => m.coach)
  const all = [...cal, ...ms].map((m) => ({ m, seen: seen.has(m.key) }))
  const needs = all.filter((x) => ALERT.has(x.m.kind) && !x.seen && (x.m.kind !== 'deload' || v.state.deload > 0)).sort((a, b) => b.m.date.localeCompare(a.m.date))
  const recent = ms.filter((m) => !ALERT.has(m.kind)).slice(-12).reverse()
  return { needs, recent, unseen: all.filter((x) => !x.seen && x.m.kind !== 'session').length }
}

// The tab ---------------------------------------------------------------------------------------------------------------------------
export function CoachProgramTab({ memberId, first, gender, injuries = [], conditions = new Set<string>() }: { memberId: string; first: string; gender?: string | null; injuries?: Injury[]; conditions?: Set<string> }) {
  const q = useQuery({ queryKey: ['coach-program', memberId], queryFn: () => coachProgram(memberId) })
  const v = useRunView(q.data)
  const [sending, setSending] = useState(false)
  if (q.isLoading) return <Loading />
  if (q.error) return <Notice tone="error">{(q.error as Error).message}</Notice>
  if (!v || v.run.status === 'ended' || sending) return <AssignProgram memberId={memberId} first={first} gender={gender} injuries={injuries} conditions={conditions} ended={v?.run.status === 'ended' ? v.run : null} onSent={() => setSending(false)} onCancel={sending ? () => setSending(false) : undefined} />
  return <RunPanel view={v} first={first} onNew={() => setSending(true)} injuries={injuries} conditions={conditions} />
}

export const useCoachLibrary = () => {
  const me = useMe()
  return useQuery({ queryKey: ['coach-library', me.studioId], queryFn: () => coachLibrary(me.studioId), staleTime: 30_000 })
}
const dayCount = (p: CoachProgram) => p.days.filter((d) => d.kind !== 'rest').length

/** No program yet: the coach's own programs that suit this client, to assign; or make a new one. */
function AssignProgram({ memberId, first, gender, injuries, conditions, ended, onSent, onCancel }: { memberId: string; first: string; gender?: string | null; injuries: Injury[]; conditions: Set<string>; ended: ProgramRun | null; onSent: () => void; onCancel?: () => void }) {
  const lib = useCoachLibrary()
  const [params] = useSearchParams()
  const [pickedId, setPicked] = useState<string | null>(params.get('lib'))
  const all = lib.data ?? []
  const fit = all.filter((l) => suits(l.audience, gender))
  const hidden = all.length - fit.length
  const picked = fit.find((l) => l.id === pickedId) ?? null
  if (picked) return <SendForm memberId={memberId} first={first} lib={picked} injuries={injuries} conditions={conditions} onSent={onSent} onBack={() => setPicked(null)} />
  return (
    <section className="card flex flex-col gap-4 p-5" data-program-assign>
      <div className="flex items-start justify-between gap-3">
        <div>
          <h2 className="m-0 text-[18px] font-bold">{ended ? `${ended.title || ended.name} ended ${fmtDay(ended.ended_at ?? ended.today, 'd MMM')}` : `${first} has no program yet`}</h2>
          <p className="m-0 text-[13px] text-muted">Assign one of your programs to {first}, or make a new one. {first} gets {gender === 'male' ? 'his' : gender === 'female' ? 'her' : 'their'} own copy, named for {gender === 'male' ? 'him' : gender === 'female' ? 'her' : 'them'}.</p>
        </div>
        {onCancel && <button type="button" className="btn btn-sm" onClick={onCancel}>Cancel</button>}
      </div>
      {lib.isLoading && <Loading />}
      {lib.error && <Notice tone="error">{(lib.error as Error).message}</Notice>}
      {lib.data && fit.length === 0 && <p className="m-0 text-[14px] text-muted">None of your programs suits {first} yet.</p>}
      <div className="grid gap-2 sm:grid-cols-2">
        {fit.map((l) => {
          const p = personalProgram(programByCode(l.base)!, l.program)
          return (
            <div key={l.id} className="flex flex-col gap-2 rounded-2xl border border-line bg-surface p-4" data-library={l.base} data-library-id={l.id}>
              <div className="flex items-start justify-between gap-2">
                <span className="text-[15px] font-bold">{l.name}</span>
                <span className="chip shrink-0">{AUDIENCE[l.audience]}</span>
              </div>
              <span className="text-[12px] text-muted">Made by Coach {l.by?.split(' ')[0] ?? 'you'} · {p.weeks.length} weeks · {dayCount(p)} training days a week{l.assigned.length ? ` · ${l.assigned.length} client${l.assigned.length === 1 ? '' : 's'} on it` : ''}</span>
              {l.intro && <span className="text-[13px] text-ink-soft">{l.intro}</span>}
              <button type="button" className="btn btn-sm self-start" onClick={() => setPicked(l.id)} data-assign={l.base}>Assign to {first}</button>
            </div>
          )
        })}
      </div>
      {hidden > 0 && <p className="m-0 text-[12px] text-muted" data-hidden-programs>{hidden} of your programs {hidden === 1 ? 'is' : 'are'} for {gender === 'male' ? 'women' : 'men'}, so not shown for {first}.</p>}
      <div className="flex flex-wrap gap-2">
        <Link to={`/coach/programs/new?for=${memberId}`} className="btn btn-sm" data-new-program><Icon name="plus" size={14} />Make a new program for {first}</Link>
        <Link to="/coach/programs" className="btn btn-sm">Your programs</Link>
      </div>
    </section>
  )
}

function SendForm({ memberId, first, lib: chosen, injuries, conditions, onSent, onBack }: { memberId: string; first: string; lib: LibraryProgram; injuries: Injury[]; conditions: Set<string>; onSent: () => void; onBack: () => void }) {
  const toast = useToast()
  const qc = useQueryClient()
  const today = studioToday()
  const p = useMemo(() => personalProgram(programByCode(chosen.base)!, chosen.program), [chosen])
  const defaultTitle = `${first}’s ${chosen.name}`
  const [title, setTitle] = useState(defaultTitle)
  const [start, setStart] = useState(today)
  const [flags, setFlags] = useState<RunFlags>({})
  const [choices, setChoices] = useState<Record<string, string>>({})
  const [note, setNote] = useState('')
  const [coachNotes, setCoachNotes] = useState('')
  const lib = useLibMap()
  const startOn = p.mondayStart ? mondayOf(start) : start
  const variations = p.days.flatMap((d) => d.items.filter((i) => i.alts?.length).map((i) => ({ i, d })))
  // Moves the client's brief rules out are swapped for safe ones before it goes (part 82); the coach can pick another.
  const [picks, setPicks] = useState<Record<string, string>>({})
  const swaps = useMemo(() => safeSwaps(p, choices, lib, injuries, conditions, { picks }), [p, choices, lib, injuries, conditions, picks])
  const send = useMutation({
    mutationFn: () => sendProgram(memberId, { library: chosen.id, title: title.trim() || defaultTitle, start: startOn, flags, note,
      choices: Object.fromEntries(Object.entries(choices).filter(([k]) => !swaps.some((x) => x.key === k))),
      coach_notes: swaps.length ? `${coachNotes.trim() ? `${coachNotes.trim()}\n` : ''}Made safe for the brief: ${swaps.map(swapLine).join('; ')}`.slice(0, 3000) : coachNotes,
      ...(swaps.length ? { program: withSwaps(p, swaps) } : {}) }),
    onSuccess: async () => {
      toast(`${title.trim() || defaultTitle} sent to ${first}`)
      await Promise.all([qc.invalidateQueries({ queryKey: ['coach-program', memberId] }), qc.invalidateQueries({ queryKey: ['coach-programs'] }), qc.invalidateQueries({ queryKey: ['coach-library'] })])
      onSent()
    },
  })
  const flag = (k: keyof RunFlags, label: string, hint: string) => (
    <label className="flex items-start gap-3 rounded-xl border border-line p-3 text-[14px]">
      <input type="checkbox" className="mt-1" checked={!!flags[k]} onChange={(e) => setFlags((f) => ({ ...f, [k]: e.target.checked }))} data-flag={k} />
      <span><b>{label}</b><span className="block text-[12px] text-muted">{hint}</span></span>
    </label>
  )
  return (
    <section className="card flex flex-col gap-4 p-5" data-program-send>
      <div className="flex items-start justify-between gap-3">
        <div>
          <h2 className="m-0 text-[18px] font-bold">{chosen.name} for {first}</h2>
          <p className="m-0 text-[13px] text-muted">Made by Coach {chosen.by?.split(' ')[0] ?? 'you'} · {p.weeks.length} weeks · {dayCount(p)} training days a week. {first} gets their own copy: change any exercise, set, rep or rest for {first} after sending, and nobody else’s program changes.</p>
        </div>
        <button type="button" className="btn btn-sm shrink-0" onClick={onBack} data-choose-another>Choose another</button>
      </div>
      <label className="flex flex-col gap-1 text-[13px] font-semibold">Name of {first}’s program
        <input className="input" value={title} maxLength={80} onChange={(e) => setTitle(e.target.value)} data-title />
      </label>
      <label className="flex flex-col gap-1 text-[13px] font-semibold">Start
        <input type="date" className="input" value={start} onChange={(e) => setStart(e.target.value)} data-start />
        <span className="font-normal text-muted">{p.mondayStart ? `Monday to Sunday: Week 1 runs from Mon ${fmtDay(startOn, 'd MMM')}.` : `Day 1 is ${WD[(new Date(`${startOn}T00:00:00Z`).getUTCDay() + 6) % 7]} ${fmtDay(startOn, 'd MMM')}; Day 7 (rest) is ${fmtDay(addDays(startOn, 6), 'EEE d MMM')}.`}</span>
      </label>
      <div className="grid gap-2 sm:grid-cols-2">
        {flag('beginner', 'New to training', 'Day 1 beginner changes: 2 rounds, shorter ropes, sled optional; set ranges at the low end.')}
        {flag('hiitReady', 'Already used to intervals', 'Weeks 1–2 intervals at 2 rounds instead of easy cardio and short intervals.')}
        {p.code === 'aes6' && flag('cardioCleared', 'Cardio clearance confirmed', 'Saturday intervals stay easy walking until you tick this (clinician clearance for strenuous cardio).')}
        {p.code === 'aes6' && flag('spo2', 'Ask for an oxygen (SpO₂) reading', 'In the check-in. 94% or lower pauses intervals and tells the team.')}
      </div>
      {variations.length > 0 && (
        <div className="flex flex-col gap-2">
          <p className="m-0 text-[13px] font-semibold">Variations</p>
          {variations.map(({ i, d }) => (
            <label key={i.key} className="flex flex-col gap-1 text-[13px]">{i.name} · {d.title}
              <select className="input" value={choices[i.key] ?? i.alts![0]} onChange={(e) => setChoices((c) => ({ ...c, [i.key]: e.target.value }))} data-choice={i.key}>
                {i.alts!.map((a) => <option key={a} value={a}>{lib.get(a)?.name ?? a}</option>)}
              </select>
            </label>
          ))}
        </div>
      )}
      {swaps.length > 0 && (
        <div className="flex flex-col gap-2 rounded-xl border border-gold/50 bg-gold/10 p-3 text-[13px]" data-made-safe={swaps.length}>
          <p className="m-0 font-semibold">Made safe for {first}: {swaps.length} move{swaps.length === 1 ? '' : 's'} that {first}’s injuries or conditions rule out {swaps.length === 1 ? 'is' : 'are'} swapped in {first}’s copy</p>
          {swaps.map((x) => (
            <label key={x.key} className="flex flex-wrap items-center justify-between gap-2" data-swap={x.key}>
              <span>{x.day.title}: <s className="text-muted">{x.from.name}</s> <span className="text-amber">({x.why})</span></span>
              <select className="input w-auto py-1 text-[12px]" value={picks[x.key] ?? x.to?.id ?? 'skip'} onChange={(e) => setPicks((v) => ({ ...v, [x.key]: e.target.value }))} aria-label={`Instead of ${x.from.name}`}>
                {[...(x.to ? [x.to] : []), ...safeChoices(x.from, lib, injuries, conditions).filter((e) => e.id !== x.to?.id)].map((e) => <option key={e.id} value={e.id}>{e.name}</option>)}
                <option value="skip">Leave it out</option>
              </select>
            </label>
          ))}
        </div>
      )}
      <label className="flex flex-col gap-1 text-[13px] font-semibold">Note for {first} (on the program’s cover)
        <textarea className="input min-h-[70px]" value={note} maxLength={1000} onChange={(e) => setNote(e.target.value)} placeholder={`Welcome to your plan, ${first}! Start light and log every set.`} data-note />
      </label>
      <label className="flex flex-col gap-1 text-[13px] font-semibold">Coach-only notes (health, clearance, grips)
        <textarea className="input min-h-[70px]" value={coachNotes} maxLength={3000} onChange={(e) => setCoachNotes(e.target.value)} data-coach-notes />
      </label>
      {send.error && <Notice tone="error">{(send.error as Error).message}</Notice>}
      <button type="button" className="btn-gold" disabled={send.isPending} onClick={() => send.mutate()} data-send-program>{send.isPending ? 'Sending…' : `Send to ${first}`}</button>
    </section>
  )
}

function RunPanel({ view, first, onNew, injuries, conditions }: { view: RunView; first: string; onNew: () => void; injuries: Injury[]; conditions: Set<string> }) {
  const { run, program, state } = view
  const toast = useToast()
  const qc = useQueryClient()
  const lib = useLibMap()
  const wk = weekOn(program, run.start, run.today)
  const shown = Math.min(Math.max(wk, 1), program.weeks.length)
  const [week, setWeek] = useState(shown)
  const [session, setSession] = useState<SessionLog | null>(null)
  const [noteText, setNoteText] = useState('')
  const [noteMoment, setNoteMoment] = useState<string | null>(null)
  const [review, setReview] = useState<number | null>(null)
  const set = (r: ProgramRun) => { qc.setQueryData(['coach-program', r.member_id], r); void qc.invalidateQueries({ queryKey: ['coach-programs'] }) }
  const decide = useMutation({ mutationFn: (p: Parameters<typeof coachDecide>[1]) => coachDecide(run.id, p), onSuccess: (r) => { set(r); toast('Saved') } })
  const update = useMutation({ mutationFn: (p: Parameters<typeof updateProgram>[1]) => updateProgram(run.id, p), onSuccess: (r) => { set(r); toast('Saved') } })
  const note = useMutation({
    mutationFn: (p: Parameters<typeof coachNote>[1]) => coachNote(run.id, p),
    onSuccess: (r) => { set(r); setNoteText(''); setNoteMoment(null); setReview(null); toast(`Sent to ${first}’s app`) },
  })
  const seen = useMutation({ mutationFn: (keys: string[]) => coachSeen(run.id, keys), onSuccess: () => qc.invalidateQueries({ queryKey: ['coach-program', run.member_id] }) })
  // The client's own copy: every change here is theirs alone.
  const personalise = useMutation({
    mutationFn: (x: { copy: PersonalCopy | null; choices?: Record<string, string> }) => updateProgram(run.id, { program: x.copy, ...(x.choices ? { choices: x.choices } : {}) }),
    onSuccess: (r) => { set(r); toast(`Saved in ${first}’s program only`) },
  })
  const [editing, setEditing] = useState<{ day: PDay; item: PItem | null } | null>(null)
  const [renaming, setRenaming] = useState<string | null>(null)
  const editItem = (dayN: number, key: string | null, next: PItem | null) => {
    const copy = copyOf(program)
    const d = copy.days.find((x) => x.n === dayN)!
    // A move the brief rules out stays only when the coach says so; then it isn't swapped again.
    const ex = next?.lib ? lib.get(next.lib) : undefined
    const why = ex ? unsafe(ex, injuries, conditions) : null
    if (ex && why && !window.confirm(`${ex.name} isn’t safe with ${first}’s ${why}. Keep it for ${first} anyway?`)) return
    if (key == null) { if (next) d.items.push(next) } else d.items = next ? d.items.map((i) => (i.key === key ? next : i)) : d.items.filter((i) => i.key !== key)
    personalise.mutate({ copy, ...(ex && why && next ? { choices: { ...run.choices, [`keep:${next.key}`.slice(0, 40)]: ex.id } } : {}) })
    setEditing(null)
  }
  // Moves that clash with the brief are swapped for safe ones by themselves (part 82), and the swap is noted for the
  // coach; a move the coach kept on purpose, or already swapped by hand, stays.
  const autoSwaps = useMemo(() => (run.status === 'ended' ? [] : safeSwaps(program, run.choices, lib, injuries, conditions, {
    skip: (it, ex) => run.choices[`keep:${it.key}`.slice(0, 40)] === ex.id || !!state.items[it.key]?.sub,
  })), [program, run.choices, run.status, lib, injuries, conditions, state.items])
  const [madeSafe, setMadeSafe] = useState<SafeSwap[]>([])
  // Day 1 on another weekday (part 82): the whole week moves with it.
  const [moving, setMoving] = useState<string | null>(null)
  const moveStart = useMutation({ mutationFn: (start: string) => updateProgram(run.id, { start }), onSuccess: (r) => { set(r); setMoving(null); toast(`Day 1 is now ${fmtDay(r.start, 'EEEE')}`) },
    onError: (e: Error) => toast(e.message.includes('logged before') ? `${first} has logged sessions before that day; choose a day on or before the first one.` : e.message) })
  const makeSafe = useMutation({
    mutationFn: (sw: SafeSwap[]) => updateProgram(run.id, {
      program: withSwaps(program, sw),
      coach_notes: `${run.coach_notes ? `${run.coach_notes}\n` : ''}Made safe for the brief ${fmtDay(run.today, 'd MMM')}: ${sw.map(swapLine).join('; ')}`.slice(-3000),
    }),
    onSuccess: (r, sw) => { set(r); setMadeSafe(sw); toast(`${sw.length} move${sw.length === 1 ? '' : 's'} swapped for ${first}’s health`) },
  })
  const swapped = useRef<string | null>(null)
  useEffect(() => {
    if (!autoSwaps.length) { swapped.current = null; return }
    const sig = `${run.id}:${autoSwaps.map((x) => x.key).join(',')}`
    if (swapped.current === sig || makeSafe.isPending) return
    swapped.current = sig
    makeSafe.mutate(autoSwaps)
  }, [autoSwaps, run.id, makeSafe])
  const { needs, recent } = coachMoments(view)
  const rule = weekRule(program, shown)
  // Moves that clash with the client's brief (injuries, conditions), unless already swapped.
  const clashes = program.days.flatMap((d) => d.items.map((it) => {
    const ex = lib.get(run.choices[it.key] ?? it.lib ?? '')
    const why = ex && !state.items[it.key]?.sub ? unsafe(ex, injuries, conditions) : null
    return why ? { it, d, why, part: ex?.part ?? null } : null
  })).filter(Boolean) as { it: PDay['items'][number]; d: PDay; why: string; part: string | null }[]
  const idea = (m: Moment | CalendarMoment) => { setNoteText(noteIdeas(m, first, program)[0]); setNoteMoment(m.key); document.getElementById('cp-note')?.focus() }
  return (
    <div className="flex flex-col gap-4" data-program-run={run.code}>
      <section className="card flex flex-col gap-3 p-5">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div className="min-w-0">
            {renaming == null ? (
              <h2 className="m-0 flex flex-wrap items-center gap-2 text-[18px] font-bold">{view.title}
                <button type="button" className="text-[12px] font-semibold text-muted underline" onClick={() => setRenaming(view.title)} data-rename>Rename</button></h2>
            ) : (
              <form className="flex gap-2" onSubmit={(e) => { e.preventDefault(); if (renaming.trim()) update.mutate({ title: renaming.trim() }); setRenaming(null) }}>
                <input className="input py-1" value={renaming} maxLength={80} onChange={(e) => setRenaming(e.target.value)} aria-label="Program name" autoFocus />
                <button type="submit" className="btn btn-sm">Save</button>
              </form>
            )}
            <p className="m-0 text-[12px] text-muted">{first}’s personal program · from the {view.guide.name} guide{run.program ? ' · personalised' : ''}</p>
            <p className="m-0 text-[13px] text-muted">{wk === 0 ? `Starts ${fmtDay(run.start, 'EEE d MMM')}` : wk > program.weeks.length ? 'Block finished' : `Week ${wk} of ${program.weeks.length} · ${rule.title}`} · from {fmtDay(run.start, 'd MMM')} · {state.done} sessions done</p>
          </div>
          <span className={`chip ${run.status === 'active' ? 'chip-green' : 'chip-amber'}`}>{run.status === 'active' ? 'Running' : 'Paused'}</span>
        </div>
        <div className="flex flex-wrap gap-1.5 text-[12px]">
          {state.deload > 0 && <span className="chip chip-amber" data-deload>Recovery mode · {state.deload} session{state.deload === 1 ? '' : 's'} left</span>}
          {run.flags.beginner && <span className="chip">Beginner</span>}
          {run.flags.hiitReady && <span className="chip">Used to intervals</span>}
          {program.code === 'aes6' && <span className={`chip ${run.flags.cardioCleared ? 'chip-green' : 'chip-red'}`}>{run.flags.cardioCleared ? 'Cardio cleared' : 'Cardio clearance pending'}</span>}
          {state.extra && <span className="chip">Extra set: {itemOf(program, state.extra)?.item.name}</span>}
          {state.partials && <span className="chip">Partials: {itemOf(program, state.partials)?.item.name}</span>}
        </div>
        <div className="flex flex-wrap gap-2">
          {program.code === 'aes6' && <button type="button" className="btn btn-sm" onClick={() => update.mutate({ flags: { cardioCleared: !run.flags.cardioCleared } })} data-toggle-cardio>{run.flags.cardioCleared ? 'Undo cardio clearance' : 'Cardio clearance confirmed'}</button>}
          <button type="button" className="btn btn-sm" onClick={() => update.mutate({ flags: { hiitReady: !run.flags.hiitReady } })}>{run.flags.hiitReady ? 'Not used to intervals' : 'Used to intervals'}</button>
          <button type="button" className="btn btn-sm" onClick={() => update.mutate({ flags: { beginner: !run.flags.beginner } })}>{run.flags.beginner ? 'Not a beginner' : 'Beginner'}</button>
          {state.deload > 0 ? <button type="button" className="btn btn-sm" onClick={() => decide.mutate({ kind: 'end_deload' })} data-end-deload>End recovery mode</button>
            : <button type="button" className="btn btn-sm" onClick={() => decide.mutate({ kind: 'deload', value: 3 })} data-start-deload>Recovery mode (3 sessions)</button>}
          <button type="button" className="btn btn-sm" onClick={() => update.mutate({ status: run.status === 'active' ? 'paused' : 'active' })}>{run.status === 'active' ? 'Pause' : 'Resume'}</button>
          {!program.mondayStart && <button type="button" className="btn btn-sm" onClick={() => setMoving(run.start)} data-change-days>Change days</button>}
          {run.program && <button type="button" className="btn btn-sm" onClick={() => personalise.mutate({ copy: null })} data-reset-guide>Back to the guide</button>}
          <button type="button" className="btn btn-sm" onClick={onNew}>Make a new program for {first}</button>
        </div>
        {run.coach_notes && <p className="m-0 whitespace-pre-line rounded-xl bg-surface-2 px-3 py-2 text-[13px]" data-coach-only><b>Coach only:</b> {run.coach_notes}</p>}
      </section>

      {madeSafe.length > 0 && (
        <Notice tone="success"><span data-made-safe={madeSafe.length}>Made safe for {first}’s health: {madeSafe.map(swapLine).join('; ')}. Change any of them in the week below.</span></Notice>
      )}
      {clashes.length > 0 && !makeSafe.isPending && (
        <section className="card flex flex-col gap-3 border-amber/50 p-5" data-clashes>
          <h3 className="m-0 text-[16px] font-bold">Check against {first}’s brief</h3>
          {clashes.map(({ it, d, why, part }) => (
            <div key={it.key} className="flex flex-wrap items-center justify-between gap-2 text-[13px]" data-clash={it.key}>
              <span><b>{it.name}</b> · {d.title} · <span className="text-amber">{why}</span></span>
              <SubPicker item={it.key} lib={lib} part={part} onPick={(value) => decide.mutate({ kind: 'sub', key: it.key, value })} />
            </div>
          ))}
        </section>
      )}

      {needs.length > 0 && (
        <section className="card flex flex-col gap-3 border-red/40 p-5" data-needs>
          <h3 className="m-0 text-[16px] font-bold">Needs you</h3>
          {needs.map(({ m }) => {
            const line = coachLine(program, m, first)
            const it = 'item' in m ? itemOf(program, m.item) : null
            return (
              <div key={m.key} className="flex flex-col gap-2 rounded-xl border border-line p-3" data-need={m.kind}>
                <p className="m-0 text-[14px]"><b>{line.title}</b> <span className="text-[12px] text-muted">{fmtDay(m.date, 'EEE d MMM')}</span></p>
                <p className="m-0 text-[13px] text-ink-soft">{line.body}</p>
                <div className="flex flex-wrap gap-2">
                  {m.kind === 'pain' && it && <SubPicker item={it.item.key} lib={lib} part={lib.get(it.item.lib ?? '')?.part ?? null} onPick={(value) => { decide.mutate({ kind: 'sub', key: it.item.key, value }); seen.mutate([m.key]) }} />}
                  {m.kind === 'split' && 'item' in m && it && <button type="button" className="btn btn-sm" onClick={() => { decide.mutate({ kind: 'join', key: `${it.day.n}:${it.item.pair}` }); seen.mutate([m.key]) }}>Bring the pair back</button>}
                  {m.kind === 'deload' && <button type="button" className="btn btn-sm" onClick={() => { decide.mutate({ kind: 'end_deload' }); seen.mutate([m.key]) }}>End recovery mode</button>}
                  {m.kind === 'over' && <button type="button" className="btn btn-sm" onClick={() => { for (const d of program.days) for (const x of d.items) if (x.dropFirst) decide.mutate({ kind: 'restore', key: x.key }); seen.mutate([m.key]) }}>Keep them in</button>}
                  {m.kind === 'review_due' && <button type="button" className="btn btn-sm btn-gold" onClick={() => { setReview(m.week); setNoteText(''); setNoteMoment(m.key) }} data-write-review>Write the review</button>}
                  {m.kind !== 'review_due' && <button type="button" className="btn btn-sm" onClick={() => idea(m)}>Send a note</button>}
                  {m.kind !== 'review_due' && <button type="button" className="btn btn-sm" onClick={() => seen.mutate([m.key])} data-seen>Done</button>}
                </div>
              </div>
            )
          })}
        </section>
      )}

      <section className="card flex flex-col gap-3 p-5" data-motivate>
        <h3 className="m-0 text-[16px] font-bold">{review ? `Week ${review} review` : `Motivate ${first}`}</h3>
        {!review && recent.length > 0 && (
          <ul className="m-0 flex list-none flex-col gap-2 p-0">
            {recent.slice(0, 6).map((m) => {
              const line = coachLine(program, m, first)
              return (
                <li key={m.key} className="flex items-start justify-between gap-3 text-[13px]" data-moment={m.kind}>
                  <span className="min-w-0"><span className={`chip ${toneChip(m.tone)} me-1.5`}>{line.title}</span>{line.body} <span className="text-muted">· {fmtDay(m.date, 'd MMM')}</span></span>
                  <button type="button" className="btn btn-sm shrink-0" onClick={() => idea(m)} data-idea={m.kind}>Note</button>
                </li>
              )
            })}
          </ul>
        )}
        {review && <ReviewFacts view={view} week={review} />}
        <textarea id="cp-note" className="input min-h-[80px]" value={noteText} maxLength={2000} onChange={(e) => setNoteText(e.target.value)}
          placeholder={review ? 'What went well, what changes, and the decision.' : `A short note for ${first}: it pops up in their app.`} data-note-text />
        {review && (
          <div className="flex flex-wrap gap-2" role="radiogroup" aria-label="Decision">
            {(['progress', 'adjust', 'repeat'] as const).map((d) => <button key={d} type="button" className="btn btn-sm" onClick={() => note.mutate({ kind: 'review', body: noteText || `Week ${review} reviewed.`, week: review, decision: d, moment: noteMoment })}
              data-review={d}>{d === 'progress' ? 'Progress' : d === 'adjust' ? 'Adjust' : 'Repeat'} and send</button>)}
            <button type="button" className="btn btn-sm" onClick={() => setReview(null)}>Cancel</button>
          </div>
        )}
        {!review && <button type="button" className="btn-gold" disabled={!noteText.trim() || note.isPending} onClick={() => note.mutate({ kind: 'note', body: noteText, moment: noteMoment })} data-send-note>{note.isPending ? 'Sending…' : `Send to ${first}`}</button>}
        {note.error && <Notice tone="error">{(note.error as Error).message}</Notice>}
      </section>

      <section className="card flex flex-col gap-3 p-5" data-week-grid>
        <div className="flex items-center justify-between gap-2">
          <h3 className="m-0 text-[16px] font-bold">Week {week}</h3>
          <div className="flex gap-1">
            <button type="button" className="icon-btn" disabled={week <= 1} onClick={() => setWeek(week - 1)} aria-label="Week before"><Icon name="chevronLeft" size={18} /></button>
            <button type="button" className="icon-btn" disabled={week >= program.weeks.length} onClick={() => setWeek(week + 1)} aria-label="Week after"><Icon name="chevronRight" size={18} /></button>
          </div>
        </div>
        <p className="m-0 text-[12px] text-muted">{weekRule(program, week).strength}</p>
        <ul className="m-0 flex list-none flex-col gap-2 p-0">
          {program.days.map((d) => {
            const s = run.sessions.find((x) => x.week === week && x.day === d.n)
            const date = dateOf(run.start, week, d.n)
            return (
              <li key={d.n}>
                <DayRow view={view} day={d} week={week} date={date} session={s ?? null} lib={lib} onOpen={() => s && setSession(s)}
                  onDecide={(p) => decide.mutate(p)} onEdit={(item) => setEditing({ day: d, item })} />
              </li>
            )
          })}
        </ul>
      </section>

      {run.notes.length > 0 && (
        <section className="card flex flex-col gap-2 p-5">
          <h3 className="m-0 text-[16px] font-bold">Notes and reviews sent</h3>
          {[...run.notes].reverse().map((n) => (
            <p key={n.id} className="m-0 rounded-xl bg-surface-2 px-3 py-2 text-[13px]"><span className="text-muted">{n.kind === 'review' ? `Week ${n.week} review${n.decision ? ` · ${n.decision}` : ''}` : 'Note'} · {fmtDay(n.at, 'd MMM')}</span><br />{n.body}</p>
          ))}
        </section>
      )}
      <details className="card p-5">
        <summary className="cursor-pointer text-[15px] font-bold">The rules this program follows</summary>
        <dl className="m-0 mt-3 flex flex-col gap-2 text-[13px]">{program.rules.map((r) => <div key={r.title}><dt className="font-semibold">{r.title}</dt><dd className="m-0 text-ink-soft">{r.body}</dd></div>)}</dl>
        <p className="m-0 mt-3 text-[13px] font-semibold">Safety</p>
        <ul className="m-0 flex list-disc flex-col gap-1 ps-5 text-[13px] text-ink-soft">{program.safety.map((x) => <li key={x}>{x}</li>)}</ul>
      </details>
      <Sheet open={!!editing} onClose={() => setEditing(null)} title={editing?.item ? `${editing.item.name} · for ${first}` : `Add to ${editing?.day.title ?? ''}`} wide>
        {editing && <ItemEditor item={editing.item} lib={lib} first={first} busy={personalise.isPending}
          onSave={(next) => editItem(editing.day.n, editing.item?.key ?? null, next)} onRemove={editing.item ? () => editItem(editing.day.n, editing.item!.key, null) : undefined} />}
      </Sheet>
      <Sheet open={!!moving} onClose={() => setMoving(null)} title={`${first}’s training days`}>
        {moving && (
          <div className="flex flex-col gap-3 text-[14px]" data-move-start>
            <p className="m-0 text-muted">Day 1 falls on the start day, and the week follows it. Pick the day Day 1 should be.</p>
            <div className="flex flex-wrap gap-1.5">{Array.from({ length: 7 }, (_, i) => addDays(run.start, i - ((new Date(`${run.start}T00:00:00Z`).getUTCDay() + 6) % 7))).map((d) => (
              <button key={d} type="button" aria-pressed={d === moving} onClick={() => setMoving(d)} data-start-on={WD[(new Date(`${d}T00:00:00Z`).getUTCDay() + 6) % 7]}
                className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${d === moving ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{fmtDay(d, 'EEE d')}</button>))}</div>
            <label className="flex flex-col gap-1 text-[13px] font-semibold">Or a date<input type="date" className="input" value={moving} onChange={(e) => e.target.value && setMoving(e.target.value)} /></label>
            <ul className="m-0 flex list-none flex-col gap-1 p-0 text-[13px]">{program.days.map((d) => <li key={d.n}><b>{fmtDay(addDays(moving, d.n - 1), 'EEE')}</b> · {d.title}</li>)}</ul>
            <button type="button" className="btn-gold" disabled={moveStart.isPending || moving === run.start} onClick={() => moveStart.mutate(moving)} data-save-start>{moveStart.isPending ? 'Saving…' : 'Save the days'}</button>
          </div>
        )}
      </Sheet>
      <Sheet open={!!session} onClose={() => setSession(null)} title={session ? `${program.days.find((d) => d.n === session.day)?.title} · Week ${session.week}` : ''} wide>
        {session && <SessionDetail program={program} session={session} />}
      </Sheet>
    </div>
  )
}

function ReviewFacts({ view, week }: { view: RunView; week: number }) {
  const { run, program, state } = view
  const planned = program.days.filter((d) => d.kind !== 'rest' && !d.optional).length
  const weeks = Array.from({ length: week }, (_, i) => i + 1)
  const done = weeks.map((w) => run.sessions.filter((s) => s.week === w && s.status === 'done').length)
  const checks = run.sessions.filter((s) => s.week <= week && s.check)
  const avg = (k: 'sleep' | 'sore' | 'energy') => { const xs = checks.map((s) => s.check[k]).filter((x) => x != null) as number[]; return xs.length ? (xs.reduce((a, b) => a + b, 0) / xs.length).toFixed(1) : '—' }
  const firstVsNow = Object.entries(state.items).filter(([, s]) => s.lastLoad != null && s.best).slice(0, 8)
  return (
    <div className="flex flex-col gap-2 rounded-xl bg-surface-2 p-3 text-[13px]" data-review-facts>
      <p className="m-0"><b>Attendance:</b> {done.map((n, i) => `W${i + 1} ${n}/${planned}`).join(' · ')}</p>
      <p className="m-0"><b>Check-ins (1–3):</b> sleep {avg('sleep')} · soreness {avg('sore')} (0–3) · energy {avg('energy')}</p>
      {firstVsNow.length > 0 && <p className="m-0"><b>Best sets:</b> {firstVsNow.map(([k, s]) => `${itemOf(program, k)?.item.name ?? k} ${num(s.best!.kg)} kg × ${s.best!.amount}`).join(' · ')}</p>}
      <p className="m-0 text-muted">{program.review.join(' ')}</p>
    </div>
  )
}

function DayRow({ view, day, week, date, session, lib, onOpen, onDecide, onEdit }: {
  view: RunView; day: PDay; week: number; date: string; session: SessionLog | null; lib: Map<string, LibExercise>; onOpen: () => void
  onDecide: (p: Parameters<typeof coachDecide>[1]) => void; onEdit: (item: PItem | null) => void
}) {
  const [open, setOpen] = useState(false)
  const { run, program, input, state } = view
  const status = session?.status === 'done' ? ['chip-green', `Done · ${session.minutes ?? '?'} min`] : session ? ['chip-amber', session.status === 'stopped' ? 'Stopped' : 'Skipped']
    : day.kind === 'rest' ? ['chip-muted', 'Rest'] : date < run.today ? ['chip-red', day.optional ? 'Not done' : 'Missed'] : date === run.today ? ['chip-amber', 'Today'] : ['chip-muted', 'Coming']
  const plan = useMemo(() => (open ? planSession(program, input, state, week, day.n, { today: run.today }) : null), [open, program, input, state, week, day.n, run.today])
  return (
    <div className="rounded-xl border border-line" data-coach-day={day.n}>
      <div className="flex flex-wrap items-center gap-x-3 gap-y-2 p-3">
        <span className="w-12 shrink-0 text-[12px] text-muted">{fmtDay(date, 'EEE')}<br /><b className="text-ink">{fmtDay(date, 'd MMM')}</b></span>
        <span className="min-w-[7rem] flex-1 text-[14px] font-semibold">{day.title}</span>
        <span className={`chip shrink-0 ${status[0]}`}>{status[1]}</span>
        {session && <button type="button" className="btn btn-sm" onClick={onOpen} data-open-session>Sets</button>}
        {day.kind !== 'rest' && <button type="button" className="btn btn-sm" onClick={() => setOpen(!open)} aria-expanded={open} data-open-plan>{open ? 'Hide' : 'Plan'}</button>}
      </div>
      {open && plan && (
        <div className="flex flex-col gap-2 border-t border-line p-3">
          {plan.hiit && <p className="m-0 text-[13px]"><b>Intervals:</b> {plan.hiit.level.name}{plan.hiit.reason ? ` (${plan.hiit.reason})` : ''}
            <select className="input ms-2 inline-block w-auto py-1 text-[12px]" value="" onChange={(e) => e.target.value !== '' && onDecide({ kind: 'hiit', value: Number(e.target.value) })} aria-label="Interval level">
              <option value="">Set level…</option>{day.hiit!.levels.map((l, i) => <option key={i} value={i}>{l.name}</option>)}
            </select></p>}
          {plan.blocks.map((b) => b.items.map((pi) => <PlanLine key={pi.item.key} pi={pi} pair={b.pair ? `${b.pair}${b.items.indexOf(pi) + 1}` : null} mode={b.mode} lib={lib} held={!!state.items[pi.item.key]?.hold} onDecide={onDecide}
            onEdit={() => onEdit(day.items.find((x) => x.key === pi.item.key) ?? null)} />))}
          {!day.hiit && <button type="button" className="btn btn-sm self-start" onClick={() => onEdit(null)} data-add-item={day.n}><Icon name="plus" size={14} />Add an exercise</button>}
          {plan.notes.includes('deload') && <p className="m-0 text-[12px] text-amber">Recovery mode: sets reduced, no intervals, no load increases.</p>}
        </div>
      )}
    </div>
  )
}

function PlanLine({ pi, pair, mode, lib, held, onDecide, onEdit }: { pi: PlanItem; pair: string | null; mode: string; lib: Map<string, LibExercise>; held: boolean; onDecide: (p: Parameters<typeof coachDecide>[1]) => void; onEdit: () => void }) {
  const [kg, setKg] = useState('')
  const ex = lib.get(pi.lib ?? '')
  const targets = pi.sets.map((s) => s.target).join(', ')
  const why = { start: 'first time: find the load', raise: `up from ${num(pi.from)} kg`, add: 'add reps', same: 'same: RIR missed', top: 'at the top: load waits for the week', back: `back from ${num(pi.from)} kg`,
    down: `down from ${num(pi.from)} kg`, build: `build to ${pi.item.hi + pi.build} reps first`, held: 'held today', coach: 'your load' }[pi.why]
  return (
    <div className="flex flex-wrap items-center gap-2 text-[13px]" data-plan-line={pi.item.key}>
      {ex && <span className="w-12 shrink-0"><MoveFigure anim={ex.anim} at={0.5} crop label={ex.name} /></span>}
      <span className="min-w-0 flex-1 basis-[12rem]">
        <b>{pair && <span className="text-gold">{pair} </span>}{pi.item.name}</b>{ex && pi.lib !== pi.item.lib && !pi.item.alts?.includes(pi.lib ?? '') ? <span className="text-amber"> → {ex.name}</span> : null}{pair ? <span className="text-muted"> · {mode}</span> : null}
        <span className="block text-ink-soft">{pi.skip ? `Out: ${pi.skip}` : `${pi.sets.length} sets · ${targets}${pi.item.measure === 'reps' ? '' : ` ${pi.item.measure}`}${pi.load != null ? ` · ${num(pi.load)} kg` : ''} · RIR ${pi.sets[0]?.rir.join('–')} · ${why}`}</span>
      </span>
      <span className="ms-auto flex shrink-0 items-center gap-1">
      {pi.item.kit && pi.item.kit !== 'bw' && !pi.skip && (
        <>
          <input className="input w-16 py-1 text-[12px]" inputMode="decimal" placeholder="kg" value={kg} onChange={(e) => setKg(e.target.value.replace(/[^\d.]/g, ''))} aria-label={`Set the load for ${pi.item.name}`} />
          <button type="button" className="btn btn-sm" disabled={!kg} onClick={() => { onDecide({ kind: 'load', key: pi.item.key, value: Number(kg) }); setKg('') }}>Set</button>
          <button type="button" className="btn btn-sm" onClick={() => onDecide({ kind: held ? 'release' : 'hold', key: pi.item.key })} data-hold={pi.item.key}>{held ? 'Release' : 'Hold'}</button>
        </>
      )}
      <button type="button" className="btn btn-sm" onClick={onEdit} data-edit-item={pi.item.key}><Icon name="edit" size={14} />Edit</button>
      </span>
    </div>
  )
}

const KITS: [Kit, string][] = [['bw', 'Bodyweight'], ['db', 'Dumbbells'], ['bb', 'Barbell'], ['ez', 'EZ bar'], ['kb', 'Kettlebell'], ['cable', 'Cable'], ['machine', 'Machine'], ['plate', 'Plate-loaded'], ['sled', 'Sled']]
const MEASURE: [Measure, string][] = [['reps', 'Reps'], ['secs', 'Seconds'], ['mins', 'Minutes'], ['metres', 'Metres']]
const kitFor = (e: LibExercise): Kit => (e.equip.includes('barbell') ? 'bb' : e.equip.includes('ez_bar') ? 'ez' : e.equip.includes('dumbbell') ? 'db' : e.equip.includes('kettlebell') ? 'kb'
  : e.equip.includes('cable') ? 'cable' : e.equip.includes('sled') ? 'sled' : e.equip.includes('machine') ? 'machine' : 'bw')
const bodyFor = (e: LibExercise): PItem['body'] => (['Quadriceps', 'Hamstrings', 'Glutes', 'Calves', 'Adductors'].includes(e.part) ? 'lower' : ['Abs', 'Lower Back'].includes(e.part) ? 'core'
  : ['Cardio', 'Full Body'].includes(e.part) ? 'full' : 'upper')
const roleFor = (e: LibExercise): PItem['role'] => (e.type === 'cardio' || e.type === 'hiit' ? 'cardio' : e.type === 'core' ? 'core' : ['mobility', 'stretch', 'yoga'].includes(e.type) ? 'mobility' : 'secondary')
const measureFor = (e: LibExercise): Measure => (e.type === 'cardio' ? 'mins' : e.dose.secs && !e.dose.reps ? 'secs' : 'reps')

/** Change one move of this client's program, or add one. */
export function ItemEditor({ item, lib, first, busy, onSave, onRemove, scope = 'client' }: { item: PItem | null; lib: Map<string, LibExercise>; first: string; busy: boolean; onSave: (it: PItem) => void; onRemove?: () => void; scope?: 'client' | 'program' }) {
  const all = useMemo(() => [...lib.values()].sort((a, b) => a.name.localeCompare(b.name)), [lib])
  const [move, setMove] = useState(item?.lib ?? '')
  const [name, setName] = useState(item?.name ?? '')
  const [measure, setMeasure] = useState<Measure>(item?.measure ?? 'reps')
  const [sets, setSets] = useState(item ? (typeof item.sets === 'number' ? String(item.sets) : `${item.sets[0]}-${item.sets[1]}`) : '3')
  const [lo, setLo] = useState(String(item?.lo ?? 10))
  const [hi, setHi] = useState(String(item?.hi ?? 12))
  const [restLo, setRestLo] = useState(String(item?.rest?.[0] ?? 60))
  const [restHi, setRestHi] = useState(String(item?.rest?.[1] ?? 90))
  const [kit, setKit] = useState<Kit>(item?.kit ?? 'bw')
  const [each, setEach] = useState<string>(item?.each ?? '')
  const [cue, setCue] = useState(item?.cue ?? '')
  const [err, setErr] = useState<string | null>(null)
  const pickMove = (id: string) => {
    setMove(id)
    const e = lib.get(id)
    if (e && (!item || !name || name === lib.get(item.lib ?? '')?.name)) setName(e.name)
    if (e && !item) { setMeasure(measureFor(e)); setKit(kitFor(e)); if (!cue) setCue(e.cues[0] ?? '') }
  }
  const save = () => {
    const sm = sets.match(/^(\d+)\s*[-–]\s*(\d+)$/), sn = Number(sets)
    const l = Number(lo), h = Number(hi), rl = Number(restLo), rh = Number(restHi)
    if (!name.trim()) return setErr('Give it a name.')
    if (!(sm || (sn >= 1 && sn <= 10))) return setErr('Sets: a number (3) or a range (2-3).')
    if (!(l > 0 && h >= l)) return setErr('The range: a bottom and a top (top at least the bottom).')
    if (!(rl >= 0 && rh >= rl && rh <= 600)) return setErr('Rest: seconds, the first no more than the second.')
    const e = lib.get(move)
    const fresh = `c${Date.now().toString(36)}`
    const base: PItem = item ?? { key: fresh, name, measure, sets: 3, lo: l, hi: h, body: e ? bodyFor(e) : 'full', role: e ? roleFor(e) : 'secondary', cue }
    // A different move is a new exercise for the engine: its weight starts again.
    const moved = !!item && (move || '') !== (item.lib ?? '') && !item.alts?.includes(move)
    onSave({ ...base, key: moved ? fresh : base.key, body: moved && e ? bodyFor(e) : base.body, role: moved && e ? (item!.role === 'compound' && roleFor(e) === 'secondary' ? 'compound' : roleFor(e)) : base.role, name: name.trim(), lib: move || undefined, alts: move && base.alts?.includes(move) ? base.alts : undefined, measure, sets: sm ? [Number(sm[1]), Number(sm[2])] : sn, lo: l, hi: h,
      rest: [rl, rh], kit: measure === 'reps' || measure === 'metres' ? kit : kit === 'bw' ? 'bw' : kit, each: each === 'leg' || each === 'side' ? each : undefined, cue: cue.trim() })
  }
  const ex = lib.get(move)
  return (
    <div className="flex flex-col gap-3 text-[13px]" data-item-editor>
      <p className="m-0 text-muted">{scope === 'program' ? 'For clients you assign this program to from now on.' : `Only ${first}’s program changes.${item ? ' Changing the move starts its weight again.' : ''}`}</p>
      {ex && <span className="mx-auto w-40"><MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} label={ex.name} /></span>}
      <label className="flex flex-col gap-1 font-semibold">Move (figure and how-to)
        <select className="input" value={move} onChange={(e) => pickMove(e.target.value)} data-ed-move>
          <option value="">No figure</option>{all.map((e) => <option key={e.id} value={e.id}>{e.name}</option>)}
        </select>
      </label>
      <label className="flex flex-col gap-1 font-semibold">{scope === 'program' ? 'Name the client sees' : `Name ${first} sees`}<input className="input" value={name} maxLength={80} onChange={(e) => setName(e.target.value)} data-ed-name /></label>
      <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
        <label className="flex flex-col gap-1 font-semibold">Measure<select className="input" value={measure} onChange={(e) => setMeasure(e.target.value as Measure)}>{MEASURE.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></label>
        <label className="flex flex-col gap-1 font-semibold">Sets<input className="input" value={sets} onChange={(e) => setSets(e.target.value)} data-ed-sets /></label>
        <label className="flex flex-col gap-1 font-semibold">From<input className="input" inputMode="numeric" value={lo} onChange={(e) => setLo(e.target.value.replace(/\D/g, ''))} data-ed-lo /></label>
        <label className="flex flex-col gap-1 font-semibold">To<input className="input" inputMode="numeric" value={hi} onChange={(e) => setHi(e.target.value.replace(/\D/g, ''))} data-ed-hi /></label>
        <label className="flex flex-col gap-1 font-semibold">Rest from (s)<input className="input" inputMode="numeric" value={restLo} onChange={(e) => setRestLo(e.target.value.replace(/\D/g, ''))} /></label>
        <label className="flex flex-col gap-1 font-semibold">Rest to (s)<input className="input" inputMode="numeric" value={restHi} onChange={(e) => setRestHi(e.target.value.replace(/\D/g, ''))} /></label>
        <label className="flex flex-col gap-1 font-semibold">Load<select className="input" value={kit} onChange={(e) => setKit(e.target.value as Kit)}>{KITS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></label>
        <label className="flex flex-col gap-1 font-semibold">Each<select className="input" value={each} onChange={(e) => setEach(e.target.value)}><option value="">—</option><option value="leg">Leg</option><option value="side">Side</option></select></label>
      </div>
      <label className="flex flex-col gap-1 font-semibold">{scope === 'program' ? 'Cue for the client' : `Cue for ${first}`}<textarea className="input min-h-[60px]" value={cue} maxLength={300} onChange={(e) => setCue(e.target.value)} data-ed-cue /></label>
      {item?.pair && <p className="m-0 text-muted">Part of superset {item.pair}. Removing it turns its partner into straight sets.</p>}
      {err && <Notice tone="error">{err}</Notice>}
      <div className="flex flex-wrap gap-2">
        <button type="button" className="btn-gold flex-1" disabled={busy} onClick={save} data-ed-save>{scope === 'program' ? (item ? 'Save' : 'Add') : item ? `Save for ${first}` : `Add for ${first}`}</button>
        {onRemove && <button type="button" className="btn border-red/50 text-red" disabled={busy} onClick={onRemove} data-ed-remove>Take it out</button>}
      </div>
    </div>
  )
}

function SubPicker({ item, lib, part, onPick }: { item: string; lib: Map<string, LibExercise>; part: string | null; onPick: (value: string) => void }) {
  const [v, setV] = useState('')
  const options = [...lib.values()].filter((e) => !part || e.part === part).slice(0, 40)
  return (
    <span className="flex flex-wrap items-center gap-1.5" data-sub={item}>
      <select className="input w-auto py-1 text-[12px]" value={v} onChange={(e) => setV(e.target.value)} aria-label="Pain-free alternative">
        <option value="">Pain-free alternative…</option>
        {options.map((e) => <option key={e.id} value={e.id}>{e.name}</option>)}
        <option value="skip">Leave it out</option>
      </select>
      <button type="button" className="btn btn-sm btn-gold" disabled={!v} onClick={() => onPick(v)}>Use it</button>
    </span>
  )
}

function SessionDetail({ program, session }: { program: CoachProgram; session: SessionLog }) {
  const day = program.days.find((d) => d.n === session.day)
  const c = session.check ?? {}
  const word = (k: string, n: number | null | undefined) => (n == null ? '—' : ({ sleep: ['', 'poor', 'OK', 'good'], sore: ['none', 'mild', 'sore', 'very sore'], energy: ['', 'low', 'OK', 'good'], felt: ['', 'too easy', 'about right', 'too hard'] } as Record<string, string[]>)[k][n])
  return (
    <div className="flex flex-col gap-3 text-[14px]" data-session-detail>
      <p className="m-0 text-muted">{fmtDay(session.date, 'EEE d MMM')} · {session.minutes ?? '?'} min · {session.status}</p>
      <p className="m-0">Sleep {word('sleep', c.sleep)} · soreness {word('sore', c.sore)} · energy {word('energy', c.energy)} · felt {word('felt', c.felt)}
        {c.symptoms ? ' · symptoms reported' : ''}{c.legs ? ' · legs sore' : ''}{c.weight ? ` · ${c.weight} kg` : ''}{c.waist ? ` · waist ${c.waist} cm` : ''}{c.spo2 ? ` · SpO₂ ${c.spo2}%` : ''}</p>
      {session.hiit && <p className="m-0">Intervals: {day?.hiit?.levels[session.hiit.level]?.name} · {session.hiit.rounds} rounds{c.recovered != null ? ` · recovered ${c.recovered ? 'yes' : 'no'}` : ''}{c.form != null ? ` · form ${c.form ? 'held' : 'slipped'}` : ''}</p>}
      <ul className="m-0 flex list-none flex-col gap-1.5 p-0">
        {Object.entries(session.items).map(([k, it]) => {
          const name = day?.items.find((i) => i.key === k)?.name ?? k
          return (
            <li key={k} className="rounded-xl bg-surface-2 px-3 py-2">
              <b>{name}</b>{it.pain ? <span className="chip chip-red ms-1.5">Pain</span> : null}{it.split ? <span className="chip chip-amber ms-1.5">Split</span> : null}{it.skipped ? <span className="chip ms-1.5">Skipped</span> : null}
              <span className="block text-[13px] text-ink-soft">{it.sets.map((s) => `${s.kg ? `${num(s.kg)} kg × ` : ''}${s.reps ?? s.secs ?? s.m ?? s.mins ?? 0}${s.secs ? ' s' : s.m ? ' m' : s.mins ? ' min' : ''}${s.rir != null ? ` @${s.rir}` : ''}`).join(' · ') || '—'}</span>
            </li>
          )
        })}
      </ul>
    </div>
  )
}

// Program updates across clients (coach home, my clients) -------------------------------------------------------------------------
export function useCoachPrograms() { return useQuery({ queryKey: ['coach-programs'], queryFn: coachPrograms, staleTime: 30_000 }) }
export function ProgramUpdates() {
  const q = useCoachPrograms()
  const views = useMemo(() => (q.data ?? []).map((r) => viewOf(r)).filter(Boolean) as RunView[], [q.data])
  if (q.isLoading || q.error || !views.length) return null
  return (
    <section className="card flex flex-col gap-3 p-5" data-program-updates>
      <h2 className="m-0 text-[16px] font-bold">Coach programs</h2>
      <ul className="m-0 flex list-none flex-col gap-2 p-0">
        {views.map((v) => {
          const first = v.run.member?.first ?? v.run.member?.name ?? ''
          const { needs, recent } = coachMoments(v)
          const wk = weekOn(v.program, v.run.start, v.run.today)
          const top = needs[0]?.m ?? recent[0]
          const line = top ? coachLine(v.program, top, first) : null
          return (
            <li key={v.run.id}>
              <Link to={`/coach/clients/${v.run.member_id}?tab=program`} className="flex items-center gap-3 rounded-xl border border-line p-3 text-ink no-underline hover:border-gold" data-update={first}>
                <span className="min-w-0 flex-1">
                  <span className="block text-[14px] font-semibold">{v.run.member?.name} <span className="font-normal text-muted">· {v.title} · {wk === 0 ? 'starts soon' : wk > v.program.weeks.length ? 'finished' : `Week ${wk}`}</span></span>
                  {line && <span className="block truncate text-[12px] text-ink-soft">{line.title}: {line.body}</span>}
                </span>
                {needs.length > 0 && <span className="chip chip-red">{needs.length} need{needs.length === 1 ? 's' : ''} you</span>}
                <Icon name="chevronRight" size={16} />
              </Link>
            </li>
          )
        })}
      </ul>
    </section>
  )
}

/** A client card's chip: "Program · Week 2" (and how many need the coach). */
export function programChip(runs: ProgramRun[] | undefined, memberId: string): { text: string; cls: string } | null {
  const r = runs?.find((x) => x.member_id === memberId && x.status !== 'ended')
  const v = r ? viewOf(r) : null
  if (!v) return null
  const wk = weekOn(v.program, v.run.start, v.run.today)
  const n = coachMoments(v).needs.length
  return { text: `${v.program.short.split(' · ')[0]} · ${wk === 0 ? 'starts soon' : wk > v.program.weeks.length ? 'finished' : `Week ${wk}`}${n ? ` · ${n} need${n === 1 ? 's' : ''} you` : ''}`, cls: n ? 'chip-red' : 'chip-info' }
}
