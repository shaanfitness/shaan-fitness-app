// How a coach's workout moves on week by week (part 52), and what the client sees for this week.
// Linear: add weight each week. Double: add reps up to the top of the range, then weight. Volume: one more set a week on
// the main lifts. Wave: three building weeks, then a lighter one. A deload week (lighter) can come every few weeks.

export type Scheme = 'none' | 'linear' | 'double' | 'volume' | 'wave'
export interface Progression { scheme: Scheme; deload: number }
export const SCHEMES: { id: Scheme; name: string; how: string }[] = [
  { id: 'none', name: 'Same each week', how: 'They repeat the week as written.' },
  { id: 'linear', name: 'Add weight each week', how: '+2.5 kg on upper-body lifts, +5 kg on lower-body lifts each week, when every rep was clean.' },
  { id: 'double', name: 'Reps, then weight', how: 'Add a rep or two each week; at the top of the range (e.g. 12), add 2.5 kg and drop back to the bottom.' },
  { id: 'volume', name: 'One more set', how: 'One more set a week on the main lifts, up to two extra, then back to the start with more weight.' },
  { id: 'wave', name: 'Wave (3 up, 1 easy)', how: 'Weeks 1–3 build up the weight; week 4 is lighter so the body recovers.' },
]

/** The week of the plan (1 on the first week). */
export function weekOf(start: string, today: string) {
  const d = (Date.parse(today) - Date.parse(start)) / 86_400_000
  return Math.max(1, Math.floor(d / 7) + 1)
}

/** This week's line for the client, as a key and values for the strings. */
export function thisWeek(p: Progression | null | undefined, week: number): { key: string; vars: Record<string, number> } | null {
  if (!p || p.scheme === 'none') return p?.deload && week % p.deload === 0 ? { key: 'prog.deload', vars: { week } } : null
  if (p.deload && week % p.deload === 0) return { key: 'prog.deload', vars: { week } }
  if (p.scheme === 'wave') { const w = ((week - 1) % 4) + 1; return w === 4 ? { key: 'prog.deload', vars: { week } } : { key: `prog.wave${w}`, vars: { week } } }
  if (p.scheme === 'volume') return week === 1 ? { key: 'prog.start', vars: { week } } : { key: 'prog.volume', vars: { week, sets: Math.min(2, week - 1) } }
  return week === 1 ? { key: 'prog.start', vars: { week } } : { key: `prog.${p.scheme}`, vars: { week } }
}
