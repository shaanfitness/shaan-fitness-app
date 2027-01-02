import { supabase } from '../lib/supabase'
import { throwIf } from './studio'

// What a coach's clients just did, from the records themselves: check-ins, workouts ticked off, food logged and weigh-ins.
// One line a person, a day and a kind, newest first, so ten foods don't push everyone else down.
export type FeedKind = 'in' | 'workout' | 'food' | 'weight'
export interface FeedRow { key: string; member: string; kind: FeedKind; at: string; n: number; total: number }

export async function clientFeed(ids: string[], from: string): Promise<FeedRow[]> {
  if (!ids.length) return []
  const pick = (table: string, cols: string, day: string, at: string) =>
    supabase.from(table).select(cols).in('member_id', ids).gte(day, from).order(at, { ascending: false }).limit(300)
  const [came, work, food, weigh] = await Promise.all([
    pick('attendance', 'member_id,date,check_in', 'date', 'check_in').eq('status', 'present'),
    pick('workout_logs', 'member_id,date,created_at', 'date', 'created_at'),
    pick('food_logs', 'member_id,date,created_at,calories', 'date', 'created_at'),
    pick('measurements', 'member_id,measured_on,created_at,weight_kg', 'measured_on', 'created_at').not('weight_kg', 'is', null),
  ])
  const out = new Map<string, FeedRow>()
  const add = (kind: FeedKind, member: string, date: string, at: string, v: number) => {
    const key = `${kind}:${member}:${date}`
    const was = out.get(key)
    if (!was) out.set(key, { key, member, kind, at, n: 1, total: v })
    else { was.n += 1; if (kind === 'food') was.total += v }
  }
  type Row = Record<string, string | number | null>
  for (const r of throwIf(came) as unknown as Row[]) add('in', String(r.member_id), String(r.date), String(r.check_in), 0)
  for (const r of throwIf(work) as unknown as Row[]) add('workout', String(r.member_id), String(r.date), String(r.created_at), 0)
  for (const r of throwIf(food) as unknown as Row[]) add('food', String(r.member_id), String(r.date), String(r.created_at), Number(r.calories ?? 0))
  for (const r of throwIf(weigh) as unknown as Row[]) add('weight', String(r.member_id), String(r.measured_on), String(r.created_at), Number(r.weight_kg))
  return [...out.values()].sort((a, b) => (a.at < b.at ? 1 : -1))
}
