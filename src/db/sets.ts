import { supabase } from '../lib/supabase'

// The workout logger (part 42): sets as kg × reps (or seconds), last time, personal bests and each exercise's history.
export interface LoggedSet { kg: number | null; reps: number | null; secs: number | null }
export interface Bests { kg?: number | null; e1rm?: number | null; reps?: number | null; secs?: number | null }
export interface ExStats { last: { date: string; sets: LoggedSet[] } | null; today: LoggedSet[]; best: Bests }
export interface HistoryDay { date: string; sets: LoggedSet[]; top_kg: number | null; volume: number; e1rm: number | null; reps: number | null; secs: number | null }
export interface BestRow { name: string; kg: number | null; e1rm: number | null; reps: number | null; secs: number | null; last: string; days: number }

const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) {
    if (/could not find the function|schema cache/i.test(res.error.message)) throw new Error('older')
    throw new Error(res.error.message)
  }
  return res.data as T
}
/** The key the database files an exercise under: its name, lower case, single spaces. */
export const exKey = (name: string) => name.trim().replace(/\s+/g, ' ').toLowerCase()

export const exerciseStats = async (names: string[]): Promise<Record<string, ExStats>> => {
  if (!names.length) return {}
  try { return await rpc<Record<string, ExStats>>('my_exercise_stats', { p_names: names }) } catch (e) { if ((e as Error).message === 'older') return {}; throw e }
}
export const saveSets = (p: { name: string; part?: string | null; itemId?: string | null; sets: LoggedSet[] }) =>
  rpc<{ saved: number; stats: ExStats | null; new: Bests }>('my_sets_save', { p: { name: p.name, part: p.part ?? null, item_id: p.itemId ?? null, sets: p.sets } })
export const exerciseHistory = (name: string) => rpc<HistoryDay[]>('my_exercise_history', { p_name: name })
export const sessionBests = async (id: string) => {
  try { return await rpc<(Bests & { name: string })[]>('my_session_bests', { p_session: id }) } catch { return [] }
}
export const myBests = async () => {
  try { return await rpc<BestRow[]>('my_bests') } catch (e) { if ((e as Error).message === 'older') return []; throw e }
}

const num = (n: number | null | undefined) => (n == null ? '' : String(Number(n)))
/** "40 kg × 10", "× 12", "45 s". */
export const setText = (s: LoggedSet) =>
  s.secs ? `${Number(s.secs)} s${s.kg ? ` · ${num(s.kg)} kg` : ''}` : s.kg ? `${num(s.kg)} kg × ${s.reps ?? 0}` : `× ${s.reps ?? 0}`
/** A day's sets in short: "3 × 10 · 40 kg" when they're all the same, else each set. */
export const setsText = (sets: LoggedSet[]) => {
  if (!sets.length) return ''
  const same = sets.every((s) => s.kg === sets[0].kg && s.reps === sets[0].reps && s.secs === sets[0].secs)
  if (same && sets.length > 1) {
    const s = sets[0]
    if (s.secs) return `${sets.length} × ${Number(s.secs)} s`
    return `${sets.length} × ${s.reps ?? 0}${s.kg ? ` · ${num(s.kg)} kg` : ''}`
  }
  return sets.map(setText).join(', ')
}
/** The new bests in words: "45 kg", "est. 1-rep max 57 kg", "15 reps", "60 s". */
export const bestsText = (b: Bests, t: (k: string, o?: Record<string, unknown>) => string) =>
  [b.kg ? t('log.bestKg', { kg: num(b.kg) }) : '', b.e1rm ? t('log.bestE1rm', { kg: num(b.e1rm) }) : '', b.reps ? t('log.bestReps', { n: b.reps }) : '',
   b.secs ? t('log.bestSecs', { n: b.secs }) : ''].filter(Boolean).join(' · ')
