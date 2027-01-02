import { AREAS, CONDITIONS, type Avoid, type Injury } from './coaching'
import type { CareClient } from '../db/careApps'
import { fmtDay } from './dates'

// What the doctor, physiotherapist and dietitian apps share: words, the short story of a client, and who comes first.

import type { CareKind } from './careKind'
export { CARE, careKindOf, isCareKind, type CareKind } from './careKind'

export interface CareLimit { id: string; kind: CareKind; avoid: Avoid[]; note: string | null; until: string | null; by: string }
export interface Pain { id: string; area: string; side: string | null; feel: string; level: number; doing: string | null; note: string | null; at: string; seen: string | null; answer: string | null }

/** Limits as the coach's maker reads them: among the injuries, each ruling out its own moves. */
export const limitsAsInjuries = (limits: CareLimit[]): Injury[] => limits.map((l) => ({ area: 'limit', severity: 'severe', limit: { avoid: l.avoid, by: l.by } }))

export const FEELS: [string, string][] = [['ache', 'Aching'], ['sharp', 'Sharp'], ['burning', 'Burning'], ['tingling', 'Tingling or numb'], ['stiff', 'Stiff'], ['pressure', 'Pressure']]
const AREA: Record<string, string> = { ...Object.fromEntries(AREAS.map((a) => [a.id, a.label])), chest: 'Chest', other: 'Somewhere else' }
export const areaName = (p: { area: string; side?: string | null }) => `${p.side === 'left' ? 'Left ' : p.side === 'right' ? 'Right ' : p.side === 'both' ? 'Both sides, ' : ''}${p.side ? (AREA[p.area] ?? p.area).toLowerCase() : AREA[p.area] ?? p.area}`
export const feelName = (f: string) => FEELS.find(([k]) => k === f)?.[1].toLowerCase() ?? f

const days = (a: string, b: string) => Math.round((Date.parse(b) - Date.parse(a)) / 86_400_000)
const list = (xs: string[]) => xs.length < 2 ? xs.join('') : `${xs.slice(0, -1).join(', ')} and ${xs[xs.length - 1]}`
export const condNames = (c: Pick<CareClient, 'conditions'>) => (c.conditions ?? []).map((x) => CONDITIONS.find((y) => y.id === x)?.label ?? x)

/** A client in a few sentences, made only from what's recorded: what they have, what hurts, whether they come, what's next. */
export function story(c: CareClient, today: string, kind: CareKind): string {
  const s: string[] = []
  const conds = condNames(c).map((x) => x.toLowerCase())
  s.push(conds.length ? `${c.first} told us about ${list(conds.slice(0, 4))}${conds.length > 4 ? ` and ${conds.length - 4} more` : ''}.` : `${c.first} told us about no health condition.`)
  const inj = (c.injuries ?? []).filter((i) => !i.limit)
  if (inj.length) s.push(`${inj.length === 1 ? 'An injury' : 'Injuries'} on record: ${list(inj.map((i) => areaName(i).toLowerCase()))}.`)
  if (c.pain) s.push(`Last pain: ${areaName(c.pain).toLowerCase()}, ${c.pain.level} out of 10, ${fmtDay(c.pain.at.slice(0, 10), 'd MMM')}${c.pain.doing ? `, during ${c.pain.doing.toLowerCase()}` : ''}.`)
  if (c.pain_week != null && c.pain_before != null && Math.abs(c.pain_week - c.pain_before) >= 1) s.push(c.pain_week < c.pain_before ? `Pain is easing: ${c.pain_before} then, ${c.pain_week} this week.` : `Pain is rising: ${c.pain_before} then, ${c.pain_week} this week.`)
  s.push(c.came14 ? `Trained ${c.came14} ${c.came14 === 1 ? 'day' : 'days'} in the last two weeks.` : c.last_in ? `Last came ${days(c.last_in, today)} days ago.` : 'Hasn’t started training yet.')
  if (c.limits) s.push(`${c.limits === 1 ? 'One limit is' : `${c.limits} limits are`} on.`)
  if (kind === 'dietitian' && c.food) s.push(c.food.days ? `Logged food on ${c.food.days} of 7 days${c.food.kcal ? `, about ${c.food.kcal.toLocaleString('en-IN')} kcal a day` : ''}.` : 'No food logged this week.')
  return s.join(' ')
}

/** Why this client is near the top, in one line; null when nothing needs doing. */
export function reason(c: CareClient, today: string, kind: CareKind): string | null {
  if (c.pain && !c.pain.seen) return `${areaName(c.pain)}, ${c.pain.level} out of 10: not answered yet`
  if (kind === 'doctor' && c.decision === 'hold') return 'On hold: decide when they can train'
  if (kind === 'doctor' && c.decision === 'pending') return c.risk === 'high' ? 'High risk answers: needs your decision before training' : 'Waiting for your decision'
  if (c.pain_week != null && c.pain_before != null && c.pain_week >= c.pain_before + 1) return `Pain is rising, ${c.pain_before} to ${c.pain_week}`
  if (c.follow_up && c.follow_up <= today) return c.follow_up === today ? 'You planned to see them today' : `You planned to see them on ${fmtDay(c.follow_up, 'd MMM')}`
  if (c.limit_ends) return c.limit_ends === today ? 'A limit ends today' : `A limit ends on ${fmtDay(c.limit_ends, 'd MMM')}`
  if (kind === 'dietitian') {
    if (!c.diet_ends) return 'No diet yet'
    if (c.diet_ends <= today) return 'Their diet has ended'
    if (c.food && !c.food.days) return c.food.last ? `Quiet: no food logged for ${days(c.food.last, today)} days` : 'Hasn’t logged any food yet'
  }
  return null
}
export type Group = 'now' | 'drifting' | 'ready' | 'fine'
/** Who needs this person now, who is drifting (stopped coming, or stopped their home work), who is ready for the next step. */
export function groupOf(c: CareClient, today: string, kind: CareKind): Group {
  if (reason(c, today, kind)) return 'now'
  if ((c.last_in && days(c.last_in, today) > 9) || (c.tasks > 0 && c.ticks7 === 0)) return 'drifting'
  if ((c.limits > 0 && (c.pain_week ?? 0) <= 2 && c.came14 >= 3) || (c.tasks > 0 && c.ticks7 >= c.tasks * 5)) return 'ready'
  return 'fine'
}
/** Checks a physiotherapist makes 30, 90 and 180 days after the first visit. */
export const CHECKS = [30, 90, 180]
