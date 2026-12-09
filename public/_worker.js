// Cloudflare Pages (www.shaanfitness.com): website pages and files are served as they are. Any other address without a file extension
// (/login, /app/plan, /dashboard, /clients/…) is a page of the app, so it gets the app shell, which handles its own routes.

// The studio's biometric device (eSSL / ZKTeco "push", also called ADMS) talks to /iclock/…: it says hello, uploads
// punches and its users, asks for commands and reports what it did. Each request goes to a database function
// (supabase/migrations/…_device_push.sql), which only acts for devices added in the Biometric Manager. The project URL
// and key are the app's public ones; they can do nothing the database's rules don't allow.
const SUPABASE_URL = 'https://lntcpgoazfddrcgferme.supabase.co'
const SUPABASE_ANON_KEY =
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImxudGNwZ29hemZkZHJjZ2Zlcm1lIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTEzNzA4MTAsImV4cCI6MjEwNjk0NjgxMH0.pdyQE75YK16EaVH8id2YqJH5K_4Px9MSiu5WstbiBzs'

async function rpc(env, fn, args) {
  const base = env?.SUPABASE_URL || SUPABASE_URL
  const key = env?.SUPABASE_ANON_KEY || SUPABASE_ANON_KEY
  const res = await fetch(`${base}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(args),
  })
  if (!res.ok) throw new Error(`${fn}: ${res.status} ${(await res.text()).slice(0, 300)}`)
  return res.json()
}

async function iclock(request, env, url) {
  const q = Object.fromEntries(url.searchParams)
  const sn = q.SN || q.sn || ''
  // Some eSSL firmware adds ".aspx" (eTimeTrackLite's server ran on IIS): the same requests.
  const path = url.pathname.replace(/\.aspx$/i, '').replace(/\/+$/, '').toLowerCase()
  const text = (body, status = 200) => new Response(body, { status, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } })
  try {
    if (path === '/iclock/cdata' && request.method !== 'POST') {
      // Hello: the device's settings; a device that wasn't added still gets an OK, so it keeps trying (nothing is kept).
      return text((await rpc(env, 'device_hello', { p_serial: sn, p_query: q })) ?? 'OK')
    }
    if (path === '/iclock/cdata') {
      const body = await request.text()
      return text(await rpc(env, 'device_upload', { p_serial: sn, p_table: q.table || q.Table || '', p_body: body, p_stamp: q.Stamp || q.stamp || null }))
    }
    if (path === '/iclock/getrequest') return text(await rpc(env, 'device_poll', { p_serial: sn, p_query: q }))
    if (path === '/iclock/devicecmd') return text(await rpc(env, 'device_report', { p_serial: sn, p_body: await request.text() }))
    return text('OK')   // ping, file uploads and anything else the firmware sends
  } catch (e) {
    console.error('iclock', path, sn, String(e))
    return text('ERROR', 500)   // the device tries again after ErrorDelay; nothing it sent is lost
  }
}

// Razorpay's webhook (Razorpay › Webhooks: https://www.shaanfitness.com/razorpay/webhook). The body goes to the database
// exactly as it came, with Razorpay's signature, so the database can check it with the webhook secret the owner set in
// the dashboard. Anything not signed with that secret changes nothing. A failure answers 500, so Razorpay sends it again.
async function razorpayWebhook(request, env) {
  if (request.method !== 'POST') return new Response('Method not allowed', { status: 405 })
  try {
    const body = await request.text()
    if (body.length > 200000) return new Response('Too large', { status: 413 })
    const out = await rpc(env, 'razorpay_webhook', { p_body: body, p_signature: request.headers.get('x-razorpay-signature') || '' })
    return new Response(String(out ?? 'ok'), { status: out === 'bad signature' ? 401 : 200, headers: { 'Cache-Control': 'no-store' } })
  } catch (e) {
    console.error('razorpay webhook', String(e))
    return new Response('ERROR', { status: 500 })
  }
}

// Razorpay's API for the database (/razorpay/api/v1/...). The database's own HTTPS calls to api.razorpay.com can fail on
// Supabase, so it sends them here and this forwards them unchanged, with the database's own Razorpay login. Only
// Razorpay's orders and payments, only to api.razorpay.com; nothing is kept here.
const RZP_PATH = /^\/v1\/(orders|payments)(\/[A-Za-z0-9_]{1,40}){0,2}$/
async function razorpayRelay(request, url) {
  const json = (o, status) => new Response(JSON.stringify(o), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } })
  const path = url.pathname.slice('/razorpay/api'.length)
  if (!RZP_PATH.test(path) || !['GET', 'POST'].includes(request.method)) return json({ error: { description: 'Not found' } }, 404)
  const auth = request.headers.get('authorization') || ''
  if (!/^Basic [A-Za-z0-9+/=]{16,200}$/.test(auth)) return json({ error: { description: 'Razorpay keys are missing' } }, 401)
  const init = { method: request.method, headers: { Authorization: auth, Accept: 'application/json', 'Content-Type': 'application/json' } }
  if (request.method === 'POST') {
    const body = await request.text()
    if (body.length > 20000) return json({ error: { description: 'Too large' } }, 413)
    init.body = body
  }
  try {
    const res = await fetch('https://api.razorpay.com' + path + url.search, init)
    const out = await res.text()
    return new Response(out, { status: res.status, headers: { 'Content-Type': res.headers.get('content-type') || 'application/json', 'Cache-Control': 'no-store' } })
  } catch (e) {
    console.error('razorpay relay', String(e))
    return json({ error: { description: 'Razorpay could not be reached' } }, 502)
  }
}

// WhatsApp relay (POST /wa/relay) for the database's calls to the WhatsApp service it is connected to (UltraMsg, Green
// API or Meta's Cloud API), as for Razorpay: its own HTTPS calls can fail on Supabase. Forwards only to those services;
// nothing is kept here. Answers {status, body} with the service's own answer.
const WA_HOST = /^(api\.ultramsg\.com|api\.green-api\.com|([a-z0-9-]+\.)?api\.greenapi\.com|graph\.facebook\.com)$/
async function waRelay(request) {
  const json = (o, status = 200) => new Response(JSON.stringify(o), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } })
  if (request.method !== 'POST') return json({ error: 'POST only' }, 405)
  let m
  try { m = JSON.parse(await request.text()) } catch { return json({ error: 'Bad request' }, 400) }
  let u
  try { u = new URL(String(m.url || '')) } catch { return json({ error: 'Bad address' }, 400) }
  if (u.protocol !== 'https:' || !WA_HOST.test(u.hostname)) return json({ error: 'Only WhatsApp services' }, 400)
  const method = m.method === 'GET' ? 'GET' : 'POST'
  const headers = {}
  for (const [k, v] of Object.entries(m.headers || {})) if (/^[A-Za-z-]{1,40}$/.test(k) && typeof v === 'string' && v.length < 2000) headers[k] = v
  if (m.type) headers['Content-Type'] = String(m.type)
  const init = { method, headers }
  if (method === 'POST' && typeof m.body === 'string') {
    if (m.body.length > 60000) return json({ error: 'Too large' }, 413)
    init.body = m.body
  }
  try {
    const res = await Promise.race([fetch(u.toString(), init), new Promise((_, no) => setTimeout(() => no(new Error('timeout')), 14000))])
    const text = await res.text()
    return json({ status: res.status, body: text.slice(0, 200000) })
  } catch (e) {
    console.error('wa relay', u.hostname, String(e))
    return json({ error: 'The WhatsApp service could not be reached' }, 502)
  }
}

// Email relay (POST /mail/send). The database can't speak SMTP, so it hands each email here with the studio's own
// mailbox login (Dashboard › Fitness Center › Email Manager), and this sends it through that mailbox: Gmail, Hostinger,
// Zoho or any provider on port 465 (SSL) or 587 (STARTTLS). Nothing is kept here; without a valid mailbox login nothing
// can be sent, so the relay is no use to anyone else. Answers {ok, id} or {ok: false, error} with the server's reason.
const MAIL_HOST = /^(smtp|mail|smtpout|smtppro|smtp-relay|outbound|send)[a-z0-9-]*(\.[a-z0-9-]+)+\.[a-z]{2,}$/
const EMAIL = /^[^@\s<>"(),;:\\]+@[a-z0-9.-]+\.[a-z]{2,}$/i
const oneLine = (s, max = 300) => String(s ?? '').replace(/[\r\n]+/g, ' ').trim().slice(0, max)
const b64 = (s) => {
  const bytes = new TextEncoder().encode(String(s ?? ''))
  let bin = ''
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000))
  return btoa(bin)
}
const wrap76 = (s) => s.replace(/.{1,76}/g, '$&\r\n')
const word = (s) => (/^[\x20-\x7e]*$/.test(s) ? s : `=?UTF-8?B?${b64(s)}?=`)
const address = (name, email) => (name ? `${/^[\x20-\x7e]*$/.test(name) ? `"${name.replace(/["\\]/g, '')}"` : word(name)} <${email}>` : `<${email}>`)

function mimeMessage(m) {
  const domain = m.from.split('@')[1]
  const id = `<${crypto.randomUUID()}@${domain}>`
  const boundary = `sf-${crypto.randomUUID()}`
  const head = [
    `From: ${address(oneLine(m.from_name, 80), m.from)}`,
    `To: ${address(oneLine(m.to_name, 80), m.to)}`,
    ...(m.reply_to ? [`Reply-To: <${m.reply_to}>`] : []),
    `Subject: ${word(oneLine(m.subject, 200))}`,
    `Date: ${new Date().toUTCString().replace('GMT', '+0000')}`,
    `Message-ID: ${id}`,
    'MIME-Version: 1.0',
  ]
  const part = (type, body) => `--${boundary}\r\nContent-Type: ${type}; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n${wrap76(b64(body))}`
  const body = m.html
    ? [`Content-Type: multipart/alternative; boundary="${boundary}"`, '', part('text/plain', m.text || ''), part('text/html', m.html), `--${boundary}--`, ''].join('\r\n')
    : ['Content-Type: text/plain; charset=UTF-8', 'Content-Transfer-Encoding: base64', '', wrap76(b64(m.text || ''))].join('\r\n')
  return { id, data: `${head.join('\r\n')}\r\n${body}` }
}

// One SMTP conversation: read whole replies (multi-line ones end with "NNN "), write commands.
function smtpLines(socket) {
  const reader = socket.readable.getReader()
  const writer = socket.writable.getWriter()
  const dec = new TextDecoder()
  let buf = ''
  return {
    async reply() {
      const lines = []
      for (;;) {
        let nl
        while ((nl = buf.indexOf('\n')) >= 0) {
          const line = buf.slice(0, nl).replace(/\r$/, '')
          buf = buf.slice(nl + 1)
          lines.push(line)
          if (/^\d{3}( |$)/.test(line)) return { code: Number(line.slice(0, 3)), text: lines.join('\n') }
        }
        const { value, done } = await reader.read()
        if (done) throw new Error(`the mail server closed the connection${lines.length ? `: ${lines.join(' ')}` : ''}`)
        buf += dec.decode(value, { stream: true })
      }
    },
    write: (s) => writer.write(new TextEncoder().encode(s)),
    release() { reader.releaseLock(); writer.releaseLock() },
  }
}

async function smtpSend(m, env) {
  const { connect } = await import('cloudflare:sockets')
  const local = env?.MAIL_TEST_PLAIN === '1' && m.host === '127.0.0.1'   // the local test server only
  let socket = connect({ hostname: m.host, port: m.port }, { secureTransport: local ? 'off' : m.secure === 'ssl' ? 'on' : 'starttls' })
  let io = smtpLines(socket)
  const step = async (cmd, ok, label) => {
    if (cmd != null) await io.write(`${cmd}\r\n`)
    const r = await io.reply()
    if (!ok.includes(r.code)) throw new Error(`${label}: ${r.text.replace(/\n/g, ' ').slice(0, 240)}`)
    return r
  }
  try {
    await step(null, [220], 'Greeting')
    let hello = await step('EHLO shaanfitness.com', [250], 'EHLO')
    if (m.secure !== 'ssl' && !local) {
      await step('STARTTLS', [220], 'STARTTLS')
      io.release()
      socket = socket.startTls()
      io = smtpLines(socket)
      hello = await step('EHLO shaanfitness.com', [250], 'EHLO')
    }
    if (/AUTH[ =][^\n]*\bPLAIN\b/i.test(hello.text)) await step(`AUTH PLAIN ${b64(`\0${m.user}\0${m.pass}`)}`, [235], 'Login')
    else {
      await step('AUTH LOGIN', [334], 'Login')
      await step(b64(m.user), [334], 'Login')
      await step(b64(m.pass), [235], 'Login')
    }
    await step(`MAIL FROM:<${m.from}>`, [250], 'Sender')
    await step(`RCPT TO:<${m.to}>`, [250, 251], 'Recipient')
    await step('DATA', [354], 'DATA')
    const msg = mimeMessage(m)
    await io.write(`${msg.data}\r\n.\r\n`)
    await step(null, [250], 'Sending')
    try { await io.write('QUIT\r\n') } catch { /* already done */ }
    return msg.id
  } finally {
    try { socket.close() } catch { /* closed */ }
  }
}

async function mailRelay(request, env) {
  const json = (o, status = 200) => new Response(JSON.stringify(o), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } })
  if (request.method !== 'POST') return json({ ok: false, error: 'POST only' }, 405)
  let m
  try {
    const raw = await request.text()
    if (raw.length > 400000) return json({ ok: false, error: 'Too large' }, 413)
    m = JSON.parse(raw)
  } catch { return json({ ok: false, error: 'Not JSON' }, 400) }
  m.host = String(m.host || '').toLowerCase().trim()
  m.port = Number(m.port)
  const local = env?.MAIL_TEST_PLAIN === '1' && m.host === '127.0.0.1'
  if (!local && (!MAIL_HOST.test(m.host) || ![465, 587].includes(m.port))) return json({ ok: false, error: 'Use your mail provider\'s SMTP server on port 465 (SSL) or 587 (TLS), e.g. smtp.gmail.com' }, 400)
  for (const k of ['from', 'to']) if (!EMAIL.test(String(m[k] || ''))) return json({ ok: false, error: `Not an email address: ${k}` }, 400)
  if (m.reply_to && !EMAIL.test(String(m.reply_to))) delete m.reply_to
  if (!m.user || !m.pass) return json({ ok: false, error: 'The mailbox login is missing' }, 400)
  if (!m.text && !m.html) return json({ ok: false, error: 'Nothing to send' }, 400)
  try {
    const id = await Promise.race([smtpSend(m, env), new Promise((_, no) => setTimeout(() => no(new Error('The mail server did not answer in time')), 20000))])
    return json({ ok: true, id })
  } catch (e) {
    return json({ ok: false, error: String(e?.message || e).slice(0, 300) })
  }
}

// Short links for posters, QR codes and word of mouth.
const SHORT = {
  '/999': '/day-club?utm_source=offline&utm_medium=qr&utm_campaign=dayclub-999',
  '/dayclub': '/day-club',
}

// A packaged food by its barcode, from Open Food Facts (open data, ODbL): name, brand, pack and serving size, and the label's
// numbers per 100 g or ml. Kept a week at Cloudflare. The app shows the source and adds the food to the gym's list.
async function foodBarcode(request, url, ctx) {
  const code = url.pathname.slice('/food/barcode/'.length).replace(/\D/g, '')
  const json = (body, status = 200, cache = 'public, max-age=604800') =>
    new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': cache, 'Access-Control-Allow-Origin': '*' } })
  if (!/^\d{8,14}$/.test(code)) return json({ found: false, error: 'barcode' }, 400, 'no-store')
  const cache = caches.default
  const key = new Request(`https://food-cache.shaanfitness.com/${code}`)
  const hit = await cache.match(key)
  if (hit) return hit
  const fields = 'product_name,product_name_en,brands,quantity,serving_size,serving_quantity,nutriments,image_front_small_url,labels_tags,ingredients_analysis_tags'
  let res
  try {
    res = await fetch(`https://world.openfoodfacts.org/api/v2/product/${code}.json?fields=${fields}`, { headers: { 'User-Agent': 'ShaanFitness/1.0 (www.shaanfitness.com)' } })
  } catch { return json({ found: false, error: 'offline' }, 502, 'no-store') }
  if (res.status === 404) { const out = json({ found: false, code }, 200, 'public, max-age=86400'); ctx?.waitUntil?.(cache.put(key, out.clone())); return out }
  if (!res.ok) return json({ found: false, error: 'source' }, 502, 'no-store')
  const data = await res.json()
  const p = data.product
  if (data.status !== 1 || !p) { const out = json({ found: false, code }, 200, 'public, max-age=86400'); ctx?.waitUntil?.(cache.put(key, out.clone())); return out }
  const n = p.nutriments || {}
  const num = (v) => (v === undefined || v === null || v === '' || Number.isNaN(Number(v)) ? null : Math.round(Number(v) * 10) / 10)
  const kcal = num(n['energy-kcal_100g']) ?? (num(n.energy_100g) !== null ? Math.round(num(n.energy_100g) / 4.184) : null)
  const ml = /\bml\b|\bl\b|litre|liter/i.test(`${p.quantity || ''} ${p.serving_size || ''}`) && !/\bg\b/i.test(p.quantity || '')
  const labels = [...(p.labels_tags || []), ...(p.ingredients_analysis_tags || [])]
  const veg = labels.includes('en:non-vegetarian') ? false : labels.some((x) => x === 'en:vegetarian' || x === 'en:vegan') ? true : null
  const out = json({
    found: true, code, name: (p.product_name_en || p.product_name || '').trim(), brand: String(p.brands || '').split(',')[0].trim(),
    pack: p.quantity || null, serving_label: p.serving_size || null, serving_qty: num(p.serving_quantity), unit: ml ? 'ml' : 'g',
    per100: { calories: kcal, protein: num(n.proteins_100g), carbs: num(n.carbohydrates_100g), fats: num(n.fat_100g), fibre: num(n.fiber_100g), sugar: num(n.sugars_100g) },
    image: typeof p.image_front_small_url === 'string' && p.image_front_small_url.startsWith('https://images.openfoodfacts.org/') ? p.image_front_small_url : null,
    veg, source: 'Open Food Facts',
  })
  ctx?.waitUntil?.(cache.put(key, out.clone()))
  return out
}

// Justdial's lead push (Dashboard › Online booking › Justdial gives the owner the link with the gym's key). Justdial calls it
// for each new lead, by GET with the fields in the address or by POST (form or JSON); field names are taken in lower case.
// The database checks the key and makes the enquiry; Justdial gets RECEIVED.
async function justdialLead(request, env, url) {
  if (!['GET', 'POST'].includes(request.method)) return new Response('Method not allowed', { status: 405 })
  const p = {}
  for (const [k, v] of url.searchParams) p[k.toLowerCase()] = v
  if (request.method === 'POST') {
    const type = request.headers.get('content-type') || ''
    try {
      if (type.includes('json')) {
        const j = await request.json()
        const lead = Array.isArray(j) ? j[0] : (j && typeof j === 'object' && (j.data || j.lead)) || j
        for (const [k, v] of Object.entries(lead || {})) if (v != null && typeof v !== 'object') p[k.toLowerCase()] = String(v)
      } else {
        const f = type.includes('multipart') ? await request.formData() : new URLSearchParams(await request.text())
        for (const [k, v] of f) if (typeof v === 'string') p[k.toLowerCase()] = v
      }
    } catch { return new Response('BAD REQUEST', { status: 400 }) }
  }
  const key = p.key || ''
  delete p.key
  for (const k of Object.keys(p)) p[k] = p[k].slice(0, 500)
  try {
    const out = await rpc(env, 'justdial_lead', { p_key: key, p })
    const word = typeof out === 'string' ? out : 'RECEIVED'
    return new Response(word, { status: word === 'INVALID KEY' ? 403 : word === 'TOO MANY' ? 429 : 200, headers: { 'Content-Type': 'text/plain', 'Cache-Control': 'no-store' } })
  } catch (e) {
    console.error('justdial lead', String(e))
    return new Response('ERROR', { status: 500, headers: { 'Content-Type': 'text/plain' } })
  }
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url)
    if (/^\/iclock(\/|$)/i.test(url.pathname)) return iclock(request, env, url)
    if (url.pathname === '/razorpay/webhook') return razorpayWebhook(request, env)
    if (url.pathname === '/justdial/lead') return justdialLead(request, env, url)
    if (url.pathname.startsWith('/razorpay/api/')) return razorpayRelay(request, url)
    if (url.pathname === '/mail/send') return mailRelay(request, env)
    if (url.pathname === '/wa/relay') return waRelay(request)
    if (url.pathname.startsWith('/food/barcode/')) return foodBarcode(request, url, ctx)
    // The door QR asks which network a phone is on (country and provider, as Cloudflare sees it), to tell a member on a
    // VPN why their location can't be checked. Only for that answer; nothing is kept.
    if (url.pathname === '/net') {
      const cf = request.cf || {}
      return new Response(JSON.stringify({ country: cf.country || null, org: cf.asOrganization || null }),
        { headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } })
    }
    const short = SHORT[url.pathname.replace(/\/+$/, '').toLowerCase()]
    if (short) {
      const to = new URL(short, url.origin)
      for (const [k, v] of url.searchParams) to.searchParams.set(k, v)
      return Response.redirect(to.toString(), 302)
    }
    // One address for everyone: shaanfitness.com goes to www.shaanfitness.com.
    if (url.hostname === 'shaanfitness.com') {
      url.hostname = 'www.shaanfitness.com'
      return Response.redirect(url.toString(), 301)
    }
    // The Dandiya Nights lucky draw stays on its own site, exactly as it was (people registered there). This address
    // only points to it, keeping the rest of the path (/live, /admin, /display) and the query.
    if (url.pathname === '/luckydraw' || url.pathname.startsWith('/luckydraw/')) {
      const rest = url.pathname.slice('/luckydraw'.length).replace(/^\//, '')
      return Response.redirect(`https://shaanfitness.github.io/luckydraw/${rest}${url.search}`, 302)
    }
    const res = await env.ASSETS.fetch(request)
    const isPage = (request.method === 'GET' || request.method === 'HEAD') && !/\.[a-z0-9]{1,8}$/i.test(url.pathname)
    if (res.status !== 404 || !isPage) return res
    const shell = await env.ASSETS.fetch(new Request(new URL('/app', url), { headers: request.headers }))
    return new Response(request.method === 'HEAD' ? null : shell.body, { status: 200, headers: shell.headers })
  },
}
