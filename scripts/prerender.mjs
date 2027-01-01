// Writes every website page as finished HTML after `vite build` (see the "build" script):
//   dist/index.html, dist/personal-training-kakinada.html, …  the website, with its title, description, Open Graph tags
//                                                             and structured data; hosts serve them at /personal-training-kakinada
//   dist/app.html, dist/404.html                              the app shell for everything else (/login, /app, /dashboard …)
//   dist/sitemap.xml, dist/robots.txt
// Hosting: Cloudflare Pages (public/_worker.js sends unknown addresses to the app shell) or Netlify (netlify.toml).
// The pages use the gym's live public summary (plans, timings, coaches) read with the public anon key at build time.
// If it can't be read, the pages are still written, just without those details, and the build carries on.
import { mkdir, readFile, readdir, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { pathToFileURL } from 'node:url'

const root = path.resolve(import.meta.dirname, '..')
const dist = path.join(root, 'dist')
const ssr = await import(pathToFileURL(path.join(root, 'dist-ssr', 'ssr.js')).href)
// The site's public address, for canonical links and the sitemap: SITE_URL if set, else the host's own address.
// Cloudflare gives each build its own address (https://<build>.<project>.pages.dev); the live one drops the first part.
const cfLive = process.env.CF_PAGES_URL && process.env.CF_PAGES_BRANCH === 'main' ? process.env.CF_PAGES_URL.replace(/^https:\/\/[^.]+\./, 'https://') : null
const origin = (process.env.SITE_URL || cfLive || process.env.URL || ssr.DEFAULT_ORIGIN).replace(/\/+$/, '')

async function readSite() {
  if (process.env.PRERENDER_SITE_JSON) return JSON.parse(await readFile(process.env.PRERENDER_SITE_JSON, 'utf8'))
  const url = (process.env.VITE_SUPABASE_URL || ssr.SUPABASE_URL).replace(/\/+$/, '')
  const key = process.env.VITE_SUPABASE_ANON_KEY || ssr.SUPABASE_ANON_KEY
  try {
    const res = await fetch(`${url}/rest/v1/rpc/site_info`, {
      method: 'POST', body: '{}', signal: AbortSignal.timeout(20_000),
      headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    })
    if (!res.ok) throw new Error(`${res.status} ${(await res.text()).slice(0, 200)}`)
    return await res.json()
  } catch (e) {
    console.warn(`prerender: could not read the gym's details (${e.message}); writing the pages without them`)
    return null
  }
}

const site = await readSite()
const template = await readFile(path.join(dist, 'index.html'), 'utf8')
const json = (v) => JSON.stringify(v).replace(/[<\u2028\u2029]/g, (ch) => '\\u' + ch.charCodeAt(0).toString(16).padStart(4, '0'))

// The app shell: never indexed by search engines. 404.html is the same shell, so an unknown address still opens the app.
const shell = template.replace('<head>', '<head>\n    <meta name="robots" content="noindex" />')
await writeFile(path.join(dist, 'app.html'), shell)
await writeFile(path.join(dist, '404.html'), shell)

// Unknown addresses answer 404 (they used to say 200, so a search engine could keep them), while the app's own
// addresses still open the app. The worker learns the app's first path parts from the route and menu files here, so a
// new screen is covered without listing it by hand. Without the list (the placeholder left as it is) nothing is 404.
const routes = (await Promise.all(['src/App.tsx', 'src/nav.ts'].map((f) => readFile(path.join(root, f), 'utf8')))).join('\n')
const appPaths = [...new Set([...routes.matchAll(/['"`]\/([a-z0-9][a-z0-9_-]*)/g)].map((m) => m[1]).concat(Object.values(ssr.PATHS).map((p) => p.split('/')[1]).filter(Boolean)))].sort()
if (appPaths.length < 40 || !['login', 'dashboard', 'door', 'booking', 'receipt', 'set-password', 'events'].every((x) => appPaths.includes(x))) throw new Error('prerender: the app\'s addresses could not be read')
const workerFile = path.join(dist, '_worker.js')
const worker = await readFile(workerFile, 'utf8')
if (!worker.includes('const APP_PATHS = []')) throw new Error('prerender: APP_PATHS is missing from _worker.js')
await writeFile(workerFile, worker.replace('const APP_PATHS = []', `const APP_PATHS = ${JSON.stringify(appPaths)}`))

// The website's two fonts (Lovelo Black for the headlines, Garet for everything else), preloaded so the first paint
// is already in them.
const assetFiles = await readdir(path.join(dist, 'assets'))
const preload = ['/fonts/lovelo-black.woff2', '/fonts/garet-book.woff2', '/fonts/garet-heavy.woff2']
  .map((f) => `<link rel="preload" href="${f}" as="font" type="font/woff2" crossorigin />`).join('\n    ')

// Home only: on the first visit in a session, a black screen covers the page until the opening loader takes over
// (hero/HomeHero.tsx), so the static page never flashes first. It lifts itself after 9 seconds whatever happens.
// The 3D hero's code starts downloading here, alongside the page's own, instead of after it: the loader is shorter.
const emblemFile = assetFiles.find((f) => /^emblem-.*\.js$/.test(f))
const warm3d = emblemFile ? `var l=document.createElement('link');l.rel='modulepreload';l.fetchPriority='low';l.href='/assets/${emblemFile}';document.head.appendChild(l)` : ''
const introVeil = `<script>(function(){try{${warm3d}}catch(e){}try{var d=document.documentElement;if(sessionStorage.getItem('sf.intro'))return;d.setAttribute('data-intro','1');setTimeout(function(){d.removeAttribute('data-intro')},9000)}catch(e){}})()</script>`
// The Meta Pixel's base code (dataset 1841105727172656), in every website page's head as Meta asks; not in the app shell.
// Later page views and ViewContent: src/site/pixel.ts. Purchases and leads go from the database (Conversions API).
// disablePushState: the pixel doesn't count address changes itself (each booking step changes ?booking=…); the site
// counts a page view only when the page itself changes. autoConfig off: no automatic button-click or page-text
// events (only the events we send), so nothing from the dashboard or forms is picked up.
// Only on www.shaanfitness.com (31 Dec 2026): preview builds (*.pages.dev, Netlify) and any other host load nothing and
// send nothing to Meta, and the dataset's allow list (shaanfitness.com) refuses them too. No <noscript> image: it would
// count a page view from any host, as a page without JavaScript can't check where it is.
const META_PIXEL_ID = '1841105727172656'
const META_HOST = 'www.shaanfitness.com'
const metaPixel = `<script>if(location.hostname==='${META_HOST}'){!function(f,b,e,v,n,t,s){if(f.fbq)return;n=f.fbq=function(){n.callMethod?n.callMethod.apply(n,arguments):n.queue.push(arguments)};if(!f._fbq)f._fbq=n;n.push=n;n.loaded=!0;n.version='2.0';n.queue=[];t=b.createElement(e);t.async=!0;t.src=v;s=b.getElementsByTagName(e)[0];s.parentNode.insertBefore(t,s)}(window,document,'script','https://connect.facebook.net/en_US/fbevents.js');fbq.disablePushState=true;fbq('set','autoConfig',false,'${META_PIXEL_ID}');fbq('init','${META_PIXEL_ID}');fbq('track','PageView')}</script>`
// Every website page is dark: say so before the stylesheet arrives, so the browser never paints a white page first.
const darkFirst = `<meta name="color-scheme" content="dark" />\n    <style id="sf-dark">html{background:#080C24}</style>`

// A client signed in on this device sees the app, not the website, until they sign out (the mark is kept by
// src/auth.tsx). Checked before anything draws, so the website never flashes.
const clientToApp = `<script>try{if(localStorage.getItem('sf.app')==='member')location.replace('/app')}catch(e){}</script>`

let count = 0
for (const id of ssr.PAGE_IDS) {
  const page = ssr.renderPage(id, site, origin)
  if (!page.html.includes('id="sf-h1"')) throw new Error(`prerender: ${id} rendered without its headline`)
  const html = template
    .replace('<html lang="en">', '<html lang="en" data-prerendered="1">')
    .replace('<meta charset="UTF-8" />', `<meta charset="UTF-8" />\n    ${clientToApp}\n    ${darkFirst}`)
    .replace(/<title>[^<]*<\/title>/, '')
    .replace(/<meta name="description"[^>]*>/, '')
    .replace('</head>', `    ${page.head}\n    ${preload}\n    ${id === 'home' ? introVeil : ''}\n    ${metaPixel}\n  </head>`)
    // The app's theme fonts load without holding up the page.
    .replace(/<link rel="stylesheet" href="(https:\/\/fonts\.googleapis\.com[^"]+)" \/>/, '<link rel="stylesheet" href="$1" media="print" onload="this.media=\'all\'" />')
    .replace('<div id="root"></div>', `<div id="root">${page.html}</div>\n    <script>window.__SITE__ = ${json(ssr.normalizeSite(site))}</script>`)
  const file = ssr.PATHS[id] === '/' ? path.join(dist, 'index.html') : path.join(dist, `${ssr.PATHS[id].slice(1)}.html`)
  await mkdir(path.dirname(file), { recursive: true })
  await writeFile(file, html)
  count++
}

const today = new Date().toISOString().slice(0, 10)
const priority = { home: '1.0', gym: '0.9', personal: '0.9', group: '0.9', weightLoss: '0.9', plans: '0.9', timings: '0.8', contact: '0.8', coaches: '0.6', results: '0.6', about: '0.6', certified: '0.6', book: '0.8', dayclub: '0.9' }
await writeFile(path.join(dist, 'sitemap.xml'), `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${ssr.PAGE_IDS.map((id) => `  <url><loc>${origin}${ssr.PATHS[id]}</loc><lastmod>${today}</lastmod><priority>${priority[id] ?? '0.5'}</priority></url>`).join('\n')}
</urlset>
`)
await writeFile(path.join(dist, 'robots.txt'), `User-agent: *
Allow: /
Disallow: /app$
Disallow: /app/
Disallow: /coach$
Disallow: /coach/
Disallow: /doctor
Disallow: /dashboard
Disallow: /login
Disallow: /join
Disallow: /print/

Sitemap: ${origin}/sitemap.xml
`)
console.log(`prerender: ${count} pages for ${origin}${site ? '' : ' (without the gym\'s details)'}, sitemap.xml, robots.txt, app.html, 404.html`)
process.exit(0)
