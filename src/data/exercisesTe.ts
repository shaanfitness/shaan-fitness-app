// The exercise library's steps, tips and mistakes in Telugu (written by scripts/make-exercises-te.py). Loaded only when
// the app is in Telugu; an exercise without a translation shows its English text.
export interface TeHowTo { s: string[]; c: string[]; m: string[] }
export const loadTeHowTo = () => import('./exercises-te.json').then((m) => m.default as Record<string, TeHowTo>)
