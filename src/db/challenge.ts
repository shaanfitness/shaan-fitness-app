import { useQuery } from '@tanstack/react-query'
import { olderDb, supabase } from '../lib/supabase'
import type { MaxKey } from '../data/challenge66'

// The 66-Day Hybrid Challenge's progress (part 60, supabase/migrations/20261213000074_hybrid_challenge.sql): the days
// done, the daily habits and the maxes for the loads. Free for every client.

export const CH_CODE = 'hybrid66'
export interface ChallengeRun {
  code: string; started_on: string
  /** Day number → when it was ticked. */ done: Record<string, string>
  /** Date (yyyy-MM-dd) → habits ticked that day. */ habits: Record<string, string[]>
  maxes: Partial<Record<MaxKey, number>>
  days_done: number; last_done_at: string | null; finished_at: string | null
  /** The first day not done yet (null when all are). */ next: number | null
}
export interface ChallengeStats {
  started: number; active_week: number; finished: number; app_members: number
  rows: { member_id: string; name: string; code: string | null; app_only: boolean; country: string; started_on: string; days_done: number; last_done_at: string | null; finished_at: string | null }[]
}

const OLDER = 'The challenge opens after the next update. Try again soon.'
const rpc = async <T>(fn: string, args: Record<string, unknown>) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(olderDb(res.error.message) ? OLDER : res.error.message)
  return res.data as T
}

/** Today on the phone (the client's own time zone), as yyyy-MM-dd. */
export const localDay = (d = new Date()) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`

export async function myChallenge(): Promise<ChallengeRun | null> {
  const res = await supabase.rpc('my_challenge', { p_code: CH_CODE })
  if (res.error) { if (olderDb(res.error.message)) return null; throw new Error(res.error.message) }
  return res.data as ChallengeRun | null
}
export const useMyChallenge = (enabled = true) => useQuery({ queryKey: ['challenge', CH_CODE], queryFn: myChallenge, staleTime: 60_000, enabled })

export const challengeStart = (again = false) => rpc<ChallengeRun>('my_challenge_start', { p_code: CH_CODE, p_today: localDay(), p_again: again })
export const challengeDay = (day: number, done: boolean) => rpc<ChallengeRun>('my_challenge_day', { p_code: CH_CODE, p_day: day, p_done: done })
export const challengeHabit = (habit: string, on: boolean) => rpc<ChallengeRun>('my_challenge_habit', { p_code: CH_CODE, p_date: localDay(), p_habit: habit, p_on: on })
export const challengeMax = (lift: MaxKey, kg: number | null) => rpc<ChallengeRun>('my_challenge_max', { p_code: CH_CODE, p_lift: lift, p_kg: kg })

export async function challengeStats(studio: string): Promise<ChallengeStats | null> {
  const res = await supabase.rpc('challenge_stats', { p_studio: studio, p_code: CH_CODE })
  if (res.error) { if (olderDb(res.error.message)) return null; throw new Error(res.error.message) }
  return res.data as ChallengeStats
}

/** Days in a row, up to today (or yesterday, if today isn't done yet), with every habit ticked. */
export function habitStreak(run: ChallengeRun | null | undefined, count: number) {
  if (!run) return 0
  const full = (d: Date) => (run.habits[localDay(d)] ?? []).length >= count
  const d = new Date()
  if (!full(d)) d.setDate(d.getDate() - 1)
  let n = 0
  while (full(d) && n < 400) { n++; d.setDate(d.getDate() - 1) }
  return n
}
