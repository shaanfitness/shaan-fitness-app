import { olderDb, supabase } from '../lib/supabase'
import type { PremiumTerm } from './healthCheck'

// The app for anyone, anywhere (part 59): a free account with an email and a password, and App Premium at the price
// for where they live (supabase/migrations/20261213000073_worldwide_app.sql).

export interface AppOffer { region: string; name: string; currency: string; country: string; terms: PremiumTerm[] }
export interface AppOfferInfo { open: boolean; premium: boolean; offer: AppOffer; name: string }

export async function appOffer(country: string | null) {
  const res = await supabase.rpc('app_offer', { p_slug: null, p_country: country })
  if (res.error) { if (olderDb(res.error.message)) return null; throw new Error(res.error.message) }
  return res.data as AppOfferInfo | null
}

export async function appSignup(p: { first_name: string; last_name: string; email: string; password: string; country: string | null }) {
  const res = await supabase.rpc('app_signup', { p })
  if (res.error) throw new Error(olderDb(res.error.message) ? 'Sign-up opens after the next update. Try again soon.' : res.error.message)
  return res.data as { ok: true; email: string }
}

/** Where the visitor is, from the website's connection (Cloudflare), else from the browser's language region. */
export async function detectCountry(): Promise<string | null> {
  try {
    const r = await fetch('/net', { headers: { accept: 'application/json' } })
    if (r.ok && (r.headers.get('content-type') ?? '').includes('json')) {
      const j = (await r.json()) as { country?: string | null }
      if (j.country && /^[A-Z]{2}$/.test(j.country) && j.country !== 'XX' && j.country !== 'T1') return j.country
    }
  } catch { /* offline or no worker: fall back */ }
  for (const l of navigator.languages ?? [navigator.language]) {
    const m = /-([A-Z]{2})$/i.exec(l ?? '')
    if (m) return m[1].toUpperCase()
  }
  return null
}

/** A country's name in English ("United Arab Emirates"). */
export function countryName(code: string | null | undefined, lang = 'en') {
  if (!code) return ''
  try { return new Intl.DisplayNames([lang], { type: 'region' }).of(code) ?? code } catch { return code }
}
