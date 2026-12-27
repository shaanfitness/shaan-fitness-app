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

export interface PremiumTerm { code: string; label: string; days: number; price: number }
export interface CoachingTerm { code: string; label: string; days: number; price: number | null }
export interface CoachingProgram { code: string; name: string; format: string | null; summary: string | null; terms: CoachingTerm[] }
export interface AppTier {
  tier: Tier
  /** Until when they have App Premium (bought or given), or null. */
  premium_until: string | null
  premium: { enabled: boolean; pay: boolean; terms: PremiumTerm[]; currency?: string; region?: string }
  /** Signed up from the app (anywhere), not a gym client; and where they live (sets the Premium price). */
  app_only?: boolean
  country?: string
  /** The coaching plans on sale (Advanced, Elite, VIP …), each with its 4- and 12-week prices. */
  coaching: CoachingProgram[]
  /** Part 90: 'online' while they have online training and no studio plan running or booked; their app is the online one. */
  mode?: 'online' | 'studio'
}
const NO_TIER: AppTier = { tier: 'basic', premium_until: null, premium: { enabled: false, pay: false, terms: [] }, coaching: [] }
/** The member's level; Basic (and no plans) when the database is older than part 51. */
export async function myAppTier(): Promise<AppTier> {
  const res = await supabase.rpc('my_app_tier')
  if (res.error) { if (olderDb(res.error.message)) return NO_TIER; throw new Error(res.error.message) }
  const d = res.data as Partial<AppTier> | null
  if (!d) return NO_TIER
  // Before part 52 'premium' and 'coaching' were lists of gym plans: read those as "nothing on sale here".
  const prem = d.premium && !Array.isArray(d.premium) ? d.premium : NO_TIER.premium
  const coaching = Array.isArray(d.coaching) ? d.coaching.filter((c) => c && Array.isArray((c as CoachingProgram).terms)) : []
  return {
    tier: d.tier ?? 'basic', premium_until: d.premium_until ?? null, coaching, app_only: !!d.app_only, country: d.country ?? 'IN',
    mode: d.mode === 'online' ? 'online' : 'studio',
    premium: { enabled: !!prem.enabled, pay: !!prem.pay, terms: prem.terms ?? [], currency: prem.currency ?? 'INR', region: prem.region },
  }
}
export const useAppTier = (enabled = true) => useQuery({ queryKey: ['app-tier'], queryFn: myAppTier, staleTime: 5 * 60_000, enabled })
/** The client trains online (part 90): the app is built around their online coaching until they choose the studio. */
export const useTrainsOnline = (enabled = true) => useAppTier(enabled).data?.mode === 'online'

export const saveFoodPrefs = (p: Partial<{ allergies: string[]; dislikes: string[]; likes: string[]; food_notes: string }>) => rpc<null>('my_food_prefs_save', { p })

export const savePlanReview = (planId: string, kind: 'workout' | 'diet', review: unknown[]) =>
  rpc<null>('coach_plan_review_save', { p_plan: planId, p_kind: kind, p_review: review })

// App Premium (part 52) ------------------------------------------------------------------------------------------------
export interface PayStart { mode: 'pay'; token: string; key: string; order_id: string; amount: number; currency: string; name: string; description: string; prefill: { name: string; email: string; contact: string } }
/** No payment possible from their country yet (Razorpay's international payments off): a message instead. */
export interface PayUnavailable { mode: 'unavailable'; message: string }
export const premiumStart = (term: string) => rpc<PayStart | PayUnavailable>('premium_start', { p_term: term })
export const premiumConfirm = (p: { token: string; order_id: string; payment_id: string; signature: string }) => rpc<{ status: 'paid'; until: string }>('premium_confirm', { p })
export const premiumGrant = (memberId: string, term: string, method: 'cash' | 'upi' | 'card' | 'free', amount: number | null, note: string | null) =>
  rpc<{ starts: string; ends: string }>('premium_grant', { p_member: memberId, p_term: term, p_method: method, p_amount: amount, p_note: note })
export interface PremiumRow { id: string; member_id: string; name: string; code: string | null; label: string; amount: number; status: 'pending' | 'paid' | 'cancelled'; method: string | null; starts: string | null; ends: string | null; created_at: string; payment: string | null; error: string | null; by: string | null; currency?: string; country?: string | null }
/** A price tier: its countries (two-letter codes; * for every country not listed), currency, and monthly and yearly price. */
export interface PremiumRegion { code: string; name: string; currency: string; month: number; year: number; countries: string[] }
export interface PremiumAdmin {
  enabled: boolean; saved: boolean; terms: PremiumTerm[]; pay: boolean; active: number; rows: PremiumRow[]
  worldwide?: boolean; regions?: PremiumRegion[]; app_members?: number; app_members_week?: number; countries?: { country: string; members: number }[]
}
export const premiumAdmin = (studioId: string) => rpc<PremiumAdmin>('premium_admin', { p_studio: studioId })
export const premiumSettingsSave = (studioId: string, p: { enabled?: boolean; worldwide?: boolean; terms?: PremiumTerm[]; regions?: PremiumRegion[] }) => rpc<PremiumAdmin>('premium_settings_save', { p_studio: studioId, p })
export const memberPremium = (memberId: string) => rpc<{ until: string | null; tier: Tier; terms: PremiumTerm[] }>('member_premium', { p_member: memberId })
