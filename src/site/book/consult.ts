// The consultation: what a coach asks in the first five minutes, and the program it points to, with the reasons in
// the person's own terms. No price decides the answer; the answers do. Words live in copy.ts (English and Telugu).

export type Goal = 'fat_loss' | 'strength' | 'fitness' | 'sport' | 'comeback' | 'health'
export type Level = 'new' | 'returning' | 'regular'
/** 'coach': something they'll tell their coach at the assessment (31 Dec: the website names no conditions; the details go
 *  in the app's questions, which only their coach sees). surgery, medical, pregnancy: answers from before, read as 'coach'. */
export type Body = 'knee' | 'back' | 'shoulder' | 'joints' | 'coach' | 'surgery' | 'medical' | 'pregnancy' | 'none'
export type Blocker = 'know_how' | 'consistency' | 'time' | 'crowd' | 'pain' | 'diet' | 'first'
export type Style = 'self' | 'group' | 'pair' | 'solo' | 'unsure'
export type When = 'dawn' | 'morning' | 'day' | 'evening' | 'night'
export type Code = 'advanced' | 'elite' | 'vip' | 'club5am' | 'dayclub' | 'evening'

export interface Answers {
  /** Their first name (greetings); `full` is the name as they gave it (part 91: kept with their number as a lead). */
  name: string
  full?: string
  goal: Goal | null
  level: Level | null
  body: Body[]
  blockers: Blocker[]
  style: Style | null
  when: When | null
  /** In a small group: the group time they chose ('06:15'), or 'none' when none of them fits. */
  slot: string | null
}
export const EMPTY: Answers = { name: '', goal: null, level: null, body: [], blockers: [], style: null, when: null, slot: null }

/** The questions, in order. `multi` questions take several answers (`max` at most) and a Next press. */
export const QUESTIONS = [
  { key: 'name', kind: 'text' },
  { key: 'goal', kind: 'one', options: ['fat_loss', 'strength', 'fitness', 'sport', 'comeback', 'health'] },
  { key: 'level', kind: 'one', options: ['new', 'returning', 'regular'] },
  { key: 'body', kind: 'multi', options: ['knee', 'back', 'shoulder', 'joints', 'coach', 'none'], none: 'none' },
  { key: 'blockers', kind: 'multi', max: 2, options: ['know_how', 'consistency', 'time', 'crowd', 'pain', 'diet', 'first'], none: 'first' },
  { key: 'style', kind: 'one', options: ['self', 'group', 'pair', 'solo', 'unsure'] },
  { key: 'when', kind: 'one', options: ['dawn', 'morning', 'day', 'evening', 'night'] },
] as const
export type QuestionKey = (typeof QUESTIONS)[number]['key']

export const answered = (a: Answers, key: QuestionKey) =>
  key === 'name' ? true : key === 'body' || key === 'blockers' ? a[key].length > 0 : a[key] != null

/** The general (open gym) program that runs in a time window (Day Club runs 10 AM to 7:30 PM); before 10 AM and after
 *  7:30 PM are coaching only (the 5AM Club isn't sold). */
export const generalFor = (w: When | null): Code | null => (w === 'day' || w === 'evening' ? 'dayclub' : null)

const RANK: Record<Code, number> = { club5am: 0, dayclub: 0, evening: 0, advanced: 1, elite: 2, vip: 3 }
export const isGeneral = (c: string) => c === 'club5am' || c === 'dayclub' || c === 'evening'
const STYLE_PICK: Partial<Record<Style, Code>> = { group: 'advanced', pair: 'elite', solo: 'vip' }
export const PLAN_STYLE: Record<string, Style> = { advanced: 'group', elite: 'pair', vip: 'solo', club5am: 'self', dayclub: 'self', evening: 'self' }

export type Reason =
  | { k: 'safety'; what: Body[] }
  | { k: 'styleUp'; style: Style }
  | { k: 'coachingHours'; when: When }
  | { k: 'noGroupTime'; when: When }
  | { k: 'noGroupFit' }
  | { k: 'body'; parts: Body[]; general: boolean }
  | { k: 'goal'; goal: Goal }
  | { k: 'level'; level: Level }
  | { k: 'blocker'; b: Blocker; general: boolean; personal: boolean }
  | { k: 'self' }

export interface Recommendation {
  pick: Code
  alt: Code | null
  reasons: Reason[]
  /** The plan length to suggest: 12 weeks for coaching (the plan the studio leads with); for the open gym, 3 months when
   *  consistency was the problem, otherwise 1 month. */
  term: string
}

