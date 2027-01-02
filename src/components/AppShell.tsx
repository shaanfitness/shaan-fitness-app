import type { CareKind } from '../lib/careKind'
import { Suspense, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { PageLoading } from './PageLoading'
import { NavLink, Outlet, useLocation, useNavigate } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { openAlertCount } from '../db/memberApp'
import { useTranslation } from 'react-i18next'
import { useStudio } from '../db/studio'
import { setCurrency } from '../lib/format'
import { ROLE_LABEL, homeFor, useAuth, useMe } from '../auth'
import { containsPath, navFor, nodeKey, type NavNode } from '../nav'
import { useAccess } from '../access'
import type { Role } from '../db/types'
import { Avatar, BrandMark, Icon } from './ui'
import { staffBookingLinks } from '../db/booking'
import { DoorWaiting } from './DoorWaiting'
import { useChatUnread } from '../db/chat'
import { wearLook } from '../looks/look'
import { useMyLook } from '../looks/useMyLook'
import { Backdrop } from '../looks/Backdrop'
import { LookPicker } from '../looks/LookPicker'

interface BarItem { to: string; label: string; icon: string }

// Phone bottom bar: the four places each role goes most, plus the full menu.
function barFor(role: Role, t: (k: string) => string, care?: CareKind): BarItem[] {
  switch (role) {
    case 'owner':
    case 'front_desk':
      return [
        { to: '/dashboard', label: t('nav.dashboard'), icon: 'chart' },
        { to: '/enquiries', label: 'Enquiries', icon: 'userPlus' },
        { to: '/follow-ups', label: t('nav.followUps'), icon: 'list' },
        { to: '/members', label: t('nav.members'), icon: 'people' },
        { to: '/menu', label: 'Menu', icon: 'more' },
      ]
    case 'coach':
      return [
        { to: '/coach', label: t('nav.today'), icon: 'home' },
        { to: '/coach/clients', label: 'My clients', icon: 'dumbbell' },
        { to: '/chat', label: t('nav.chat'), icon: 'chat' },
        { to: '/follow-ups', label: t('nav.followUps'), icon: 'list' },
        { to: '/menu', label: 'Menu', icon: 'more' },
      ]
    case 'doctor':
      return [
        { to: `/care/${care ?? 'doctor'}`, label: 'Today', icon: care === 'dietitian' ? 'plate' : care === 'physio' ? 'person' : 'home' },
        { to: '/chat', label: t('nav.chat'), icon: 'chat' },
        { to: '/more', label: t('nav.more'), icon: 'more' },
      ]
    case 'member':
      return [
        { to: '/app', label: t('nav.home'), icon: 'home' },
        { to: '/app/community', label: t('nav.community'), icon: 'people' },
        { to: '/app/plan', label: t('nav.plan'), icon: 'dumbbell' },
        { to: '/app/chat', label: t('nav.chat'), icon: 'chat' },
        { to: '/app/profile', label: t('nav.profile'), icon: 'person' },
      ]
  }
}

const linkCls = (depth: number) => ({ isActive }: { isActive: boolean }) => depth === 0
  ? `flex min-h-[42px] items-center gap-3 rounded-xl px-3 text-[14px] font-semibold no-underline ${isActive ? 'bg-surface-2 text-gold' : 'text-ink-soft hover:text-ink'}`
  : `flex min-h-[34px] items-center justify-between gap-2 rounded-lg px-2.5 text-[13px] no-underline ${isActive ? 'bg-surface-2 font-semibold text-gold' : 'text-muted hover:text-ink'}`

function MenuNodes({ nodes, depth, trail, open, toggle, pathname, onNavigate }: {
  nodes: NavNode[]; depth: number; trail: string[]; open: Set<string>; toggle: (k: string) => void; pathname: string; onNavigate?: () => void
}) {
  return (
    <>
      {nodes.map((n) => {
        const key = nodeKey(n, trail)
        if (n.page) {
          return (
            <NavLink key={key} to={n.page.path} end onClick={onNavigate} className={linkCls(depth)}>
              {depth === 0 && <Icon name={n.icon ?? 'list'} size={18} />}
              <span className={depth === 0 ? '' : 'min-w-0 flex-1'}>{n.label}</span>
              {depth > 0 && !n.page.built && <span aria-label="being built" title="Being built" className="h-1.5 w-1.5 flex-none rounded-full bg-line-strong" />}
            </NavLink>
          )
        }
        const isOpen = open.has(key)
        const here = containsPath(n, pathname)
        return (
          <div key={key}>
            <button type="button" aria-expanded={isOpen} onClick={() => toggle(key)}
              className={depth === 0
                ? `flex min-h-[42px] w-full items-center gap-3 rounded-xl border-0 bg-transparent px-3 text-left text-[14px] font-semibold ${here ? 'text-gold' : 'text-ink-soft hover:text-ink'}`
                : `flex min-h-[34px] w-full items-center gap-2 rounded-lg border-0 bg-transparent px-2.5 text-left text-[13px] font-semibold ${here ? 'text-gold' : 'text-ink-soft hover:text-ink'}`}>
              {depth === 0 && <Icon name={n.icon ?? 'list'} size={18} />}
              <span className="flex-1">{n.label}</span>
              <Icon name="chevronRight" size={depth === 0 ? 14 : 12} className={`transition-transform ${isOpen ? 'rotate-90' : ''}`} />
            </button>
            {isOpen && (
              <div className={`mb-1 flex flex-col border-l border-line ${depth === 0 ? 'ml-[21px] pl-3' : 'ml-3 pl-2'}`}>
                <MenuNodes nodes={n.children ?? []} depth={depth + 1} trail={[...trail, n.label]} open={open} toggle={toggle} pathname={pathname} onNavigate={onNavigate} />
              </div>
            )}
          </div>
        )
      })}
    </>
  )
}

// Every branch that leads to the page on screen, so the menu opens where you are.
function openTrail(nodes: NavNode[], path: string, trail: string[] = []): string[] {
  for (const n of nodes) {
    if (n.children && containsPath(n, path)) return [nodeKey(n, trail), ...openTrail(n.children, path, [...trail, n.label])]
  }
  return []
}

export function StaffMenu({ onNavigate }: { onNavigate?: () => void }) {
  const me = useMe()
  const { pathname } = useLocation()
  const access = useAccess()
  const nodes = useMemo(() => navFor(me.role, access.page), [me.role, access.page])
  const [open, setOpen] = useState<Set<string>>(() => new Set(openTrail(nodes, pathname)))
  useEffect(() => { setOpen((o) => new Set([...o, ...openTrail(nodes, pathname)])) }, [nodes, pathname])
  const toggle = (k: string) => setOpen((o) => { const n = new Set(o); if (n.has(k)) n.delete(k); else n.add(k); return n })
  return (
    <nav aria-label="Main" className="flex flex-col gap-0.5">
      {me.role === 'coach' && (
        <NavLink to="/coach" onClick={onNavigate} className={linkCls(0)}>
          <Icon name="home" size={18} />Today
        </NavLink>
      )}
      <MenuNodes nodes={nodes} depth={0} trail={[]} open={open} toggle={toggle} pathname={pathname} onNavigate={onNavigate} />
    </nav>
  )
}

// The menu across the top, as in YDL (Fitness Center Settings › Left Align the menu bar: No): the same groups in the
// same order, each opening its pages in a drop-down. Sub-groups show as headings inside the drop-down.
function DropItems({ nodes, onNavigate, depth = 0 }: { nodes: NavNode[]; onNavigate: () => void; depth?: number }) {
  return (
    <>
      {nodes.map((n) => n.page ? (
        <NavLink key={n.page.path} to={n.page.path} end onClick={onNavigate} role="menuitem"
          className={({ isActive }) => `flex min-h-[34px] items-center justify-between gap-2 rounded-lg px-3 text-[13px] no-underline ${depth ? 'pl-5' : ''} ${isActive ? 'bg-surface-2 font-semibold text-gold' : 'text-ink-soft hover:bg-surface-2 hover:text-ink'}`}>
          <span className="min-w-0 flex-1">{n.label}</span>
          {!n.page.built && <span aria-label="being built" title="Being built" className="h-1.5 w-1.5 flex-none rounded-full bg-line-strong" />}
        </NavLink>
      ) : (
        <div key={n.label} className="mt-1 first:mt-0" role="group" aria-label={n.label}>
          <div className={`px-3 pt-2 pb-1 text-[12px] font-bold text-muted ${depth ? 'pl-5' : ''}`}>{n.label}</div>
          <DropItems nodes={n.children ?? []} onNavigate={onNavigate} depth={depth + 1} />
        </div>
      ))}
    </>
  )
}

export function TopMenuBar() {
  const me = useMe()
  const { pathname } = useLocation()
  const access = useAccess()
  const nodes = useMemo(() => navFor(me.role, access.page), [me.role, access.page])
  const [open, setOpen] = useState<string | null>(null)
  const ref = useRef<HTMLElement>(null)
  useEffect(() => { setOpen(null) }, [pathname])
  useEffect(() => {
    if (!open) return
    const away = (e: MouseEvent) => { if (ref.current && !ref.current.contains(e.target as Node)) setOpen(null) }
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(null) }
    document.addEventListener('mousedown', away)
    document.addEventListener('keydown', esc)
    return () => { document.removeEventListener('mousedown', away); document.removeEventListener('keydown', esc) }
  }, [open])
  const top = `flex min-h-[36px] items-center gap-1.5 whitespace-nowrap rounded-xl border-0 bg-transparent px-2.5 text-[13.5px] font-semibold no-underline`
  return (
    <nav ref={ref} aria-label="Main" className="flex flex-wrap items-center gap-x-0.5 gap-y-1" data-top-menu>
      {me.role === 'coach' && (
        <NavLink to="/coach" end className={({ isActive }) => `${top} ${isActive ? 'bg-surface-2 text-gold' : 'text-ink-soft hover:text-ink'}`}><Icon name="home" size={16} />Today</NavLink>
      )}
      {nodes.map((n, i) => {
        if (n.page) {
          return (
            <NavLink key={n.page.path} to={n.page.path} end className={({ isActive }) => `${top} ${isActive ? 'bg-surface-2 text-gold' : 'text-ink-soft hover:text-ink'}`}>
              <Icon name={n.icon ?? 'list'} size={15} />{n.label}
            </NavLink>
          )
        }
        const isOpen = open === n.label
        const here = containsPath(n, pathname)
        return (
          <div key={n.label} className="relative">
            <button type="button" aria-expanded={isOpen} aria-haspopup="menu" data-top-group={n.label}
              onClick={() => setOpen(isOpen ? null : n.label)}
              className={`${top} ${isOpen ? 'bg-surface-2 text-ink' : here ? 'text-gold' : 'text-ink-soft hover:text-ink'}`}>
              <Icon name={n.icon ?? 'list'} size={15} />{n.label}
              <Icon name="chevronRight" size={11} className={`transition-transform ${isOpen ? '-rotate-90' : 'rotate-90'}`} />
            </button>
            {isOpen && (
              <div role="menu" aria-label={n.label} data-top-drop={n.label}
                className={`absolute top-full z-50 mt-1 max-h-[70vh] w-[290px] overflow-y-auto rounded-2xl border border-line bg-surface p-2 shadow-[0_18px_50px_rgba(0,0,0,0.45)] ${i > nodes.length / 2 ? 'right-0' : 'left-0'}`}>
                <DropItems nodes={n.children ?? []} onNavigate={() => setOpen(null)} />
              </div>
            )}
          </div>
        )
      })}
    </nav>
  )
}

