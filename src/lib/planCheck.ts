import type { LibExercise } from '../data/exercises'
import { unsafe, workoutCare, type Injury } from './coaching'
import type { Finding, Level } from './nutrition'

// The plan check (part 51): before a coach sends a workout they made or changed, the app reads it against the client's
// brief and good programming, and lists what looks wrong (critical), risky (warning) or worth a thought (tip). The coach
// changes it (the app fixes what it can) or keeps it and says why; the answers are kept with the plan.

export interface CheckItem {
  day: number; exercise_name: string; library_key: string | null; body_part: string | null; exercise_type: string | null
  sets: number | null; reps: number | null; time: number | null; time_unit: 'secs' | 'mins' | 'hours'; rest_secs: number | null; rpe?: number | null; block?: string | null
}
export interface WorkoutCtx { lib: LibExercise[]; injuries: Injury[]; conditions: Set<string>; level: string; goal: string; age: number | null; risk: 'low' | 'moderate' | 'high' | null; cleared: boolean }

export const PUSH = new Set(['Chest', 'Shoulder', 'Triceps'])
const PULL = new Set(['Back', 'Biceps', 'Traps', 'Lower Back'])
const LEGS = new Set(['Quadriceps', 'Hamstrings', 'Glutes', 'Calves', 'Adductors'])
const minutes = (it: CheckItem) => {
  const t = it.time ?? 0, unit = it.time_unit === 'hours' ? 3600 : it.time_unit === 'mins' ? 60 : 1
  const work = it.time != null ? (it.sets ?? 1) * t * unit : (it.sets ?? 1) * (it.reps ?? 10) * 4
  return (work + Math.max(0, (it.sets ?? 1) - 1) * (it.rest_secs ?? 60)) / 60
}

