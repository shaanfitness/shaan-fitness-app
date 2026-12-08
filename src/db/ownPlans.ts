import { supabase } from '../lib/supabase'
import type { Exercise, TimeUnit } from './training'

// Clients' own workout and diet plans (made in the app), and their sets by muscle this week.

const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}

export interface OwnWorkoutItem {
  day: number; exercise_id: string | null; exercise_name: string; exercise_type: string | null; body_part: string | null
  sets: number | null; reps: number | null; time: number | null; time_unit: TimeUnit; weight_kg: number | null; rest_secs: number | null; notes?: string | null
}
export interface OwnWorkout { id?: string; name: string; goal: string; level: string; weekdays: number[]; items: OwnWorkoutItem[]; active?: boolean }
export interface OwnDietItem {
  meal: string; meal_time: string | null; food_id: string | null; item_name: string; quantity: number | null; unit: string | null
  calories: number; protein: number; fats: number; carbs: number; fibre: number
}
export interface OwnDiet { id?: string; name: string; goal: string; calories_target: number | null; items: OwnDietItem[]; active?: boolean }
/** The last plan their coach gave them, to go back to. */
export interface CoachPlan { plan_id: string; name: string; active: boolean }
export interface OwnPlans { workout: OwnWorkout | null; diet: OwnDiet | null; coach_workout: CoachPlan | null; coach_diet: CoachPlan | null }
export interface MuscleSets { part: string; sets: number }

export const myOwnPlans = () => rpc<OwnPlans | null>('my_own_plans')
export const saveMyWorkout = (p: OwnWorkout) => rpc<string>('my_workout_save', { p })
export const saveMyDiet = (p: OwnDiet) => rpc<string>('my_diet_save', { p })
export const myMuscleWeek = () => rpc<MuscleSets[]>('my_muscle_week')
/** Follow one of their plans again: their own, or their coach's last one (one plan at a time). */
export const followPlan = (kind: 'workout' | 'diet', planId: string) => rpc<void>('my_plan_follow', { p_kind: kind, p_plan: planId })

// The plan maker -----------------------------------------------------------------------------------------------------------
export type GoalCode = 'fat' | 'muscle' | 'strength' | 'endurance' | 'general'
/** What is stored on the plan (the gym's goal names). */
export const GOAL_NAME: Record<GoalCode, string> = {
  fat: 'Fat Loss', muscle: 'Muscle Gain', strength: 'Strength', endurance: 'Endurance', general: 'General Fitness',
}
export const goalCode = (name: string | null | undefined): GoalCode =>
  (Object.entries(GOAL_NAME).find(([, v]) => v.toLowerCase() === (name ?? '').toLowerCase())?.[0] as GoalCode) ?? 'general'
export type LevelCode = 'Beginner' | 'Intermediate' | 'Advanced'

/** Sets, reps, rest and cardio minutes for each goal. */
export const DOSE: Record<GoalCode, { sets: number; reps: number; rest: number; cardio: number }> = {
  fat: { sets: 3, reps: 12, rest: 60, cardio: 20 },
  muscle: { sets: 4, reps: 10, rest: 90, cardio: 0 },
  strength: { sets: 5, reps: 5, rest: 150, cardio: 0 },
  endurance: { sets: 3, reps: 15, rest: 45, cardio: 25 },
  general: { sets: 3, reps: 12, rest: 75, cardio: 10 },
}

type Split = 'full' | 'upper' | 'lower' | 'push' | 'pull' | 'legs'
const DAY: Record<Split, string[]> = {
  full: ['Chest', 'Back', 'Quadriceps', 'Shoulder', 'Hamstrings', 'Abs'],
  upper: ['Chest', 'Back', 'Shoulder', 'Chest', 'Back', 'Biceps', 'Triceps'],
  lower: ['Quadriceps', 'Hamstrings', 'Glutes', 'Quadriceps', 'Calves', 'Abs'],
  push: ['Chest', 'Chest', 'Shoulder', 'Shoulder', 'Triceps', 'Triceps'],
  pull: ['Back', 'Back', 'Back', 'Traps', 'Biceps', 'Biceps'],
  legs: ['Quadriceps', 'Quadriceps', 'Hamstrings', 'Glutes', 'Calves', 'Abs'],
}
export const splitFor = (days: number): Split[] =>
  days <= 3 ? Array(Math.max(days, 1)).fill('full') : days === 4 ? ['upper', 'lower', 'upper', 'lower']
    : days === 5 ? ['push', 'pull', 'legs', 'upper', 'lower'] : ['push', 'pull', 'legs', 'push', 'pull', 'legs']
