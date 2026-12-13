import { useQuery } from '@tanstack/react-query'
import { olderDb, supabase } from '../lib/supabase'
import type { Challenge, MaxKey } from '../data/challenge66'

// Challenges › 66 Days Challenge (parts 60–61, migrations 074–076): the hybrid plan (every day with App Premium, the
// outline otherwise), its progress (days done, daily habits, maxes for the loads), and 66 days of habits (three a day,
// one per area, with a daily reminder). Starting and ticking need App Premium or a coaching plan.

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

export async function challengeStats(studio: string, code = CH_CODE): Promise<ChallengeStats | null> {
  const res = await supabase.rpc('challenge_stats', { p_studio: studio, p_code: code })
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

/** The database's "needs App Premium" refusal. */
export const isPremiumError = (e: unknown) => /part of App Premium/i.test((e as Error | null)?.message ?? '')

export async function challengeProgram(code = CH_CODE): Promise<Challenge | null> {
  const res = await supabase.rpc('challenge_program', { p_code: code })
  if (res.error) throw new Error(olderDb(res.error.message) ? OLDER : res.error.message)
  return res.data as Challenge | null
}
export const useChallengeProgram = (code = CH_CODE) => useQuery({ queryKey: ['challenge-program', code], queryFn: () => challengeProgram(code), staleTime: 5 * 60_000 })

export interface ChallengeFolder { locked: boolean; plans: { code: string; name: string; total: number; lead: string | null; days_done: number | null; started: boolean; finished: boolean }[] }
export async function challengeFolder(): Promise<ChallengeFolder | null> {
  const res = await supabase.rpc('challenge_folder')
  if (res.error) { if (olderDb(res.error.message)) return null; throw new Error(res.error.message) }
  return res.data as ChallengeFolder | null
}
export const useChallengeFolder = () => useQuery({ queryKey: ['challenge-folder'], queryFn: challengeFolder, staleTime: 60_000 })

// 66 days of habits ---------------------------------------------------------------------------------------------------------
export interface Habits66 {
  started_on: string; picks: string[]; ticks: Record<string, string[]>; days_done: number
  remind_at: string | null; tz: string | null; finished_at: string | null
  /** Their today (phone time zone), the challenge day (1–66), and whether the 66 days have passed. */ today: string; day: number; over: boolean
}
const phoneTz = () => { try { return Intl.DateTimeFormat().resolvedOptions().timeZone || null } catch { return null } }
export async function myHabits66(): Promise<Habits66 | null> {
  const res = await supabase.rpc('my_habits66')
  if (res.error) { if (olderDb(res.error.message)) return null; throw new Error(res.error.message) }
  return res.data as Habits66 | null
}
export const useMyHabits66 = (enabled = true) => useQuery({ queryKey: ['habits66'], queryFn: myHabits66, staleTime: 60_000, enabled })
export const habits66Join = (picks: string[], again = false) => rpc<Habits66>('my_habits66_join', { p_picks: picks, p_tz: phoneTz(), p_again: again })
export const habits66Tick = (date: string, habit: string, on: boolean) => rpc<Habits66>('my_habits66_tick', { p_date: date, p_habit: habit, p_on: on })
export const habits66Remind = (time: string | null) => rpc<Habits66>('my_habits66_remind', { p_time: time, p_tz: phoneTz() })

/** A day's date in the run (Day 1 is the start). */
export const runDate = (startedOn: string, day: number) => { const d = new Date(`${startedOn}T12:00:00`); d.setDate(d.getDate() + day - 1); return localDay(d) }
/** How many of their habits were ticked that day. */
export const ticksOn = (h: Habits66, date: string) => (h.ticks[date] ?? []).filter((c) => h.picks.includes(c)).length
/** Days in a row with all three, ending today (or yesterday if today isn't finished yet); and the best run. */
export function habitRuns(h: Habits66) {
  const full = (day: number) => ticksOn(h, runDate(h.started_on, day)) >= h.picks.length
  let cur = 0
  let d = Math.min(h.day, 66)
  if (!full(d)) d -= 1
  while (d >= 1 && full(d)) { cur++; d-- }
  let best = 0; let run = 0
  for (let i = 1; i <= Math.min(h.day, 66); i++) { run = full(i) ? run + 1 : 0; best = Math.max(best, run) }
  return { current: cur, best }
}
