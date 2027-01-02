import { useSyncExternalStore } from 'react'
import { STYLES, type StyleId } from './styles'

// How an app looks. Every look works in every app (the dashboard and CRM, coach, doctor, physio, dietitian, partner and client
// apps). It's each person's own choice on this phone or computer, so nobody else's app changes. "Classic" is the app as it was.
export type LookId = 'classic' | 'glass' | 'pulse' | 'muggu' | 'dawn' | 'night' | StyleId

export const LOOKS: { id: LookId; name: string; about: string; swatch: string; tone: 'light' | 'dark' }[] = [
  { id: 'glass', name: 'Glass', about: 'The colours of the hour, from sunrise to night, behind glass.', tone: 'dark', swatch: 'linear-gradient(180deg,#A8447A,#FF9A4A 58%,#5C2F66 60%,#22153F)' },
  { id: 'dawn', name: 'Dawn', about: 'Pale glass, mint fading to peach.', tone: 'light', swatch: 'linear-gradient(135deg,#BFE3DF,#F8D3BE)' },
  { id: 'night', name: 'Night', about: 'Near-black, with a cyan glow and lime.', tone: 'dark', swatch: 'radial-gradient(circle at 50% 60%,#4FC3DA 0 12%,#12303F 30%,#070C13 72%)' },
  { id: 'pulse', name: 'Pulse', about: 'Black and gold, with one quiet ring.', tone: 'dark', swatch: 'radial-gradient(circle,#D6B878 0 30%,#0C0B0A 32% 48%,#9C8657 50% 56%,#0C0B0A 58%)' },
  { id: 'muggu', name: 'Muggu', about: 'Terracotta, with a muggu drawn behind.', tone: 'dark', swatch: 'repeating-conic-gradient(from 8deg,#FFC22E 0 20deg,#7C1F17 20deg 45deg,#FF6F91 45deg 65deg,#7C1F17 65deg 90deg)' },
  ...STYLES,
  { id: 'classic', name: 'Classic', about: 'The app as it was, in its own colours.', tone: 'dark', swatch: 'linear-gradient(180deg,#141417,#0B0B0D 70%,#D6B878 72%)' },
]
export const asLook = (v: unknown): LookId | null => (LOOKS.some((l) => l.id === v) ? (v as LookId) : null)

// Which choice this is: the team's app, or the client's (and partner's). One phone can hold both.
export type LookSlot = 'team' | 'client'
const KEY: Record<LookSlot, string> = { team: 'sf.look', client: 'sf.look.client' }
const subs = new Set<() => void>()
const memory: Record<LookSlot, string | null> = { team: null, client: null }
const read = (slot: LookSlot) => { try { return localStorage.getItem(KEY[slot]) ?? memory[slot] } catch { return memory[slot] } }
const listen = (f: () => void) => { subs.add(f); return () => { subs.delete(f) } }

export function setLook(id: LookId, slot: LookSlot = 'team') {
  memory[slot] = id
  try { localStorage.setItem(KEY[slot], id) } catch { /* this visit only */ }
  subs.forEach((f) => f())
}
/** What this person picked, or else what their app starts with. */
export function useLook(start: LookId, slot: LookSlot = 'team'): LookId {
  return asLook(useSyncExternalStore(listen, () => read(slot), () => null)) ?? start
}
/** The client app: their pick, or what the studio starts everyone with (Settings), or Classic. */
export const useClientLook = (studio: LookId | null) => useLook(studio ?? 'classic', 'client')

// The look on screen right now. Each app's frame sets it while it's open; the theme puts it on <html>, so pop-ups and
// messages wear it too. The website never has one.
let active: LookId | null = null
const activeSubs = new Set<() => void>()
export function wearLook(id: LookId | null) {
  const next = id === 'classic' ? null : id
  if (next === active) return
  active = next
  activeSubs.forEach((f) => f())
}
export const useWornLook = () => useSyncExternalStore((f) => { activeSubs.add(f); return () => { activeSubs.delete(f) } }, () => active, () => null)
