// Checks group calendars on the website (part 89) against the same cases as the database (supabase/tests/94): Advanced
// Training's groups of 12 weeks from Mon 4 Jan 2027 with a week between, and the time question in a small group.
// Run: npx esbuild scripts/check-groups.ts --bundle --platform=node --format=esm --outfile=/tmp/check-groups.mjs && node /tmp/check-groups.mjs
import type { BookingProgram, BookingTerm } from '../src/db/booking'
import { groupInfo, groupNextStart, groupRoom, groupStartOk, groupStarts } from '../src/lib/groupCalendar'
import { EMPTY, recommend, whenOf } from '../src/site/book/consult'

const fails: string[] = []
const eq = (a: unknown, b: unknown, what: string) => { if (JSON.stringify(a) !== JSON.stringify(b)) fails.push(`${what}: got ${JSON.stringify(a)}, want ${JSON.stringify(b)}`) }

const term = (code: string, days: number, extra: Partial<BookingTerm> = {}): BookingTerm =>
  ({ code, label: code, days, sessions: null, extension_days: 0, price: null, general_price: null, steam: null, sale: 'on', ...extra })
const T = { d1: term('1d', 1, { auto: true }), w1: term('1w', 7, { auto: true }), w4: term('4w', 28, { price: 4999 }), w12: term('12w', 84, { price: 13999 }) }
const flex = (n: number) => term(`d${n}`, n, { auto: true, flexible: true })
const prog = (window: { min: string; max: string }): BookingProgram => ({
  code: 'advanced', name: 'Advanced Training', family: 'coaching', kind: 'gym', terms: [T.d1, T.w1, T.w4, T.w12],
  group: { first: '2027-01-04', gap_weeks: 1 }, window: { ...window, open: true, opens: null },
} as unknown as BookingProgram)
const g = groupInfo(prog({ min: '2026-12-28', max: '2027-02-26' }))!
const ok = (t: BookingTerm, start: string, today: string) => groupStartOk(g, t, start, today)

eq([g.len, g.cycle], [84, 91], 'groups of 12 weeks, every 13 weeks')
eq(groupNextStart(g, '2026-12-28'), '2027-01-04', 'the first group: Mon 4 Jan')
eq(groupNextStart(g, '2027-01-05'), '2027-04-05', 'the next: Mon 5 Apr')
// Before 4 Jan: 12 weeks or 4 weeks, from 4 Jan.
eq(ok(T.w12, '2027-01-04', '2026-12-27'), true, '12 weeks from 4 Jan')
eq(ok(T.w4, '2027-01-04', '2026-12-27'), true, '4 weeks from 4 Jan')
eq(ok(T.w12, '2027-01-11', '2026-12-27'), false, 'not 12 weeks mid-group')
eq(ok(T.w1, '2027-01-11', '2026-12-27'), false, 'no week before the group has begun')
// 4 weeks at a block only.
eq([ok(T.w4, '2027-02-01', '2027-01-10'), ok(T.w4, '2027-03-01', '2027-01-10'), ok(T.w4, '2027-01-11', '2027-01-10'), ok(T.w4, '2027-03-29', '2027-03-20'), ok(T.w4, '2027-04-05', '2027-03-20')],
  [true, true, false, false, true], '4 weeks: 1 Feb, 1 Mar, not 11 Jan, not the week between, 5 Apr')
// Once the group runs.
eq([ok(T.w1, '2027-01-11', '2027-01-05'), ok(T.d1, '2027-03-27', '2027-01-05'), ok(T.w1, '2027-03-25', '2027-03-20'), ok(T.w1, '2027-03-29', '2027-03-20')],
  [true, true, false, true], 'a week mid-group, a day near the end, not across the end, a week in the week between')
eq([ok(flex(14), '2027-03-15', '2027-03-10'), ok(flex(17), '2027-03-15', '2027-03-10')], [true, false], "own length to the group's last day, not past it")
eq(groupRoom(g, '2027-03-15'), 14, 'from 15 Mar, 14 days left in the group')
eq(groupRoom(g, '2027-03-31'), 5, 'from 31 Mar, 5 days left in the week between')
// The dates the website offers now (27 Dec), in a window to 26 Feb.
const p = prog({ min: '2026-12-28', max: '2027-02-26' })
eq(groupStarts(p, T.w12, '2026-12-27'), ['2027-01-04'], '12 weeks: 4 Jan only')
eq(groupStarts(p, T.w4, '2026-12-27'), ['2027-01-04', '2027-02-01'], '4 weeks: 4 Jan or 1 Feb')
eq(groupStarts(p, T.w1, '2026-12-27'), [], 'no week before 4 Jan')
// Mid-January: the next 12 weeks (5 Apr, in the window the database stretches to reach it), 1 Feb for 4 weeks, any day for a week.
const mid = prog({ min: '2027-01-12', max: '2027-04-05' })
eq(groupStarts(mid, T.w12, '2027-01-11'), ['2027-04-05'], 'after 4 Jan, 12 weeks from 5 Apr')
eq(groupStarts(mid, T.w4, '2027-01-11'), ['2027-02-01', '2027-03-01', '2027-04-05'], '4 weeks at the blocks')
eq(groupStarts(mid, T.w1, '2027-01-11')?.includes('2027-01-13'), true, 'a week from any day mid-group')
eq(groupStarts(mid, T.w1, '2027-01-11')?.includes('2027-03-23'), false, 'but not one running past 28 Mar')

// The time question in a small group: the group times, or none of them (Elite Coaching).
eq([whenOf('06:15'), whenOf('08:45'), whenOf('19:30')], ['morning', 'morning', 'night'], 'group times as times of day')
const base = { ...EMPTY, goal: 'fat_loss' as const, level: 'returning' as const, body: ['none' as const], blockers: ['consistency' as const], style: 'group' as const }
eq(recommend({ ...base, slot: '07:30', when: 'morning' }).pick, 'advanced', 'a group time: Advanced Training')
eq(recommend({ ...base, slot: 'none', when: null }).pick, 'elite', 'none of the group times: Elite Coaching')
eq(recommend({ ...base, slot: 'none', when: null }).reasons.some((r) => r.k === 'noGroupFit'), true, 'and why')
// 31 Dec: "Something else, I'll tell my coach" (the website names no conditions) is read as before for a medical reason.
eq(recommend({ ...base, body: ['coach'], slot: '07:30', when: 'morning' }).pick, 'elite', 'something for the coach: a coach beside them')
eq(recommend({ ...base, body: ['coach'], slot: '07:30', when: 'morning' }).reasons[0].k, 'safety', 'and why, first')
eq(recommend({ ...base, body: ['medical'], slot: '07:30', when: 'morning' }).pick, 'elite', 'an older answer reads the same')

if (fails.length) { console.error(fails.join('\n')); process.exit(1) }
console.log('group calendars: ok')
