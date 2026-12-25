// Shaan Fitness service worker: only steps in when the phone has no connection, and then shows a friendly offline
// page. While online it never touches a page load (the browser loads every page itself, as if there were no service
// worker), and it caches nothing else, so every visit gets the latest app and data.
// v3 (25 Dec 2026): phone notifications (Web Push, part 86): each push is shown as a notification, and tapping it
// opens the page it's about (in the app already open, if there is one).
// v2 (22 Dec 2026): the offline page was cached through a redirect (/offline.html → /offline), and a browser refuses a
// redirected answer for a page load, so a short network drop showed "This site can't be reached" (ERR_FAILED) instead.
const OFFLINE = '/offline'
const CACHE = 'sf-offline-v2'
const FALLBACK = '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Shaan Fitness</title>'
  + '<body style="margin:0;min-height:100vh;display:grid;place-items:center;background:#0b0b0c;color:#f2efe8;font:16px/1.6 system-ui,sans-serif;text-align:center;padding:24px">'
  + '<div><h1 style="font-size:22px;margin:0 0 8px">You’re offline</h1><p style="margin:0 0 18px;color:#b9b4aa">Check your connection, then try again.</p>'
  + '<button onclick="location.reload()" style="padding:12px 22px;border-radius:12px;border:0;background:#c9a24a;color:#111;font-weight:700">Try again</button></div>'

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    try {
      const c = await caches.open(CACHE)
      const res = await fetch(OFFLINE, { cache: 'no-store' })
      // Kept as a plain answer (no redirect inside), the only kind a page load accepts.
      if (res.ok) await c.put(OFFLINE, new Response(await res.blob(), { headers: { 'Content-Type': 'text/html; charset=utf-8' } }))
    } catch { /* the built-in page below is used instead */ }
    await self.skipWaiting()
  })())
})

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k)))).then(() => self.clients.claim()),
  )
})

async function offlinePage() {
  const hit = await caches.match(OFFLINE)
  if (hit) return new Response(await hit.blob(), { status: 200, headers: { 'Content-Type': 'text/html; charset=utf-8' } })
  return new Response(FALLBACK, { status: 200, headers: { 'Content-Type': 'text/html; charset=utf-8' } })
}

self.addEventListener('fetch', (event) => {
  if (event.request.mode !== 'navigate') return
  // Online: hands off. The browser loads the page itself.
  if (self.navigator && self.navigator.onLine !== false) return
  event.respondWith(offlinePage())
})

// Phone notifications. The website's relay sends {title, body, url, tag, urgent}; an urgent one (the door that didn't
// open) stays on screen until it's tapped or swiped away.
self.addEventListener('push', (event) => {
  let d = {}
  try { d = event.data ? event.data.json() : {} } catch { d = { body: event.data ? event.data.text() : '' } }
  const options = {
    body: d.body || '', icon: '/icon-192.png', badge: '/badge-96.png', data: { url: d.url || '/' },
    tag: d.tag || undefined, renotify: !!d.tag, requireInteraction: !!d.urgent, vibrate: d.urgent ? [200, 100, 200, 100, 200] : [80],
  }
  event.waitUntil(self.registration.showNotification(d.title || 'Shaan Fitness', options))
})

self.addEventListener('notificationclick', (event) => {
  event.notification.close()
  const url = new URL((event.notification.data && event.notification.data.url) || '/', self.location.origin)
  if (url.origin !== self.location.origin) return
  event.waitUntil((async () => {
    const open = await self.clients.matchAll({ type: 'window', includeUncontrolled: true })
    for (const c of open) {
      if (new URL(c.url).origin !== url.origin) continue
      try { await c.focus() } catch { /* not allowed to focus: open a new one below */ continue }
      try { await c.navigate(url.href) } catch { c.postMessage({ type: 'open', url: url.pathname + url.search }) }
      return
    }
    await self.clients.openWindow(url.href)
  })())
})
