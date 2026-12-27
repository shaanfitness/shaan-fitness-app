import { supabase } from '../lib/supabase'
import type { PayStart } from './healthCheck'

// Online training (part 84): packages the gym sells to clients anywhere, the clients, and their weekly check-ins.
const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}

export interface OnlinePackage {
  id: string; studio_id: string; name: string; summary: string | null; weeks: number; includes: string[]; calls_per_month: number
  checkin_days: number; prices: Record<string, number>; active: boolean; sort: number
}
export interface OnlineCheckin {
  id: string; online_client_id: string; member_id: string; week_no: number; checked_on: string
  weight: number | null; waist: number | null; sleep_hours: number | null; energy: number | null; workouts_done: number | null; diet_score: number | null
  wins: string | null; struggles: string | null; question: string | null; coach_reply: string | null; replied_at: string | null; created_at: string
  name?: string; package?: string
}
export type OnlineStatus = 'pending' | 'requested' | 'active' | 'paused' | 'ended' | 'cancelled'
export interface OnlineClient {
  id: string; member_id: string; name: string; phone: string | null; code: string | null; country: string | null; package: string; weeks: number
  status: OnlineStatus; start_date: string | null; end_date: string | null; amount: number | null; currency: string; method: string | null
  coach_id: string | null; coach: string | null; call_link: string | null; checkin_weekday: number | null; notes: string | null; created_at: string
  last_checkin: string | null; open: number; due: boolean
  /** Part 90: its bill in billing (null for online training started before then, until the desk makes it). */
  subscription_id?: string | null; invoice_no?: string | null
}
export interface OnlineBoard { clients: OnlineClient[]; checkins: OnlineCheckin[]; coaches: { id: string; name: string }[] }

export const onlineBoard = (studioId: string) => rpc<OnlineBoard>('online_board', { p_studio: studioId })

export async function onlinePackages(studioId: string) {
  const r = await supabase.from('online_packages').select('*').eq('studio_id', studioId).order('sort').order('weeks')
  if (r.error) throw new Error(r.error.message)
  return (r.data ?? []) as OnlinePackage[]
}
export async function savePackage(studioId: string, p: Partial<OnlinePackage> & { name: string; weeks: number }) {
  const row = { studio_id: studioId, name: p.name, summary: p.summary ?? null, weeks: p.weeks, includes: p.includes ?? [], calls_per_month: p.calls_per_month ?? 0,
    prices: p.prices ?? {}, active: p.active ?? true, sort: p.sort ?? 0, updated_at: new Date().toISOString() }
  const r = p.id ? await supabase.from('online_packages').update(row).eq('id', p.id) : await supabase.from('online_packages').insert(row)
  if (r.error) throw new Error(r.error.message)
}

export interface EnrolInput { member_id: string; package_id: string; method: string; amount: number | null; currency: string; coach_id: string | null; start_date: string; call_link: string; notes: string }
export const onlineEnrol = (p: EnrolInput) => rpc<string>('online_enrol', { p })
/** Part 90: the bill for online training started before online plans were in billing. */
export const onlineMakeBill = (id: string) => rpc<string>('online_make_bill', { p_id: id })
export const onlineUpdate = (id: string, p: Record<string, unknown>) => rpc<void>('online_update', { p_id: id, p })
export const onlineReply = (id: string, text: string) => rpc<void>('online_checkin_reply', { p_id: id, p_text: text })

/** The client's side: the packages with their price in the client's currency, and their own online training. */
export interface OfferPackage { id: string; name: string; summary: string | null; weeks: number; includes: string[]; calls_per_month: number; price: { currency: string; amount: number | null } | null }
export interface MyOnline {
  id: string; package: string; weeks: number; status: OnlineStatus; start_date: string | null; end_date: string | null; call_link: string | null
  checkin_weekday: number | null; week_no: number | null; coach: { name: string; photo: string | null } | null; checked_this_week: boolean; checkins: OnlineCheckin[]
}
export interface OnlineOffer { packages: OfferPackage[]; pay_ready: boolean; mine: MyOnline | null }
export const onlineOffer = () => rpc<OnlineOffer>('online_offer')
export const onlineStart = (packageId: string) => rpc<PayStart | { mode: 'request' }>('online_start', { p_package: packageId })
export const onlineConfirm = (p: { token: string; order_id: string; payment_id: string; signature: string }) => rpc<{ status: 'active' }>('online_confirm', { p })
export interface CheckinInput { weight: string; waist: string; sleep_hours: string; energy: string; workouts_done: string; diet_score: string; wins: string; struggles: string; question: string }
export const onlineCheckin = (p: CheckinInput) => rpc<string>('online_checkin_save', { p })

export const WEEKDAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday']
