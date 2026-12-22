// Shaan Fitness service worker: only steps in when the phone has no connection, and then shows a friendly offline
// page. While online it never touches a page load (the browser loads every page itself, as if there were no service
// worker), and it caches nothing else, so every visit gets the latest app and data.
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
