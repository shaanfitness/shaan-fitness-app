import { createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { getSupabase } from './lib/rest'
import { useAuth } from './auth'
import type { Role } from './db/types'
import { asLook, LOOKS, useWornLook, type LookId } from './looks/look'

// Looks a person can pick. The owner sets a default for each group (saved in the
// studio's settings); anyone can choose their own (saved on their profile).
export type ThemeId = 'noir' | 'club' | 'clinic'
export type ThemeGroup = 'staff' | 'member' | 'doctor'

export const THEMES: Record<ThemeId, { name: string; note: string; ground: string; surface: string; accent: string; ink: string; font: string }> = {
  noir: { name: 'Noir and gold', note: 'Look A · quiet and premium', ground: '#0B0B0D', surface: '#141417', accent: '#D6B878', ink: '#F3EFE6', font: '"Bodoni Moda", Georgia, serif' },
  club: { name: 'Club sport', note: 'Look B · bold, from the logo', ground: '#0A1020', surface: '#111A2E', accent: '#D92D3A', ink: '#F2F4F8', font: '"Barlow Condensed", "Arial Narrow", sans-serif' },
  clinic: { name: 'Clinic light', note: 'Look C · light and easy to read', ground: '#F4F6F8', surface: '#FFFFFF', accent: '#2248B5', ink: '#0E1A2B', font: '"Bricolage Grotesque", system-ui, sans-serif' },
}

export const GROUP_LABEL: Record<ThemeGroup, string> = { staff: 'Owner, front desk and coaches', member: 'Members', doctor: 'Doctors' }
export const groupOf = (role: Role): ThemeGroup => (role === 'member' ? 'member' : role === 'doctor' ? 'doctor' : 'staff')
export const DEFAULT_THEMES: Record<ThemeGroup, ThemeId> = { staff: 'noir', member: 'club', doctor: 'clinic' }
const isTheme = (v: unknown): v is ThemeId => v === 'noir' || v === 'club' || v === 'clinic'

const readLast = (): ThemeId => { try { const v = localStorage.getItem('sf.lastTheme'); return isTheme(v) ? v : 'noir' } catch { return 'noir' } }

interface ThemeValue {
  theme: ThemeId
  personal: ThemeId | null
  defaults: Record<ThemeGroup, ThemeId>
  setPersonal: (t: ThemeId | null) => Promise<void>
  setDefault: (g: ThemeGroup, t: ThemeId) => Promise<void>
  /** What the client app starts everyone with (Dawn, Night, or the theme above); each client can pick their own. */
  clientLook: LookId | null
  setClientDefault: (l: LookId) => Promise<void>
  /** The website and sign-in pages wear the studio's member look, whoever is signed in. */
  force: (t: ThemeId | null) => void
}
const ThemeContext = createContext<ThemeValue | null>(null)

export function ThemeProvider({ children }: { children: ReactNode }) {
  const { user } = useAuth()
  const qc = useQueryClient()
  const [last] = useState(readLast)
  const [forced, setForced] = useState<ThemeId | null>(null)
  const studio = useQuery({
    queryKey: ['studio-themes', user?.studioId], enabled: !!user, staleTime: 5 * 60_000,
    queryFn: async () => {
      const res = await (await getSupabase()).from('studios').select('settings').eq('id', user!.studioId).maybeSingle()
      if (res.error) throw new Error(res.error.message)
      return (res.data?.settings ?? null) as Record<string, unknown> | null
    },
  })
  const profile = useQuery({
    queryKey: ['profile-theme', user?.userId], enabled: !!user, staleTime: 5 * 60_000,
    queryFn: async () => (await (await getSupabase()).from('profiles').select('theme').eq('id', user!.userId).maybeSingle()).data?.theme ?? null,
  })
  const saved = (studio.data?.themes ?? {}) as Partial<Record<ThemeGroup, string>>
  const defaults: Record<ThemeGroup, ThemeId> = {
    staff: isTheme(saved.staff) ? saved.staff : DEFAULT_THEMES.staff,
    member: isTheme(saved.member) ? saved.member : DEFAULT_THEMES.member,
    doctor: isTheme(saved.doctor) ? saved.doctor : DEFAULT_THEMES.doctor,
  }
  const personal = isTheme(profile.data) ? profile.data : null
  const theme: ThemeId = forced ?? (user ? (personal ?? defaults[groupOf(user.role)]) : last)

  // A look (src/looks) replaces the theme's colours and type while the staff app wears one.
  const look = useWornLook()
  useEffect(() => {
    const html = document.documentElement
    // A light look rests on the light theme's own rules, a dark one on the dark theme's.
    html.dataset.theme = look ? (LOOKS.find((l) => l.id === look)?.tone === 'light' ? 'clinic' : 'noir') : theme
    if (look) html.dataset.look = look
    else delete html.dataset.look
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', look ? getComputedStyle(html).getPropertyValue('--color-nav').trim() : THEMES[theme].ground)
    if (user && !forced) { try { localStorage.setItem('sf.lastTheme', theme) } catch { /* this visit only */ } }
  }, [theme, user, forced, look])

  const saveSettings = async (patch: Record<string, unknown>) => {
    if (!user || !studio.data) return
    const settings = { ...studio.data, ...patch }
    const res = await (await getSupabase()).from('studios').update({ settings }).eq('id', user.studioId)
    if (res.error) throw new Error(res.error.message)
    qc.setQueryData(['studio-themes', user.studioId], settings)
    qc.invalidateQueries({ queryKey: ['studio'] })
  }
  const value: ThemeValue = {
    theme, personal, defaults, force: setForced,
    clientLook: asLook(studio.data?.client_look),
    setClientDefault: (l) => saveSettings({ client_look: l }),
    setPersonal: async (t) => {
      if (!user) return
      const res = await (await getSupabase()).from('profiles').update({ theme: t }).eq('id', user.userId)
      if (res.error) throw new Error(res.error.message)
      qc.setQueryData(['profile-theme', user.userId], t)
    },
    setDefault: (g, t) => saveSettings({ themes: { ...defaults, [g]: t } }),
  }
  return <ThemeContext.Provider value={value}>{children}</ThemeContext.Provider>
}

export function useTheme() {
  const ctx = useContext(ThemeContext)
  if (!ctx) throw new Error('useTheme must be used inside ThemeProvider')
  return ctx
}

/** Shows a page in one look while it is open (the website uses the studio's member look). */
export function useForcedTheme(t: ThemeId | null | undefined) {
  const { force } = useTheme()
  useEffect(() => {
    if (!t) return
    force(t)
    return () => force(null)
  }, [t, force])
}
export const asTheme = (v: unknown): ThemeId | null => (isTheme(v) ? v : null)
