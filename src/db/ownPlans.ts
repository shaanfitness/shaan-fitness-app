import { supabase } from '../lib/supabase'
import type { GoalCode, PlanItem } from '../lib/library'
import type { DietProfile } from '../lib/diet'

// Clients' own workout and diet plans (made in the app), and their sets by muscle this week.

const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}

export type OwnWorkoutItem = PlanItem
export interface OwnWorkout { id?: string; name: string; goal: string; level: string; weekdays: number[]; items: OwnWorkoutItem[]; active?: boolean }
export interface OwnDietItem {
  /** 0 = every day; 1–7 = Monday to Sunday. */
  weekday?: number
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

// A diet made from you -------------------------------------------------------------------------------------------------------
type StoredProfile = Omit<DietProfile, 'sex' | 'heightCm' | 'weightKg' | 'targetKg'> & { target_kg: number | null; updated_at: string }
export interface DietStart {
  dob: string | null; gender: 'male' | 'female' | 'other' | null; weight: number | null; height: number | null
  profile: StoredProfile | null
  goals: { calories: number | null; protein_g: number | null; carbs_g: number | null; fats_g: number | null; fibre_g: number | null; water_ml: number | null } | null
}
/** What the diet maker starts from: their details as the gym has them, their saved answers and targets. */
export const myDietStart = () => rpc<DietStart | null>('my_diet_profile')
/** Save their details and targets (a new height or weight is also today's measurement). */
export const saveDietProfile = (p: DietProfile, t: { calories: number; protein: number; carbs: number; fats: number; fibre: number; waterMl: number }) =>
  rpc<void>('my_diet_profile_save', { p: {
    age: p.age, gender: p.sex, height: p.heightCm, weight: p.weightKg, target_kg: p.targetKg ?? null, activity: p.activity, goal: p.goal, pace: p.pace,
    eats: p.eats, style: p.style, avoid: p.avoid, cuisines: p.cuisines, meals: p.meals, fasting: p.fasting, special: p.special,
    targets: { calories: t.calories, protein: t.protein, carbs: t.carbs, fats: t.fats, fibre: t.fibre, water_ml: t.waterMl },
  } })
/** A workout done on their own (Train now). */
export const saveMySession = (p: { title: string; focus: string; goal: string; equipment: string[]; minutes: number; items: { key: string; name: string; part: string; sets: number; reps: number | null; secs: number | null; kg?: number | null; warm?: boolean; log?: { kg: number | null; reps: number | null; secs: number | null }[] }[] }) =>
  rpc<string>('my_session_save', { p })
/** Follow one of their plans again: their own, or their coach's last one (one plan at a time). */
export const followPlan = (kind: 'workout' | 'diet', planId: string) => rpc<void>('my_plan_follow', { p_kind: kind, p_plan: planId })

// Goals ------------------------------------------------------------------------------------------------------------------
export type { GoalCode, LevelCode } from '../lib/library'
/** What is stored on the plan (the gym's goal names). */
export const GOAL_NAME: Record<GoalCode, string> = {
  fat: 'Fat Loss', muscle: 'Muscle Gain', strength: 'Strength', endurance: 'Endurance', general: 'General Fitness',
}
export const goalCode = (name: string | null | undefined): GoalCode =>
  (Object.entries(GOAL_NAME).find(([, v]) => v.toLowerCase() === (name ?? '').toLowerCase())?.[0] as GoalCode) ?? 'general'

// The diet builder ---------------------------------------------------------------------------------------------------------
export const MEAL_TIME: Record<string, string> = {
  'Early Morning': '06:00', Breakfast: '08:00', 'Mid Morning': '11:00', Lunch: '13:30', 'Evening Snack': '17:00', Dinner: '20:30', 'Bed Time': '22:00',
}
export const r1 = (n: number) => Math.round(n * 10) / 10
