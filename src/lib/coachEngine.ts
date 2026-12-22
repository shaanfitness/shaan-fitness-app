import type { CoachProgram, HiitLevel, Kit, PDay, PItem, PWeek } from '../data/coachPrograms'

// The rules engine for coach programs (part 74). Given a program, when it started, the client's logged sessions and the
// coach's decisions, it replays the sessions in order and works out, for the next time each exercise comes round:
// how many sets, the reps (or seconds, metres, minutes) for each set, the kg, the reps-in-reserve target and the rest;
// whether a pair is a superset this week; the interval level; whether this is a deload or a lighter day. It also writes
// the moments worth telling the client and the coach: a load going up, reps gained, a week complete, recovery mode,
// pain, a split superset, a session over time. The same code runs in the client's app and the coach's, so both see the
// same plan. The rules are Sabir's coach guides (src/data/coachPrograms.ts):
//   * double progression: reps first within the range; when every set reaches the top at the target RIR with clean
//     technique, the smallest practical load step next time and reps back to the bottom; a step that drops reps below
//     the range goes back to the previous load; a step that is too big a jump waits for extra reps first;
//   * the week's rules: RIR, whether loads may go up (hold, earned, minimal), supersets (straight, first pair, all),
//     the optional extra set (Phase 1 Week 4) and the partial finisher (Week 5), reviews and measurements;
//   * readiness: poor sleep, very sore or low energy make it a lighter day (conditioning cut first, no load increase,
//     a set off); two sessions in a row with falling performance, poor readiness or the RIR missed start recovery mode:
//     about a third fewer working sets for 3 sessions and no intervals;
//   * intervals (HIIT): a level per week, up one level after a session where breathing settled and form held, down one
//     after a poor one; never past the week's highest level; never above easy cardio in recovery mode or on a lighter day.

export interface SetLog { kg?: number | null; reps?: number | null; secs?: number | null; m?: number | null; mins?: number | null; rir?: number | null }
export interface ItemLog {
  sets: SetLog[]
  /** The library move used (a variation the coach chose). */ v?: string | null
  /** Pain in this move: stopped. */ pain?: boolean
  /** Not done today (with the reason shown in the app). */ skipped?: boolean
  /** The pair this move belongs to was split into straight sets today (technique or breathing). */ split?: boolean
  /** The partial-rep finisher was done on the last set. */ partial?: boolean
}
export interface Check {
  /** 1 poor, 2 OK, 3 good. */ sleep?: number | null
  /** 0 none, 1 mild, 2 sore, 3 very sore. */ sore?: number | null
  /** 1 low, 2 OK, 3 good. */ energy?: number | null
  /** Pain, dizziness, chest discomfort or unusual breathlessness today. */ symptoms?: boolean | null
  /** Legs still sore from the last leg day. */ legs?: boolean | null
  weight?: number | null; waist?: number | null; spo2?: number | null
  /** After: 1 too easy, 2 about right, 3 too hard. */ felt?: number | null
  /** After intervals: breathing settled in the recoveries, and form held. */ recovered?: boolean | null; form?: boolean | null
}
export interface SessionLog {
  id: string; week: number; day: number; date: string
  status: 'done' | 'stopped' | 'skipped'
  minutes?: number | null
  check: Check
  items: Record<string, ItemLog>
  /** The interval level done, the rounds finished, and why the level was lowered today (deload, lighter day …). */
  hiit?: { level: number; rounds: number; reason?: string | null } | null
  at?: string | null
}
export type DecisionKind = 'deload' | 'end_deload' | 'hold' | 'release' | 'load' | 'join' | 'split' | 'hiit' | 'sub' | 'unsub' | 'extra' | 'partials' | 'restore'
export interface Decision { id: string; at: string; kind: DecisionKind; key?: string | null; value?: number | string | boolean | null; by: 'coach' | 'client' }
export interface RunFlags {
  /** New to training (Day 1 beginner adjustments). */ beginner?: boolean
  /** Already used to intervals (Weeks 1–2 HIIT). */ hiitReady?: boolean
  /** The coach has confirmed cardio clearance (Phase 1 Saturday HIIT). */ cardioCleared?: boolean
  /** Ask for a resting oxygen (SpO₂) reading in the check-in. */ spo2?: boolean
}
export interface RunInput {
  id: string; code: string; start: string
  flags: RunFlags
  /** Variation per exercise key (a library id from the exercise's alts). */ choices: Record<string, string>
  sessions: SessionLog[]
  decisions: Decision[]
}

// A client's own copy --------------------------------------------------------------------------------------------------------------
/** What the coach changed for one client (part 75): each day's moves in order (a move from the guide may carry only the
 *  fields that changed; an added move carries them all), and the day's title, notes, warm-up and cool-down. */
export interface PersonalCopy { days: { n: number; title?: string; notes?: string[]; warmup?: string; cooldown?: string; items: (Partial<PItem> & { key: string })[] }[]; name?: string; intro?: string }
const MEASURES = new Set(['reps', 'secs', 'metres', 'mins'])
const okItem = (x: Partial<PItem>): x is PItem =>
  !!x.key && !!x.name && MEASURES.has(String(x.measure)) && (typeof x.sets === 'number' || Array.isArray(x.sets)) && Number(x.lo) > 0 && Number(x.hi) >= Number(x.lo)
