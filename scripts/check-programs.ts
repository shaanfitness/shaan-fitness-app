// Checks the coach programs (part 74) and their rules engine: every move is in the library, and a replay of made-up
// sessions gives what the coach guides say (double progression, the week's rules, supersets, intervals, recovery mode,
// the Phase 1 extra set and time cap, pain and stand-ins).
// Run: npx esbuild scripts/check-programs.ts --bundle --platform=node --format=esm --outfile=/tmp/check-programs.mjs && node /tmp/check-programs.mjs
import { EXERCISES } from '../src/data/exercises'
import { AESTHETIC_PHASE1 as AES, COACH_PROGRAMS, FEMALE_FAT_LOSS as FFL } from '../src/data/coachPrograms'
import { calendar, copyOf, dateOf, dayOn, mondayOf, nextLoad, personalProgram, planSession, replay, weekOn, type Check, type Decision, type ItemLog, type RunInput, type SessionLog } from '../src/lib/coachEngine'

const fails: string[] = []
const ok = (cond: unknown, what: string) => { if (!cond) fails.push(what) }
const eq = (a: unknown, b: unknown, what: string) => { if (JSON.stringify(a) !== JSON.stringify(b)) fails.push(`${what}: got ${JSON.stringify(a)}, want ${JSON.stringify(b)}`) }

// Every move exists, every key is unique, every pair has two moves.
const ids = new Set(EXERCISES.map((e) => e.id))
for (const p of COACH_PROGRAMS) {
  const keys = new Set<string>()
  for (const d of p.days) {
    for (const it of d.items) {
      if (it.lib && !ids.has(it.lib)) fails.push(`${p.code} ${it.key}: no library move ${it.lib}`)
      for (const a of it.alts ?? []) if (!ids.has(a)) fails.push(`${p.code} ${it.key}: no library move ${a}`)
      if (keys.has(it.key)) fails.push(`${p.code}: ${it.key} twice`)
      keys.add(it.key)
      ok(it.lo <= it.hi, `${p.code} ${it.key}: range`)
    }
    for (const pr of new Set(d.items.map((i) => i.pair).filter(Boolean))) ok(d.items.filter((i) => i.pair === pr).length === 2, `${p.code} day ${d.n}: pair ${pr} needs two moves`)
    for (const l of d.hiit?.levels ?? []) for (const s of l.stations) if (s.lib && !ids.has(s.lib)) fails.push(`${p.code} HIIT: no library move ${s.lib}`)
    ok(!d.hiit || d.hiit.max.length === p.weeks.length, `${p.code}: a HIIT level for every week`)
  }
  eq(p.days.map((d) => d.n), [1, 2, 3, 4, 5, 6, 7], `${p.code}: seven days`)
}

// Dates.
eq(weekOn(FFL, '2026-12-22', '2026-12-22'), 1, 'week on the start')
eq(weekOn(FFL, '2026-12-22', '2026-12-29'), 2, 'week 2')
eq(weekOn(FFL, '2026-12-22', '2027-02-16'), 9, 'after the block')
eq(dayOn('2026-12-22', '2026-12-24'), 3, 'day 3')
eq(mondayOf('2026-12-24'), '2026-12-21', 'Monday of a Thursday')
eq(dateOf('2026-12-21', 2, 3), '2026-12-30', 'date of week 2 day 3')

// Load steps.
const item = (p: typeof FFL, key: string) => p.days.flatMap((d) => d.items).find((i) => i.key === key)!
eq(nextLoad(FFL, item(FFL, 'f2-squat'), 40), 42.5, 'barbell squat +2.5')
eq(nextLoad(FFL, item(FFL, 'f4-legpress'), 100), 105, 'leg press +5')
eq(nextLoad(FFL, item(FFL, 'f2-curl'), 4), 5, 'light dumbbell +1')
eq(nextLoad(FFL, item(FFL, 'f2-curl'), 7.5), 10, 'dumbbell +2.5')

// A run with sessions.
let n = 0
const S = (week: number, day: number, items: Record<string, ItemLog>, check: Check = { sleep: 3, sore: 0, energy: 3 }, extra: Partial<SessionLog> = {}): SessionLog =>
  ({ id: `s${++n}`, week, day, date: dateOf('2026-12-22', week, day), status: 'done', check, items, at: `${dateOf('2026-12-22', week, day)}T08:00:${String(n).padStart(2, '0')}`, ...extra })
