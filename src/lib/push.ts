import { supabase } from './supabase'
import { isIos, isStandalone } from './install'

// Phone notifications (Web Push, part 86). Each phone or computer is turned on by its person, from a tap (browsers
// only ask from one). The subscription goes to the database, which sends through the website's relay.
// iPhone: only an app added to the Home Screen (iOS 16.4 or later) can have notifications.

export type PushState = 'unsupported' | 'ios-install' | 'denied' | 'off' | 'on'
export type PushKind = 'app' | 'chat' | 'alert' | 'door' | 'coach'

const supported = () =>
  typeof window !== 'undefined' && 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window

export function pushState(subscribed: boolean): PushState {
  if (typeof window === 'undefined') return 'unsupported'
  if (isIos() && !isStandalone()) return 'ios-install'
  if (!supported()) return 'unsupported'
  if (Notification.permission === 'denied') return 'denied'
  return subscribed && Notification.permission === 'granted' ? 'on' : 'off'
}

async function registration() {
  const reg = (await navigator.serviceWorker.getRegistration('/')) ?? (await navigator.serviceWorker.register('/sw.js'))
  return navigator.serviceWorker.ready.then(() => reg)
}

const rpc = async <T>(fn: string, args: Record<string, unknown> = {}) => {
  const r = await supabase.rpc(fn, args)
  if (r.error) throw new Error(r.error.message)
  return r.data as T
}
export interface PushConfig { public_key: string; devices: number; off: PushKind[] }
export const pushConfig = () => rpc<PushConfig>('push_config')
export const pushPrefsSave = (off: PushKind[]) => rpc<void>('push_prefs_save', { p_off: off })
export const pushTest = () => rpc<{ sent: number; result: string | null }>('push_test')

const keyBytes = (b64: string) => {
  const s = atob(b64.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((b64.length + 3) % 4))
  return Uint8Array.from(s, (c) => c.charCodeAt(0))
}
const device = () => {
  const ua = navigator.userAgent
  const os = /iphone|ipad/i.test(ua) ? 'iPhone' : /android/i.test(ua) ? 'Android' : /mac os/i.test(ua) ? 'Mac' : /windows/i.test(ua) ? 'Windows' : 'Computer'
  const br = /edg\//i.test(ua) ? 'Edge' : /firefox/i.test(ua) ? 'Firefox' : /crios|chrome/i.test(ua) ? 'Chrome' : /safari/i.test(ua) ? 'Safari' : 'Browser'
  return `${os} · ${br}`
}

/** This phone's subscription, if notifications are on here. */
export async function currentSubscription() {
  if (!supported() || Notification.permission !== 'granted') return null
  const reg = await navigator.serviceWorker.getRegistration('/')
  return (await reg?.pushManager.getSubscription()) ?? null
}

/** Turn notifications on for this phone (call from a tap). */
export async function enablePush(): Promise<PushState> {
  if (!supported()) return isIos() && !isStandalone() ? 'ios-install' : 'unsupported'
  const permission = Notification.permission === 'granted' ? 'granted' : await Notification.requestPermission()
  if (permission !== 'granted') return permission === 'denied' ? 'denied' : 'off'
  const cfg = await pushConfig()
  const reg = await registration()
  let sub = await reg.pushManager.getSubscription()
  // A subscription made with another key (the gym's keys were remade) is replaced.
  const key = sub?.options?.applicationServerKey
  if (sub && key && btoa(String.fromCharCode(...new Uint8Array(key))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') !== cfg.public_key) {
    await sub.unsubscribe().catch(() => undefined)
    sub = null
  }
  sub ??= await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: keyBytes(cfg.public_key) })
  await rpc('push_subscribe', { p: { ...sub.toJSON(), device: device() } })
  return 'on'
}

export async function disablePush() {
  const sub = await currentSubscription()
  if (!sub) return
  await rpc('push_unsubscribe', { p_endpoint: sub.endpoint }).catch(() => undefined)
  await sub.unsubscribe().catch(() => undefined)
}

/** Once a session after sign-in: a phone with notifications on tells the database its subscription again (the push
 * service can change it), so the right person gets them on a shared phone. Taps on a notification open their page. */
let synced = false
export function syncPush() {
  if (synced || !supported()) return
  synced = true
  navigator.serviceWorker.addEventListener('message', (e) => {
    const d = e.data as { type?: string; url?: string } | null
    if (d?.type === 'open' && typeof d.url === 'string' && d.url.startsWith('/')) window.location.assign(d.url)
  })
  void currentSubscription().then((sub) => (sub ? rpc('push_subscribe', { p: { ...sub.toJSON(), device: device() } }) : null)).catch(() => undefined)
}

/** The prompt card: asked again two weeks after "Not now". */
const ASK = 'sf-push-asked'
export const pushAskedRecently = () => {
  try { return Date.now() - Number(localStorage.getItem(ASK) || 0) < 14 * 86400_000 } catch { return false }
}
export const pushAskLater = () => { try { localStorage.setItem(ASK, String(Date.now())) } catch { /* private mode */ } }
