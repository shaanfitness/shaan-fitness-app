import { olderDb, supabase } from '../lib/supabase'
import type { Check, Decision, ItemLog, PersonalCopy, RunFlags, SessionLog } from '../lib/coachEngine'

// Coach programs (part 74): a run sent by the coach, the sessions the client logs, the coach's notes and reviews.
// Light on purpose (no program data, no rules engine): the home screen asks it whether there's a program.
export interface ProgramNote { id: string; kind: 'note' | 'review'; week: number | null; body: string; decision: 'progress' | 'adjust' | 'repeat' | null; moment: string | null; by: string | null; at: string }
export interface ProgramRun {
  id: string; code: string; name: string; weeks: number; member_id: string
  /** The client's own program (part 75): its name, and the coach's changes for them. */ title?: string | null; program?: PersonalCopy | null
  start: string; status: 'active' | 'paused' | 'ended'
  flags: RunFlags; choices: Record<string, string>; decisions: Decision[]; note: string | null
  seen: string[]; created_at: string; ended_at: string | null; today: string
  coach: { id: string; name: string; photo: string | null } | null
  sessions: SessionLog[]; notes: ProgramNote[]
  /** The coach's view only. */ coach_notes?: string | null; coach_seen?: string[]
  member?: { id: string; name: string; first: string; photo: string | null; phone: string | null; gender: string | null; risk: 'low' | 'moderate' | 'high' | null }
}

const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) {
    if (olderDb(res.error.message)) throw new Error('Coach programs need the latest database update (part 74).')
    throw new Error(res.error.message)
  }
  return res.data as T
}
const tidyRun = (r: ProgramRun | null): ProgramRun | null => r && ({
  ...r, sessions: (r.sessions ?? []).map((s) => ({ ...s, date: String(s.date).slice(0, 10), check: s.check ?? {}, items: s.items ?? {} })),
  notes: r.notes ?? [], decisions: r.decisions ?? [], seen: r.seen ?? [], flags: r.flags ?? {}, choices: r.choices ?? {}, start: String(r.start).slice(0, 10), today: String(r.today).slice(0, 10),
})

// The client ------------------------------------------------------------------------------------------------------------------
export async function myProgram(): Promise<ProgramRun | null> {
  try { return tidyRun(await rpc<ProgramRun | null>('my_program')) } catch (e) { if ((e as Error).message.includes('part 74')) return null; throw e }
}
export interface SaveSession {
  week: number; day: number; date: string; status: SessionLog['status']; minutes: number | null; check: Check; items: Record<string, ItemLog>
  hiit?: SessionLog['hiit']
  /** The sets as the workout log keeps them, under each exercise's name. */ logs: { name: string; part?: string | null; sets: { kg: number | null; reps: number | null; secs: number | null }[] }[]
  /** For the team's notifications. */ pain?: { key: string; label: string }[]; deload?: boolean; deload_why?: string
}
export const saveSession = async (runId: string, p: SaveSession) => tidyRun(await rpc<ProgramRun>('my_program_session', { p_run: runId, p }))!
export const clientDecide = async (runId: string, p: { kind: 'extra' | 'partials' | 'split'; key?: string | null; value?: string | number | boolean | null }) =>
  tidyRun(await rpc<ProgramRun>('my_program_decide', { p_run: runId, p }))!
export const markSeen = (runId: string, keys: string[]) => rpc<void>('my_program_seen', { p_run: runId, p_keys: keys })

// The coach -------------------------------------------------------------------------------------------------------------------
export const coachPrograms = async () => ((await rpc<ProgramRun[]>('coach_programs')) ?? []).map((r) => tidyRun(r)!)
export const coachProgram = async (memberId: string) => tidyRun(await rpc<ProgramRun | null>('coach_program', { p_member: memberId }))
export const sendProgram = async (memberId: string, p: { code?: string; library?: string; title: string; program?: PersonalCopy | null; start: string; flags: RunFlags; choices: Record<string, string>; note: string; coach_notes: string }) =>
  tidyRun(await rpc<ProgramRun>('coach_program_send', { p_member: memberId, p }))!
export const updateProgram = async (runId: string, p: Partial<{ start: string; flags: RunFlags; choices: Record<string, string>; note: string; coach_notes: string; status: ProgramRun['status']; title: string; program: PersonalCopy | null }>) =>
  tidyRun(await rpc<ProgramRun>('coach_program_update', { p_run: runId, p }))!
export const coachDecide = async (runId: string, p: { kind: Decision['kind']; key?: string | null; value?: string | number | boolean | null }) =>
  tidyRun(await rpc<ProgramRun>('coach_program_decide', { p_run: runId, p }))!
export const coachNote = async (runId: string, p: { kind: 'note' | 'review'; body: string; week?: number | null; decision?: string | null; moment?: string | null }) =>
  tidyRun(await rpc<ProgramRun>('coach_program_note', { p_run: runId, p }))!
export const coachSeen = (runId: string, keys: string[]) => rpc<void>('coach_program_seen', { p_run: runId, p_keys: keys })


// The coach's own programs (part 79) ---------------------------------------------------------------------------------------
export type Audience = 'women' | 'men' | 'all'
export interface LibraryProgram {
  id: string; base: 'ffl8' | 'aes6'; name: string; audience: Audience; intro: string | null; program: PersonalCopy | null; weeks: number
  by: string | null; created_at: string; updated_at: string; assigned: { member_id: string; name: string; status: string; title: string }[]
}
const NEEDS_LIB = 'Your programs come with the database update (part 79). Paste the Database update SQL in Supabase.'
const libRpc = async <T>(fn: string, args: Record<string, unknown>) => {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(/could not find the function|does not exist|program_library/i.test(res.error.message) ? NEEDS_LIB : res.error.message)
  return res.data as T
}
export const coachLibrary = (studioId: string) => libRpc<LibraryProgram[]>('coach_library', { p_studio: studioId })
export const saveLibraryProgram = (studioId: string, p: { id?: string; base?: string; name: string; audience: Audience; intro?: string | null; program?: PersonalCopy | null }) =>
  libRpc<{ id: string }>('coach_library_save', { p_studio: studioId, p })
export const archiveLibraryProgram = (id: string) => libRpc<null>('coach_library_archive', { p_id: id })
/** Does a program suit this client? Women-only for women, men-only for men; no gender recorded: any. */
export const suits = (audience: Audience, gender: string | null | undefined) =>
  audience === 'women' ? gender !== 'male' : audience === 'men' ? gender !== 'female' : true
export const AUDIENCE: Record<Audience, string> = { women: 'For women', men: 'For men', all: 'For anyone' }