/** The program as this client has it: the guide, with the coach's changes for them on top. A broken copy falls back to the guide. */
export function personalProgram(p: CoachProgram, copy: PersonalCopy | null | undefined): CoachProgram {
  if (!copy || !Array.isArray(copy.days) || copy.days.length !== 7) return p
  try {
    const guide = new Map(p.days.flatMap((d) => d.items.map((i) => [i.key, i] as const)))
    const days = p.days.map((d) => {
      const c = copy.days.find((x) => Number(x.n) === d.n)
      if (!c || !Array.isArray(c.items)) return d
      const items = c.items.map((x) => ({ ...(guide.get(x.key) ?? {}), ...x })).filter(okItem) as PItem[]
      // A pair needs both its moves: a lone one becomes a straight set.
      const pairs = new Map<string, number>()
      for (const i of items) if (i.pair) pairs.set(i.pair, (pairs.get(i.pair) ?? 0) + 1)
      const fixed = items.map((i) => (i.pair && pairs.get(i.pair) !== 2 ? { ...i, pair: undefined, rest: i.rest ?? [60, 90] as [number, number] } : i))
      return { ...d, title: c.title || d.title, notes: Array.isArray(c.notes) ? c.notes : d.notes, warmup: c.warmup ?? d.warmup, cooldown: c.cooldown ?? d.cooldown, items: fixed }
    })
    return { ...p, days, name: copy.name || p.name, intro: copy.intro || p.intro }
  } catch { return p }
}
/** The copy to save: the program's days as the client has them. */
export const copyOf = (p: CoachProgram): PersonalCopy => ({ days: p.days.map((d) => ({ n: d.n, title: d.title, notes: d.notes, warmup: d.warmup, cooldown: d.cooldown, items: d.items })) })

// Dates ------------------------------------------------------------------------------------------------------------------------
const DAY = 86_400_000
const ms = (d: string) => Date.parse(`${d.slice(0, 10)}T00:00:00Z`)
export const daysBetween = (a: string, b: string) => Math.round((ms(b) - ms(a)) / DAY)
export const addDays = (d: string, n: number) => new Date(ms(d) + n * DAY).toISOString().slice(0, 10)
/** The week of the program on a date: 0 before it starts, weeks + 1 after it ends. */
export function weekOn(p: CoachProgram, start: string, date: string) {
  const d = daysBetween(start, date)
  if (d < 0) return 0
  return Math.min(p.weeks.length + 1, Math.floor(d / 7) + 1)
}
/** The day (1–7) on a date. */
export const dayOn = (start: string, date: string) => ((daysBetween(start, date) % 7) + 7) % 7 + 1
export const dateOf = (start: string, week: number, day: number) => addDays(start, (week - 1) * 7 + (day - 1))
/** Phase 1 starts on a Monday: the Monday on or before a date. */
export function mondayOf(date: string) {
  const wd = (new Date(ms(date)).getUTCDay() + 6) % 7
  return addDays(date, -wd)
}
export const weekRule = (p: CoachProgram, week: number): PWeek => p.weeks[Math.min(Math.max(week, 1), p.weeks.length) - 1]

// Loads ------------------------------------------------------------------------------------------------------------------------
/** The smallest step a load goes up by with this kit, at this load. */
export function kitStep(kit: Kit | undefined, load: number): number {
  switch (kit) {
    case 'db': return load < 5 ? 1 : 2.5
    case 'kb': return load < 12 ? 2 : 4
    case 'bb': case 'ez': case 'cable': case 'machine': return 2.5
    case 'plate': return 5
    case 'sled': return 10
    default: return 0
  }
}
export const roundTo = (n: number, step: number) => (step > 0 ? Math.round(n / step) * step : n)
const tidy = (n: number) => Math.round(n * 100) / 100
/** The next load: the share for the body part, at least the kit's step, in whole steps. */
export function nextLoad(p: CoachProgram, item: PItem, load: number) {
  const step = kitStep(item.kit, load)
  if (!step) return load
  const want = load * (item.body === 'lower' ? p.step.lower : p.step.upper)
  return tidy(load + Math.max(step, Math.ceil(want / step - 1e-9) * step))
}
export function prevLoad(item: PItem, load: number) {
  const step = kitStep(item.kit, Math.max(0, load - 0.01))
  return tidy(Math.max(0, load - step))
}
export const loaded = (item: PItem) => !!item.kit && item.kit !== 'bw'
const amount = (item: PItem, s: SetLog): number | null =>
  item.measure === 'secs' ? (s.secs ?? null) : item.measure === 'metres' ? (s.m ?? null) : item.measure === 'mins' ? (s.mins ?? null) : (s.reps ?? null)

// What a session looks like ------------------------------------------------------------------------------------------------------
export interface PlanSet { n: number; target: number; kg: number | null; rir: [number, number]; extra?: boolean; partial?: boolean }
export type LoadWhy = 'start' | 'raise' | 'add' | 'same' | 'top' | 'back' | 'down' | 'build' | 'held' | 'coach'
export interface PlanItem {
  item: PItem
  /** The move shown (a variation, or the coach's pain-free stand-in). */ lib: string | undefined
  sets: PlanSet[]
  load: number | null
  /** Why the load or reps are what they are. */ why: LoadWhy
  /** The load before a raise or back-off. */ from: number | null
  step: number
  rest: [number, number] | null
  /** Done for the first time (or a new variation): find the load. */ first: boolean
  /** Not today, and why. */ skip?: 'pain' | 'dropped' | 'legs' | null
  /** May be left out (beginner sled). */ mayOmit?: string
  /** Reps above the top of the range before the next load step (a big jump, or after a step back). */ build: number
}
export interface PlanBlock { pair: string | null; mode: 'single' | 'superset' | 'straight'; items: PlanItem[]; rounds: number; transition: number }
export interface SessionPlan {
  week: number; day: PDay; rule: PWeek
  blocks: PlanBlock[]
  hiit: { level: HiitLevel; index: number; reason: 'deload' | 'lighter' | 'legs' | 'cardio' | 'spo2' | 'week' | null } | null
  lighter: boolean; deload: boolean
  /** Why the day can't be trained as planned. */ locked: 'symptoms' | null
  notes: string[]
}

