import { createClient } from '@supabase/supabase-js'
import { SUPABASE_ANON_KEY, SUPABASE_URL } from './supabaseConfig'

// The database client for signed-in work (the app, the dashboard). The website's public pages don't load it:
// they use lib/rest.ts. The URL and public key live in supabaseConfig.ts.
export { SUPABASE_ANON_KEY, SUPABASE_URL }

// When the app is newer than the database (an update not run yet), a missing function, table or column comes back as a
// plain message for people, and the dashboard is told so it can say which step is left (see DbBehindBanner).
export const DB_BEHIND = 'This part isn’t switched on yet: it needs the latest database update.'
const BEHIND_CODES = new Set(['PGRST202', 'PGRST204', 'PGRST205', '42883', '42P01', '42703'])
export const olderDb = (m: string | null | undefined) =>
  !!m && (m.includes(DB_BEHIND) || /could not find the (function|table)|schema cache|relation .* does not exist|column .* does not exist/i.test(m))
const urlOf = (input: RequestInfo | URL) => (typeof input === 'string' ? input : input instanceof URL ? input.href : input.url)
const checkedFetch: typeof fetch = async (input, init) => {
  const res = await fetch(input, init)
  if ((res.status === 400 || res.status === 404) && urlOf(input).includes('/rest/v1/')) {
    try {
      const body = await res.clone().json() as { code?: string; message?: string } | null
      if (body && body.code && BEHIND_CODES.has(body.code)) {
        try { window.dispatchEvent(new CustomEvent('sf:db-behind', { detail: String(body.message ?? '') })) } catch { /* no window */ }
        const headers = new Headers(res.headers)
        headers.delete('content-length')
        return new Response(JSON.stringify({ ...body, message: DB_BEHIND, details: body.message ?? null }), { status: res.status, statusText: res.statusText, headers })
      }
    } catch { /* not JSON: pass it on */ }
  }
  return res
}

export const supabase = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
  auth: { persistSession: true, autoRefreshToken: true },
  global: { fetch: checkedFetch },
})
