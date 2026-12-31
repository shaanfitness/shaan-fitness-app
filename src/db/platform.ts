import { useQuery } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { useMe } from '../auth'

// The Control Room (part 95): Shaan Fitness as the provider of this software to other gyms, as YDL is to Shaan Fitness.
// A gym's subscription (plan, modules, end date, grace days) and the provider's console.

export type SubStatus = 'trial' | 'active' | 'lifetime' | 'suspended' | 'cancelled'
/** The state the app acts on: the set status, or grace/expired once the end date has passed. */
export type GymStatus = SubStatus | 'grace' | 'expired' | 'unmanaged'

export interface GymState {
  status: GymStatus
  set_status?: SubStatus
  locked: boolean
  ends_on?: string | null
  days_left?: number | null
  grace_days?: number
  grace_until?: string | null
  plan?: string | null
  plan_id?: string | null
  /** True: every module (no plan, or a lifetime gym). */
  all: boolean
  modules: string[] | null
  limits?: Limits
}
export interface Limits { staff?: number; members?: number; branches?: number }

export interface MySubscription extends GymState {
  owner?: boolean
  member?: boolean
  /** For a client: whether the gym's plan has the client app. */
  app_on?: boolean
  usage?: { staff: number; members: number }
  provider?: { name?: string; phone?: string | null; email?: string | null; upi_id?: string | null; bank_details?: string | null; renew_note?: string | null }
  platform_admin?: boolean
}

export interface PlatformPlan {
  id: string; name: string; description: string | null; price_month: number; price_year: number | null; currency: string
  modules: string[]; limits: Limits; trial_days: number; active: boolean; sort: number; gyms?: number
}
export interface GymSub {
  status: SubStatus; plan_id: string | null; started_on: string; ends_on: string | null; grace_days: number
  modules_on: string[]; modules_off: string[]; limits: Limits; notes: string | null
}
export interface Gym {
  id: string; name: string; branch: string | null; city: string | null; slug: string; created_at: string
  owner: { name: string; phone: string | null; email: string | null; login: boolean } | null
  state: GymState; sub: GymSub | null; members: number; staff: number
  last_payment: { amount: number; paid_on: string } | null; paid_total: number
}
export interface PlatformPayment {
  id: string; studio_id: string; gym: string; amount: number; currency: string; method: string; reference: string | null
  paid_on: string; months: number; note: string | null; created_at: string
}
export interface PlatformSettings {
  provider_name: string; support_phone: string | null; support_email: string | null; upi_id: string | null; bank_details: string | null; renew_note: string | null
}
export interface PlatformLog { at: string; action: string; gym: string | null; details: Record<string, unknown> | null }

async function rpc<T>(fn: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args ?? {})
  if (error) throw new Error(error.message)
  return data as T
}

export const platformMe = () => rpc<{ admin: boolean }>('platform_me')
export const mySubscription = (studioId: string) => rpc<MySubscription>('my_subscription', { p_studio: studioId })
export const crOverview = () => rpc<Gym[]>('cr_overview')
export const crPlans = () => rpc<PlatformPlan[]>('cr_plans')
export const crPlanSave = (p: Partial<PlatformPlan>) => rpc<PlatformPlan>('cr_plan_save', { p })
export const crSubscriptionSave = (p: Partial<GymSub> & { studio_id: string }) => rpc<GymState>('cr_subscription_save', { p })
export const crPaymentAdd = (p: { studio_id: string; amount: number; method?: string; reference?: string; paid_on?: string; months?: number; note?: string }) =>
  rpc<{ payment: PlatformPayment; state: GymState }>('cr_payment_add', { p })
export const crPayments = (studioId?: string) => rpc<PlatformPayment[]>('cr_payments', { p_studio: studioId ?? null })
export const crLogList = (studioId?: string) => rpc<PlatformLog[]>('cr_log_list', { p_studio: studioId ?? null })
export const crSettings = () => rpc<PlatformSettings>('cr_settings')
export const crSettingsSave = (p: Partial<PlatformSettings>) => rpc<PlatformSettings>('cr_settings_save', { p })
export interface NewGym {
  name: string; branch_name?: string; city?: string; state?: string; owner_first_name: string; owner_last_name?: string
  owner_phone?: string; owner_email?: string; password?: string; plan_id?: string; trial_days?: number; ends_on?: string; grace_days?: number; notes?: string
}
export const crStudioCreate = (p: NewGym) =>
  rpc<{ studio_id: string; slug: string; owner_id: string; login: string | null; mobile: string | null; state: GymState }>('cr_studio_create', { p })

/**
 * The signed-in person's gym subscription. Before the database has part 95 (or on any error) the gym counts as
 * unmanaged: every module on, nothing locked, so an older database never locks anyone out.
 */
export function useSubscription() {
  const me = useMe()
  const q = useQuery({
    queryKey: ['my-subscription', me.studioId, me.userId],
    enabled: !!me.studioId && !!me.userId,
    staleTime: 300_000,
    retry: false,
    queryFn: () => mySubscription(me.studioId),
  })
  const data: MySubscription | null = q.data ?? null
  return { sub: data, ready: !q.isLoading || !!q.error, error: q.error }
}

/** The Control Room is for the provider's team (platform_admins) only. */
export function usePlatformAdmin(enabled = true) {
  const me = useMe()
  const q = useQuery({ queryKey: ['platform-me', me.userId], enabled: enabled && !!me.userId, staleTime: 300_000, retry: false, queryFn: platformMe })
  return { admin: !!q.data?.admin, ready: !q.isLoading || !!q.error }
}

export const STATUS_LABEL: Record<GymStatus, string> = {
  trial: 'Trial', active: 'Active', lifetime: 'Lifetime', suspended: 'Suspended', cancelled: 'Cancelled',
  grace: 'Ended, in grace days', expired: 'Expired, locked', unmanaged: 'Not managed',
}