// The replay -------------------------------------------------------------------------------------------------------------------
export interface ItemState {
  load: number | null; from: number | null; why: LoadWhy
  /** Next session's targets per set. */ targets: number[]
  /** Last session's amounts per set and RIRs. */ last: number[]; lastRir: (number | null)[]; lastDate: string | null; lastLoad: number | null
  v: string | null; build: number; raisedAt: string | null
  pain: boolean; sub: string | null; hold: boolean; coachLoad: number | null
  times: number
  /** The most reps (or seconds …) ever at a load, for bests. */ best: { kg: number; amount: number } | null
}
export interface Moment {
  key: string; date: string; session?: string | null
  kind: 'raise' | 'top' | 'back' | 'down' | 'reps' | 'best' | 'pain' | 'split' | 'deload' | 'deload_end' | 'hiit_up' | 'hiit_down' | 'over' | 'symptoms' | 'spo2'
    | 'week_done' | 'milestone' | 'session' | 'stopped' | 'lighter'
  /** Who it's for. */ client: boolean; coach: boolean
  tone: 'win' | 'info' | 'care' | 'alert'
  item?: string | null
  vars: Record<string, string | number>
}
export interface RunState {
  items: Record<string, ItemState>
  hiit: number
  deload: number; deloadSessions: number
  split: Set<string>; joined: Set<string>
  extra: string | null; extraOff: boolean; partials: string | null; partialsOff: boolean
  dropped: Set<string>
  poor: number; decline: number; hard: number
  spo2: { value: number; date: string } | null
  done: number
  daysDone: Record<number, Set<number>>
  moments: Moment[]
  lastSession: SessionLog | null
}

const isPoor = (c: Check | undefined) => !!c && (c.sleep === 1 || c.sore === 3 || c.energy === 1)
const isSore = (c: Check | undefined) => !!c && (c.sore ?? 0) >= 2
const pairId = (day: number, pair: string) => `${day}:${pair}`
const rirFor = (rule: PWeek, item: PItem): [number, number] => (item.role === 'isolation' && rule.rirIso ? rule.rirIso : rule.rir)
const allItems = (p: CoachProgram) => p.days.flatMap((d) => d.items.map((item) => ({ item, day: d.n })))
const nameOf = (p: CoachProgram, key: string | null | undefined) => allItems(p).find((x) => x.item.key === key)?.item.name ?? ''
const freshItem = (): ItemState => ({ load: null, from: null, why: 'start', targets: [], last: [], lastRir: [], lastDate: null, lastLoad: null, v: null, build: 0, raisedAt: null,
  pain: false, sub: null, hold: false, coachLoad: null, times: 0, best: null })

/** Where reps start for an exercise done for the first time. */
function startTarget(item: PItem, rule: PWeek) {
  if (item.measure === 'mins') return item.lo
  if (rule.start === 'lowmid' && item.hi > item.lo) return item.lo + Math.max(1, Math.floor((item.hi - item.lo) / 3))
  return item.lo
}
/** Seconds, metres and minutes go up by these steps within their range. */
const unitStep = (item: PItem) => (item.measure === 'secs' ? 5 : item.measure === 'metres' ? 5 : 1)

/** The highest interval level a week allows. */
export function hiitMax(day: PDay, week: number, ready: boolean) {
  const m = day.hiit?.max ?? []
  const row = m[Math.min(Math.max(week, 1), m.length) - 1] ?? [0, 0]
  return ready ? row[1] : row[0]
}

