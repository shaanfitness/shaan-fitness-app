// Checks the website assistant in the worker (public/_worker.js) with the live-shaped facts, no network:
// facts from the catalog, answers without AI in English and Telugu, the database's limits, and the AI path with a fake model.
import assert from 'node:assert/strict'
const worker = (await import(new URL('../public/_worker.js', import.meta.url))).default

const catalog = {
  enabled: true, programs: [
    { code: 'dayclub', name: 'Day Club', family: 'general', summary: 'Self training at your own start time.', includes: ['A trainer on the floor'],
      terms: [{ code: '1d', label: '1 day' }, { code: '1m', label: '1 month' }, { code: '12m', label: '12 months', sale: 'off' }] },
    { code: 'advanced', name: 'Advanced Training', family: 'coaching', summary: 'Coached group.', includes: [], terms: [{ code: '4w', label: '4 weeks' }, { code: '12w', label: '12 weeks' }] },
  ],
  slots: [
    { program: 'dayclub', start: '06:15', end: '07:15', prices: { '1d': 659, '1m': 2999 }, restricted: true },
    { program: 'dayclub', start: '11:30', end: '13:00', prices: { '1d': 219, '1m': 999 } },
    { program: 'dayclub', start: '18:00', end: '19:30', prices: { '1d': 659, '1m': 2999 } },
    { program: 'advanced', start: '07:30', end: '08:30', prices: { '4w': 4999, '12w': 13999 } },
  ],
}
const site = { studio: { name: 'Shaan Fitness', street1: '5th Floor, PNR Enclave', street2: 'RTO Office Road', city: 'Kakinada', pincode: '533003',
  timings: { days: [1, 2, 3, 4, 5, 6], sessions: [{ from: '05:00', to: '22:00' }] }, facilities: [] }, website: { map_url: 'https://maps.example/x' } }
let calls = []
let beginAnswer = { ok: true, id: '00000000-0000-4000-8000-0000000000aa' }
globalThis.fetch = async (url, init) => {
  const u = String(url)
  const fn = u.split('/rpc/')[1]
  calls.push({ fn: fn || u, body: init?.body ? JSON.parse(init.body) : null })
  const ok = (o) => new Response(JSON.stringify(o), { status: 200, headers: { 'Content-Type': 'application/json' } })
  if (fn === 'site_info') return ok(site)
  if (fn === 'booking_catalog') return ok(catalog)
  if (fn === 'assistant_config') return ok({ enabled: true, notes: 'Steam on Saturdays.' })
  if (fn === 'assistant_begin') return ok(beginAnswer)
  if (fn === 'assistant_end') return ok(null)
  throw new Error(`unexpected fetch ${u}`)
}
const ask = (q, env = {}, lang = 'en', extra = {}) => worker.fetch(new Request('https://www.shaanfitness.com/assistant/chat', {
  method: 'POST', headers: { 'Content-Type': 'application/json', Origin: 'https://www.shaanfitness.com', 'cf-connecting-ip': '1.2.3.4' },
  body: JSON.stringify({ session: 'sess-test-0001', lang, page: '/', messages: [{ role: 'user', content: q }], ...extra }),
}), env, {}).then((r) => r.json())

