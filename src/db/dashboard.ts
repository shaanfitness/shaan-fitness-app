import { supabase } from '../lib/supabase'
import { throwIf } from './studio'
import type { BatchSummaryRow, DashboardSummary, MemberOverview, SubscriptionOverview } from './types'

export async function dashboardSummary(studioId: string) {
  const res = await supabase.rpc('dashboard_summary', { p_studio: studioId })
  if (res.error) throw new Error(res.error.message)
  return res.data as DashboardSummary
}

export async function batchSummary(studioId: string, from: string, to: string) {
  return throwIf(await supabase.rpc('batch_attendance_summary', { p_studio: studioId, p_from: from, p_to: to })) as BatchSummaryRow[]
}

export async function expiredSubscriptions(studioId: string, today: string, limit = 8) {
  const since = new Date(Date.parse(today) - 30 * 86400_000).toISOString().slice(0, 10)
  // YDL "Expired": ended and not renewed
  return throwIf(await supabase.from('subscription_overview').select('*').eq('studio_id', studioId).eq('state', 'expired').eq('renewed', false)
    .in('kind', ['gym', 'pt']).gte('end_date', since).order('end_date', { ascending: false }).limit(limit)) as SubscriptionOverview[]
}

export async function upcomingRenewals(studioId: string, today: string, days: number, limit = 8) {
  const until = new Date(Date.parse(today) + days * 86400_000).toISOString().slice(0, 10)
  return throwIf(await supabase.from('subscription_overview').select('*').eq('studio_id', studioId).in('state', ['active', 'frozen']).eq('renewed', false)
    .in('kind', ['gym', 'pt']).gte('end_date', today).lte('end_date', until).order('end_date').limit(limit)) as SubscriptionOverview[]
}

export async function celebrations(studioId: string, today: string) {
  const md = today.slice(5)
  const [b, a] = await Promise.all([
    supabase.from('member_overview').select('id,full_name,country_code,phone,client_code,kind,date_of_birth').eq('studio_id', studioId).eq('active', true).eq('birthday_md', md).limit(30),
    supabase.from('member_overview').select('id,full_name,country_code,phone,client_code,kind,joined_on').eq('studio_id', studioId).eq('active', true).eq('kind', 'member').eq('anniversary_md', md).lt('joined_on', today).limit(30),
  ])
  if (b.error) throw new Error(b.error.message)
  if (a.error) throw new Error(a.error.message)
  return { birthdays: (b.data ?? []) as Partial<MemberOverview>[], anniversaries: (a.data ?? []) as Partial<MemberOverview>[] }
}

// Part 73: what the dashboard designs add (trends, month against last month, the enquiry-to-paid funnel, today's lists).
export interface DesignPerson { id: string; full_name: string; client_code: string | null; country_code: string | null; phone: string | null }
export interface DashboardDesignData {
  today: string
  days: { date: string; checkins: number; enquiries: number; collected: number }[]
  months: { month: string; collected: number; new_clients: number; renewals: number }[]
  compare: { collected: [number, number]; checkins: [number, number]; enquiries: [number, number]; new_clients: [number, number]; renewals: [number, number]; days: number }
  today_counts: { enquiries: number; receipts: number; collected: number; due: number; overdue: number; done: number; new_clients: number; appointments: number }
  funnel: { prospects: number; enquiries_month: number; trials: number; trials_month: number; paid_month: number; renewed_month: number }
  lists: {
    enquiries: (DesignPerson & { source_enquiry: string | null; convertibility: string | null; lead_status: string | null; on_day: string })[]
    receipts: { id: string; member_id: string; member_name: string; client_code: string | null; member_country_code: string | null; member_phone: string | null
      amount: number; mode: string | null; plan_name: string | null; receipt_no: string | null; receipt_date: string }[]
    prospects: (DesignPerson & { convertibility: string | null; source_enquiry: string | null; next_follow_up_at: string | null; on_day: string })[]
    trials: (DesignPerson & { plan_name: string | null; start_date: string; end_date: string })[]
    paid: (DesignPerson & { plan_name: string | null; invoice_date: string; total_amount: number })[]
    appointments: { id: string; title: string; start_time: string; end_time: string; status: string; member_id: string | null; full_name: string | null }[]
  }
}

export async function dashboardDesigns(studioId: string) {
  return throwIf(await supabase.rpc('dashboard_designs', { p_studio: studioId })) as DashboardDesignData
}