export function replay(p: CoachProgram, run: RunInput, until?: string): RunState {
  const hiitDay = p.days.find((d) => d.hiit)
  const st: RunState = {
    items: {}, hiit: hiitDay ? hiitMax(hiitDay, 1, !!run.flags.hiitReady) : 0, deload: 0, deloadSessions: 0,
    split: new Set(), joined: new Set(), extra: null, extraOff: false, partials: null, partialsOff: false, dropped: new Set(),
    poor: 0, decline: 0, hard: 0, spo2: null, done: 0, daysDone: {}, moments: [], lastSession: null,
  }
  const item = (k: string) => (st.items[k] ??= freshItem())
  const sessions = [...run.sessions].filter((s) => !until || s.date <= until)
    .sort((a, b) => (a.date === b.date ? (a.at ?? '').localeCompare(b.at ?? '') : a.date.localeCompare(b.date)))
  const decisions = [...run.decisions].sort((a, b) => a.at.localeCompare(b.at))
  let di = 0
  const applyDecisionsUntil = (at: string) => {
    while (di < decisions.length && decisions[di].at <= at) applyDecision(decisions[di++])
  }
  const applyDecision = (d: Decision) => {
    const k = d.key ?? ''
    switch (d.kind) {
      case 'deload': st.deload = Math.max(1, Math.min(6, Number(d.value) || 3)); st.deloadSessions = 0; break
      case 'end_deload': st.deload = 0; break
      case 'hold': item(k).hold = true; break
      case 'release': item(k).hold = false; break
      case 'load': { const s = item(k); const v = Number(d.value); if (v >= 0) { s.coachLoad = tidy(v); s.load = tidy(v); s.why = 'coach'; s.from = null } break }
      case 'join': st.split.delete(k); st.joined.add(k); break
      case 'split': st.split.add(k); st.joined.delete(k); break
      case 'hiit': st.hiit = Math.max(0, Math.min(3, Number(d.value) || 0)); break
      case 'sub': { const s = item(k); s.sub = String(d.value ?? '') || null; s.pain = false; break }
      case 'unsub': { const s = item(k); s.sub = null; s.pain = false; break }
      case 'restore': st.dropped.delete(k); break
      case 'extra': st.extra = d.value ? String(d.value) : null; st.extraOff = !d.value; break
      case 'partials': st.partials = d.value ? String(d.value) : null; st.partialsOff = !d.value; break
    }
  }
  const moment = (m: Omit<Moment, 'key'> & { key?: string }) => st.moments.push({ key: m.key ?? `${m.session ?? m.date}:${m.kind}:${m.item ?? ''}`, ...m })

  for (const s of sessions) {
    applyDecisionsUntil(s.at ?? `${s.date}T23:59:59`)
    const day = p.days.find((d) => d.n === s.day)
    if (!day) continue
    const rule = weekRule(p, s.week)
    const name = day.title
    if (s.check?.symptoms) moment({ date: s.date, session: s.id, kind: 'symptoms', client: false, coach: true, tone: 'alert', vars: { day: name } })
    if (s.status === 'skipped') { st.lastSession = s; continue }
    if (s.check?.spo2) {
      st.spo2 = { value: Number(s.check.spo2), date: s.date }
      if (Number(s.check.spo2) <= 94) moment({ date: s.date, session: s.id, kind: 'spo2', client: false, coach: true, tone: 'alert', vars: { spo2: Number(s.check.spo2) } })
    }
    if (s.status === 'stopped') {
      moment({ date: s.date, session: s.id, kind: 'stopped', client: false, coach: true, tone: 'alert', vars: { day: name } })
    }
    const lighter = isPoor(s.check)
    const inDeload = st.deload > 0
    // Each exercise: what next time looks like.
    let declined = 0, compared = 0, hardSets = 0, rirSets = 0, repsNow = 0, repsBefore = 0
    for (const it of day.items) {
      const log = s.items[it.key]
      if (!log) continue
      const is = item(it.key)
      if (log.split && it.pair) {
        const pid = pairId(day.n, it.pair)
        if (!st.split.has(pid)) {
          st.split.add(pid); st.joined.delete(pid)
          moment({ date: s.date, session: s.id, kind: 'split', item: it.key, client: false, coach: true, tone: 'info', vars: { pair: it.pair, day: name } })
        }
      }
      if (log.pain) {
        is.pain = true; is.sub = null
        moment({ date: s.date, session: s.id, kind: 'pain', item: it.key, client: true, coach: true, tone: 'alert', vars: { name: it.name } })
        continue
      }
      if (log.skipped) continue
      const sets = (log.sets ?? []).filter((x) => (amount(it, x) ?? 0) > 0)
      if (!sets.length) continue
      const v = log.v ?? run.choices[it.key] ?? it.lib ?? null
      if (is.v && v && is.v !== v) Object.assign(is, freshItem(), { pain: false, sub: is.sub, hold: is.hold })
      is.v = v
      const amounts = sets.map((x) => Number(amount(it, x)))
      const rirs = sets.map((x) => (x.rir == null ? null : Number(x.rir)))
      const kgs = sets.map((x) => (x.kg == null ? null : Number(x.kg)))
      const work = loaded(it) ? (kgs.filter((k) => k != null).at(-1) ?? null) : null
      const [rirLo] = rirFor(rule, it)
      // Compare with last time at the same load.
      if (is.times > 0 && it.measure === 'reps' && is.lastLoad === work) {
        const before = is.last.reduce((a, b) => a + b, 0), now = amounts.reduce((a, b) => a + b, 0)
        compared++; repsBefore += before; repsNow += now
        if (now <= before - 2) declined++
      }
      // Can't keep the target: two or more reps under it (grinding towards failure), from Week 2 on.
      for (const r of rirs) if (r != null) { rirSets++; if (s.week >= 2 && r <= rirLo - 2) hardSets++ }
      // A best: the most reps (or seconds …) at this load or more.
      const top = Math.max(...amounts)
      if (work != null && is.best && (work > is.best.kg || (work === is.best.kg && top > is.best.amount)) && is.times > 0) {
        moment({ date: s.date, session: s.id, kind: 'best', item: it.key, client: true, coach: false, tone: 'win', vars: { name: it.name, kg: work, n: top } })
      }
      if (work != null && (!is.best || work > is.best.kg || (work === is.best.kg && top > is.best.amount))) is.best = { kg: work, amount: top }
      is.times++; is.last = amounts; is.lastRir = rirs; is.lastDate = s.date; is.lastLoad = work
      if (loaded(it) && work != null) is.load = work
      is.coachLoad = null
      // Next time comes round a week later: that week's rules decide a load step.
      const nextRule = s.week < p.weeks.length ? weekRule(p, s.week + 1) : null
      decideNext(p, it, is, amounts, rirs, rule, nextRule, s, moment)
    }
    if (compared >= 2 && repsNow < repsBefore && declined >= 2) st.decline++
    else if (compared >= 1) st.decline = 0
    if (rirSets >= 4) st.hard = hardSets / rirSets >= 0.5 ? st.hard + 1 : 0
    st.poor = lighter ? st.poor + 1 : 0
    if (repsBefore > 0 && repsNow > repsBefore) moment({ date: s.date, session: s.id, kind: 'reps', client: true, coach: false, tone: 'win', vars: { n: repsNow - repsBefore, day: name } })
    if (lighter) moment({ date: s.date, session: s.id, kind: 'lighter', client: false, coach: true, tone: 'care', vars: { day: name } })
    // Intervals.
    // A level lowered for the day (recovery mode, a lighter day, sore legs, clearance) doesn't move the plan.
    if (day.hiit && s.hiit && !inDeload && !s.hiit.reason) {
      const before = st.hiit
      const good = s.check?.recovered === true && s.check?.form !== false && !lighter
      const bad = s.check?.recovered === false || s.check?.form === false
      const cap = hiitMax(day, Math.min(p.weeks.length, s.week + 1), !!run.flags.hiitReady)
      if (good) st.hiit = Math.min(s.hiit.level + 1, Math.max(cap, s.hiit.level))
      else if (bad) st.hiit = Math.max(0, s.hiit.level - 1)
      if (st.hiit > before) moment({ date: s.date, session: s.id, kind: 'hiit_up', client: true, coach: true, tone: 'win', vars: { level: day.hiit.levels[st.hiit]?.name ?? '' } })
      if (st.hiit < before) moment({ date: s.date, session: s.id, kind: 'hiit_down', client: true, coach: true, tone: 'care', vars: { level: day.hiit.levels[st.hiit]?.name ?? '' } })
    }
    // Over the time cap: the first thing to drop comes out next time.
    if (day.cap && s.minutes && s.minutes > day.cap) {
      const drop = day.items.filter((x) => x.dropFirst && !st.dropped.has(x.key))
      for (const x of drop) st.dropped.add(x.key)
      moment({ date: s.date, session: s.id, kind: 'over', client: true, coach: true, tone: 'info', vars: { day: name, minutes: s.minutes, cap: day.cap, drop: drop.map((x) => x.name).join(', ') } })
    }
    // Recovery mode.
    if (inDeload) {
      st.deload--; st.deloadSessions++
      if (st.deload === 0 && lighter && st.deloadSessions < 6) st.deload = 1
      if (st.deload === 0) moment({ date: s.date, session: s.id, kind: 'deload_end', client: true, coach: true, tone: 'win', vars: {} })
    } else if (st.decline >= 2 || st.poor >= 2 || st.hard >= 2) {
      const why = st.decline >= 2 ? 'performance' : st.poor >= 2 ? 'recovery' : 'effort'
      st.deload = 3; st.deloadSessions = 0; st.decline = 0; st.poor = 0; st.hard = 0
      moment({ date: s.date, session: s.id, kind: 'deload', client: true, coach: true, tone: 'care', vars: { why } })
    }
    // The optional extra set comes off when recovery is poor (Phase 1).
    if (st.extra && lighter && rule.extraSet) { st.extra = null; st.extraOff = true }
    if (s.status === 'done') {
      st.done++
      ;(st.daysDone[s.week] ??= new Set()).add(s.day)
      const planned = p.days.filter((d) => d.kind !== 'rest' && !d.optional).map((d) => d.n)
      if (planned.every((n) => st.daysDone[s.week].has(n)) && planned.includes(s.day))
        moment({ key: `week_done:${s.week}`, date: s.date, session: s.id, kind: 'week_done', client: true, coach: true, tone: 'win', vars: { week: s.week } })
      if ([5, 10, 20, 30, 40].includes(st.done)) moment({ key: `milestone:${st.done}`, date: s.date, session: s.id, kind: 'milestone', client: true, coach: true, tone: 'win', vars: { n: st.done } })
      moment({ date: s.date, session: s.id, kind: 'session', client: false, coach: true, tone: 'info', vars: { day: name, week: s.week, minutes: s.minutes ?? 0 } })
    }
    st.lastSession = s
  }
  applyDecisionsUntil('9999')
  return st
}

