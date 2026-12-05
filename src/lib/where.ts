// The phone's location for the door QR, when the owner limits the door to phones at the gym (Biometric Manager ›
// Door QR). Whether the site may ask, the position itself, which phone and browser (for the steps to fix a blocked or
// switched-off location), and whether the phone is on a VPN (the usual reason a location can't be found or is far off).

export type Spot = { lat: number; lng: number; accuracy: number }
/** denied: the person or the phone said no. off: the phone's location is switched off or found nothing. timeout: no fix in time. */
export type Miss = 'denied' | 'off' | 'timeout' | 'unsupported'
export type Asked = 'granted' | 'prompt' | 'denied' | 'unknown'

/** Without asking: may the site use the location (granted), will the phone ask (prompt), or has it been blocked? */
export async function locationPermission(): Promise<Asked> {
  try {
    const p = await navigator.permissions?.query({ name: 'geolocation' as PermissionName })
    return p ? p.state : 'unknown'
  } catch {
    return 'unknown'   // older Safari: no way to know before asking
  }
}

/** One position, as exact as the phone can (GPS where there is one). The phone asks the person first if it needs to.
 *  fresh: not one the phone found earlier (trying again after moving, or after turning a VPN or precise location off). */
export function locate(fresh = false): Promise<{ spot: Spot } | { miss: Miss }> {
  return new Promise((done) => {
    if (typeof navigator === 'undefined' || !navigator.geolocation) return done({ miss: 'unsupported' })
    navigator.geolocation.getCurrentPosition(
      (p) => done({ spot: { lat: p.coords.latitude, lng: p.coords.longitude, accuracy: p.coords.accuracy } }),
      (e) => done({ miss: e.code === 1 ? 'denied' : e.code === 2 ? 'off' : 'timeout' }),
      { enableHighAccuracy: true, timeout: 12000, maximumAge: fresh ? 0 : 30000 },
    )
  })
}

export type Phone = 'android' | 'iphoneSafari' | 'iphoneChrome' | 'iphoneApp' | 'desktop'

/** Which steps fit this phone: the settings live in different places. */
export function phoneKind(): Phone {
  if (typeof navigator === 'undefined') return 'desktop'
  const ua = navigator.userAgent
  const ios = /iPhone|iPad|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)
  if (ios) {
    const installed = (navigator as unknown as { standalone?: boolean }).standalone === true || matchMedia('(display-mode: standalone)').matches
    if (installed) return 'iphoneApp'
    return /CriOS/.test(ua) ? 'iphoneChrome' : 'iphoneSafari'
  }
  return /Android/.test(ua) ? 'android' : 'desktop'
}

// Network providers that are VPNs, proxies or hosting companies (a VPN's exit), as Cloudflare names them. A phone on a
// home or mobile connection in India shows its own provider (Jio, Airtel, Vi, BSNL, ACT, a local cable network).
const VPN_NETWORK = new RegExp([
  'vpn', 'proxy', 'hosting', 'host', 'server', 'data ?cent', 'datacamp', 'cloud', 'digitalocean', 'amazon', 'aws', 'google', 'microsoft', 'azure',
  'oracle', 'ovh', 'hetzner', 'linode', 'akamai', 'vultr', 'choopa', 'constant company', 'm247', 'leaseweb', 'contabo', 'packethub',
  'tefincom', 'proton', 'mullvad', '31173', 'surfshark', 'nord', 'express', 'private internet', 'kape', 'zenlayer', 'g-?core', 'cdn77',
  'clouvider', 'xtom', 'performive', 'quadranet', 'psychz', 'colocrossing', 'zscaler', 'fastly',
].join('|'), 'i')

/** Is this phone reaching the internet through a VPN? Asks our own site (/net) which country and provider the request
 *  came from; only for this answer, nothing is kept. Unknown (no answer) counts as no. */
export async function onVpn(): Promise<boolean> {
  try {
    const ctl = new AbortController()
    const timer = window.setTimeout(() => ctl.abort(), 4000)
    const res = await fetch('/net', { cache: 'no-store', signal: ctl.signal })
    window.clearTimeout(timer)
    if (!res.ok || !(res.headers.get('content-type') ?? '').includes('json')) return false
    const n = (await res.json()) as { country?: string | null; org?: string | null }
    return (!!n.country && n.country !== 'IN') || (!!n.org && VPN_NETWORK.test(n.org))
  } catch {
    return false
  }
}