export function checkWorkout(items: CheckItem[], c: WorkoutCtx): Finding[] {
  const out: Finding[] = []
  const add = (id: string, level: Level, text: string, rows?: number[], fix: Finding['fix'] = 'none') => {
    const had = out.find((f) => f.id === id)
    if (had) { had.rows = [...(had.rows ?? []), ...(rows ?? [])]; return }
    out.push({ id, level, text, rows, fix })
  }
  const care = workoutCare(c.conditions, c.injuries)
  const find = (it: CheckItem) => c.lib.find((e) => e.id === it.library_key) ?? c.lib.find((e) => e.name.toLowerCase() === it.exercise_name.toLowerCase())
  const warm = (it: CheckItem) => /warm|cool|stretch|mobility/i.test(it.block ?? '') || it.exercise_type === 'Stretching'
  // Each exercise.
  items.forEach((it, i) => {
    const e = find(it)
    const why = e ? unsafe(e, c.injuries, c.conditions) : null
    if (why) add(`unsafe:${it.day}:${it.exercise_name}`, 'critical', `${it.exercise_name} isn’t safe with ${why}.`, [i], 'swap')
    if (warm(it)) return
    if (care.maxRpe != null && it.rpe != null && it.rpe > care.maxRpe) add(`rpe:${it.day}:${it.exercise_name}`, 'warning', `${it.exercise_name}: effort ${it.rpe} of 10; keep to ${care.maxRpe} for this client.`, [i], 'swap')
    if (care.minReps != null && it.reps != null && it.reps < care.minReps) add(`reps:${it.day}:${it.exercise_name}`, 'warning', `${it.exercise_name}: ${it.reps} reps; ${care.minReps} or more for this client (lighter, no breath-holding).`, [i], 'swap')
    if (care.minRest != null && it.rest_secs != null && it.rest_secs < care.minRest && it.time_unit !== 'mins') add(`rest:${it.day}:${it.exercise_name}`, 'warning', `${it.exercise_name}: ${it.rest_secs} s rest; ${care.minRest} s or more for this client.`, [i], 'swap')
    if (it.reps == null && it.time == null) add(`dose:${it.day}:${it.exercise_name}`, 'warning', `${it.exercise_name}: no reps or time.`, [i])
    if ((it.sets ?? 0) > 8) add(`sets:${it.day}:${it.exercise_name}`, 'warning', `${it.exercise_name}: ${it.sets} sets is a lot for one exercise.`, [i])
    if (c.level === 'Beginner' && e && (e.anim.m === 'olympic' || e.level === 'advanced')) add(`level:${it.day}:${it.exercise_name}`, 'warning', `${it.exercise_name} is an advanced move for a beginner; teach it light first or pick an easier one.`, [i], 'swap')
    if (c.level === 'Beginner' && (it.rpe ?? 0) >= 9 && !(care.maxRpe != null && (it.rpe ?? 0) > care.maxRpe)) add(`rpe9:${it.day}:${it.exercise_name}`, 'warning', `${it.exercise_name}: effort ${it.rpe} for a beginner; 6–8 builds form safely.`, [i], 'swap')
    if (it.reps != null && it.reps <= 3 && (c.age ?? 0) >= 60) add(`heavy60:${it.day}:${it.exercise_name}`, 'warning', `${it.exercise_name}: ${it.reps} reps (very heavy) for a client of ${c.age}.`, [i], 'swap')
  })
  // Red flags not cleared.
  if (c.risk === 'high' && !c.cleared) add('clearance', 'warning', 'This client’s health check has red flags and you haven’t marked a doctor’s OK in their brief. Keep it light until then.')
  // Each day.
  const days = [...new Set(items.map((x) => x.day))].sort((a, b) => a - b)
  const noWarm: number[] = []
  for (const d of days) {
    const di = items.map((it, i) => ({ it, i })).filter((x) => x.it.day === d)
    const main = di.filter(({ it }) => !warm(it))
    const sets = main.reduce((a, { it }) => a + (it.sets ?? 1), 0)
    const mins = di.reduce((a, { it }) => a + minutes(it), 0)
    if (!di.some(({ it }) => /warm/i.test(it.block ?? '')) && main.length >= 3) noWarm.push(d)
    if (sets > 30) add(`daysets:${d}`, 'warning', `Day ${d}: ${sets} working sets; over 25–30 a session, quality drops.`)
    if (mins > 100) add(`daylong:${d}`, 'warning', `Day ${d}: about ${Math.round(mins)} minutes; most clients do better under 75.`)
    const names = main.map(({ it }) => it.exercise_name.toLowerCase())
    const dup = names.find((n, k) => names.indexOf(n) !== k)
    if (dup) add(`dup:${d}:${dup}`, 'tip', `Day ${d}: ${dup} is in twice.`)
  }
  if (noWarm.length) add('warmup', 'tip', `${noWarm.length === 1 ? 'Day' : 'Days'} ${noWarm.join(', ')}: no warm-up block. 5–10 minutes of easy cardio and mobility first.`)
  // The week.
  const parts = new Map<string, number>()
  for (const it of items) if (!warm(it) && it.body_part && it.exercise_type !== 'Cardio') parts.set(it.body_part, (parts.get(it.body_part) ?? 0) + (it.sets ?? 1))
  for (const [p, n] of parts) if (n > 25) add(`vol:${p}`, 'warning', `${p}: ${n} sets a week; above about 20–25, recovery suffers.`)
  const push = [...parts].filter(([p]) => PUSH.has(p)).reduce((a, [, n]) => a + n, 0)
  const pull = [...parts].filter(([p]) => PULL.has(p)).reduce((a, [, n]) => a + n, 0)
  if (push > 0 && pull > 0 && push > pull * 2) add('balance', 'warning', `Pushing ${push} sets against pulling ${pull}; about 1:1 keeps the shoulders healthy.`)
  if (push > 6 && pull === 0) add('nopull', 'warning', 'No pulling (rows, pulldowns) in the week; shoulders and posture need it.')
  const legs = [...parts].filter(([p]) => LEGS.has(p)).reduce((a, [, n]) => a + n, 0)
  if (legs === 0 && items.length > 6 && !/mobility|core|boxing|running/i.test(c.goal)) add('nolegs', 'tip', 'No leg work in the week.')
  if (/fat|loss|toning|endurance/i.test(c.goal) && !items.some((it) => it.exercise_type === 'Cardio' || (it.time_unit === 'mins' && (it.time ?? 0) >= 10)))
    add('nocardio', 'tip', `No cardio for a ${c.goal.toLowerCase()} goal; 20–30 minutes on most days helps.`)
  if (days.length >= 7) add('norest', 'warning', 'Training all 7 days; one rest day a week at least.')
  for (let k = 1; k < days.length; k++) {
    const a = items.filter((it) => it.day === days[k - 1] && !warm(it)), b = items.filter((it) => it.day === days[k] && !warm(it))
    const heavy = (xs: CheckItem[]) => new Set(xs.filter((it) => (it.reps ?? 99) <= 6 || (it.rpe ?? 0) >= 8).map((it) => it.body_part))
    const ha = heavy(a), same = [...heavy(b)].filter((p) => p && ha.has(p))
    if (days[k] - days[k - 1] === 1 && same.length) add(`backtoback:${days[k]}`, 'tip', `Days ${days[k - 1]} and ${days[k]}: heavy ${same.join(', ')} on back-to-back days; 48 hours between helps.`)
  }
  const rank = { critical: 0, warning: 1, tip: 2 }
  return out.sort((a, b) => rank[a.level] - rank[b.level])
}

/** The coach's answer to each point, kept with the plan. */
export interface Answer { id: string; level: Level; text: string; decision: 'changed' | 'kept'; reason?: string }
/** Are all critical and warning points answered (changed, or kept with a reason)? */
export const answeredAll = (fs: Finding[], ans: Map<string, Answer>) =>
  fs.filter((f) => f.level !== 'tip').every((f) => { const a = ans.get(f.id); return !!a && (a.decision === 'changed' || (a.reason ?? '').trim().length >= 3) })