/** After a session: the next targets and load for one exercise. */
function decideNext(p: CoachProgram, it: PItem, is: ItemState, amounts: number[], rirs: (number | null)[], rule: PWeek, next: PWeek | null, s: SessionLog,
  moment: (m: Omit<Moment, 'key'> & { key?: string }) => void) {
  const [rirLo] = rirFor(rule, it)
  const goal = it.hi + is.build
  const rirOk = (i: number) => rirs[i] == null || (rirs[i] as number) >= rirLo
  const atTop = amounts.every((a, i) => a >= goal && rirOk(i))
  const below = amounts.some((a) => a < it.lo)
  const tooHard = rirs.filter((r) => r != null).length > 0 && rirs.filter((r) => r != null && r < rirLo - 1).length >= Math.ceil(amounts.length / 2)
  const step = unitStep(it)
  const load = is.load
  const isLoaded = loaded(it) && load != null && load > 0
  const mayRaise = !!next && next.loads !== 'hold' && !is.hold
  const name = it.name
  const sets = amounts.length

  // Timed, distance and minute work, and bodyweight reps: up by a step within the range (a rep, 5 s, 5 m, a minute);
  // at the top of a loaded distance (sled, carry) the load steps up and the distance starts again at the bottom.
  if (it.measure !== 'reps' || !isLoaded) {
    if (atTop && isLoaded && mayRaise && it.measure === 'metres') {
      const to = nextLoad(p, it, load!)
      is.from = load; is.load = to; is.why = 'raise'; is.raisedAt = s.date; is.targets = Array(sets).fill(it.lo)
      moment({ date: s.date, session: s.id, kind: 'raise', item: it.key, client: true, coach: true, tone: 'win', vars: { name, from: load!, to } })
      return
    }
    const inc = it.measure === 'reps' ? 1 : step
    is.targets = amounts.map((a, i) => (tooHard || !rirOk(i) ? Math.max(it.lo, Math.min(it.hi, a)) : Math.min(it.hi, Math.max(it.lo, a + inc))))
    is.why = atTop ? 'top' : 'add'; is.from = null
    return
  }
  // Reps with a load: double progression.
  if (below && is.raisedAt && is.from != null && is.from < load!) {
    // The step up cost reps below the range: back to the previous load and build extra reps there first.
    const to = is.from
    is.build = Math.min(4, is.build + 2); is.from = load; is.load = to; is.why = 'back'; is.raisedAt = null
    is.targets = Array(sets).fill(it.hi)
    moment({ date: s.date, session: s.id, kind: 'back', item: it.key, client: true, coach: true, tone: 'care', vars: { name, from: load!, to, reps: it.hi + is.build } })
    return
  }
  if (below && (tooHard || amounts.some((a) => a < it.lo - 2))) {
    const to = prevLoad(it, load!)
    is.from = load; is.load = to; is.why = 'down'; is.raisedAt = null
    is.targets = Array(sets).fill(it.lo)
    moment({ date: s.date, session: s.id, kind: 'down', item: it.key, client: true, coach: true, tone: 'care', vars: { name, from: load!, to } })
    return
  }
  if (atTop) {
    const to = nextLoad(p, it, load!)
    const jump = (to - load!) / load!
    if (jump > p.bigJump && is.build < 2) {
      // Too big a jump for this kit: build reps first.
      is.build = 2; is.why = 'build'; is.targets = Array(sets).fill(it.hi + 1)
      return
    }
    if (mayRaise) {
      is.from = load; is.load = to; is.why = 'raise'; is.raisedAt = s.date; is.build = 0
      is.targets = Array(sets).fill(it.lo)
      moment({ date: s.date, session: s.id, kind: 'raise', item: it.key, client: true, coach: true, tone: 'win', vars: { name, from: load!, to } })
      return
    }
    is.why = 'top'; is.targets = Array(sets).fill(goal); is.from = null
    if (next) moment({ date: s.date, session: s.id, kind: 'top', item: it.key, client: true, coach: false, tone: 'win', vars: { name, week: p.weeks.find((w) => w.n > s.week && w.loads !== 'hold')?.n ?? 0 } })
    return
  }
  // Below the top: a rep more on sets that finished at the target, same load.
  is.why = tooHard ? 'same' : 'add'; is.from = null
  if (is.raisedAt && is.raisedAt !== s.date) is.raisedAt = null
  is.targets = amounts.map((a, i) => (tooHard || !rirOk(i) ? Math.max(it.lo, a) : Math.min(goal, Math.max(it.lo, a + 1))))
}

