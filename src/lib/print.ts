import { differenceInCalendarDays, parseISO } from 'date-fns'

// A client's print: one line for each day they trained, grown outwards like a fingerprint. 72 lines (six days a week for
// 12 weeks) fill one print; the next day starts a new one. The shape is their own, from their client id, and the space
// between two lines is the rest they took, so a gap becomes part of the pattern and nothing ever breaks or shrinks.
export const LINES = 72
const MAX_R = 132

/** Small steady random numbers from an id, the same on every phone. */
function dice(id: string) {
  let h = 2166136261
  for (const c of id) h = Math.imul(h ^ c.charCodeAt(0), 16777619)
  return () => { h = Math.imul(h ^ (h >>> 15), 2246822507); h = Math.imul(h ^ (h >>> 13), 3266489909); return ((h ^= h >>> 16) >>> 0) / 4294967296 }
}

export interface Ridge { d: string; date: string | null }
export interface PrintShape { number: number; lines: number; left: number; done: Ridge[]; rest: string }

/** `days`: the days they trained, oldest first, each once. */
export function printOf(id: string, days: string[]): PrintShape {
  const number = days.length ? Math.floor((days.length - 1) / LINES) + 1 : 1
  const mine = days.slice((number - 1) * LINES)
  const r = dice(id)
  const a = [r(), r(), r(), r()].map((x) => x * Math.PI * 2)
  const amp = [0.05 + r() * 0.05, 0.03 + r() * 0.035, 0.012 + r() * 0.016]
  const twist = 0.35 + r() * 0.5, lean = (r() - 0.5) * 0.35
  const breaks = Array.from({ length: LINES }, () => [r() * Math.PI * 2, 0.22 + r() * 0.5, r()])
  // The room before each line: one step, and a little more for each day of rest (up to two weeks).
  const room = Array.from({ length: LINES }, (_, i) => (i > 0 && i < mine.length ? 1 + Math.min(Math.max(differenceInCalendarDays(parseISO(mine[i]), parseISO(mine[i - 1])) - 2, 0), 14) * 0.14 : 1))
  const scale = (MAX_R - 5) / room.reduce((s, x) => s + x, 0)
  let R = 5
  const line = (i: number) => {
    R += room[i] * scale
    const at = (t: number) => {
      const k = R / MAX_R
      const q = R * (1 + amp[0] * Math.sin(2 * t + a[0] + twist * k) + amp[1] * Math.sin(3 * t + a[1] - twist * k * 2) + amp[2] * Math.sin(5 * t + a[2] + k * 4))
      const x = q * Math.cos(t), y = q * Math.sin(t) * (Math.sin(t) < 0 ? 1.24 : 1.1)
      return `${(x + y * lean * 0.3).toFixed(1)} ${y.toFixed(1)}`
    }
    const [b, gap, two] = breaks[i]
    const open = i < 3 ? 0.9 : gap
    const arc = (from: number, to: number) => {
      const n = Math.max(6, Math.round(((to - from) / (Math.PI * 2)) * (16 + R * 0.42)))
      return Array.from({ length: n + 1 }, (_, k) => `${k ? 'L' : 'M'}${at(from + ((to - from) * k) / n)}`).join('')
    }
    const from = b + open / 2, to = b + Math.PI * 2 - open / 2
    if (i < 10 || two < 0.55) return arc(from, to)
    const mid = from + (to - from) * (0.35 + two * 0.3)
    return arc(from, mid - 0.09) + arc(mid + 0.09, to)
  }
  const all = Array.from({ length: LINES }, (_, i) => line(i))
  return { number, lines: mine.length, left: LINES - mine.length, done: mine.map((date, i) => ({ d: all[i], date })), rest: all.slice(mine.length).filter((_, i) => i % 2 === 1).join('') }
}