// Notifications from the app and the website waiting for the gym (YDL top-bar bell).
function AlertsLink() {
  const me = useMe()
  const q = useQuery({ queryKey: ['staff-alerts', 'count', me.studioId], queryFn: () => openAlertCount(me.studioId), refetchInterval: 120_000 })
  const n = q.data ?? 0
  return (
    <NavLink to="/notifications" className={({ isActive }) => `flex items-center justify-between rounded-xl px-1 text-[12px] font-semibold no-underline ${isActive ? 'text-gold' : 'text-muted hover:text-ink'}`}>
      <span className="flex items-center gap-2"><Icon name="bell" size={15} />Notifications</span>
      {n > 0 && <span className="rounded-full bg-gold px-2 py-0.5 text-[11px] font-bold text-on-gold" aria-label={`${n} to handle`}>{n > 99 ? '99+' : n}</span>}
    </NavLink>
  )
}

// Chat with clients and the team, with the count of conversations that have something new.
function MessagesLink({ big }: { big?: boolean }) {
  const me = useMe()
  const n = useChatUnread(me.studioId)
  return (
    <NavLink to="/chat" className={({ isActive }) => `flex items-center justify-between rounded-xl px-1 ${big ? 'min-h-10 text-[13px]' : 'text-[12px]'} font-semibold no-underline ${isActive ? 'text-gold' : 'text-muted hover:text-ink'}`} data-messages-link>
      <span className="flex items-center gap-2"><Icon name="chat" size={15} />Messages</span>
      {n > 0 && <span className="rounded-full bg-gold px-2 py-0.5 text-[11px] font-bold text-on-gold" aria-label={`${n} new`}>{n > 99 ? '99+' : n}</span>}
    </NavLink>
  )
}