// The plan for one session ---------------------------------------------------------------------------------------------------------
export interface PlanOptions {
  /** Today's check-in, when known. */ check?: Check | null
  /** Estimated 1-rep maxes the client already has in their log, by library id or exercise name (lower case). */ known?: Record<string, number>
  /** The date of the session (for how recent an oxygen reading is). */ today?: string
}
export function planSession(p: CoachProgram, run: RunInput, st: RunState, week: number, dayN: number, opt: PlanOptions = {}): SessionPlan {
  const day = p.days.find((d) => d.n === dayN) ?? p.days[0]
  const rule = weekRule(p, week)
  const check = opt.check ?? null
  const deload = st.deload > 0
  const lighter = isPoor(check ?? undefined)
  const sore = isSore(check ?? undefined)
  const notes: string[] = []
  const beginner = !!run.flags.beginner
  // Supersets this week: which pairs are on.
  const pairs = [...new Set(day.items.map((i) => i.pair).filter(Boolean) as string[])]
  const pairOn = (pr: string) => {
    const id = pairId(day.n, pr)
    if (st.split.has(id)) return false
    if (st.joined.has(id)) return true
    return rule.supersets === 'all' || (rule.supersets === 'first' && pr === pairs[0])
  }
  const offered = (key: string) => st.extra === key && !!rule.extraSet && !st.extraOff && !deload && !lighter
  const items = day.items.map((it): PlanItem => {
    const is = st.items[it.key] ?? freshItem()
    const variation = run.choices[it.key] && it.alts?.includes(run.choices[it.key]) ? run.choices[it.key] : it.lib
    const fresh = is.times === 0 || (!!is.v && !!variation && is.v !== variation)
    const lib = is.sub && is.sub !== 'skip' ? is.sub : variation
    // How many sets.
    let n = typeof it.sets === 'number' ? it.sets : (week <= 2 || beginner || lighter || sore) ? it.sets[0] : it.sets[1]
    if (beginner && it.beginner?.sets) n = Math.min(n, it.beginner.sets)
    if ((deload || lighter) && day.kind === 'strength') n = n >= 3 ? n - 1 : n === 2 && deload && it.role !== 'compound' ? 1 : n
    if ((deload || lighter || sore) && day.kind === 'conditioning' && typeof it.sets !== 'number') n = it.sets[0]
    if ((deload || lighter || sore) && day.kind === 'conditioning' && it.beginner?.sets) n = Math.min(n, it.beginner.sets)
    const extra = offered(it.key)
    if (extra) n += 1
    const lo = beginner && it.beginner?.lo ? it.beginner.lo : it.lo
    const hi = beginner && it.beginner?.hi ? it.beginner.hi : it.hi
    const rir = rirFor(rule, it)
    // The load and the targets.
    let load: number | null = loaded(it) ? is.load : null
    let why: LoadWhy = fresh ? 'start' : is.why
    let from = fresh ? null : is.from
    let targets = fresh ? [] : is.targets
    if (fresh) {
      load = null
      const key = (variation ?? it.name).toLowerCase()
      const e1 = opt.known?.[key] ?? opt.known?.[it.name.toLowerCase()]
      const t0 = startTarget({ ...it, lo, hi }, rule)
      if (loaded(it) && e1 && it.measure === 'reps') {
        const step = kitStep(it.kit, e1 * 0.6)
        const kg = e1 / (1 + (t0 + rir[1]) / 30)
        load = step ? Math.max(step, Math.floor(kg / step) * step) : null
      }
      targets = Array(n).fill(t0)
    } else if ((why === 'raise' || why === 'build') && (deload || lighter || is.hold || (rule.n === 5 && p.code === 'aes6' && it.role === 'compound' && st.poor > 0))) {
      // Not today: the load stays where it was and the reps repeat.
      if (why === 'raise' && from != null) load = from
      why = 'held'; from = null
      targets = is.last.length ? is.last.map((a) => Math.max(lo, Math.min(hi, a))) : Array(n).fill(lo)
    }
    if (is.coachLoad != null) { load = is.coachLoad; why = 'coach'; from = null }
    // Every set gets a target: missing ones repeat the last, extras the top of the range.
    const sets: PlanSet[] = Array.from({ length: n }, (_, i) => {
      const tg = targets[i] ?? targets[targets.length - 1] ?? startTarget({ ...it, lo, hi }, rule)
      return { n: i + 1, target: Math.max(lo, Math.min(hi + (it.measure === 'reps' && !fresh ? is.build : 0), tg)), kg: load, rir }
    })
    if (extra && sets.length) sets[sets.length - 1].extra = true
    if (rule.partials && st.partials === it.key && !deload && !lighter && sets.length) sets[sets.length - 1].partial = true
    const skip = is.pain && !is.sub ? 'pain' : is.sub === 'skip' ? 'pain' : st.dropped.has(it.key) ? 'dropped' : (it.soreLegsOut && (check?.legs || sore)) ? 'legs' : null
    return {
      item: { ...it, lo, hi }, lib, sets, load, why, from, step: kitStep(it.kit, load ?? 10), rest: it.rest ?? null, first: fresh, skip,
      mayOmit: beginner ? it.beginner?.mayOmit : undefined, build: is.build,
    }
  })
  // Blocks: singles, and pairs as supersets or straight sets.
  const blocks: PlanBlock[] = []
  for (const pi of items) {
    const pr = pi.item.pair
    if (!pr) { blocks.push({ pair: null, mode: 'single', items: [pi], rounds: pi.sets.length, transition: 0 }); continue }
    const b = blocks.find((x) => x.pair === pr)
    if (b) { b.items.push(pi); b.rounds = Math.max(b.rounds, pi.sets.length); continue }
    blocks.push({ pair: pr, mode: pairOn(pr) ? 'superset' : 'straight', items: [pi], rounds: pi.sets.length, transition: p.code === 'aes6' ? 15 : 15 })
  }
  // Intervals.
  let hiit: SessionPlan['hiit'] = null
  if (day.hiit) {
    const cap = hiitMax(day, week, !!run.flags.hiitReady)
    let level = Math.min(st.hiit, cap)
    let reason: NonNullable<SessionPlan['hiit']>['reason'] = level < st.hiit ? 'week' : null
    const spo2Low = !!st.spo2 && st.spo2.value <= 94 && daysBetween(st.spo2.date, opt.today ?? st.spo2.date) <= 7
    if (day.gate === 'cardio' && !run.flags.cardioCleared) { level = 0; reason = 'cardio' }
    else if (spo2Low || (check?.spo2 != null && check.spo2 <= 94)) { level = 0; reason = 'spo2' }
    else if (deload) { level = 0; reason = 'deload' }
    else if (lighter) { level = 0; reason = 'lighter' }
    else if (day.gate === 'cardio' && (check?.legs || sore)) { level = 0; reason = 'legs' }
    hiit = { level: day.hiit.levels[level], index: level, reason }
  }
  if (deload) notes.push('deload')
  if (lighter && !deload) notes.push('lighter')
  return { week, day, rule, blocks, hiit, lighter, deload, locked: check?.symptoms ? 'symptoms' : null, notes }
}

