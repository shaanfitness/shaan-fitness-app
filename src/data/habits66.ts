import data from './habits66.json'

// 66 days of habits (part 61): the habits a member can choose, one in each area. Written by scripts/make-challenge-66.py,
// which also gives the database the same codes to check picks against.
export type HabitArea = 'training' | 'health' | 'mindset'
export interface Habit66 { code: string; area: HabitArea; en: string; te: string }
export const HABITS66 = data as Habit66[]
export const AREAS: HabitArea[] = ['training', 'health', 'mindset']
export const habitByCode = new Map(HABITS66.map((h) => [h.code, h]))
export const habitName = (code: string, lang: string) => { const h = habitByCode.get(code); return h ? (lang === 'te' ? h.te : h.en) : code }
/** The area's colour (the theme's red, green and blue), for dots and ticked habits. */
export const areaColor: Record<HabitArea, string> = { training: 'var(--color-red)', health: 'var(--color-green)', mindset: 'var(--color-info)' }
