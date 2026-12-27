// Checks the edge worker's redirects for shared links: Youga's first link goes to Youga's final link (27 Dec 2026).
// Run: node scripts/test-redirects.mjs
import assert from 'node:assert/strict'
const worker = (await import(new URL('../public/_worker.js', import.meta.url))).default
const env = { ASSETS: { fetch: () => new Response('page', { status: 200 }) } }
const go = async (u) => { const r = await worker.fetch(new Request(u), env, { waitUntil() {} }); return [r.status, r.headers.get('location')] }
const FINAL = 'https://www.shaanfitness.com/book?ref=youga&utm_source=youga&utm_medium=referral'

assert.deepEqual(await go('https://www.shaanfitness.com/book?program=advanced&length=12w&utm_source=youga&utm_medium=referral&utm_campaign=advanced-12w-jan-2027'),
  [302, FINAL], 'Youga\'s first link goes to the final link')
assert.deepEqual(await go('https://www.shaanfitness.com/book?program=advanced&length=12w&utm_source=youga&utm_medium=referral&utm_campaign=advanced-12w-jan-2027&fbclid=IwAR1'),
  [302, `${FINAL}&fbclid=IwAR1`], 'keeping Instagram\'s click id')
assert.deepEqual(await go(FINAL), [200, null], 'the final link opens as it is')
assert.deepEqual(await go('https://www.shaanfitness.com/book?plan=advanced&ref=youga&utm_source=youga&utm_medium=referral'), [200, null], 'so does any Youga link with ?ref')
assert.deepEqual(await go('https://www.shaanfitness.com/book?program=advanced&length=12w'), [200, null], 'other links are untouched')
assert.deepEqual(await go('https://www.shaanfitness.com/book?utm_source=instagram'), [200, null], 'and other sources')
console.log('redirects: ok')