// Switching between the apps a person has (owner's dashboard, coach app, member app...) opens that app's home.
export function useOpenAs() {
  const { switchRole } = useAuth()
  const navigate = useNavigate()
  return (role: Role) => { switchRole(role); navigate(homeFor(role), { replace: true }) }
}

function RoleSwitch({ inline }: { inline?: boolean }) {
  const { user } = useAuth()
  const openAs = useOpenAs()
  if (!user || user.roles.length < 2) return null
  return (
    <label className={`flex ${inline ? 'items-center gap-2 whitespace-nowrap' : 'flex-col gap-1'} text-[11px] font-semibold text-muted`}>
      Open as
      <select className="input input-sm" value={user.role} onChange={(e) => openAs(e.target.value as Role)}>
        {user.roles.map((r) => <option key={r.role} value={r.role}>{ROLE_LABEL[r.role]}</option>)}
      </select>
    </label>
  )
}

// The phone's Menu tab: who's signed in, switching to their other apps, notifications, the website, then the full menu.
export function MenuPage() {
  const me = useMe()
  const look = useMyLook()
  const { user, signOut } = useAuth()
  const openAs = useOpenAs()
  const { t } = useTranslation()
  const links = useQuery({ queryKey: ['staff-links', me.studioId], queryFn: () => staffBookingLinks(me.studioId), enabled: !!me.studioId, staleTime: 300_000 })
  const myCode = links.data?.find((x) => x.me)?.code
  const others = (user?.roles ?? []).filter((r) => r.role !== me.role)
  return (
    <div className="flex flex-col gap-4 px-4 pt-4 pb-6" data-menu-page>
      <NavLink to="/more" className="card flex items-center gap-3 p-4 no-underline hover:border-gold" data-menu-account>
        <Avatar name={me.name} size={44} gold />
        <div className="min-w-0 flex-1">
          <div className="truncate text-[16px] font-bold text-ink">{me.name}</div>
          <div className="text-[13px] text-muted">{ROLE_LABEL[me.role]} · settings and sign out</div>
        </div>
        <Icon name="chevronRight" size={18} />
      </NavLink>
      {others.length > 0 && (
        <div className="flex flex-col gap-2" data-open-as>
          {others.map((r) => (
            <button key={r.role} type="button" className="card flex min-h-[56px] items-center gap-3 border-gold/60 px-4 text-left text-ink hover:border-gold" onClick={() => openAs(r.role)} data-switch-to={r.role}>
              <span className="text-gold"><Icon name={r.role === 'coach' ? 'dumbbell' : r.role === 'member' ? 'person' : r.role === 'doctor' ? 'list' : 'chart'} size={20} /></span>
              <span className="min-w-0 flex-1 text-[15px] font-semibold">Switch to the {r.role === 'owner' ? 'dashboard' : r.role === 'front_desk' ? 'front desk' : `${ROLE_LABEL[r.role].toLowerCase()} app`}</span>
              <Icon name="chevronRight" size={18} />
            </button>
          ))}
        </div>
      )}
      <div className="flex flex-col gap-1 px-1">
        {(me.role === 'owner' || me.role === 'front_desk') && <AlertsLink />}
        {(me.role === 'owner' || me.role === 'front_desk') && <MessagesLink big />}
        {me.role === 'owner' && <NavLink to="/apps" className={`${QUIET} text-[13px] no-underline`} data-apps-link><span className="flex items-center gap-2"><Icon name="person" size={15} />Every app: doctor, physio, dietitian…</span><Icon name="chevronRight" size={14} /></NavLink>}
        <LookPicker look={look} className={`${QUIET} text-[13px]`}><span className="flex items-center gap-2"><Icon name="sparkle" size={15} />How the app looks</span><Icon name="chevronRight" size={14} /></LookPicker>
        <a href={myCode ? `/?ref=${encodeURIComponent(myCode)}` : '/'} target="_blank" rel="noreferrer" className="flex min-h-10 items-center justify-between text-[13px] font-semibold text-muted no-underline hover:text-ink">
          Open the website <Icon name="chevronRight" size={14} />
        </a>
      </div>
      <StaffMenu />
      <button type="button" className="btn justify-start" onClick={() => signOut()}><Icon name="logout" size={18} />{t('common.signOut')}</button>
    </div>
  )
}

