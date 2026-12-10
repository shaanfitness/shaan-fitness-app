import { GOALS, type GoalCode } from './library'
import { AREAS, CONDITIONS, allConditions, bmiOf, labFlags, type Brief, type Injury, type Lab } from './coaching'
import { openGuard, type Guard } from './nutrition'

// The health check every client fills in the app (part 51), the app's three levels, and what the answers mean: risk, what
// the app recommends (Basic, Premium or a coaching plan), and which training styles wait for a coach. The same rules run
// in the database (my_health_check_save), so the client's screen and the coach's see the same risk.

export type Tier = 'basic' | 'premium' | 'coaching'
export type Risk = 'low' | 'moderate' | 'high'
export const TIER_RANK: Record<Tier, number> = { basic: 0, premium: 1, coaching: 2 }

/** The medical questions (the PAR-Q and a few more). Red ones need a doctor's OK before hard training. */
export const QUESTIONS: { id: string; red?: boolean; female?: boolean }[] = [
  { id: 'heart', red: true }, { id: 'chest_pain', red: true }, { id: 'faint', red: true }, { id: 'high_bp' }, { id: 'diabetes' },
  { id: 'asthma' }, { id: 'joint_pain' }, { id: 'surgery', red: true }, { id: 'doctor_limit', red: true }, { id: 'medication' },
  { id: 'pregnant', red: true, female: true }, { id: 'smoker' },
]
export const RED = new Set(QUESTIONS.filter((q) => q.red).map((q) => q.id))

/** Medicines that change what to eat or how to train, by kind (the client picks the kind, not the brand). */
export const MEDICINES = [
  'thyroxine', 'metformin', 'insulin', 'sugar_tablet', 'bp_tablet', 'statin', 'blood_thinner', 'diuretic', 'acid', 'iron', 'calcium', 'steroid',
  'antidepressant', 'painkiller', 'other',
] as const
export type Medicine = (typeof MEDICINES)[number]

/** Groups of the conditions list, for the client's screen. */
export const CONDITION_IDS = CONDITIONS.map((c) => c.id)
export const AREA_IDS = AREAS.map((a) => a.id)

export interface HealthCheck {
  checked_at: string | null; risk: Risk | null; tier: Tier
  conditions: string[]; injuries: Injury[]; medicines: string[]; allergies: string[]; dislikes: string[]; likes: string[]
  food_notes: string | null; labs: Record<string, Lab>; habits: Record<string, string | number | null>; answers: Record<string, boolean | string>
  assessment: Record<string, string | number | null>; dob: string | null; gender: 'male' | 'female' | 'other' | null; height_cm: number | null; weight_kg: number | null
}
export const EMPTY_CHECK: HealthCheck = {
  checked_at: null, risk: null, tier: 'basic', conditions: [], injuries: [], medicines: [], allergies: [], dislikes: [], likes: [], food_notes: null,
  labs: {}, habits: {}, answers: {}, assessment: {}, dob: null, gender: null, height_cm: null, weight_kg: null,
}
/** The health check as a coach's brief, for the shared rules. */
export const briefOf = (h: HealthCheck): Brief => ({
  assessment: h.assessment, injuries: h.injuries, conditions: h.conditions, labs: h.labs, habits: h.habits, notes: null,
  medicines: h.medicines, allergies: h.allergies, dislikes: h.dislikes, likes: h.likes, food_notes: h.food_notes, answers: h.answers, risk: h.risk, checked_at: h.checked_at,
})

const ageOf = (dob: string | null) => {
  if (!dob) return null
  const d = new Date(dob), now = new Date()
  let a = now.getFullYear() - d.getFullYear()
  if (now.getMonth() < d.getMonth() || (now.getMonth() === d.getMonth() && now.getDate() < d.getDate())) a--
  return a > 0 && a < 120 ? a : null
}
const HIGH_CONDITIONS = ['disc_herniation', 'osteoporosis', 'kidney', 'ankylosing_spondylitis', 'hernia', 'vertigo']

/** Risk from the answers, as the database works it out, and the reasons, in codes for the screen. */
export function riskOf(h: Pick<HealthCheck, 'answers' | 'conditions' | 'injuries' | 'medicines' | 'dob' | 'height_cm' | 'weight_kg'>): { risk: Risk; red: string[]; why: string[]; bmi: number | null; age: number | null } {
  const a = h.answers, red = [...RED].filter((k) => a[k] === true)
  for (const [c, k] of [['heart', 'heart'], ['recent_surgery', 'surgery'], ['pregnancy', 'pregnant']] as const) if (h.conditions.includes(c) && !red.includes(k)) red.push(k)
  const bmi = bmiOf(h.weight_kg, h.height_cm), age = ageOf(h.dob)
  const why: string[] = []
  for (const c of h.conditions) if (HIGH_CONDITIONS.includes(c)) why.push(`cond:${c}`)
  if (h.injuries.some((i) => i.severity === 'severe')) why.push('injury_severe')
  if (bmi != null && bmi >= 35) why.push('bmi_high'); if (bmi != null && bmi < 17) why.push('bmi_low')
  if (a.diabetes_type === 'type1') why.push('type1')
  if (red.length || why.length) return { risk: 'high', red, why, bmi, age }
  const mod: string[] = []
  if (h.conditions.length) mod.push('conditions')
  if (h.injuries.length) mod.push('injuries')
  if (h.medicines.filter((m) => m !== 'other').length) mod.push('medicines')
  if (bmi != null && bmi >= 30) mod.push('bmi_obese'); if (bmi != null && bmi < 18.5) mod.push('bmi_under')
  if (age != null && age >= 55) mod.push('age')
  if (a.high_bp === true) mod.push('high_bp'); if (a.diabetes === true) mod.push('diabetes'); if (a.joint_pain === true) mod.push('joint_pain')
  return { risk: mod.length ? 'moderate' : 'low', red, why: mod, bmi, age }
}

