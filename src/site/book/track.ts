import { publicRpc } from '../../lib/rest'
import { metaIds, pixelEvent } from '../pixel'

// Where a visitor came from (campaign tags, ad clicks, the site that sent them) and the steps they take in booking,
// for the dashboard's funnel. No names or numbers: a random id for this browser tab, the step, the program.

const SRC = 'sf-src'
const SID = 'sf-sid'
const STAFF = 'sf-staff'
const STAFF_DAYS = 30
const KEYS = ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term', 'gclid', 'fbclid'] as const
export type Source = Partial<Record<(typeof KEYS)[number] | 'ref' | 'landing' | 'staff' | 'fbp' | 'fbc', string>>

/** Called once per page load: keeps the first source a visitor came with, replaced by a newer campaign or ad click. */
export function captureSource() {
  try {
    const q = new URLSearchParams(window.location.search)
    const tagged: Source = {}
    for (const k of KEYS) { const v = q.get(k); if (v) tagged[k] = v.slice(0, 120) }
    // An ad click: Meta's click ID as Meta writes it (fb.1.<when>.<fbclid>), for matching the booking to the ad.
    const fbclid = q.get('fbclid')
    if (fbclid && /^[\w-]{10,255}$/.test(fbclid)) tagged.fbc = `fb.1.${Date.now()}.${fbclid}`
    let ref = ''
    try { const r = document.referrer ? new URL(document.referrer).hostname : ''; if (r && r !== window.location.hostname) ref = r } catch { /* no referrer */ }
    if (Object.keys(tagged).length || !localStorage.getItem(SRC)) {
      localStorage.setItem(SRC, JSON.stringify({ ...tagged, ...(ref ? { ref } : {}), landing: window.location.pathname.slice(0, 80) }))
    }
    // A team member's own link or QR (…?ref=<their code>): their name signs the receipt for the next 30 days.
    const staff = (q.get('ref') ?? '').toLowerCase()
    if (/^[a-z0-9-]{2,24}$/.test(staff)) localStorage.setItem(STAFF, JSON.stringify({ code: staff, at: Date.now() }))
  } catch { /* storage off: no source */ }
}

/** A referral code typed in the booking pop-up (part 92): kept like a link's ?ref=, for 30 days. */
export function rememberRef(code: string) {
  const c = code.trim().toLowerCase()
  if (!/^[a-z0-9-]{2,24}$/.test(c)) return
  try { localStorage.setItem(STAFF, JSON.stringify({ code: c, at: Date.now() })) } catch { /* storage off */ }
}

export function source(): Source | null {
  try {
    const s = localStorage.getItem(SRC)
    const src = s ? JSON.parse(s) as Source : null
    const t = JSON.parse(localStorage.getItem(STAFF) ?? 'null') as { code?: string; at?: number } | null
    const ids = metaIds()
    const all = { ...(src ?? {}), ...(ids.fbp ? { fbp: ids.fbp } : {}), ...(ids.fbc ? { fbc: ids.fbc } : {}) }
    if (t?.code && t.at && Date.now() - t.at < STAFF_DAYS * 86400000) return { ...all, staff: t.code }
    return Object.keys(all).length ? all : null
  } catch { return null }
}

export function session(): string {
  try {
    let s = sessionStorage.getItem(SID)
    if (!s) {
      const a = new Uint8Array(16)
      crypto.getRandomValues(a)
      s = 's' + Array.from(a, (x) => x.toString(16).padStart(2, '0')).join('')
      sessionStorage.setItem(SID, s)
    }
    return s
  } catch { return 'sno-storage-' + Math.random().toString(36).slice(2, 14) }
}

export type Step = 'open' | 'consult' | 'times' | 'slot' | 'details'
/** A booking step for the funnel. Never in the way: failures are ignored. */
export function track(event: Step, program?: string | null) {
  if (event === 'times' && program) pixelEvent('ViewContent', { content_name: program, content_category: 'membership', content_type: 'product' })
  void publicRpc('booking_track', { p: { session: session(), event, program: program ?? null, source: event === 'open' ? source() : null } }).catch(() => undefined)
}
