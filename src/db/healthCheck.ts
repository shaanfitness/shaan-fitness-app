import { useQuery } from '@tanstack/react-query'
import { olderDb, supabase } from '../lib/supabase'
import { EMPTY_CHECK, type HealthCheck, type Risk, type Tier } from '../lib/health'
import type { Injury, Lab } from '../lib/coaching'

// The client's health check, their app level and the plans that give more, food notes, and the coach's plan reviews (part 51).
const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}

/** The member's health check; null when the database is older than part 51 (then nothing is asked). */
export async function myHealthCheck(): Promise<HealthCheck | null> {
  const res = await supabase.rpc('my_health_check')
  if (res.error) { if (olderDb(res.error.message)) return null; throw new Error(res.error.message) }
  if (!res.data) return null
  const d = res.data as Partial<HealthCheck>
  return { ...EMPTY_CHECK, ...d, height_cm: d.height_cm == null ? null : Number(d.height_cm), weight_kg: d.weight_kg == null ? null : Number(d.weight_kg) } as HealthCheck
}
export const useHealthCheck = (enabled = true) => useQuery({ queryKey: ['health-check'], queryFn: myHealthCheck, staleTime: 5 * 60_000, retry: false, enabled })

export interface HealthCheckInput {
  dob: string | null; gender: 'male' | 'female' | 'other' | null; height_cm: number | null; weight_kg: number | null; goal: string
  answers: Record<string, boolean | string>; conditions: string[]; injuries: Injury[]; medicines: string[]; labs: Record<string, Lab>
  habits: Record<string, string | number>; allergies: string[]; dislikes: string[]; likes: string[]; food_notes: string
}
export const saveHealthCheck = (p: HealthCheckInput) =>
  rpc<{ risk: Risk; red_flags: string[]; bmi: number | null; tier: Tier }>('my_health_check_save', { p })

export interface TierPlan { id: string; name: string; price: number | null; tenure: number | null; unit: string | null }
export interface AppTier { tier: Tier; premium: TierPlan[]; coaching: TierPlan[] }
/** The member's level; Basic (and no plans) when the database is older than part 51. */
export async function myAppTier(): Promise<AppTier> {
  const res = await supabase.rpc('my_app_tier')
  if (res.error) { if (olderDb(res.error.message)) return { tier: 'basic', premium: [], coaching: [] }; throw new Error(res.error.message) }
  return (res.data as AppTier | null) ?? { tier: 'basic', premium: [], coaching: [] }
}
export const useAppTier = (enabled = true) => useQuery({ queryKey: ['app-tier'], queryFn: myAppTier, staleTime: 5 * 60_000, enabled })

export const saveFoodPrefs = (p: Partial<{ allergies: string[]; dislikes: string[]; likes: string[]; food_notes: string }>) => rpc<null>('my_food_prefs_save', { p })

export const savePlanReview = (planId: string, kind: 'workout' | 'diet', review: unknown[]) =>
  rpc<null>('coach_plan_review_save', { p_plan: planId, p_kind: kind, p_review: review })
