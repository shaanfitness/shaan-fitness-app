import { supabase } from '../lib/supabase'

export interface RiskReason { code: 'away' | 'never' | 'slowing' | 'ending'; level: number; text: string }
export interface RiskRow {
  id: string; level: 1 | 2 | 3; reasons: RiskReason[]; first_at: string; last_visit: string | null; plan_end: string | null
  handled_at: string | null; handled_note: string | null; handled_by: string | null; snooze_until: string | null; snoozed: boolean
  member: { id: string; name: string; first: string | null; phone: string | null; country_code: string | null; code: string | null; photo: string | null }
  trainer: string | null; plan: string | null; time: string | null
}
export interface RiskList {
  today: string; desk: boolean; checked: string | null; open: RiskRow[]
  wins: { id: string; how: 'came back' | 'renewed'; at: string; name: string; member_id: string }[]; lost: number
}

const NEEDS = 'Clients at risk come with the database update (part 77). Paste the Database update SQL in Supabase.'
async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(/could not find the function|does not exist/i.test(res.error.message) ? NEEDS : res.error.message)
  return res.data as T
}
export const atRiskClients = (studioId: string) => rpc<RiskList>('at_risk_clients', { p_studio: studioId })
export const atRiskHandle = (id: string, action: 'talked' | 'snooze' | 'unsnooze', note?: string, days?: number) =>
  rpc<null>('at_risk_handle', { p_id: id, p_action: action, p_note: note ?? null, p_days: days ?? 7 })
export const atRiskCheckNow = (studioId: string) => rpc<number>('at_risk_check_now', { p_studio: studioId })
