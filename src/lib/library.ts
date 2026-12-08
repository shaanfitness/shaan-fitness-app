import { useQuery } from '@tanstack/react-query'
import type { Equip, LibExercise } from '../data/exercises'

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
export type KitId = 'dumbbell' | 'barbell' | 'kettlebell' | 'band' | 'pullup_bar' | 'bench' | 'medicine_ball' | 'jump_rope' | 'foam_roller' | 'ab_wheel' | 'gym'
export const KIT: { id: KitId; tags: Equip[] }[] = [
  { id: 'dumbbell', tags: ['dumbbell'] }, { id: 'barbell', tags: ['barbell', 'ez_bar'] }, { id: 'kettlebell', tags: ['kettlebell'] },
  { id: 'band', tags: ['band'] }, { id: 'pullup_bar', tags: ['pullup_bar'] }, { id: 'bench', tags: ['bench', 'box'] },
  { id: 'medicine_ball', tags: ['medicine_ball'] }, { id: 'jump_rope', tags: ['jump_rope'] }, { id: 'foam_roller', tags: ['foam_roller'] },
  { id: 'ab_wheel', tags: ['ab_wheel'] },
  { id: 'gym', tags: ['cable', 'machine', 'treadmill', 'bike', 'rower', 'stepper', 'dip_bars', 'battle_ropes', 'sled'] },
]
export const KIT_PRESETS: Record<'none' | 'home' | 'gym', KitId[]> = {
  none: [], home: ['dumbbell', 'band', 'bench', 'jump_rope'], gym: KIT.map((k) => k.id),
}
const KEY = 'sf.kit'
export function savedKit(): KitId[] {
  try { const v = JSON.parse(localStorage.getItem(KEY) ?? 'null'); if (Array.isArray(v)) return v.filter((x) => KIT.some((k) => k.id === x)) } catch { /* private mode */ }
  return KIT_PRESETS.gym
}
export function saveKit(kit: KitId[]) { try { localStorage.setItem(KEY, JSON.stringify(kit)) } catch { /* private mode */ } }
export const kitTags = (kit: KitId[]) => new Set<Equip>(KIT.filter((k) => kit.includes(k.id)).flatMap((k) => k.tags))
export const canDo = (e: LibExercise, tags: Set<Equip>) => e.equip.every((t) => tags.has(t))

// Making workouts -------------------------------------------------------------------------------------------------------------
export type GoalCode = 'fat' | 'muscle' | 'strength' | 'endurance' | 'general'
export type LevelCode = 'Beginner' | 'Intermediate' | 'Advanced'
export const DOSE: Record<GoalCode, { sets: number; reps: number; rest: number; cardio: number }> = {
  fat: { sets: 3, reps: 12, rest: 60, cardio: 20 },
  muscle: { sets: 4, reps: 10, rest: 90, cardio: 0 },
  strength: { sets: 5, reps: 5, rest: 150, cardio: 0 },
  endurance: { sets: 3, reps: 15, rest: 45, cardio: 25 },
  general: { sets: 3, reps: 12, rest: 75, cardio: 10 },
}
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

type Split = 'full' | 'upper' | 'lower' | 'push' | 'pull' | 'legs'
const DAY: Record<Split, string[]> = {
  full: ['Quadriceps', 'Chest', 'Back', 'Hamstrings', 'Shoulder', 'Abs'],
  upper: ['Chest', 'Back', 'Shoulder', 'Chest', 'Back', 'Biceps', 'Triceps'],
  lower: ['Quadriceps', 'Hamstrings', 'Glutes', 'Quadriceps', 'Calves', 'Abs'],
  push: ['Chest', 'Chest', 'Shoulder', 'Shoulder', 'Triceps', 'Triceps'],
  pull: ['Back', 'Back', 'Back', 'Traps', 'Biceps', 'Biceps'],
  legs: ['Quadriceps', 'Quadriceps', 'Hamstrings', 'Glutes', 'Calves', 'Abs'],
}
export const splitFor = (days: number): Split[] =>
  days <= 3 ? Array(Math.max(days, 1)).fill('full') : days === 4 ? ['upper', 'lower', 'upper', 'lower']
    : days === 5 ? ['push', 'pull', 'legs', 'upper', 'lower'] : ['push', 'pull', 'legs', 'push', 'pull', 'legs']
export const spreadDays = (n: number): number[] =>
  ({ 1: [1], 2: [1, 4], 3: [1, 3, 5], 4: [1, 2, 4, 5], 5: [1, 2, 3, 4, 5], 6: [1, 2, 3, 4, 5, 6] } as Record<number, number[]>)[n] ?? [1, 2, 3, 4, 5, 6, 7]

/** A week's plan: the split for the days, an exercise for each muscle slot from what they have, sets and reps by goal. */
export function makeWeek(lib: LibExercise[], goal: GoalCode, level: LevelCode, days: number, tags: Set<Equip>, seed = Date.now()): PlanItem[] {
  const rand = rng(seed)
  const out: PlanItem[] = []
  const usedWeek = new Map<string, number>()
  splitFor(days).forEach((split, i) => {
    const day = i + 1
    const usedDay = new Set<string>()
    for (const part of DAY[split]) {
      const pool = poolFor(lib, part, tags, level, usedDay, rand)
      if (!pool.length) continue
      // Repeated days rotate through the choices.
      const k = usedWeek.get(part) ?? 0
      const e = pool[k % pool.length]
      usedWeek.set(part, k + 1)
      usedDay.add(e.id)
      out.push(planItem(e, day, goal, level))
    }
    if (DOSE[goal].cardio > 0) {
      const cardio = lib.filter((e) => (e.type === 'cardio' || e.type === 'hiit') && canDo(e, tags))
      if (cardio.length) out.push({ ...planItem(cardio[(i + Math.floor(rand() * cardio.length)) % cardio.length], day, goal, level), sets: 1, time: DOSE[goal].cardio, time_unit: 'mins', reps: null, rest_secs: null })
    }
  })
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
export interface SessionItem { ex: LibExercise; sets: number; reps: number | null; secs: number | null; rest: number; warm?: boolean }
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

/** About how long a workout takes, in minutes. */
export const sessionMinutes = (items: SessionItem[]) =>
  Math.max(1, Math.round(items.reduce((s, i) => s + i.sets * ((i.secs ?? 40) + i.rest), 0) / 60))