/** Training days spread over the week (as the gym does it): 3 → Mon, Wed, Fri; 4 → Mon, Tue, Thu, Fri … */
export const spreadDays = (n: number): number[] =>
  ({ 1: [1], 2: [1, 4], 3: [1, 3, 5], 4: [1, 2, 4, 5], 5: [1, 2, 3, 4, 5], 6: [1, 2, 3, 4, 5, 6] } as Record<number, number[]>)[n] ?? [1, 2, 3, 4, 5, 6, 7]

const FALLBACK: Record<string, string[]> = {
  Quadriceps: ['Full Legs'], Hamstrings: ['Full Legs'], Glutes: ['Full Legs'], Calves: ['Full Legs'], Traps: ['Shoulder', 'Back'],
  'Lower Back': ['Back'], Forearms: ['Biceps'],
}
const SKIP_TYPES = new Set(['Stretching', 'Yoga', 'Meditation & Relaxation'])

/** Strength exercises for a muscle (the library's body part), the gym's own first. */
export function poolFor(library: Exercise[], part: string) {
  const ok = (e: Exercise) => e.active !== false && !SKIP_TYPES.has(e.exercise_type) && (part === 'Cardio' || e.exercise_type !== 'Cardio')
  for (const p of [part, ...(FALLBACK[part] ?? [])]) {
    const list = library.filter((e) => e.body_part === p && ok(e)).sort((a, b) => Number(!!b.studio_id) - Number(!!a.studio_id) || a.name.localeCompare(b.name))
    if (list.length) return list
  }
  return []
}

export function exerciseItem(e: Exercise, day: number, goal: GoalCode, level: LevelCode): OwnWorkoutItem {
  const d = DOSE[goal]
  const cardio = e.body_part === 'Cardio' || e.exercise_type === 'Cardio'
  const sets = Math.min(6, Math.max(2, d.sets + (level === 'Beginner' ? -1 : level === 'Advanced' ? 1 : 0)))
  return {
    day, exercise_id: e.id, exercise_name: e.name, exercise_type: e.exercise_type, body_part: e.body_part,
    sets: cardio ? 1 : sets, reps: cardio ? null : d.reps, time: cardio ? Math.max(d.cardio, 10) : null, time_unit: cardio ? 'mins' : 'secs',
    weight_kg: null, rest_secs: cardio ? null : d.rest,
  }
}

/** A full week from the goal, level and days: the split, an exercise for each muscle slot, sets and reps by goal. */
export function makeWorkout(library: Exercise[], goal: GoalCode, level: LevelCode, days: number): OwnWorkoutItem[] {
  const used = new Map<string, number>()
  const out: OwnWorkoutItem[] = []
  splitFor(days).forEach((split, i) => {
    const day = i + 1
    const taken = new Set<string>()
    for (const part of DAY[split]) {
      const pool = poolFor(library, part).filter((e) => !taken.has(e.id))
      if (!pool.length) continue
      const k = used.get(part) ?? 0
      const e = pool[k % pool.length]
      used.set(part, k + 1)
      taken.add(e.id)
      out.push(exerciseItem(e, day, goal, level))
    }
    if (DOSE[goal].cardio > 0) {
      const pool = poolFor(library, 'Cardio')
      if (pool.length) out.push(exerciseItem(pool[i % pool.length], day, goal, level))
    }
  })
  return out
}

/** Sets planned in a week by muscle (each plan day once a week). */
export function plannedSets(items: { body_part: string | null; sets: number | null; exercise_type?: string | null }[]) {
  const by = new Map<string, number>()
  for (const i of items) {
    if (!i.body_part || i.body_part === 'Cardio' || i.exercise_type === 'Cardio') continue
    by.set(i.body_part, (by.get(i.body_part) ?? 0) + (i.sets ?? 1))
  }
  return by
}

// The diet builder ---------------------------------------------------------------------------------------------------------
export const MEAL_TIME: Record<string, string> = {
  'Early Morning': '06:00', Breakfast: '08:00', 'Mid Morning': '11:00', Lunch: '13:30', 'Evening Snack': '17:00', Dinner: '20:30', 'Bed Time': '22:00',
}
export const r1 = (n: number) => Math.round(n * 10) / 10
