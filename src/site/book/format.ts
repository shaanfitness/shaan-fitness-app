import { BOOK_COPY } from './copy'
import type { Answers } from './consult'

// Dates, clock times and the consultation's one-line summary, shared by the booking steps and the receipt.

/** "Mon 7 Dec" in English or Telugu, from a yyyy-mm-dd date (no time zone shifts). */
export const dateOf = (iso: string) => { const [y, m, d] = iso.split('-').map(Number); return new Date(y, m - 1, d) }
export const isoOf = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
export const fmtDate = (iso: string, lang: string, o: Intl.DateTimeFormatOptions = { weekday: 'short', day: 'numeric', month: 'short' }) =>
  new Intl.DateTimeFormat(lang === 'te' ? 'te-IN' : 'en-IN', o).format(dateOf(iso))
/** Minutes from "06:15" to "07:15" (60). */
export const sessionMins = (start: string, end: string) => { const m = (t: string) => { const [h, mm] = t.split(':').map(Number); return h * 60 + mm }; return m(end) - m(start) }
/** "6:15 AM" from "06:15". */
export const clockOf = (t: string) => { const [h, m] = t.split(':').map(Number); return `${((h + 11) % 12) + 1}:${String(m).padStart(2, '0')} ${h < 12 ? 'AM' : 'PM'}` }
/** The consultation's answers as one line for the front desk and the coach (in English, for the dashboard). */
export function consultSummary(a: Answers) {
  const e = BOOK_COPY.en
  const parts: string[] = []
  if (a.goal) parts.push(`Goal: ${e.opt.goal[a.goal].join(' ')}`)
  if (a.level) parts.push(`Starting: ${e.opt.level[a.level].join(', ')}`)
  const body = a.body.filter((x) => x !== 'none')
  // 'Something else' on the website: for the team, it means they'll tell the coach at the assessment (the app's questions).
  const said = [...new Set(body.map((x) => (['coach', 'surgery', 'medical', 'pregnancy'].includes(x) ? 'something to tell the coach' : e.opt.body[x][0].toLowerCase())))]
  parts.push(body.length ? `Mentions: ${said.join(', ')}` : a.body.length ? 'Mentions: nothing' : '')
  const bl = a.blockers.filter((x) => x !== 'first')
  if (bl.length) parts.push(`Held back by: ${bl.map((x) => e.opt.blockers[x][0].toLowerCase()).join(', ')}`)
  if (a.style) parts.push(`Prefers: ${e.opt.style[a.style].join(', ')}`)
  if (a.slot === 'none') parts.push('Can train: none of the group times')
  else if (a.slot) parts.push(`Can train: the ${clockOf(a.slot)} group`)
  else if (a.when) parts.push(`Can train: ${e.opt.when[a.when][0]}`)
  return parts.filter(Boolean).join('. ') + (parts.length ? '.' : '')
}

