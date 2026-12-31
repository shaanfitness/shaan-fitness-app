import { getSupabase } from '../lib/rest'
import { setStudioSecret } from './booking'

// Meta ads measurement (part 28): the dataset ID, the Conversions API token (owner only, never read back) and what was sent.

export interface MetaSettings { dataset_id: string | null; capi: boolean; test_code: string | null; version: string }
export interface MetaEvent { id: number; event: string; at: string; status: 'queued' | 'sent' | 'failed' | 'skipped'; result: string | null; value: number | null; what: string | null }
export interface MetaAdmin {
  settings: MetaSettings
  token_saved_at: string | null
  counts: { queued: number; sent: number; failed: number }
  recent: MetaEvent[]
}
/** With a test event code, the test also sends a checkout and a purchase (part 93): `events` names what went. */
export interface MetaTest { ok: boolean; received?: number; error?: string; test_code?: string | null; events?: string[] }

async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await (await getSupabase()).rpc(fn, args)
  if (error) throw new Error(error.message)
  return data as T
}

export const metaAdmin = (studioId: string) => rpc<MetaAdmin>('meta_admin', { p_studio: studioId })
export const saveMetaSettings = (studioId: string, p: Partial<MetaSettings>) => rpc<null>('save_meta_settings', { p_studio: studioId, p })
export const saveMetaToken = (studioId: string, token: string) => setStudioSecret(studioId, 'meta_capi_token', token)
export const metaTest = (studioId: string) => rpc<MetaTest>('meta_test', { p_studio: studioId })
