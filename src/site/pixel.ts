// The Meta Pixel (dataset 1841105727172656). Its base code sits in every website page's head, as Meta asks
// (scripts/prerender.mjs), and counts the first page view. Moving between pages without a reload counts the next ones
// here; "ViewContent" when someone opens a program's start times. Purchases, checkouts, requests and enquiries go to Meta
// from the database (Conversions API), so they are never counted twice. Never in the way: failures are ignored.
// Not loaded in development or in the app (signed-in clients and the team).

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