// Without AI: the facts answer.
let r = await ask('How much are the fees?')
assert.equal(r.engine, 'facts')
assert.match(r.answer, /Day Club: 1 month ₹999–₹2,999/)
assert.match(r.answer, /Advanced Training: 4 weeks ₹4,999/)
assert.doesNotMatch(r.answer, /sorry/i)
r = await ask('Where are you located?')
assert.match(r.answer, /PNR Enclave/)
assert.match(r.answer, /maps\.example/)
r = await ask('Do you give a free trial?')
assert.match(r.answer, /don't do free trials/)
assert.match(r.answer, /1-day pass from ₹219/)
r = await ask('ఫీజు ఎంత?', {}, 'te')
assert.match(r.answer, /ప్రస్తుత ధరలు/)
r = await ask('What are your timings?')
assert.match(r.answer, /Monday to Saturday: 5 AM to 10 PM\. Closed on Sunday\./)
assert.doesNotMatch(r.answer, /\.\./, 'no double full stop')
assert.match(r.answer, /11:30 AM, 6 PM/, 'only bookable Day Club times')
// The question and answer were kept.
const end = calls.filter((c) => c.fn === 'assistant_end').pop()
assert.equal(end.body.p.engine, 'facts')
assert.equal(calls.filter((c) => c.fn === 'assistant_begin').pop().body.p.who.length, 32, 'a hash, never the address')

// The database says no: no AI call.
beginAnswer = { ok: false, reason: 'limit' }
let aiCalls = 0
const fakeAI = { run: async (model, input) => { aiCalls++; return { response: `AI answer with ${input.messages.length} messages` } } }
r = await ask('Fees?', { AI: fakeAI })
assert.equal(r.engine, 'limit')
assert.match(r.answer, /WhatsApp/)
assert.equal(aiCalls, 0)

// With Workers AI: the system prompt carries the rules and live prices; markdown and "sorry" are tidied away.
beginAnswer = { ok: true, id: '00000000-0000-4000-8000-0000000000bb' }
let seen = null
const ai = { run: async (model, input) => { seen = { model, input }; return { response: "**Sorry**, I'm sorry! ## Day Club\nIt's ₹999 a month at 11:30 AM." } } }
r = await ask('Price at 11:30?', { AI: ai }, 'en', { messages: [{ role: 'assistant', content: 'Hi!' }, { role: 'user', content: 'Hi' }, { role: 'assistant', content: 'Hello' }, { role: 'user', content: 'Price at 11:30?' }] })
assert.equal(r.engine, 'workers-ai')
assert.equal(seen.model, '@cf/meta/llama-3.3-70b-instruct-fp8-fast')
const sys = seen.input.messages[0].content
assert.match(sys, /Never say "sorry"/)
assert.match(sys, /No medical advice/)
assert.match(sys, /Day Club 1 month ₹999 to ₹2,999 by start time|1 month ₹999 to ₹2,999 by start time/)
assert.match(sys, /Full right now: 6:15 AM/)
assert.match(sys, /Steam on Saturdays\./)
assert.doesNotMatch(sys, /12 months/, 'lengths switched off are left out')
assert.equal(seen.input.messages[1].role, 'user', 'history starts with the visitor')
assert.doesNotMatch(r.answer, /sorry|\*\*|##/i)
assert.match(r.answer, /^Day Club\nIt's ₹999 a month at 11:30 AM\.$/)

// Claude when its key is set.
let claudeBody = null
const realFetch = globalThis.fetch
globalThis.fetch = async (url, init) => {
  if (String(url).startsWith('https://api.anthropic.com/')) {
    claudeBody = JSON.parse(init.body)
    assert.equal(init.headers['x-api-key'], 'test-key')
    return new Response(JSON.stringify({ content: [{ type: 'text', text: 'Thanks for asking! Day Club starts at ₹999.' }] }), { status: 200 })
  }
  return realFetch(url, init)
}
r = await ask('Cheapest plan?', { ANTHROPIC_API_KEY: 'test-key', AI: ai })
assert.equal(r.engine, 'claude')
assert.equal(claudeBody.model, 'claude-haiku-5-5')
assert.equal(claudeBody.max_tokens, 450)
// The AI fails: the facts answer instead.
globalThis.fetch = async (url, init) => (String(url).startsWith('https://api.anthropic.com/') ? new Response('overloaded', { status: 529 }) : realFetch(url, init))
r = await ask('fees', { ANTHROPIC_API_KEY: 'test-key' })
assert.equal(r.engine, 'facts')
globalThis.fetch = realFetch

// Status, and other sites can't use it.
r = await worker.fetch(new Request('https://www.shaanfitness.com/assistant/chat'), { AI: ai }, {}).then((x) => x.json())
assert.equal(r.engine, 'workers-ai')
const bad = await worker.fetch(new Request('https://www.shaanfitness.com/assistant/chat', { method: 'POST', headers: { Origin: 'https://evil.example' }, body: '{}' }), {}, {})
assert.equal(bad.status, 403)
console.log('assistant: ok')
