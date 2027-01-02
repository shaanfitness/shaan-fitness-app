import { useQuery } from '@tanstack/react-query'
import { olderDb, supabase } from '../lib/supabase'
import type { CareKind, CareLimit, Pain } from '../lib/care'
import type { Injury } from '../lib/coaching'
import { studioToday } from '../lib/dates'

// The doctor, physiotherapist and dietitian apps (part 96), and the client's side of them.

const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const r = await supabase.rpc(fn, args)
  if (r.error) throw new Error(olderDb(r.error.message) ? 'This comes with the database update (part 96). Paste the Database update SQL in Supabase.' : r.error.message)
  return r.data as T
}

export interface CareClient {
  id: string; name: string; first: string; photo: string | null; phone: string | null; country_code: string | null
  decision: 'pending' | 'approved' | 'approved_with_limits' | 'hold'
  conditions: string[] | null; injuries: Injury[] | null; risk: 'low' | 'moderate' | 'high' | null
  came14: number; last_in: string | null
  pain: Pick<Pain, 'id' | 'area' | 'side' | 'level' | 'feel' | 'doing' | 'at' | 'seen'> | null; pain_week: number | null; pain_before: number | null
  limits: number; limit_ends: string | null; tasks: number; ticks7: number; last_visit: string | null; follow_up: string | null
  food: { last: string | null; days: number; kcal: number | null; protein: number | null; carbs: number | null; fats: number | null } | null
  target: { kcal: number | null; protein: number | null } | null; diet_on: boolean; diet_ends: string | null
}
export interface CareDay { today: string; kind: CareKind; name: string; owner: boolean; clients: CareClient[] }
export const useCareDay = (kind: CareKind) => useQuery({ queryKey: ['care-day', kind], queryFn: () => rpc<CareDay>('care_day', { p_kind: kind }), refetchInterval: 120_000 })

export interface CareTask { id: string; kind: CareKind; title: string; dose: string | null; how: string | null; until: string | null; created_at: string; done: string[] }
export interface CareVisit { id: string; kind: CareKind; visited_on: string; private_note: string | null; shared_note: string | null; findings: Record<string, string | number>; follow_up: string | null; by: string | null }
const rows = <T>(r: { data: unknown; error: { message: string } | null }): T[] => {
  if (r.error) { if (olderDb(r.error.message)) return []; throw new Error(r.error.message) }
  return (r.data ?? []) as T[]
}
/** Names of the team members behind these ids. */
async function names(ids: (string | null)[]) {
  const want = [...new Set(ids.filter((x): x is string => !!x))]
  if (!want.length) return new Map<string, string>()
  const r = await supabase.from('staff').select('id,full_name').in('id', want)
  return new Map(rows<{ id: string; full_name: string }>(r).map((x) => [x.id, x.full_name]))
}

/** A client's current limits, for everyone who trains or cares for them (and the client). None before part 96 is in. */
export async function careLimits(memberId: string): Promise<CareLimit[]> {
  const r = await supabase.from('care_limits').select('id,kind,avoid,note,until,created_at,set_by').eq('member_id', memberId).is('lifted_at', null).order('created_at', { ascending: false })
  const today = studioToday()
  const list = rows<CareLimit & { set_by: string | null }>(r).filter((l) => !l.until || l.until >= today)
  const who = await names(list.map((l) => l.set_by))
  return list.map((l) => ({ ...l, by: who.get(l.set_by ?? '') ?? 'the care team' }))
}
export async function painReports(memberId: string): Promise<Pain[]> {
  const r = await supabase.from('pain_reports').select('id,area,side,feel,level,doing,note,created_at,seen_at,answer').eq('member_id', memberId).order('created_at', { ascending: false }).limit(60)
  return rows<Pain & { created_at: string; seen_at: string | null }>(r).map((p) => ({ ...p, at: p.created_at, seen: p.seen_at }))
}
export async function careRecord(memberId: string) {
  const [limits, pain, tasks, logs, visits] = await Promise.all([
    careLimits(memberId), painReports(memberId),
    supabase.from('care_tasks').select('id,kind,title,dose,how,until,created_at').eq('member_id', memberId).is('stopped_at', null).order('created_at'),
    supabase.from('care_task_logs').select('task_id,date').eq('member_id', memberId).order('date', { ascending: false }).limit(600),
    supabase.from('care_visits').select('id,kind,visited_on,private_note,shared_note,findings,follow_up,staff_id').eq('member_id', memberId).order('visited_on', { ascending: false }).limit(60),
  ])
  const seen = rows<CareVisit & { staff_id: string | null }>(visits), who = await names(seen.map((v) => v.staff_id))
  const ticks = rows<{ task_id: string; date: string }>(logs)
  return {
    limits, pain,
    tasks: rows<CareTask>(tasks).map((t) => ({ ...t, done: ticks.filter((l) => l.task_id === t.id).map((l) => l.date) })),
    visits: seen.map((v) => ({ ...v, by: who.get(v.staff_id ?? '') ?? null })),
  }
}
export type CareRecord = Awaited<ReturnType<typeof careRecord>>

