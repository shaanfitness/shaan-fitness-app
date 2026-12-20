import { getSupabase } from '../lib/rest'

// Justdial leads (part 40): the gym's own link for Justdial's lead push, and the leads it sent.

export interface JustdialLead {
  at: string; name: string | null; phone: string | null; category: string | null; area: string | null
  /** What they wrote (requirement, message or comments; part 65). */
  requirement?: string | null
  /** repeat: the same mobile again within a day under another lead id (listed, no second call; part 65). */
  result: 'new' | 'known' | 'repeat' | 'test' | 'no_mobile'; member_id: string | null
}
export interface JustdialAdmin { active: boolean; key: string | null; since: string | null; today: number; total: number; leads: JustdialLead[] }

async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await (await getSupabase()).rpc(fn, args)
  if (error) throw new Error(error.message)
  return data as T
}

export const JUSTDIAL_ENDPOINT = 'https://www.shaanfitness.com/justdial/lead'
export const justdialLink = (key: string) => `${JUSTDIAL_ENDPOINT}?key=${key}`
export const justdialAdmin = (studioId: string) => rpc<JustdialAdmin>('justdial_admin', { p_studio: studioId })
export const justdialSave = (studioId: string, active: boolean, newKey = false) =>
  rpc<JustdialAdmin>('justdial_save', { p_studio: studioId, p_active: active, p_new_key: newKey })

/** A test lead through the real link (the website passes it to the database), as Justdial would send one. */
export async function justdialTest(key: string): Promise<string> {
  const u = new URL(JUSTDIAL_ENDPOINT, window.location.origin)
  const q = { key, test: '1', leadid: `TEST-${Date.now()}`, prefix: 'Mr', name: 'Test Lead', mobile: '919999999999', category: 'Gyms', area: 'Kakinada', city: 'Kakinada' }
  for (const [k, v] of Object.entries(q)) u.searchParams.set(k, v)
  const res = await fetch(u.toString(), { cache: 'no-store' })
  return (await res.text()).trim()
}
