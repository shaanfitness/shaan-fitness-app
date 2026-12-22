import { supabase } from '../lib/supabase'

export interface GrowthMove { kind: 'renew' | 'balance' | 'followup'; member_id: string; name: string; phone: string | null; country_code: string | null; amount: number; text: string }
export interface Growth {
  today: string; month: string; target: number; breakeven: number; collected: number; last_month_same_day: number; last_month_total: number; days_left: number
  can_come: Record<'renewals' | 'balances' | 'followups', { count: number; amount: number }>
  moves: GrowthMove[]
  coaching: { clients: { program: string; clients: number }[]; at_stake: { member_id: string; name: string; program: string; ends: string; amount: number }[] }
  seats: { program: string; name: string; time: string; label: string; capacity: number; taken: number; price: number | null }[]
  sources: { source: string; leads: number; joined: number; revenue: number }[]
  can_edit: boolean
}

const NEEDS = 'The Growth design comes with the database update (part 78). Paste the Database update SQL in Supabase.'
export async function dashboardGrowth(studioId: string) {
  const res = await supabase.rpc('dashboard_growth', { p_studio: studioId })
  if (res.error) throw new Error(/could not find the function|does not exist/i.test(res.error.message) ? NEEDS : res.error.message)
  return res.data as Growth
}
export async function setGrowthTarget(studioId: string, target: number, breakeven: number) {
  const res = await supabase.rpc('dashboard_growth_set', { p_studio: studioId, p_target: target, p_breakeven: breakeven })
  if (res.error) throw new Error(res.error.message)
  return res.data as { target: number; breakeven: number }
}
