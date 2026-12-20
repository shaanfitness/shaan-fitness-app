import { getSupabase } from '../lib/rest'

// The website assistant (part 67): the owner's switch, limits and notes, and the latest questions with their answers.

export interface AssistantSettings { enabled: boolean; daily: number; per_person: number; notes: string }
export interface AssistantChat { at: string; q: string; a: string | null; engine: string | null; lang: string | null; page: string | null; session: string }
export interface AssistantAdmin { settings: AssistantSettings; today: number; week: number; people_week: number; chats: AssistantChat[] }

async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const sb = await getSupabase()
  const { data, error } = await sb.rpc(fn, args)
  if (error) throw new Error(error.message)
  return data as T
}
export const assistantAdmin = (studioId: string) => rpc<AssistantAdmin>('assistant_admin', { p_studio: studioId })
export const assistantSave = (studioId: string, s: AssistantSettings) => rpc<AssistantSettings>('assistant_save', { p_studio: studioId, p: s })
/** Which way the website answers right now (from the website itself): claude, workers-ai or facts. */
export async function assistantStatus(): Promise<{ engine: 'claude' | 'workers-ai' | 'facts'; model: string | null } | null> {
  try {
    const res = await fetch('/assistant/chat', { cache: 'no-store' })
    if (!(res.headers.get('content-type') ?? '').includes('json')) return null
    return res.ok ? await res.json() : null
  } catch { return null }
}
