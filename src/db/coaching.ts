import { olderDb, supabase } from '../lib/supabase'
import { EMPTY_BRIEF, type Brief } from '../lib/coaching'

// The coach studio (part 48): clients' briefs, plans for one client with an end date, and what the client sees.
const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) {
    if (olderDb(res.error.message)) throw new Error('The coach studio needs the latest database update (part 48).')
    throw new Error(res.error.message)
  }
  return res.data as T
}

export interface PlanState { name: string; ends: string | null; mine: boolean; coach: boolean }
export interface CoachClient { id: string; name: string; first: string; photo: string | null; phone: string | null; plan: string | null; workout: PlanState | null; diet: PlanState | null; brief: boolean; flags: number | null
  /** Their own health check (part 51): done, and its risk. */ checked?: boolean; risk?: 'low' | 'moderate' | 'high' | null }
export const coachClients = () => rpc<CoachClient[]>('coach_clients')

export async function clientBrief(memberId: string): Promise<Brief> {
  const r = await supabase.from('client_briefs').select('*').eq('member_id', memberId).maybeSingle()
  if (r.error) { if (olderDb(r.error.message)) return EMPTY_BRIEF; throw new Error(r.error.message) }
  return r.data ? { ...EMPTY_BRIEF, ...(r.data as Partial<Brief>) } as Brief : EMPTY_BRIEF
}
export const saveBrief = (memberId: string, b: Brief) =>
  rpc<Brief>('coach_brief_save', { p_member: memberId, p: { assessment: b.assessment, injuries: b.injuries, conditions: b.conditions, labs: b.labs, habits: b.habits, notes: b.notes } })

export interface CoachItem {
  day: number; exercise_name: string; library_key: string | null; body_part: string | null; exercise_type: string | null
  sets: number | null; reps: number | null; time: number | null; time_unit: 'secs' | 'mins' | 'hours'; weight_kg: number | null; rest_secs: number | null
  rpe: number | null; tempo: string | null; notes: string | null
  /** The part of the session: "Warm-up", "Strength", "Metcon · AMRAP 12 min" … */ block?: string | null
}
export const sendWorkout = (memberId: string, p: { name: string; goal: string; level: string; weekdays: number[]; start: string; ends: string; note: string; instructions: string; items: CoachItem[] }) =>
  rpc<string>('coach_workout_save', { p_member: memberId, p })
export interface CoachFood { weekday: number; meal: string; meal_time: string | null; food_id: string | null; item_name: string; quantity: number | null; unit: string | null; calories: number; protein: number; carbs: number; fats: number; fibre: number }
export const sendDiet = (memberId: string, p: { name: string; goal: string; calories: number; macros: { protein: number; carbs: number; fats: number; fibre: number; water_ml: number }; start: string; ends: string; note: string; instructions: string; items: CoachFood[] }) =>
  rpc<string>('coach_diet_save', { p_member: memberId, p })

export interface CoachPlan { plan_id: string; name: string; start: string; ends: string | null; note: string | null; instructions: string | null; coach: string | null; coach_photo: string | null; title: string; macros?: Record<string, number> | null; calories?: number | null }
export interface MyCoachPlans { workout: CoachPlan | null; diet: CoachPlan | null; ended: { kind: 'workout' | 'diet'; name: string; ended: string; coach: string | null }[] }
export async function myCoachPlans(): Promise<MyCoachPlans | null> {
  try { return await rpc<MyCoachPlans | null>('my_coach_plans') } catch { return null }
}
