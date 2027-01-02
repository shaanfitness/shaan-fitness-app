import { useSyncExternalStore } from 'react'

// The staff app's look: how every page is dressed, and what the top of the dashboard shows. It's each person's own choice
// on this phone or computer, so nobody else's app changes. "Classic" is the app as it was.
export type LookId = 'classic' | 'glass' | 'pulse' | 'muggu'

export const LOOKS: { id: LookId; name: string; about: string; swatch: string }[] = [
  { id: 'glass', name: 'Glass', about: 'The day over the sea, from sunrise to night, behind glass.', swatch: 'linear-gradient(180deg,#A8447A,#FF9A4A 58%,#5C2F66 60%,#22153F)' },
  { id: 'pulse', name: 'Pulse', about: 'The day as one gold ring. Every dot is a person.', swatch: 'radial-gradient(circle,#D6B878 0 30%,#0C0B0A 32% 48%,#9C8657 50% 56%,#0C0B0A 58%)' },
  { id: 'muggu', name: 'Muggu', about: 'The day draws a muggu. Petals fill as people arrive.', swatch: 'repeating-conic-gradient(from 8deg,#FFC22E 0 20deg,#7C1F17 20deg 45deg,#FF6F91 45deg 65deg,#7C1F17 65deg 90deg)' },
  { id: 'classic', name: 'Classic', about: 'The app as it was, in its own colours.', swatch: 'linear-gradient(180deg,#141417,#0B0B0D 70%,#D6B878 72%)' },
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

/** The owner starts on Glass; everyone else keeps the app they know until they pick. */
export function useLook(owner: boolean): LookId {
  const saved = useSyncExternalStore((f) => { subs.add(f); return () => { subs.delete(f) } }, read, () => null)
  return LOOKS.some((l) => l.id === saved) ? (saved as LookId) : owner ? 'glass' : 'classic'
}

// The look on screen right now. The staff app's frame sets it while it's open; the theme puts it on <html>, so pop-ups and
// messages wear it too. The website and the client app never have one.
let active: LookId | null = null
const activeSubs = new Set<() => void>()
export function wearLook(id: LookId | null) {
  const next = id === 'classic' ? null : id
  if (next === active) return
  active = next
  activeSubs.forEach((f) => f())
}
export const useWornLook = () => useSyncExternalStore((f) => { activeSubs.add(f); return () => { activeSubs.delete(f) } }, () => active, () => null)
