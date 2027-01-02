import { careKindOf, type CareKind } from './lib/careKind'
import { createContext, useContext, useEffect, useMemo, useState, type ReactNode } from 'react'
import type { Session, SupabaseClient } from '@supabase/supabase-js'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { getSupabase } from './lib/rest'
import type { Role, StaffRole } from './db/types'
import { shownEmail } from './lib/mobileLogin'

// The database client is large, so a visitor reading the website never downloads it. It loads when someone has
// signed in before on this device (to show their app or dashboard button), or the moment the app itself opens
// (log in, join, the member app, the dashboard): App.tsx calls startAuth().
let client: Promise<SupabaseClient> | null = null
const waiting = new Set<() => void>()
export function startAuth() {
  if (!client) { client = getSupabase(); waiting.forEach((f) => f()) }
  return client
}
const signedInBefore = () => {
  try { return Object.keys(localStorage).some((k) => /^sb-.+-auth-token$/.test(k)) } catch { return false }
}

// Who is signed in, and as what. One login can hold several roles
// (Sabir is owner and coach); the app opens the highest one and lets them switch.
export interface RoleRecord { role: Role; studioId: string; staffId?: string; memberId?: string; name: string
  /** A doctor login's own profession (part 96): which care app opens. */ care?: CareKind }
export interface SessionUser {
  userId: string
  email: string | null
  name: string
  role: Role
  studioId: string
  staffId?: string
  memberId?: string
  care?: CareKind
  roles: RoleRecord[]
}

const PRIORITY: Role[] = ['owner', 'front_desk', 'coach', 'doctor', 'member']

async function loadRoles(userId: string): Promise<RoleRecord[]> {
  // Wait until the client holds the new session's token, so the first reads after signing in
  // aren't sent with the signed-out key.
  const supabase = await startAuth()
  await supabase.auth.getSession()
  const [staff, members] = await Promise.all([
    supabase.from('staff').select('id,studio_id,role,full_name,active,employee_type').eq('user_id', userId).eq('active', true),
    supabase.from('members').select('id,studio_id,full_name').eq('user_id', userId).is('deleted_at', null),
  ])
  if (staff.error) throw staff.error
  if (members.error) throw members.error
  const out: RoleRecord[] = [
    ...(staff.data ?? []).map((s) => ({ role: s.role as StaffRole, studioId: s.studio_id, staffId: s.id, name: s.full_name, ...(s.role === 'doctor' ? { care: careKindOf(s.employee_type) } : {}) })),
    ...(members.data ?? []).map((m) => ({ role: 'member' as const, studioId: m.studio_id, memberId: m.id, name: m.full_name })),
  ]
  return out.sort((a, b) => PRIORITY.indexOf(a.role) - PRIORITY.indexOf(b.role))
}

interface AuthValue {
  ready: boolean
  session: Session | null
  user: SessionUser | null
  rolesError: string | null
  noAccess: boolean
  switchRole: (role: Role) => void
  signOut: () => Promise<void>
}
const AuthContext = createContext<AuthValue | null>(null)

const readRole = (): Role | null => { try { return localStorage.getItem('sf.role') as Role | null } catch { return null } }

// A client signed in on this device sees the app, not the website, until they sign out. The website's pages check this
// mark before they draw (scripts/prerender.mjs) and again once the login is known (useClientToApp in site/layout.tsx).
export const CLIENT_MARK = 'sf.app'
const setClientMark = (on: boolean) => { try { if (on) localStorage.setItem(CLIENT_MARK, 'member'); else localStorage.removeItem(CLIENT_MARK) } catch { /* this visit only */ } }
const hasClientMark = () => { try { return localStorage.getItem(CLIENT_MARK) === 'member' } catch { return false } }
/** Signed in as a client only (no team role). */
export const isClientOnly = (u: SessionUser | null | undefined) => !!u && u.roles.length > 0 && u.roles.every((r) => r.role === 'member')

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [sessionReady, setSessionReady] = useState(false)
  const [preferred, setPreferred] = useState<Role | null>(readRole)
  const qc = useQueryClient()

  useEffect(() => {
    let alive = true
    let unsubscribe: (() => void) | undefined
    const begin = () => {
      void startAuth().then((supabase) => {
        if (!alive) return
        supabase.auth.getSession().then(({ data }) => { if (alive) { setSession(data.session); setSessionReady(true) } })
        const { data } = supabase.auth.onAuthStateChange((_event, s) => setSession(s))
        unsubscribe = () => data.subscription.unsubscribe()
      })
    }
    if (client || signedInBefore()) begin()
    else { setSessionReady(true); waiting.add(begin) }
    return () => { alive = false; unsubscribe?.(); waiting.delete(begin) }
  }, [])

  const userId = session?.user.id
  const roles = useQuery({ queryKey: ['roles', userId], enabled: !!userId, queryFn: () => loadRoles(userId!), staleTime: 5 * 60_000 })

  const user = useMemo<SessionUser | null>(() => {
    if (!session || !roles.data?.length) return null
    const pick = roles.data.find((r) => r.role === preferred) ?? roles.data[0]
    return {
      userId: session.user.id, email: shownEmail(session.user.email), name: pick.name, role: pick.role,
      studioId: pick.studioId, staffId: pick.staffId, memberId: pick.memberId, care: pick.care, roles: roles.data,
    }
  }, [session, roles.data, preferred])

  useEffect(() => {
    if (!sessionReady) return
    if (!session) setClientMark(false)
    else if (roles.data) setClientMark(roles.data.length > 0 && roles.data.every((r) => r.role === 'member'))
  }, [sessionReady, session, roles.data])

  const value: AuthValue = {
    ready: sessionReady && (!userId || !roles.isLoading),
    session,
    user,
    rolesError: roles.error ? (roles.error as Error).message : null,
    noAccess: !!session && roles.isSuccess && roles.data.length === 0,
    switchRole: (role) => { setPreferred(role); try { localStorage.setItem('sf.role', role) } catch { /* this visit only */ } },
    signOut: async () => {
      const client = hasClientMark()
      await (await startAuth()).auth.signOut()
      qc.clear()
      try { localStorage.removeItem('sf.role') } catch { /* nothing stored */ }
      setClientMark(false)
      setPreferred(null)
      // A client goes back to the website, which they see only when signed out.
      if (client) window.location.assign('/')
    },
  }
  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}

export function useAuth() {
  const ctx = useContext(AuthContext)
  if (!ctx) throw new Error('useAuth must be used inside AuthProvider')
  return ctx
}

/** The signed-in user; only use inside pages that require a login. */
export function useMe(): SessionUser {
  const { user } = useAuth()
  if (!user) throw new Error('Not signed in')
  return user
}

export const ROLE_LABEL: Record<Role, string> = { owner: 'Owner', front_desk: 'Front desk', coach: 'Coach', doctor: 'Doctor', member: 'Member' }
export const homeFor = (role: Role) =>
  role === 'owner' || role === 'front_desk' ? '/dashboard' : role === 'coach' ? '/coach' : role === 'doctor' ? '/doctor' : '/app'
