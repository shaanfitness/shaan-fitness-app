// The Meta Pixel (dataset 1841105727172656). Its base code sits in every website page's head, as Meta asks
// (scripts/prerender.mjs), and counts the first page view. Moving between pages without a reload counts the next ones
// here; "ViewContent" when someone opens a program's start times. The lead at the start of the coaching questions (part
// 94), checkouts and purchases (part 93) go to Meta twice on purpose, from here and from the database (Conversions API,
// which also counts when a browser blocks the pixel), under the same event ID, so Meta counts each once. Requests and
// the website's enquiry forms go from the database only. Never in the way:
// failures are ignored. Not loaded in development or in the app (signed-in clients and the team).

export const META_PIXEL_ID = '1841105727172656'

type Fbq = (...args: unknown[]) => void
const fbq = (): Fbq | null => {
  const w = typeof window !== 'undefined' ? (window as unknown as { fbq?: Fbq }) : null
  return w && typeof w.fbq === 'function' ? w.fbq : null
}

/** On while the website is on screen; off in the dashboard and the app (moving there doesn't reload the page, so the
 *  pixel would otherwise keep running, and Meta's tools would show up there). */
export function pixelConsent(on: boolean) {
  try { fbq()?.('consent', on ? 'grant' : 'revoke') } catch { /* blocked or not loaded */ }
}

export function pixelPageView() {
  try { fbq()?.('track', 'PageView') } catch { /* blocked or not loaded */ }
}

export function pixelEvent(name: 'ViewContent', params: Record<string, string | number>) {
  try { fbq()?.('track', name, params) } catch { /* blocked or not loaded */ }
}

/** Meta's browser and click IDs (_fbp, _fbc cookies), sent with a booking so Meta can match the conversion to the ad. */
export function metaIds(): { fbp?: string; fbc?: string } {
  try {
    const jar = Object.fromEntries(document.cookie.split(';').map((c) => c.trim().split('=')).filter((x) => x.length >= 2).map(([k, ...v]) => [k, v.join('=')]))
    const out: { fbp?: string; fbc?: string } = {}
    if (/^fb\.\d\.\d+\.\d+$/.test(jar._fbp ?? '')) out.fbp = jar._fbp
    if (/^fb\.\d\.\d+\.[\w-]+$/.test(jar._fbc ?? '')) out.fbc = jar._fbc
    return out
  } catch { return {} }
}

/** A checkout or purchase as Meta reads it: what was paid (the part paid now, with a deposit), in rupees, the plan. */
export interface MetaCommerce {
  value: number; currency: 'INR'; content_name: string; content_ids: string[]; content_type: 'product'; content_category: string
  num_items: number; order_id?: string
}

/** The event ID the database gives the same booking's Conversions API event: checkout-/purchase- and the first 32
 *  characters of the SHA-256 of the receipt token (the token is the receipt link's key, so it never goes to Meta). */
export async function metaEventId(kind: 'checkout' | 'purchase', token: string): Promise<string | null> {
  try {
    const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token))
    return `${kind}-${Array.from(new Uint8Array(d), (x) => x.toString(16).padStart(2, '0')).join('').slice(0, 32)}`
  } catch { return null }
}

const SENT = 'sf-meta-sent'          // event IDs this browser sent: a refresh, going back or a second tab never sends one again
const STARTED = 'sf-meta-checkout'   // receipt tokens whose payment started in this browser, with when: only they send Purchase

function readJson<T>(key: string, fallback: T): T {
  try { return (JSON.parse(localStorage.getItem(key) ?? 'null') as T | null) ?? fallback } catch { return fallback }
}
function writeJson(key: string, v: unknown) {
  try { localStorage.setItem(key, JSON.stringify(v)) } catch { /* private mode: Meta still drops repeats of the same ID */ }
}

const memo = new Set<string>()   // the same, for a browser that keeps nothing (private mode)

/** One event under its ID, once in this browser. The check and the record happen together (no await in between), so two
 *  calls at once still send one. */
function sendId(name: 'Lead' | 'InitiateCheckout' | 'Purchase', id: string, params: object) {
  const f = fbq()
  if (!f) return false
  const sent = readJson<string[]>(SENT, [])
  if (sent.includes(id) || memo.has(id)) return false
  try { f('track', name, params, { eventID: id }) } catch { return false }
  memo.add(id)
  writeJson(SENT, [...sent, id].slice(-40))
  return true
}

async function sendOnce(name: 'InitiateCheckout' | 'Purchase', kind: 'checkout' | 'purchase', token: string, params: MetaCommerce) {
  const id = await metaEventId(kind, token)
  return id ? sendId(name, id, params) : false
}

/** The name and WhatsApp number given at the start (part 94): Lead, once, under the ID the database gave its own Lead
 *  (none comes back from an older database or for a robot, and then nothing is sent from here). The plan when known. */
export function pixelLead(eventId: string, plan?: { code: string; name: string }) {
  return sendId('Lead', eventId, { lead_type: 'booking_start', ...(plan ? { content_name: plan.name, content_category: plan.code } : {}) })
}

/** Razorpay is opening for this booking: InitiateCheckout, once. */
export async function pixelCheckout(token: string, params: MetaCommerce) {
  const started = Object.fromEntries(Object.entries(readJson<Record<string, number>>(STARTED, {})).filter(([, at]) => Date.now() - at < 3 * 86_400_000))
  writeJson(STARTED, { ...started, [token]: Date.now() })
  return sendOnce('InitiateCheckout', 'checkout', token, params)
}

/** The receipt shows the booking paid: Purchase, once, and only in the browser where the payment started (a receipt link
 *  opened later from WhatsApp or email on another phone sends nothing; the database has already told Meta). */
export async function pixelPurchase(token: string, params: MetaCommerce) {
  const started = readJson<Record<string, number>>(STARTED, {})
  if (!started[token] || Date.now() - started[token] > 3 * 86_400_000) return false
  const ok = await sendOnce('Purchase', 'purchase', token, params)
  const rest = { ...started }; delete rest[token]
  writeJson(STARTED, rest)
  return ok
}