/** What the app recommends for this risk. */
export const recommend = (risk: Risk | null): Tier => (risk === 'high' ? 'coaching' : risk === 'moderate' ? 'premium' : 'basic')

/** Has the coach cleared a client with red flags for normal training since their last health check? */
export const cleared = (h: Pick<HealthCheck, 'assessment' | 'checked_at'>) => {
  const on = h.assessment?.cleared_on
  return typeof on === 'string' && !!h.checked_at && on >= h.checked_at.slice(0, 10)
}

// Training styles by level ---------------------------------------------------------------------------------------------------
/** The general goals of the free app; the others come with Premium or coaching. */
export const BASIC_GOALS = new Set<GoalCode>(['fat', 'recomp', 'toning', 'lowimpact', 'muscle', 'strength', 'endurance', 'general', 'mobility', 'core', 'ageing'])
/** Hard styles that wait for a coach when the body needs care. */
const HARD = new Set<GoalCode>(['hiit', 'crossfit', 'hyrox', 'olympic', 'powerlifting', 'boxing', 'athletic', 'hybrid', 'running', 'calisthenics', 'strength', 'kettlebell'])
const NEEDS_COACH = ['heart', 'pregnancy', 'recent_surgery', 'disc_herniation', 'sciatica', 'osteoporosis', 'hernia', 'vertigo', 'ankylosing_spondylitis', 'rheumatoid_arthritis']
/** Light styles only, until the coach clears them (a red flag in the health check). */
const LIGHT = new Set<GoalCode>(['lowimpact', 'mobility', 'ageing', 'general', 'core'])

export interface GoalLock { goal: GoalCode; why: 'premium' | 'coach' }
/** Which goals are locked for this client, and why: their level, or their health. */
export function lockedGoals(tier: Tier, h: HealthCheck | null, sex: 'male' | 'female' | 'other' = 'male'): Map<GoalCode, GoalLock['why']> {
  const out = new Map<GoalCode, GoalLock['why']>()
  if (tier === 'coaching') return out                       // the coach plans; their own maker is open
  const conds = h ? allConditions(briefOf(h), sex) : new Set<string>()
  const redNow = !!h && riskOf(h).red.length > 0 && !cleared(h)
  const careful = NEEDS_COACH.some((c) => conds.has(c)) || (h?.injuries ?? []).some((i) => i.severity === 'severe')
  for (const g of GOALS) {
    if (redNow && !LIGHT.has(g)) out.set(g, 'coach')
    else if (careful && HARD.has(g)) out.set(g, 'coach')
    else if (tier === 'basic' && !BASIC_GOALS.has(g)) out.set(g, 'premium')
  }
  return out
}

/** The goals a client chose in their health check ("Lose fat; Build muscle"), as workout goals; the first is the main one. */
export function goalsFromCheck(text: unknown, fallback: GoalCode = 'fat'): GoalCode[] {
  const map: [RegExp, GoalCode][] = [[/recomposition/i, 'recomp'], [/lose fat/i, 'fat'], [/build muscle/i, 'muscle'], [/gain weight/i, 'gain'], [/stronger/i, 'strength'],
    [/fitter/i, 'general'], [/move better|pain/i, 'mobility'], [/health condition/i, 'lowimpact'], [/sport/i, 'athletic']]
  const out: GoalCode[] = []
  for (const part of String(text ?? '').split(/\s*;\s*/)) { const hit = map.find(([re]) => re.test(part)); if (hit && !out.includes(hit[1])) out.push(hit[1]) }
  return out.length ? out.slice(0, 3) : [fallback]
}
/** The nearest open goal to a locked one. */
export function fallbackGoal(g: GoalCode, why: GoalLock['why'] | undefined): GoalCode {
  if (!why) return g
  if (why === 'coach') return 'lowimpact'
  const near: Partial<Record<GoalCode, GoalCode>> = { hiit: 'fat', bodybuilding: 'muscle', gain: 'muscle', glutes: 'muscle', powerlifting: 'strength', olympic: 'strength', running: 'endurance' }
  return near[g] ?? 'general'
}

/** The blood-report flags of a check, by id. */
export const flagIds = (h: HealthCheck, sex: 'male' | 'female' | 'other') => new Set(labFlags(h.labs, sex).map((f) => f.id))

// The food rules' view of a person ---------------------------------------------------------------------------------------------
type Sex = 'male' | 'female' | 'other'
/** The food guard from a coach's brief (their conditions, blood report, medicines, allergies, likes). */
export function guardFromBrief(b: Brief, sex: Sex, o: { weightKg?: number | null; age?: number | null; special?: Guard['special'] } = {}): Guard {
  return {
    sex, age: o.age ?? null, weightKg: o.weightKg ?? null, conditions: allConditions(b, sex), medicines: new Set(b.medicines ?? []),
    labs: new Set(labFlags(b.labs, sex).map((f) => f.id)), allergies: b.allergies ?? [], dislikes: b.dislikes ?? [], likes: b.likes ?? [], special: o.special,
  }
}
/** The food guard from the client's own health check (or an open one when there is none). */
export function guardFrom(h: HealthCheck | null, o: { sex?: Sex; weightKg?: number | null; age?: number | null; special?: Guard['special'] } = {}): Guard {
  const sex = h?.gender ?? o.sex ?? 'other'
  if (!h) return { ...openGuard(sex), weightKg: o.weightKg ?? null, age: o.age ?? null, special: o.special }
  return guardFromBrief(briefOf(h), sex, { weightKg: h.weight_kg ?? o.weightKg, age: ageOf(h.dob) ?? o.age, special: o.special })
}