// The app is newer than the database: tell the owner and the desk which step is left (once per visit, until hidden).
function DbBehindBanner() {
  const [what, setWhat] = useState<string | null>(() => { try { return sessionStorage.getItem('sf.dbBehind') } catch { return null } })
  const [hidden, setHidden] = useState(() => { try { return sessionStorage.getItem('sf.dbBehindHidden') === '1' } catch { return false } })
  useEffect(() => {
    const on = (e: Event) => { const d = String((e as CustomEvent).detail ?? '') || 'a new part'; setWhat(d); try { sessionStorage.setItem('sf.dbBehind', d) } catch { /* this visit only */ } }
    window.addEventListener('sf:db-behind', on)
    return () => window.removeEventListener('sf:db-behind', on)
  }, [])
  if (!what || hidden) return null
  return (
    <div className="mx-4 mt-3 flex flex-wrap items-start gap-3 rounded-2xl border border-gold/60 bg-accent-tint p-4 text-[14px] lg:mx-8" role="status" data-db-behind>
      <p className="m-0 min-w-0 flex-1">Some new parts of the app aren’t switched on yet. Paste the latest <b>Database update SQL</b> into Supabase › SQL Editor and click Run. It’s safe to run again.</p>
      <button type="button" className="btn btn-sm" onClick={() => { setHidden(true); try { sessionStorage.setItem('sf.dbBehindHidden', '1') } catch { /* this visit only */ } }}>Hide</button>
    </div>
  )
}