/** A hint for the next set while finding a load (first time) or when a set went wrong. */
export function nextSetHint(pi: PlanItem, done: SetLog): { kg: number; dir: 'up' | 'down' } | null {
  if (!loaded(pi.item) || done.kg == null || done.reps == null) return null
  const kg = Number(done.kg), reps = Number(done.reps), rir = done.rir == null ? null : Number(done.rir)
  const [lo, hi] = pi.sets[0]?.rir ?? [2, 3]
  const step = kitStep(pi.item.kit, kg)
  if (!step) return null
  if (reps < pi.item.lo || (rir != null && rir < lo - 1)) return { kg: tidy(Math.max(0, kg - step)), dir: 'down' }
  if (pi.first && rir != null && rir > hi + 1 && reps >= (pi.sets[0]?.target ?? pi.item.lo)) return { kg: tidy(kg + step), dir: 'up' }
  return null
}

// The calendar: weeks, reviews, offers ---------------------------------------------------------------------------------------------
export interface CalendarMoment { key: string; kind: 'start' | 'week' | 'extra_offer' | 'partials_offer' | 'review_due' | 'finished' | 'missed'; week: number; client: boolean; coach: boolean; vars: Record<string, string | number> }
export function calendar(p: CoachProgram, run: RunInput, st: RunState, today: string, reviews: number[]): CalendarMoment[] {
  const out: CalendarMoment[] = []
  const week = weekOn(p, run.start, today)
  if (week === 0) return out
  out.push({ key: `start:${run.id}`, kind: 'start', week: 1, client: true, coach: false, vars: {} })
  if (week >= 2 && week <= p.weeks.length) out.push({ key: `week:${week}`, kind: 'week', week, client: true, coach: false, vars: { week, title: weekRule(p, week).title } })
  const rule = weekRule(p, Math.min(week, p.weeks.length))
  if (week <= p.weeks.length && rule.extraSet && !st.extra && !st.extraOff) {
    const options = allItems(p).filter((x) => x.item.extraSet).map((x) => x.item.key)
    if (options.length) out.push({ key: `extra_offer:${week >= 4 ? 4 : week}`, kind: 'extra_offer', week, client: true, coach: false, vars: { options: options.join(',') } })
  }
  if (week <= p.weeks.length && rule.partials && !st.partials && !st.partialsOff) {
    const options = allItems(p).filter((x) => x.item.partials).map((x) => x.item.key)
    if (options.length) out.push({ key: `partials_offer:${week}`, kind: 'partials_offer', week, client: true, coach: false, vars: { options: options.join(',') } })
  }
  // Reviews fall due at the end of their week (from its last day on).
  for (const w of p.weeks.filter((x) => x.review)) {
    const due = dateOf(run.start, w.n, 7)
    if (today >= due && !reviews.includes(w.n)) out.push({ key: `review_due:${w.n}`, kind: 'review_due', week: w.n, client: false, coach: true, vars: { week: w.n, end: w.review === 'end' ? 1 : 0 } })
  }
  if (week > p.weeks.length) out.push({ key: 'finished', kind: 'finished', week: p.weeks.length, client: true, coach: true, vars: {} })
  // Planned days missed in the last 7 days (before today).
  if (week <= p.weeks.length + 1) {
    let missed = 0
    for (let i = 1; i <= 7; i++) {
      const d = addDays(today, -i)
      if (d < run.start) break
      const w = weekOn(p, run.start, d), n = dayOn(run.start, d)
      const pd = p.days.find((x) => x.n === n)
      if (!pd || pd.kind === 'rest' || pd.optional || w > p.weeks.length) continue
      if (!run.sessions.some((s) => s.week === w && s.day === n && s.status !== 'skipped')) missed++
    }
    if (missed >= 2) out.push({ key: `missed:${today}`, kind: 'missed', week, client: false, coach: true, vars: { n: missed } })
  }
  return out
}

