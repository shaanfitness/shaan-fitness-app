import { supabase } from '../lib/supabase'
import { throwIf } from './studio'

/** The days someone trained, oldest first, each day once: days they checked in, and days they ticked off a workout at home. */
export async function trainedDays(memberId: string): Promise<string[]> {
  const [came, ticked] = await Promise.all([
    supabase.from('attendance').select('date').eq('member_id', memberId).eq('status', 'present').order('date', { ascending: false }).limit(1000),
    supabase.from('workout_logs').select('date').eq('member_id', memberId).order('date', { ascending: false }).limit(1000),
  ])
  const rows = [...(throwIf(came) as { date: string }[]), ...(throwIf(ticked) as { date: string }[])]
  return [...new Set(rows.map((r) => r.date))].sort()
}
