import { useSyncExternalStore } from 'react'

// The dashboard's look: what the top of the dashboard shows and how the whole page is dressed. It's each person's own
// choice on this phone or computer, so nobody else's dashboard changes. "Classic" is the dashboard as it was.
export type LookId = 'classic' | 'glass'

export const LOOKS: { id: LookId; name: string; about: string; swatch: string }[] = [
  { id: 'glass', name: 'Glass', about: 'The day over the sea, from sunrise to night, behind glass.', swatch: 'linear-gradient(180deg,#A8447A,#FF9A4A 58%,#5C2F66 60%,#22153F)' },
  { id: 'classic', name: 'Classic', about: 'The dashboard as it was, in your app’s own colours.', swatch: 'linear-gradient(180deg,#141417,#0B0B0D 70%,#D6B878 72%)' },
]

const KEY = 'sf.look'
const subs = new Set<() => void>()
let memory: string | null = null
const read = () => { try { return localStorage.getItem(KEY) ?? memory } catch { return memory } }

export function setLook(id: LookId) {
  memory = id
  try { localStorage.setItem(KEY, id) } catch { /* this visit only */ }
  subs.forEach((f) => f())
}

/** The owner starts on Glass; everyone else keeps the dashboard they know until they pick. */
export function useLook(owner: boolean): LookId {
  const saved = useSyncExternalStore((f) => { subs.add(f); return () => { subs.delete(f) } }, read, () => null)
  return LOOKS.some((l) => l.id === saved) ? (saved as LookId) : owner ? 'glass' : 'classic'
}