const QUIET = 'flex min-h-10 items-center justify-between rounded-xl border-0 bg-transparent px-1 text-left font-semibold text-muted hover:text-ink'

export function AppShell() {
  const me = useMe()
  // The person's look dresses every page while the staff app is open; the website and the client app take it off.
  const look = useMyLook()
  useLayoutEffect(() => { wearLook(look); return () => wearLook(null) }, [look])
  const { data: studio } = useStudio()
  setCurrency(studio?.currency)
  const { t } = useTranslation()
  const items = barFor(me.role, t, me.care)
  const staff = me.role !== 'member' && me.role !== 'doctor'
  const { pathname } = useLocation()
  const unread = useChatUnread(me.studioId)
  // With a look on, a new page fades in instead of snapping.
  const page = useRef<HTMLDivElement>(null)
  useEffect(() => {
    if (look === 'classic' || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return
    page.current?.animate?.([{ opacity: .25 }, { opacity: 1 }], { duration: 320, easing: 'cubic-bezier(.2,.8,.2,1)' })
  }, [pathname, look])
  // Inside a conversation the tab bar steps aside for the message box.
  const inChat = /^\/chat\/.+/.test(pathname)
  // The chat count shows on the Chat tab, or on Menu where Messages sits in the menu.
  const badgeOn = items.some((it) => it.to === '/chat') ? '/chat' : '/menu'
  // The website, opened from the dashboard with this team member's own booking link: a client booked from here is
  // signed and credited to them.
  const links = useQuery({ queryKey: ['staff-links', me.studioId], queryFn: () => staffBookingLinks(me.studioId), enabled: staff && !!me.studioId, staleTime: 300_000 })
  const myCode = links.data?.find((x) => x.me)?.code
  const websiteHref = myCode ? `/?ref=${encodeURIComponent(myCode)}` : '/'
  // Fitness Center Settings › Left Align the menu bar: No (as in YDL) puts the menu across the top on a computer.
  const leftMenu = !staff || (studio?.settings as { center?: { nav_left_align?: unknown } } | undefined)?.center?.nav_left_align === true
  return (
    <div className={`flex min-h-dvh flex-col ${leftMenu ? 'lg:flex-row' : ''}`} data-menu-layout={leftMenu ? 'left' : 'top'}>
      {!leftMenu && (
        <header className="sticky top-0 z-40 hidden border-b border-line bg-nav/95 backdrop-blur lg:block" data-top-header>
          <div className="mx-auto flex max-w-[1440px] items-center gap-5 px-6 pt-3 pb-1">
            <BrandMark size={30} />
            <div className="ml-auto flex items-center gap-5">
              <RoleSwitch inline />
              {(me.role === 'owner' || me.role === 'front_desk') && <AlertsLink />}
              {me.role !== 'doctor' && <MessagesLink />}
              {me.role === 'owner' && <NavLink to="/apps" className="text-[12px] font-semibold text-muted no-underline hover:text-ink">Apps</NavLink>}
              <LookPicker look={look} className={`${QUIET} text-[12px]`} />
              <a href={websiteHref} target="_blank" rel="noreferrer" className="flex items-center gap-1 text-[12px] font-semibold text-muted no-underline hover:text-ink">
                Open the website <Icon name="chevronRight" size={14} />
              </a>
              <NavLink to="/more" className="flex items-center gap-2 rounded-2xl border border-line py-1 pr-3 pl-1 no-underline hover:border-gold">
                <Avatar name={me.name} size={30} gold />
                <span className="max-w-[160px] truncate text-[13px] font-bold text-ink">{me.name}</span>
              </NavLink>
            </div>
          </div>
          <div className="mx-auto max-w-[1440px] px-4 pb-2"><TopMenuBar /></div>
        </header>
      )}
      {leftMenu && <aside className="sticky top-0 hidden h-dvh w-[260px] flex-none flex-col border-r border-line bg-nav lg:flex">
        <div className="px-6 pt-7 pb-5"><BrandMark size={36} /></div>
        <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-4">
          {staff ? <StaffMenu /> : (
            <nav aria-label="Main" className="flex flex-col gap-1">
              {items.map((it) => (
                <NavLink key={it.to} to={it.to}
                  className={({ isActive }) => `flex min-h-[46px] items-center gap-3 rounded-xl px-3 text-[14px] font-semibold no-underline ${isActive ? 'bg-surface-2 text-gold' : 'text-muted hover:text-ink'}`}>
                  <Icon name={it.icon} size={20} />{it.label}
                </NavLink>
              ))}
            </nav>
          )}
        </div>
        <div className="flex flex-col gap-3 border-t border-line p-4">
          <RoleSwitch />
          {(me.role === 'owner' || me.role === 'front_desk') && <AlertsLink />}
          {me.role !== 'doctor' && <MessagesLink />}
          <LookPicker look={look} className={`${QUIET} text-[12px]`} />
          <a href={websiteHref} target="_blank" rel="noreferrer" className="flex items-center justify-between rounded-xl px-1 text-[12px] font-semibold text-muted no-underline hover:text-ink">
            Open the website <Icon name="chevronRight" size={14} />
          </a>
          <NavLink to="/more" className="flex items-center gap-3 rounded-2xl border border-line p-3 no-underline hover:border-gold">
            <Avatar name={me.name} size={38} gold />
            <div className="min-w-0">
              <div className="truncate text-[14px] font-bold text-ink">{me.name}</div>
              <div className="text-[12px] text-muted">{ROLE_LABEL[me.role]} · settings</div>
            </div>
          </NavLink>
        </div>
      </aside>}

      <main className={`relative min-w-0 flex-1 ${inChat ? '' : 'pb-28 lg:pb-12'}`}>
        {/* The look's background, behind every page. The dashboard adds its own scene in #page-backdrop. */}
        <div aria-hidden className="pointer-events-none absolute inset-0 overflow-hidden"><Backdrop look={look} /><div id="page-backdrop" className="absolute inset-0" /></div>
        <div ref={page} className="relative mx-auto max-w-[1280px]">
          {(me.role === 'owner' || me.role === 'front_desk') && <DbBehindBanner />}
          <Suspense fallback={<PageLoading />}><Outlet /></Suspense>
        </div>
      </main>

      {!inChat && <nav aria-label="Main" className="fixed inset-x-0 bottom-0 z-40 grid border-t border-line bg-nav/95 px-2 pt-2 pb-[calc(10px+env(safe-area-inset-bottom))] backdrop-blur lg:hidden"
        style={{ gridTemplateColumns: `repeat(${items.length}, minmax(0, 1fr))` }}>
        {items.map((it) => (
          <NavLink key={it.to} to={it.to}
            className={({ isActive }) => `tab ${isActive ? 'active' : ''}`}>
            <span className="tab-icon relative"><Icon name={it.icon} />
              {it.to === badgeOn && unread > 0 && <span className="absolute -top-1 -right-2 min-w-[18px] rounded-full bg-gold px-1 text-center text-[10px] leading-[18px] font-bold text-on-gold" data-chat-badge>{unread > 9 ? '9+' : unread}</span>}
            </span><span className="tab-label">{it.label}</span>
          </NavLink>
        ))}
      </nav>}
      {(me.role === 'owner' || me.role === 'front_desk') && <DoorWaiting studioId={me.studioId} />}
    </div>
  )
}