const sets = (kg: number | null, reps: number[], rir = 3): ItemLog => ({ sets: reps.map((r) => ({ kg, reps: r, rir })) })
const run = (sessions: SessionLog[], decisions: Decision[] = [], flags = {}, start = '2026-12-22'): RunInput => ({ id: 'r1', code: 'ffl8', start, flags, choices: {}, sessions, decisions })
const blk = (plan: ReturnType<typeof planSession>, key: string) => plan.blocks.flatMap((b) => b.items).find((i) => i.item.key === key)!

{
  const r = run([])
  const st = replay(FFL, r)
  const plan = planSession(FFL, r, st, 1, 2)
  const sq = blk(plan, 'f2-squat')
  eq(sq.sets.map((s) => s.target), [8, 8, 8], 'week 1 squat starts at the bottom of the range')
  eq(sq.sets[0].rir, [3, 4], 'week 1 RIR 3–4')
  ok(sq.first && sq.load == null, 'first time: find the load')
  eq(plan.blocks.filter((b) => b.pair).map((b) => b.mode), ['straight', 'straight'], 'week 1 pairs are straight sets')
  eq(planSession(FFL, r, st, 2, 2).blocks.filter((b) => b.pair).map((b) => b.mode), ['superset', 'straight'], 'week 2: the first pair only')
  eq(planSession(FFL, r, st, 3, 2).blocks.filter((b) => b.pair).map((b) => b.mode), ['superset', 'superset'], 'week 3: all pairs')
  eq(blk(planSession(FFL, r, st, 1, 1), 'f1-kbdl').sets.length, 2, 'week 1: the lower end of a set range')
  eq(blk(planSession(FFL, r, st, 3, 1), 'f1-kbdl').sets.length, 3, 'week 3: the top of a set range')
}
{
  // Week 1 at 8s → Week 2 adds a rep; Week 2 at the top → Week 3 load up; Week 3 too heavy → back with extra reps.
  const s1 = S(1, 2, { 'f2-squat': sets(40, [8, 8, 8]) })
  let st = replay(FFL, run([s1]))
  eq(st.items['f2-squat'].targets, [9, 9, 9], 'add a rep')
  const s2 = S(2, 2, { 'f2-squat': sets(40, [12, 12, 12]) })
  st = replay(FFL, run([s1, s2]))
  eq([st.items['f2-squat'].load, st.items['f2-squat'].why, st.items['f2-squat'].targets], [42.5, 'raise', [8, 8, 8]], 'top of the range → load up, reps back to the bottom')
  ok(st.moments.some((m) => m.kind === 'raise' && m.item === 'f2-squat' && m.vars.to === 42.5), 'a raise moment')
  const s3 = S(3, 2, { 'f2-squat': sets(42.5, [7, 7, 6]) })
  st = replay(FFL, run([s1, s2, s3]))
  eq([st.items['f2-squat'].load, st.items['f2-squat'].why, st.items['f2-squat'].build], [40, 'back', 2], 'reps below the range after a step → back to the previous load')
  const plan = planSession(FFL, run([s1, s2, s3]), st, 4, 2)
  eq(blk(plan, 'f2-squat').sets.map((s) => s.target), [12, 12, 12], 'back at 40: aim for the top again')
  // Week 1 at the top: Week 2 holds loads, the raise waits for Week 3.
  const t1 = S(1, 2, { 'f2-squat': sets(40, [12, 12, 12]) })
  st = replay(FFL, run([t1]))
  eq([st.items['f2-squat'].load, st.items['f2-squat'].why], [40, 'top'], 'week 2 keeps loads')
  ok(st.moments.some((m) => m.kind === 'top' && m.vars.week === 3), 'the raise comes in Week 3')
  // Too heavy (RIR 0 on most sets, reps well under) → a step down.
  const h1 = S(3, 2, { 'f2-squat': sets(50, [5, 5, 6], 0) })
  st = replay(FFL, run([h1]))
  eq([st.items['f2-squat'].load, st.items['f2-squat'].why], [47.5, 'down'], 'too heavy → a step down')
  // A big jump for light dumbbells: extra reps first (2 over the top), then the step.
  const c1 = S(3, 2, { 'f2-curl': sets(5, [15, 15]) })
  st = replay(FFL, run([c1]))
  eq([st.items['f2-curl'].why, st.items['f2-curl'].build], ['build', 2], 'light dumbbell: build reps before the step')
  const c2 = S(4, 2, { 'f2-curl': sets(5, [17, 17]) })
  st = replay(FFL, run([c1, c2]))
  eq([st.items['f2-curl'].load, st.items['f2-curl'].why], [7.5, 'raise'], 'then the step')
}
{
  // Readiness: a poor check-in makes a lighter day; two in a row start recovery mode.
  const poor: Check = { sleep: 1, sore: 2, energy: 2 }
  const r0 = run([S(3, 2, { 'f2-squat': sets(40, [12, 12, 12]) })])
  const st0 = replay(FFL, r0)
  const light = planSession(FFL, r0, st0, 4, 2, { check: poor })
  ok(light.lighter, 'a poor check-in: lighter day')
  eq([blk(light, 'f2-squat').sets.length, blk(light, 'f2-squat').load, blk(light, 'f2-squat').why], [2, 40, 'held'], 'lighter day: a set off, the load step waits')
  const ss = [S(3, 1, {}, poor), S(3, 2, { 'f2-squat': sets(40, [10, 10, 10]) }, poor)]
  const st = replay(FFL, run(ss))
  ok(st.deload === 3 && st.moments.some((m) => m.kind === 'deload'), 'two poor check-ins → recovery mode for 3 sessions')
  const dl = planSession(FFL, run(ss), st, 3, 4)
  eq([blk(dl, 'f4-legpress').sets.length, blk(dl, 'f4-lateral').sets.length], [2, 1], 'recovery mode: about a third fewer sets')
  eq(planSession(FFL, run(ss), st, 3, 5).hiit?.index, 0, 'recovery mode: no intervals')
  const after = [...ss, S(3, 3, {}), S(3, 4, {}), S(3, 6, {})]
  const st2 = replay(FFL, run(after))
  ok(st2.deload === 0 && st2.moments.some((m) => m.kind === 'deload_end'), 'recovery mode ends after 3 sessions')
}
{
  // Intervals, not used to them: easy cardio, then short intervals, then 2 rounds, then (Week 5) 3 rounds.
  const good: Check = { sleep: 3, sore: 0, energy: 3, recovered: true, form: true }
  let r = run([])
  eq(planSession(FFL, r, replay(FFL, r), 1, 5).hiit?.index, 0, 'week 1 unaccustomed: easy cardio')
  eq(planSession(FFL, run([], [], { hiitReady: true }), replay(FFL, run([], [], { hiitReady: true })), 1, 5).hiit?.index, 2, 'week 1 used to intervals: 2 rounds')
  const h: SessionLog[] = []
  const expect = [1, 2, 2, 3, 3]
  for (let w = 1; w <= 5; w++) {
    r = run(h)
    const lvl = planSession(FFL, r, replay(FFL, r), w, 5).hiit!.index
    h.push(S(w, 5, {}, good, { hiit: { level: lvl, rounds: 2 } }))
    eq(replay(FFL, run(h)).hiit, expect[w - 1], `intervals after week ${w}`)
  }
  eq(planSession(FFL, run(h), replay(FFL, run(h)), 4, 5).hiit?.index, 2, 'week 4 is capped at 2 rounds')
  const bad = [...h, S(6, 5, {}, { ...good, recovered: false }, { hiit: { level: 3, rounds: 2 } })]
  eq(replay(FFL, run(bad)).hiit, 2, 'poor recovery: back a level')
  const light = [...h.slice(0, 2), S(3, 5, {}, { sleep: 1 }, { hiit: { level: 0, rounds: 0, reason: 'lighter' } })]
  eq(replay(FFL, run(light)).hiit, 2, 'a lighter day doesn’t move the level')
}
{
  // Beginner Day 1, pain and stand-ins.
  const r = run([], [], { beginner: true })
  const d1 = planSession(FFL, r, replay(FFL, r), 3, 1)
  eq([blk(d1, 'f1-ropes').sets.length, blk(d1, 'f1-ropes').sets[0].target], [2, 15], 'beginner ropes: 2 × 15–20 s')
  ok(!!blk(d1, 'f1-sled').mayOmit, 'beginner: the sled may be left out')
  const p1 = run([S(1, 4, { 'f4-rdl': { sets: [], pain: true } })])
  const sp = replay(FFL, p1)
  ok(sp.moments.some((m) => m.kind === 'pain' && m.coach), 'pain tells the coach')
  eq(blk(planSession(FFL, p1, sp, 2, 4), 'f4-rdl').skip, 'pain', 'pain: the move waits for the coach')
  const p2 = run(p1.sessions, [{ id: 'd1', at: '2026-12-26T10:00:00', kind: 'sub', key: 'f4-rdl', value: 'glute-bridge', by: 'coach' }])
  const pl = blk(planSession(FFL, p2, replay(FFL, p2), 2, 4), 'f4-rdl')
  eq([pl.skip, pl.lib], [null, 'glute-bridge'], 'the coach’s pain-free stand-in')
  // A split superset stays split until the coach joins it.
  const sp1 = run([S(3, 2, { 'f2-press': { ...sets(10, [10, 10, 10]), split: true } })])
  eq(planSession(FFL, sp1, replay(FFL, sp1), 4, 2).blocks.find((b) => b.pair === 'A')?.mode, 'straight', 'split pair stays straight')
  const sp2 = run(sp1.sessions, [{ id: 'd2', at: '2027-01-12T10:00:00', kind: 'join', key: '2:A', by: 'coach' }])
  eq(planSession(FFL, sp2, replay(FFL, sp2), 4, 2).blocks.find((b) => b.pair === 'A')?.mode, 'superset', 'the coach joins it again')
  // A week complete.
  const all = [1, 2, 3, 4, 5, 6].map((d) => S(1, d, {}))
  ok(replay(FFL, run(all)).moments.some((m) => m.kind === 'week_done' && m.vars.week === 1), 'every session of the week done')
}
{
  // Phase 1: starts on a Monday, Week 1 lower-to-middle, big jumps build reps, the Week 4 extra set, the 60-minute cap.
  const A = (sessions: SessionLog[], decisions: Decision[] = [], flags = {}): RunInput => ({ id: 'r2', code: 'aes6', start: '2026-12-21', flags, choices: {}, sessions, decisions })
  const T = (week: number, day: number, items: Record<string, ItemLog>, extra: Partial<SessionLog> = {}): SessionLog =>
    ({ id: `a${++n}`, week, day, date: dateOf('2026-12-21', week, day), status: 'done', check: { sleep: 3, sore: 0, energy: 3 }, items, at: `${dateOf('2026-12-21', week, day)}T18:00:${String(n).padStart(2, '0')}`, ...extra })
  const r = A([])
  const st = replay(AES, r)
  eq(blk(planSession(AES, r, st, 1, 3), 'a3-press').sets.map((s) => s.target), [9, 9, 9], 'week 1: lower-to-middle of 8–12')
  eq(blk(planSession(AES, r, st, 1, 1), 'a1-lateral').sets.map((s) => s.target), [13, 13], 'week 1: 13 of 12–15')
  eq(planSession(AES, r, st, 1, 1).blocks.filter((b) => b.pair).map((b) => b.mode), ['superset', 'superset'], 'Phase 1 supersets from Week 1')
  const l1 = T(3, 1, { 'a1-lateral': sets(20, [15, 15], 2) })
  let s2 = replay(AES, A([l1]))
  eq(s2.items['a1-lateral'].why, 'build', '+2.5 on 20 kg is too big a jump: build reps first')
  const l2 = T(4, 1, { 'a1-lateral': sets(20, [17, 17], 2) })
  s2 = replay(AES, A([l1, l2]))
  eq([s2.items['a1-lateral'].load, s2.items['a1-lateral'].why], [22.5, 'raise'], 'then the step')
  ok(calendar(AES, A([]), replay(AES, A([])), '2027-01-12', []).some((m) => m.kind === 'extra_offer'), 'week 4: the optional extra set is offered')
  const withExtra = A([], [{ id: 'e1', at: '2027-01-11T08:00:00', kind: 'extra', value: 'a3-lateral', by: 'client' }])
  const pe = blk(planSession(AES, withExtra, replay(AES, withExtra), 4, 3), 'a3-lateral')
  eq([pe.sets.length, pe.sets.at(-1)?.extra], [4, true], 'the extra set on the chosen exercise')
  eq(blk(planSession(AES, withExtra, replay(AES, withExtra), 3, 3), 'a3-lateral').sets.length, 3, 'not before Week 4')
  const over = A([T(2, 3, {}, { minutes: 66 })])
  eq(blk(planSession(AES, over, replay(AES, over), 3, 3), 'a3-partials').skip, 'dropped', 'over 60 minutes: the D2 partials come out')
  const sat = planSession(AES, r, st, 1, 6)
  eq([sat.hiit?.index, sat.hiit?.reason], [0, 'cardio'], 'Saturday intervals wait for the cardio clearance')
  const cleared = A([], [], { cardioCleared: true })
  eq(planSession(AES, cleared, replay(AES, cleared), 1, 6).hiit?.index, 1, 'cleared: 6 rounds')
  eq(planSession(AES, cleared, replay(AES, cleared), 1, 6, { check: { legs: true } }).hiit?.index, 0, 'sore legs: easy walk or rest')
  eq(planSession(AES, cleared, replay(AES, cleared), 1, 2, { check: { legs: true } }).blocks.flatMap((b) => b.items).filter((i) => i.skip === 'legs').length, 2, 'sore legs: Tuesday step-ups and squats out')
  const ox = A([T(1, 2, {}, { check: { sleep: 3, sore: 0, energy: 3, spo2: 93 } })], [], { cardioCleared: true, spo2: true })
  const so = replay(AES, ox)
  ok(so.moments.some((m) => m.kind === 'spo2' && m.coach), 'a low oxygen reading tells the coach')
  eq(planSession(AES, ox, so, 1, 6, { today: '2026-12-26' }).hiit?.reason, 'spo2', 'and the intervals wait')
  ok(calendar(AES, A([]), replay(AES, A([])), '2027-01-03', []).some((m) => m.kind === 'review_due' && m.week === 2), 'Week 2 review due')
}