export const saveLimit = (memberId: string, p: { kind: CareKind; avoid: string[]; note: string; until: string }) => rpc<string>('care_limit_save', { p_member: memberId, p })
export const liftLimit = (id: string) => rpc<void>('care_limit_lift', { p_id: id })
export const saveTask = (memberId: string, p: { kind: CareKind; title: string; dose: string; how: string; until: string }) => rpc<string>('care_task_save', { p_member: memberId, p })
export const stopTask = (id: string) => rpc<void>('care_task_stop', { p_id: id })
export const saveVisit = (memberId: string, p: { kind: CareKind; private_note: string; shared_note: string; follow_up: string; findings: Record<string, string | number> }) => rpc<string>('care_visit_save', { p_member: memberId, p })
export const painSeen = (id: string, answer?: string) => rpc<void>('pain_seen', { p_id: id, p_answer: answer ?? null })

/** The client's own care, in one call. Null before part 96 is in. */
export interface MyCare {
  today: string; team: { name: string; photo: string | null; kind: CareKind | 'coach'; title: string | null }[]
  limits: CareLimit[]; pain: (Pain & { by: string | null })[]
  tasks: { id: string; kind: CareKind; title: string; dose: string | null; how: string | null; by: string | null; done: boolean; week: number }[]
  notes: { id: string; kind: CareKind; on: string; text: string; by: string | null; follow_up: string | null }[]
}
export const useMyCare = () => useQuery({ queryKey: ['my-care'], staleTime: 60_000, queryFn: async () => {
  const r = await supabase.rpc('my_care')
  if (r.error) { if (olderDb(r.error.message)) return null; throw new Error(r.error.message) }
  return r.data as MyCare | null
} })
export const reportPain = (p: { area: string; side: string; feel: string; level: number; doing: string; note: string }) => rpc<string>('pain_report', { p })
export const tickTask = (id: string, done: boolean) => rpc<void>('care_task_tick', { p_task: id, p_done: done })

// Who looks after a client (the owner and the front desk choose).
export interface CareStaff { id: string; full_name: string; employee_type: string | null }
export async function careTeam(studioId: string, memberId: string) {
  const [staff, team] = await Promise.all([
    supabase.from('staff').select('id,full_name,employee_type').eq('studio_id', studioId).eq('role', 'doctor').eq('active', true).is('deleted_at', null).order('full_name'),
    supabase.from('care_team').select('staff_id').eq('member_id', memberId).eq('role', 'doctor'),
  ])
  return { staff: rows<CareStaff>(staff), on: rows<{ staff_id: string }>(team).map((t) => t.staff_id) }
}
export async function setCareTeam(studioId: string, memberId: string, staffId: string, on: boolean) {
  const r = on ? await supabase.from('care_team').upsert({ studio_id: studioId, member_id: memberId, staff_id: staffId, role: 'doctor' }, { onConflict: 'member_id,staff_id,role', ignoreDuplicates: true })
    : await supabase.from('care_team').delete().eq('member_id', memberId).eq('staff_id', staffId).eq('role', 'doctor')
  if (r.error) throw new Error(r.error.message)
}