export function recommend(a: Answers): Recommendation {
  const parts = a.body.filter((b) => b !== 'none')
  const serious = parts.filter((b) => b === 'coach' || b === 'surgery' || b === 'medical' || b === 'pregnancy')
  const risk: 'high' | 'some' | 'none' = serious.length ? 'high' : parts.length || a.blockers.includes('pain') ? 'some' : 'none'
  const needsCoach = risk !== 'none' || a.level === 'new' || a.blockers.includes('know_how') || a.goal === 'comeback' || a.goal === 'health' || a.goal === 'sport'
  const general = generalFor(a.when)
  const reasons: Reason[] = []
  let pick: Code

  const style = a.style ?? 'unsure'
  if (STYLE_PICK[style]) {
    pick = STYLE_PICK[style]!
    // A group moves at the group's pace: with something for the coach to know, a coach beside you comes first.
    if (pick === 'advanced' && risk === 'high') { pick = 'elite'; reasons.push({ k: 'styleUp', style }) }
  } else if (style === 'self') {
    if (risk === 'high') { pick = 'elite'; reasons.push({ k: 'styleUp', style }) }
    else if (needsCoach) { pick = 'advanced'; reasons.push({ k: 'styleUp', style }) }
    else if (general) { pick = general; reasons.push({ k: 'self' }) }
    else { pick = 'advanced'; reasons.push({ k: 'coachingHours', when: a.when! }) }
  } else {
    // Not sure: what they told us decides.
    if (risk === 'high') pick = a.level === 'new' || a.goal === 'health' || a.goal === 'comeback' ? 'vip' : 'elite'
    else if (a.goal === 'sport') pick = 'elite'
    else if (risk === 'some') pick = 'elite'
    else if (a.level === 'new' || a.blockers.includes('know_how') || a.blockers.includes('consistency')) pick = 'advanced'
    else if (a.level === 'regular' && general) pick = general
    else pick = 'advanced'
  }

  // Group times are early morning and 7:30 PM; someone who can only come in the day, or for whom none of the group
  // times fits, gets personal training (a coach beside them, at a time that suits them).
  if (pick === 'advanced' && a.slot === 'none') { pick = 'elite'; reasons.push({ k: 'noGroupFit' }) }
  else if (pick === 'advanced' && a.when === 'day') { pick = 'elite'; reasons.push({ k: 'noGroupTime', when: 'day' }) }

  if (serious.length) reasons.unshift({ k: 'safety', what: serious })
  const personal = pick === 'elite' || pick === 'vip'
  if (parts.length && !serious.length) reasons.push({ k: 'body', parts, general: isGeneral(pick) })
  if (a.goal) reasons.push({ k: 'goal', goal: a.goal })
  if (a.level) reasons.push({ k: 'level', level: a.level })
  for (const b of a.blockers) if (b !== 'first') reasons.push({ k: 'blocker', b, general: isGeneral(pick), personal })

  // The other honest option: one step down when they could manage with less, one step up when they'd benefit from more.
  let alt: Code | null
  if (isGeneral(pick)) alt = 'advanced'
  else if (pick === 'advanced') alt = needsCoach ? 'elite' : general
  else if (pick === 'elite') alt = risk === 'high' || a.goal === 'sport' ? 'vip' : a.when === 'day' ? general ?? 'dayclub' : a.slot === 'none' ? null : 'advanced'
  else alt = 'elite'
  if (alt === pick) alt = null

  const term = isGeneral(pick) ? (a.blockers.includes('consistency') ? '3m' : '1m') : '12w'
  return { pick, alt, reasons: dedupe(reasons).slice(0, 4), term }
}

const dedupe = (rs: Reason[]) => rs.filter((r, i) => rs.findIndex((x) => JSON.stringify(x) === JSON.stringify(r)) === i)

/** The rank of a program, for "step up" / "step down" wording. */
export const rank = (c: string) => RANK[c as Code] ?? 0

/** The time-of-day window a group time falls in (06:15 is the morning, 19:30 late evening). */
export function whenOf(time: string): When {
  const m = Number(time.slice(0, 2)) * 60 + Number(time.slice(3, 5))
  return m < 360 ? 'dawn' : m < 600 ? 'morning' : m < 1020 ? 'day' : m < 1170 ? 'evening' : 'night'
}
