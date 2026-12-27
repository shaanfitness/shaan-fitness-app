import type { BookingProgram, BookingTerm } from '../db/booking'

// Group calendars (part 89), as the database checks them (app.group_start_problem): a coached group runs in groups of
// its longest whole-4-weeks length (12 weeks) from a first Monday, with weeks between groups.

const DAY = 86_400_000
const utc = (iso: string) => Date.UTC(Number(iso.slice(0, 4)), Number(iso.slice(5, 7)) - 1, Number(iso.slice(8, 10)))
export const isoAdd = (iso: string, n: number) => new Date(utc(iso) + n * DAY).toISOString().slice(0, 10)
const daysFrom = (a: string, b: string) => Math.round((utc(a) - utc(b)) / DAY)

/** A program's calendar: the first group, the group's length (its longest whole-4-weeks length on sale), the cycle. */
export function groupInfo(p: BookingProgram | null | undefined) {
  if (!p?.group?.first) return null
  const lens = p.terms.filter((t) => (t.sale ?? 'on') === 'on' && !t.auto && t.days >= 28 && t.days % 28 === 0).map((t) => t.days)
  if (!lens.length) return null
  const len = Math.max(...lens)
  return { first: p.group.first, len, cycle: len + 7 * (p.group.gap_weeks ?? 1) }
}
export type GroupInfo = NonNullable<ReturnType<typeof groupInfo>>
/** The first day of the first group starting on or after a date. */
export const groupNextStart = (g: GroupInfo, from: string) =>
  from <= g.first ? g.first : isoAdd(g.first, g.cycle * Math.ceil(daysFrom(from, g.first) / g.cycle))
/** Whether a length can start on a date: a group on its first day, whole 4 weeks at a block, anything else once the
 *  first group has begun and inside one group (or the weeks between groups). */
export function groupStartOk(g: GroupInfo, term: BookingTerm, start: string, today: string) {
  if (start < g.first) return false
  const off = daysFrom(start, g.first) % g.cycle
  if (term.days === g.len) return off === 0
  if (term.days >= 28 && term.days % 28 === 0 && !term.flexible) return off % 28 === 0 && off + term.days <= g.len
  if (today < g.first) return false
  return off + term.days - 1 <= (off < g.len ? g.len - 1 : g.cycle - 1)
}
/** Days left from a start to the end of its group (or of the weeks between groups): the longest own length there. */
export function groupRoom(g: GroupInfo, start: string) {
  if (start < g.first) return 0
  const off = daysFrom(start, g.first) % g.cycle
  return (off < g.len ? g.len : g.cycle) - off
}
/** The start dates a length can have in the booking window (no Sundays), or null for a program without a calendar. */
export function groupStarts(p: BookingProgram, term: BookingTerm, today: string): string[] | null {
  const g = groupInfo(p)
  if (!g || !p.window) return null
  const out: string[] = []
  for (let d = p.window.min; d <= p.window.max; d = isoAdd(d, 1)) if (new Date(utc(d)).getUTCDay() !== 0 && groupStartOk(g, term, d, today)) out.push(d)
  return out
}
/** The next group's first day that can still be booked (in the booking window), or null. */
export const newGroupStart = (p: BookingProgram | null | undefined): string | null => {
  const g = groupInfo(p)
  if (!g || !p?.window) return null
  const s = groupNextStart(g, p.window.min)
  return s <= p.window.max ? s : null
}