/** The planned days of a week, each with its date and whether it's done. */
export function weekDays(p: CoachProgram, run: RunInput, week: number) {
  return p.days.map((d) => {
    const date = dateOf(run.start, week, d.n)
    const s = run.sessions.find((x) => x.week === week && x.day === d.n)
    return { day: d, date, session: s ?? null }
  })
}

/** Suggested notes for the coach to send, for a moment, in the client's name. No "sorry": thanks instead. */
export function noteIdeas(m: Moment | CalendarMoment, first: string, p: CoachProgram): string[] {
  const v = m.vars as Record<string, string | number>
  switch (m.kind) {
    case 'raise': return [`Brilliant work on the ${String(v.name).toLowerCase()}, ${first}. ${v.to} kg next time, same clean reps.`, `${first}, you earned that step up. Keep every rep as smooth as today.`]
    case 'best': return [`New best on the ${String(v.name).toLowerCase()}, ${first}! That’s what steady work looks like.`]
    case 'reps': return [`${v.n} more reps than last time, ${first}. Small wins every session add up.`]
    case 'week_done': return [`Every session done in Week ${v.week}, ${first}. That consistency is what changes bodies. Proud of you.`, `Full week, ${first}! Rest well; Week ${Number(v.week) + 1} builds on this.`]
    case 'milestone': return [`${v.n} sessions done, ${first}. Look how far you’ve come.`]
    case 'deload': return [`Recovery week, ${first}. Lighter sets let your body catch up, then we push again.`, `Thank you for being honest in your check-ins, ${first}. We’re easing off for a few sessions so you come back stronger.`]
    case 'deload_end': return [`You’re recovered, ${first}. Back to building from your next session.`]
    case 'pain': return [`Thank you for flagging the pain, ${first}. We’ll swap that move for a pain-free one. Let’s talk before your next session.`]
    case 'back': return [`Good call going back to ${v.to} kg, ${first}. We’ll build the reps there and step up again when it’s smooth.`]
    case 'down': return [`${first}, we’ve set the ${String(v.name).toLowerCase()} a little lighter so every rep stays clean. Strength follows good reps.`]
    case 'hiit_up': return [`Your intervals move up to ${v.level}, ${first}. Hard but controlled, never all-out.`]
    case 'hiit_down': return [`We’ve eased the intervals back to ${v.level}, ${first}. Recovery first; we build again next week.`]
    case 'split': return [`Thanks for splitting that superset when it got messy, ${first}. Quality first, always.`]
    case 'over': return [`Great effort today, ${first}. Let’s keep sessions within ${v.cap} minutes; I’ve trimmed ${v.drop || 'the extras'} for next time.`]
    case 'missed': return [`Missed you this week, ${first}. One session today gets us right back on track. Which time suits you?`, `${first}, life gets busy. Let’s pick your next session together.`]
    case 'session': return [`Well done today, ${first}. See you next session.`]
    case 'lighter': return [`Thanks for telling me how you slept, ${first}. A lighter day today is the smart move.`]
    case 'review_due': return [`Week ${v.week} review, ${first}: thank you for your work so far. Here’s what we keep and what we change.`]
    case 'finished': return [`${p.weeks.length} weeks done, ${first}! Let’s look at your numbers and plan the next block together.`]
    default: return [`Keep going, ${first}. You’re doing great.`]
  }
}

export const programWeeks = (p: CoachProgram) => p.weeks.length
export const itemName = nameOf