// A client's own copy (part 75): the coach's changes apply to that client only; a broken copy falls back to the guide.
{
  eq(personalProgram(FFL, null), FFL, 'no copy: the guide')
  eq(personalProgram(FFL, { days: [] }), FFL, 'broken copy: the guide')
  const copy = copyOf(FFL)
  eq(personalProgram(FFL, copy).days, FFL.days, 'an untouched copy is the guide')
  const d2 = copy.days.find((d) => d.n === 2)!
  d2.items = d2.items.map((i) => (i.key === 'f2-squat' ? { ...i, sets: 4, lo: 6, hi: 8, cue: 'Pause at the bottom.' } : i)).filter((i) => i.key !== 'f2-pushdown')
  d2.items.push({ key: 'c-test', name: 'Glute bridge', lib: 'glute-bridge', measure: 'reps', sets: 3, lo: 12, hi: 15, body: 'lower', role: 'secondary', cue: 'Squeeze at the top.', kit: 'bw' })
  const mine = personalProgram(FFL, JSON.parse(JSON.stringify(copy)))
  const sq = mine.days[1].items.find((i) => i.key === 'f2-squat')!
  eq([sq.sets, sq.lo, sq.hi, sq.cue, sq.alts?.length], [4, 6, 8, 'Pause at the bottom.', 3], 'the coach’s change to one move')
  eq(mine.days[1].items.find((i) => i.key === 'f2-curl')?.pair, undefined, 'a superset that lost its partner becomes straight sets')
  ok(mine.days[1].items.some((i) => i.key === 'c-test'), 'an added move')
  eq(FFL.days[1].items.find((i) => i.key === 'f2-squat')?.sets, 3, 'the guide itself is unchanged')
  const r: RunInput = { id: 'p', code: 'ffl8', start: '2026-12-21', flags: {}, choices: {}, decisions: [], sessions: [] }
  const plan = planSession(mine, r, replay(mine, r), 1, 2)
  eq(plan.blocks.flatMap((b) => b.items).find((i) => i.item.key === 'f2-squat')?.sets.length, 4, 'the plan uses the client’s sets')
  ok(plan.blocks.flatMap((b) => b.items).some((i) => i.item.key === 'c-test'), 'and the added move')
  ok(!personalProgram(FFL, { days: copy.days.map((d) => ({ ...d, items: [{ key: 'x', name: '' }] as typeof d.items })) }).days.some((d) => d.items.some((i) => i.key === 'x')), 'a move with no name is left out')
}

if (fails.length) { console.log(fails.join('\n')); process.exit(1) }
console.log('coach programs: all checks pass')
