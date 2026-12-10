import { useQuery } from '@tanstack/react-query'
import type { Equip, LibExercise } from '../data/exercises'
import { buildProgram, hasProgram, templateCount } from './programs'

// The exercise library (loaded on first use), finding an exercise by a plan's name for it, the equipment someone has,
// and the workouts made from it: a week's plan, or one session now.

let cache: LibExercise[] | null = null
export async function loadLibrary() {
  if (!cache) cache = (await import('../data/exercises')).EXERCISES
  return cache
}
export function useLibrary() {
  return useQuery({ queryKey: ['exercise-library'], queryFn: loadLibrary, staleTime: Infinity, gcTime: Infinity })
}

const norm = (s: string) => s.toLowerCase().replace(/\bdb\b/g, 'dumbbell').replace(/\bbb\b/g, 'barbell').replace(/[’']/g, '').replace(/[^a-z0-9]+/g, ' ').trim()
const index = new WeakMap<LibExercise[], Map<string, LibExercise>>()
/** The library's exercise for a plan item: by its library key, else by its name (or one of the gym's names for it). */
export function findExercise(lib: LibExercise[] | undefined, key?: string | null, name?: string | null): LibExercise | undefined {
  if (!lib) return undefined
  if (key) { const e = lib.find((x) => x.id === key); if (e) return e }
  if (!name) return undefined
  let m = index.get(lib)
  if (!m) {
    m = new Map()
    for (const e of lib) for (const n of [e.name, ...e.alias]) { const k = norm(n); if (!m.has(k)) m.set(k, e); const k2 = norm(n.replace(/\(.*?\)/g, '')); if (!m.has(k2)) m.set(k2, e) }
    index.set(lib, m)
  }
  return m.get(norm(name)) ?? m.get(norm(name.replace(/\(.*?\)/g, '')))
}

// What you have -------------------------------------------------------------------------------------------------------------
export type KitId = 'dumbbell' | 'barbell' | 'kettlebell' | 'sandbag' | 'medicine_ball' | 'band' | 'pullup_bar' | 'dip_bars' | 'rings' | 'bench' | 'box'
  | 'jump_rope' | 'ab_wheel' | 'cable' | 'machine' | 'treadmill' | 'bike' | 'air_bike' | 'rower' | 'skierg' | 'stepper' | 'sled' | 'battle_ropes'
  | 'run' | 'foam_roller'
export const KIT: { id: KitId; tags: Equip[] }[] = [
  { id: 'dumbbell', tags: ['dumbbell'] }, { id: 'barbell', tags: ['barbell', 'ez_bar'] }, { id: 'kettlebell', tags: ['kettlebell'] },
  { id: 'sandbag', tags: ['sandbag'] }, { id: 'medicine_ball', tags: ['medicine_ball'] },
  { id: 'band', tags: ['band'] }, { id: 'pullup_bar', tags: ['pullup_bar'] }, { id: 'dip_bars', tags: ['dip_bars'] }, { id: 'rings', tags: ['rings'] },
  { id: 'bench', tags: ['bench'] }, { id: 'box', tags: ['box'] }, { id: 'jump_rope', tags: ['jump_rope'] }, { id: 'ab_wheel', tags: ['ab_wheel'] },
  { id: 'cable', tags: ['cable'] }, { id: 'machine', tags: ['machine'] },
  { id: 'treadmill', tags: ['treadmill'] }, { id: 'bike', tags: ['bike'] }, { id: 'air_bike', tags: ['air_bike'] }, { id: 'rower', tags: ['rower'] },
  { id: 'skierg', tags: ['skierg'] }, { id: 'stepper', tags: ['stepper'] },
  { id: 'sled', tags: ['sled'] }, { id: 'battle_ropes', tags: ['battle_ropes'] }, { id: 'run', tags: ['run'] }, { id: 'foam_roller', tags: ['foam_roller'] },
]
/** The equipment list in groups, for pickers. */
export const KIT_GROUPS: { id: 'weights' | 'bodyweight' | 'machines' | 'cardio' | 'functional'; kit: KitId[] }[] = [
  { id: 'weights', kit: ['dumbbell', 'barbell', 'kettlebell', 'sandbag', 'medicine_ball'] },
  { id: 'bodyweight', kit: ['pullup_bar', 'dip_bars', 'rings', 'bench', 'box', 'band', 'jump_rope', 'ab_wheel', 'foam_roller'] },
  { id: 'machines', kit: ['cable', 'machine'] },
  { id: 'cardio', kit: ['treadmill', 'bike', 'air_bike', 'rower', 'skierg', 'stepper'] },
  { id: 'functional', kit: ['sled', 'battle_ropes', 'run'] },
]
export type KitPreset = 'none' | 'home' | 'gym' | 'box'
export const KIT_PRESETS: Record<KitPreset, KitId[]> = {
  none: ['run'],
  home: ['dumbbell', 'band', 'bench', 'jump_rope', 'run'],
  gym: KIT.map((k) => k.id),
  box: ['barbell', 'dumbbell', 'kettlebell', 'sandbag', 'medicine_ball', 'pullup_bar', 'rings', 'box', 'jump_rope', 'rower', 'air_bike', 'skierg', 'sled', 'run', 'band'],
}
const OLD_GYM: KitId[] = ['cable', 'machine', 'treadmill', 'bike', 'rower', 'stepper', 'dip_bars', 'battle_ropes', 'sled', 'box']
/** A kit list from storage or a gym's settings: known items only (the old "gym machines" item becomes its machines). */
export function cleanKit(v: unknown): KitId[] | null {
  if (!Array.isArray(v)) return null
  const out = new Set<KitId>()
  for (const x of v) {
    if (x === 'gym') OLD_GYM.forEach((k) => out.add(k))
    else if (KIT.some((k) => k.id === x)) out.add(x as KitId)
  }
  return [...out]
}
const KEY = 'sf.kit'
export function savedKit(fallback: KitId[] = KIT_PRESETS.gym): KitId[] {
  try { const v = cleanKit(JSON.parse(localStorage.getItem(KEY) ?? 'null')); if (v) return v } catch { /* private mode */ }
  return fallback
}
export function saveKit(kit: KitId[]) { try { localStorage.setItem(KEY, JSON.stringify(kit)) } catch { /* private mode */ } }
export const kitTags = (kit: KitId[]) => new Set<Equip>(KIT.filter((k) => kit.includes(k.id)).flatMap((k) => k.tags))
export const canDo = (e: LibExercise, tags: Set<Equip>) => e.equip.every((t) => tags.has(t))

// Making workouts -------------------------------------------------------------------------------------------------------------
export type GoalCode = 'fat' | 'recomp' | 'toning' | 'hiit' | 'lowimpact'
  | 'muscle' | 'bodybuilding' | 'gain' | 'glutes' | 'strength' | 'powerlifting' | 'olympic'
  | 'hybrid' | 'hyrox' | 'crossfit' | 'athletic' | 'endurance' | 'running' | 'boxing' | 'kettlebell' | 'calisthenics'
  | 'general' | 'mobility' | 'core' | 'ageing'
export type LevelCode = 'Beginner' | 'Intermediate' | 'Advanced'
/** Goals in groups, for pickers. */
export const GOAL_GROUPS: { id: 'lose' | 'build' | 'perform' | 'well'; goals: GoalCode[] }[] = [
  { id: 'lose', goals: ['fat', 'recomp', 'toning', 'hiit', 'lowimpact'] },
  { id: 'build', goals: ['muscle', 'bodybuilding', 'gain', 'glutes', 'strength', 'powerlifting', 'olympic'] },
  { id: 'perform', goals: ['hybrid', 'hyrox', 'crossfit', 'athletic', 'endurance', 'running', 'boxing', 'kettlebell', 'calisthenics'] },
  { id: 'well', goals: ['general', 'mobility', 'core', 'ageing'] },
]
export const GOALS: GoalCode[] = GOAL_GROUPS.flatMap((g) => g.goals)
/** The goal as stored on a plan (the gym's goal names). */
export const GOAL_NAME: Record<GoalCode, string> = {
  fat: 'Fat Loss', recomp: 'Body Recomposition', toning: 'Lean Toning', hiit: 'HIIT', lowimpact: 'Low Impact', muscle: 'Muscle Gain', bodybuilding: 'Bodybuilding', gain: 'Weight Gain',
  glutes: 'Glutes & Legs', strength: 'Strength', powerlifting: 'Powerlifting', olympic: 'Olympic Lifting', hybrid: 'Hybrid Training', hyrox: 'Hyrox',
  crossfit: 'CrossFit', athletic: 'Sports Performance', endurance: 'Endurance', running: 'Running', boxing: 'Boxing Conditioning', kettlebell: 'Kettlebell',
  calisthenics: 'Calisthenics', general: 'General Fitness', mobility: 'Mobility', core: 'Core & Posture', ageing: 'Active Ageing',
}
const GOAL_ALIAS: Record<string, GoalCode> = {
  'strength building': 'strength', 'stamina building': 'endurance', 'marathon training': 'running', 'over all fitness': 'general', 'overall fitness': 'general',
  'maintain weight': 'general', 'sports specific': 'athletic', 'body composition': 'recomp', recomposition: 'recomp', 'lose fat and build muscle': 'recomp', abs: 'core', 'crossfit workout': 'crossfit', 'cross fit': 'crossfit', 'hybrid': 'hybrid',
}
/** A stored goal name back to its code (the gym's older names too). Several goals are stored as "Fat Loss + Strength". */
export const goalCode = (name: string | null | undefined): GoalCode => goalCodes(name)[0]
export const goalCodes = (name: string | null | undefined): GoalCode[] => {
  const one = (x: string): GoalCode | null => {
    const n = x.trim().toLowerCase()
    return (Object.entries(GOAL_NAME).find(([, v]) => v.toLowerCase() === n)?.[0] as GoalCode) ?? GOAL_ALIAS[n] ?? null
  }
  const out = (name ?? '').split(/\s*\+\s*/).map(one).filter((g): g is GoalCode => !!g)
  return out.length ? [...new Set(out)].slice(0, 3) : ['general']
}
/** Several goals as stored on a plan. */
export const goalsName = (gs: GoalCode[]) => gs.map((g) => GOAL_NAME[g]).join(' + ')
export const DOSE: Record<GoalCode, { sets: number; reps: number; rest: number; cardio: number }> = {
  fat: { sets: 3, reps: 12, rest: 60, cardio: 20 }, recomp: { sets: 4, reps: 10, rest: 75, cardio: 15 }, toning: { sets: 3, reps: 15, rest: 45, cardio: 10 }, hiit: { sets: 4, reps: 12, rest: 20, cardio: 0 },
  lowimpact: { sets: 3, reps: 12, rest: 60, cardio: 20 }, muscle: { sets: 4, reps: 10, rest: 90, cardio: 0 }, bodybuilding: { sets: 4, reps: 12, rest: 75, cardio: 0 },
  gain: { sets: 4, reps: 8, rest: 120, cardio: 0 }, glutes: { sets: 4, reps: 12, rest: 75, cardio: 0 }, strength: { sets: 5, reps: 5, rest: 150, cardio: 0 },
  powerlifting: { sets: 5, reps: 5, rest: 180, cardio: 0 }, olympic: { sets: 6, reps: 2, rest: 120, cardio: 0 }, hybrid: { sets: 4, reps: 6, rest: 120, cardio: 25 },
  hyrox: { sets: 4, reps: 12, rest: 60, cardio: 30 }, crossfit: { sets: 5, reps: 9, rest: 60, cardio: 15 }, athletic: { sets: 4, reps: 5, rest: 90, cardio: 10 },
  endurance: { sets: 3, reps: 15, rest: 45, cardio: 25 }, running: { sets: 3, reps: 10, rest: 60, cardio: 30 }, boxing: { sets: 5, reps: 15, rest: 60, cardio: 15 },
  kettlebell: { sets: 5, reps: 8, rest: 75, cardio: 0 }, calisthenics: { sets: 4, reps: 8, rest: 90, cardio: 0 }, general: { sets: 3, reps: 12, rest: 75, cardio: 10 },
  mobility: { sets: 2, reps: 10, rest: 10, cardio: 0 }, core: { sets: 3, reps: 12, rest: 30, cardio: 0 }, ageing: { sets: 3, reps: 10, rest: 60, cardio: 15 },
}
export { hasProgram }
const LEVEL_RANK = { beginner: 0, intermediate: 1, advanced: 2 } as const
const STRENGTH_TYPES = new Set(['strength', 'bodyweight', 'machine', 'kettlebell', 'core', 'olympic'])
const FALLBACK: Record<string, string[]> = {
  Back: ['Lower Back'], Hamstrings: ['Glutes'], Glutes: ['Hamstrings', 'Quadriceps'], Biceps: ['Back'], Triceps: ['Chest'], Traps: ['Shoulder'],
  Calves: ['Quadriceps'], Shoulder: ['Chest'], 'Lower Back': ['Abs'], Adductors: ['Glutes'], Forearms: ['Biceps'],
}
/** A small random-number maker, so the same seed makes the same workout. */
function rng(seed: number) { let s = seed >>> 0 || 1; return () => { s = (s * 1664525 + 1013904223) >>> 0; return s / 4294967296 } }

/** Exercises for a body part that can be done with this equipment, at or below this level, best first. */
export function poolFor(lib: LibExercise[], part: string, tags: Set<Equip>, level: LevelCode, used: Set<string>, rand: () => number): LibExercise[] {
  const max = LEVEL_RANK[level.toLowerCase() as keyof typeof LEVEL_RANK] ?? 1
  for (const p of [part, ...(FALLBACK[part] ?? [])]) {
    const list = lib.filter((e) => e.part === p && STRENGTH_TYPES.has(e.type) && canDo(e, tags) && LEVEL_RANK[e.level] <= max && !used.has(e.id))
    if (list.length) {
      // Loaded moves first when there is equipment for them; a little shuffle so workouts differ.
      return list.map((e) => ({ e, w: (e.equip.length ? 1 : 0) + (LEVEL_RANK[e.level] === max ? 0.3 : 0) + rand() * 0.9 })).sort((a, b) => b.w - a.w).map((x) => x.e)
    }
  }
  return []
}
const typeName = (e: LibExercise) => (e.type === 'cardio' || e.type === 'hiit' || e.type === 'plyometric' ? 'Cardio'
  : e.type === 'stretch' || e.type === 'mobility' ? 'Stretching' : e.type === 'yoga' ? 'Yoga' : e.equip.length ? 'Weight Training' : 'Free Body')

export interface PlanItem {
  day: number; exercise_id: string | null; exercise_name: string; exercise_type: string | null; body_part: string | null
  sets: number | null; reps: number | null; time: number | null; time_unit: 'secs' | 'mins' | 'hours'; weight_kg: number | null; rest_secs: number | null
  library_key: string | null; notes?: string | null
  /** The part of the session it belongs to: "Warm-up", "Strength", "Metcon · AMRAP 12 min" … */ block?: string | null
}
export function planItem(e: LibExercise, day: number, goal: GoalCode, level: LevelCode): PlanItem {
  const d = DOSE[goal]
  const timed = !!e.dose.secs
  const cardio = e.type === 'cardio' && (e.dose.secs ?? 0) >= 300
  const sets = Math.min(6, Math.max(2, d.sets + (level === 'Beginner' ? -1 : level === 'Advanced' ? 1 : 0)))
  return {
    day, exercise_id: null, exercise_name: e.name, exercise_type: typeName(e), body_part: e.part, library_key: e.id,
    sets: cardio ? 1 : timed ? Math.max(2, sets - 1) : sets, reps: timed ? null : d.reps,
    time: cardio ? Math.max(d.cardio, 10) : timed ? e.dose.secs! : null, time_unit: cardio ? 'mins' : 'secs',
    weight_kg: null, rest_secs: cardio ? null : timed ? 30 : d.rest,
  }
}

type Split = 'full' | 'upper' | 'lower' | 'push' | 'pull' | 'legs' | 'chest' | 'back' | 'shoulders' | 'arms'
const DAY: Record<Split, string[]> = {
  full: ['Quadriceps', 'Chest', 'Back', 'Hamstrings', 'Shoulder', 'Abs'],
  upper: ['Chest', 'Back', 'Shoulder', 'Chest', 'Back', 'Biceps', 'Triceps'],
  lower: ['Quadriceps', 'Hamstrings', 'Glutes', 'Quadriceps', 'Calves', 'Abs'],
  push: ['Chest', 'Chest', 'Shoulder', 'Shoulder', 'Triceps', 'Triceps'],
  pull: ['Back', 'Back', 'Back', 'Traps', 'Biceps', 'Biceps'],
  legs: ['Quadriceps', 'Quadriceps', 'Hamstrings', 'Glutes', 'Calves', 'Abs'],
  chest: ['Chest', 'Chest', 'Chest', 'Chest', 'Triceps', 'Triceps'],
  back: ['Back', 'Back', 'Back', 'Back', 'Traps', 'Biceps', 'Biceps'],
  shoulders: ['Shoulder', 'Shoulder', 'Shoulder', 'Shoulder', 'Traps', 'Abs', 'Abs'],
  arms: ['Biceps', 'Biceps', 'Triceps', 'Triceps', 'Forearms', 'Calves'],
}
/** A bodybuilder's week: one or two muscle groups a day. */
const bbSplit = (days: number): Split[] =>
  days <= 2 ? ['upper', 'lower'] : days === 3 ? ['push', 'pull', 'legs'] : days === 4 ? ['chest', 'back', 'legs', 'shoulders']
    : days === 5 ? ['chest', 'back', 'legs', 'shoulders', 'arms'] : ['chest', 'back', 'legs', 'shoulders', 'arms', 'legs']
const JUMPY = (e: LibExercise) => e.type === 'plyometric' || /jump|burpee|skater|bound|hop|sprint|tuck/.test(e.id)
export const splitFor = (days: number): Split[] =>
  days <= 3 ? Array(Math.max(days, 1)).fill('full') : days === 4 ? ['upper', 'lower', 'upper', 'lower']
    : days === 5 ? ['push', 'pull', 'legs', 'upper', 'lower'] : ['push', 'pull', 'legs', 'push', 'pull', 'legs']
export const spreadDays = (n: number): number[] =>
  ({ 1: [1], 2: [1, 4], 3: [1, 3, 5], 4: [1, 2, 4, 5], 5: [1, 2, 3, 4, 5], 6: [1, 2, 3, 4, 5, 6] } as Record<number, number[]>)[n] ?? [1, 2, 3, 4, 5, 6, 7]

/** A week's plan. Styles with their own sessions (Hyrox, CrossFit …) come from their templates; the rest are a split for
 *  the days, an exercise for each muscle slot from what they have, sets and reps by goal, and cardio to finish. */
export function makeWeek(lib: LibExercise[], goal: GoalCode, level: LevelCode, days: number, tags: Set<Equip>, seed = Date.now()): PlanItem[] {
  const program = buildProgram({ lib, goal, level, days, tags, seed })
  if (program) return program
  const rand = rng(seed)
  const out: PlanItem[] = []
  const usedWeek = new Map<string, number>()
  // Low impact: no jumping; machines and controlled moves.
  const pool = goal === 'lowimpact' ? lib.filter((e) => !JUMPY(e) && e.type !== 'hiit') : lib
  const splits = goal === 'bodybuilding' ? bbSplit(days) : splitFor(days)
  splits.forEach((split, i) => {
    const day = i + 1
    const usedDay = new Set<string>()
    for (const part of DAY[split]) {
      const choices = poolFor(pool, part, tags, level, usedDay, rand)
      if (!choices.length) continue
      // Repeated days rotate through the choices.
      const k = usedWeek.get(part) ?? 0
      const e = choices[k % choices.length]
      usedWeek.set(part, k + 1)
      usedDay.add(e.id)
      out.push({ ...planItem(e, day, goal, level), block: 'Main', ...(goal === 'lowimpact' ? { notes: 'Slow and controlled: 3 s down, 1 s up' } : {}) })
    }
    if (DOSE[goal].cardio > 0) {
      const lowCardio = ['exercise-bike', 'stair-climber', 'rowing-machine', 'brisk-walk', 'treadmill-run']
      const cardio = goal === 'lowimpact'
        ? lowCardio.map((id) => lib.find((e) => e.id === id)).filter((e): e is LibExercise => !!e && canDo(e, tags))
        : lib.filter((e) => (e.type === 'cardio' || e.type === 'hiit') && canDo(e, tags) && e.id !== 'sprint' && e.id !== 'double-under')
      if (cardio.length) out.push({ ...planItem(cardio[(i + Math.floor(rand() * cardio.length)) % cardio.length], day, goal, level), sets: 1, time: DOSE[goal].cardio, time_unit: 'mins', reps: null, rest_secs: null, block: 'Cardio' })
    }
  })
  return out
}

/** Goals that add a short part to every day rather than days of their own. */
const ADD_ON = new Set<GoalCode>(['mobility', 'core'])
/** A week for several goals (up to three). The first is the main goal: the days are shared between the training goals
 *  in turn, starting with it (4 days for muscle + endurance: muscle, endurance, muscle, endurance); mobility and core add
 *  a short part to every day. */
export function makeWeekGoals(lib: LibExercise[], goals: GoalCode[], level: LevelCode, days: number, tags: Set<Equip>, seed = Date.now()): PlanItem[] {
  const gs = [...new Set(goals)].slice(0, 3)
  if (gs.length <= 1) return makeWeek(lib, gs[0] ?? 'general', level, days, tags, seed)
  const main = gs.filter((g) => !ADD_ON.has(g))
  const adds = gs.filter((g) => ADD_ON.has(g))
  let out: PlanItem[]
  if (main.length <= 1 || days < 2) out = makeWeek(lib, main[0] ?? adds[0] ?? 'general', level, days, tags, seed)
  else {
    const share = main.map(() => 0)
    for (let d = 0; d < days; d++) share[d % main.length]++
    const weeks = main.map((g, i) => makeWeek(lib, g, level, share[i], tags, seed + i * 7919))
    const next = main.map(() => 1)
    out = []
    for (let d = 0; d < days; d++) {
      const gi = d % main.length, local = next[gi]++
      for (const it of weeks[gi].filter((x) => x.day === local)) out.push({ ...it, day: d + 1, block: `${GOAL_NAME[main[gi]]} · ${it.block ?? 'Main'}`.slice(0, 80) })
    }
  }
  const rand = rng(seed + 31)
  for (const g of main.length ? adds : []) {
    for (let d = 1; d <= days; d++) {
      const used = new Set(out.filter((x) => x.day === d).map((x) => x.library_key ?? ''))
      const pool = g === 'core'
        ? [...poolFor(lib, 'Abs', tags, level, used, rand), ...poolFor(lib, 'Lower Back', tags, level, used, rand).slice(0, 2)]
        : lib.filter((e) => (e.type === 'stretch' || e.type === 'mobility') && canDo(e, tags)).sort(() => rand() - 0.5)
      // Never a move the day already has (the main goal's core work, or the other add-on).
      const pick: LibExercise[] = []
      for (const e of pool) { if (pick.length >= 3) break; if (!used.has(e.id)) { used.add(e.id); pick.push(e) } }
      for (const e of pick) out.push({ ...planItem(e, d, g, level), block: GOAL_NAME[g] })
    }
  }
  return out
}

/** Sets planned in a week by muscle (each plan day once a week). */
export function plannedSets(items: { body_part: string | null; sets: number | null; exercise_type?: string | null }[]) {
  const by = new Map<string, number>()
  for (const i of items) {
    if (!i.body_part || i.body_part === 'Cardio' || i.exercise_type === 'Cardio' || i.exercise_type === 'Stretching' || i.exercise_type === 'Yoga') continue
    by.set(i.body_part, (by.get(i.body_part) ?? 0) + (i.sets ?? 1))
  }
  return by
}

// One workout now ------------------------------------------------------------------------------------------------------------
export type Focus = 'full' | 'upper' | 'lower' | 'core' | 'hiit' | 'mobility'
export interface SessionItem { ex: LibExercise; sets: number; reps: number | null; secs: number | null; rest: number; warm?: boolean; block?: string; note?: string }
const FOCUS_SLOTS: Record<Focus, string[]> = {
  full: ['Quadriceps', 'Chest', 'Back', 'Glutes', 'Shoulder', 'Abs', 'Hamstrings', 'Biceps', 'Triceps'],
  upper: ['Chest', 'Back', 'Shoulder', 'Back', 'Chest', 'Biceps', 'Triceps', 'Shoulder', 'Traps'],
  lower: ['Quadriceps', 'Hamstrings', 'Glutes', 'Quadriceps', 'Calves', 'Abs', 'Glutes', 'Adductors', 'Hamstrings'],
  core: ['Abs', 'Abs', 'Lower Back', 'Abs', 'Abs', 'Lower Back', 'Abs', 'Abs', 'Abs'],
  hiit: [], mobility: [],
}
const WARM_IDS = ['arm-circles', 'leg-swings', 'cat-cow', 'worlds-greatest-stretch', 'jumping-jack', 'high-knees']

/** A workout for now: a short warm-up, then exercises for the focus that fit the time, from what they have. */
export function makeSession(lib: LibExercise[], o: { focus: Focus; minutes: number; goal: GoalCode; level: LevelCode; tags: Set<Equip>; seed?: number }): SessionItem[] {
  if (hasProgram(o.goal)) return programSession(lib, o)
  const rand = rng(o.seed ?? Date.now())
  const d = DOSE[o.goal]
  const sets = Math.min(5, Math.max(2, d.sets + (o.level === 'Beginner' ? -1 : o.level === 'Advanced' ? 1 : 0)))
  const out: SessionItem[] = []
  const pick = <T>(xs: T[]) => xs[Math.floor(rand() * xs.length)]
  if (o.focus !== 'mobility') {
    const warm = WARM_IDS.map((id) => lib.find((e) => e.id === id)).filter((e): e is LibExercise => !!e)
    const w1 = pick(warm), w2 = pick(warm.filter((e) => e !== w1))
    for (const e of [w1, w2]) out.push({ ex: e, sets: 1, reps: null, secs: 40, rest: 10, warm: true })
  }
  const max = LEVEL_RANK[o.level.toLowerCase() as keyof typeof LEVEL_RANK] ?? 1
  if (o.focus === 'hiit' || o.focus === 'mobility') {
    // Circuits: work for a time, short rests, round after round.
    const types = o.focus === 'hiit' ? new Set(['cardio', 'hiit', 'plyometric']) : new Set(['stretch', 'mobility', 'yoga'])
    const pool = lib.filter((e) => (types.has(e.type) || (o.focus === 'hiit' && e.id === 'mountain-climber')) && canDo(e, o.tags) && LEVEL_RANK[e.level] <= max && (e.dose.secs ?? 60) <= 120)
      .map((e) => ({ e, w: rand() })).sort((a, b) => a.w - b.w).map((x) => x.e)
    const n = Math.max(3, Math.min(pool.length, o.focus === 'hiit' ? Math.round(o.minutes / 6) + 2 : Math.round(o.minutes / 1.4)))
    const rounds = o.focus === 'hiit' ? Math.max(1, Math.round(o.minutes / (n * 1))) : 1
    for (const e of pool.slice(0, n)) out.push({ ex: e, sets: o.focus === 'hiit' ? Math.min(4, rounds) : 1, reps: null, secs: o.focus === 'hiit' ? 40 : (e.dose.secs ?? 40), rest: o.focus === 'hiit' ? 20 : 10 })
    return out
  }
  const count = Math.max(3, Math.min(9, Math.round((o.minutes - 4) / (sets * (d.rest + 45) / 60))))
  const used = new Set<string>()
  for (const part of FOCUS_SLOTS[o.focus].slice(0, count)) {
    const pool = poolFor(lib, part, o.tags, o.level, used, rand)
    const e = pool[0]
    if (!e) continue
    used.add(e.id)
    const timed = !!e.dose.secs
    out.push({ ex: e, sets, reps: timed ? null : d.reps, secs: timed ? e.dose.secs! : null, rest: timed ? 30 : d.rest })
  }
  if (d.cardio > 0 && o.minutes >= 30) {
    const c = lib.filter((e) => (e.type === 'cardio' || e.type === 'hiit') && canDo(e, o.tags) && (e.dose.secs ?? 0) <= 120)
    if (c.length) out.push({ ex: pick(c), sets: 3, reps: null, secs: 45, rest: 15 })
  }
  return out
}

/** One day of a style's templates (a different one each day, or on "make it again"), cut to the time they have. */
function programSession(lib: LibExercise[], o: { minutes: number; goal: GoalCode; level: LevelCode; tags: Set<Equip>; seed?: number }): SessionItem[] {
  const n = Math.max(1, templateCount(o.goal))
  const firstDay = (Math.floor(Date.now() / 86_400_000) + Math.floor((o.seed ?? 0) / 997)) % n
  const items = buildProgram({ lib, goal: o.goal, level: o.level, days: 1, tags: o.tags, seed: o.seed, firstDay }) ?? []
  let out: SessionItem[] = items.flatMap((i) => {
    const ex = lib.find((e) => e.id === i.library_key)
    if (!ex) return []
    const secs = i.time == null ? null : i.time_unit === 'mins' ? Number(i.time) * 60 : Number(i.time)
    return [{ ex, sets: i.sets ?? 1, reps: i.reps, secs, rest: i.rest_secs ?? 0, warm: i.block === 'Warm-up', block: i.block ?? undefined, note: i.notes ?? undefined }]
  })
  const minsOf = (xs: SessionItem[]) => xs.reduce((s, i) => s + i.sets * ((i.secs ?? 40) + i.rest), 0) / 60
  // A long run or ride is shortened to fit; then the last parts are dropped until it fits.
  const long = out.find((i) => i.sets === 1 && (i.secs ?? 0) >= 900)
  if (long && minsOf(out) > o.minutes) {
    const others = minsOf(out) - long.secs! / 60
    long.secs = Math.max(10, Math.floor(o.minutes - others)) * 60
  }
  while (out.length > 4 && minsOf(out) > o.minutes * 1.15) out = out.slice(0, -1)
  return out
}

/** About how long a workout takes, in minutes. */
export const sessionMinutes = (items: SessionItem[]) =>
  Math.max(1, Math.round(items.reduce((s, i) => s + i.sets * ((i.secs ?? 40) + i.rest), 0) / 60))
