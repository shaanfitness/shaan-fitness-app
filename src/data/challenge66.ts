// The 66-Day Hybrid Challenge (part 60): the 66 days Sabir supplied, written by scripts/make-challenge-66.py. Loaded only on the
// challenge's pages, so it stays out of the app's first download.

export type DayKind = 'push' | 'squat' | 'mobility' | 'olympic' | 'legs' | 'wod'
export type BlockCode = 'warm' | 'mobility' | 'activation' | 'primer' | 'test' | 'backoff' | 'strength' | 'lift' | 'superset' | 'accessories'
  | 'metcon' | 'wod' | 'power' | 'core' | 'finisher'
export type Lift = 'squat' | 'snatch' | 'clean'
export type MaxKey = Lift | 'squat_retest'

export interface ChItem {
  /** Name as Sabir wrote it. */ n: string
  /** A circuit's amount before the name ("5", "20 s each side"). */ q?: string
  /** Straight sets ("3 × 8–10"). */ p?: string
  rest?: string
  /** The exercise library's move, for the figure and how-to. */ id?: string
  /** % of a 1-rep max, one value or a range. */ pct?: number[]
  lift?: Lift
  note?: string
  /** An easier option for an advanced move. */ easy?: string
  /** Worth logging kg × reps for. */ log?: 1
  /** A sub-group inside a block ("A", "Minute 1"). */ g?: string
  /** A max test: the 1RM is saved under this key. */ test?: MaxKey
}
export interface ChBlock { c: BlockCode; t?: string; f?: string; r?: string; note?: string; x: ChItem[] }
export interface ChDay { d: number; k: DayKind; t?: string; b: ChBlock[] }
export interface Challenge {
  code: string; total: number; name: string; overview: string
  habits: { code: string; name: string }[]
  days: ChDay[]
}

/** A day's kind without loading the program: the weekly pattern, and Day 66 (the last Olympic lifting day). */
const WEEK: DayKind[] = ['push', 'squat', 'mobility', 'olympic', 'legs', 'wod', 'mobility']
export const kindOf = (d: number): DayKind => (d === 66 ? 'olympic' : WEEK[(d - 1) % 7])

let cache: Promise<Challenge> | null = null
export const loadChallenge66 = () => (cache ??= import('./challenge-66.json').then((m) => (m.default ?? m) as unknown as Challenge))

/** Kilograms for a % of a max, to the nearest 2.5 kg: "≈ 70 kg", "≈ 65–70 kg". Null without the max. */
export function loadFor(pct: number[] | undefined, lift: Lift | undefined, maxes: Partial<Record<MaxKey, number>>): string | null {
  if (!pct?.length || !lift) return null
  const max = Number(maxes[lift])
  if (!max) return null
  const kg = (p: number) => Math.round((max * p) / 100 / 2.5) * 2.5
  const a = kg(pct[0]); const b = pct.length > 1 ? kg(pct[pct.length - 1]) : a
  return a === b ? `${a} kg` : `${a}–${b} kg`
}
