import { lazy, Suspense, useState } from 'react'
import { Link, Navigate, NavLink, Outlet, useLocation } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { myDetails } from '../db/access'
import { useHealthCheck } from '../db/healthCheck'
import { useTranslation } from 'react-i18next'
import { useStudio } from '../db/studio'
import { setCurrency } from '../lib/format'
import { useMe } from '../auth'
import { Avatar, BrandMark, Icon, Loading, Sheet } from './ui'
import { NotificationBell } from '../screens/member/Notifications'
import { useChatUnread } from '../db/chat'
import { useAppTier } from '../db/healthCheck'

// The member app (/app): phone-first with tabs along the bottom; on a computer the same
// tabs sit in a top bar and the pages stay in a comfortable reading width.
// A client with a plan but without their details (photo, date of birth, address, emergency contact) is taken to
// "Your details" first;
// their receipts, profile and notices stay open meanwhile.
// Scan the door QR (or show the member code), from the middle of the tab bar on any page.
const CheckInSheet = lazy(() => import('./CheckInSheet').then((m) => ({ default: m.CheckInSheet })))
const OPEN_WITHOUT_DETAILS = /^\/app\/(details|memberships|profile|notifications|notices|rules|contact|feedback|health-check)(\/|$)/
// Everyone who uses the app fills in the health check (part 51) before the rest opens; these stay open meanwhile.
const OPEN_WITHOUT_CHECK = /^\/app\/(health-check|details|memberships|profile|notifications|notices|rules|contact|feedback|upgrade|plans)(\/|$)/
export function MemberShell() {
  const me = useMe()
  const { pathname, search } = useLocation()
  const det = useQuery({ queryKey: ['my-details'], queryFn: myDetails, staleTime: 5 * 60_000, retry: false })
  const hc = useHealthCheck()
  const { data: studio } = useStudio()
  setCurrency(studio?.currency)
  const { t } = useTranslation()
  const [scan, setScan] = useState(false)
  const unread = useChatUnread(me.studioId)
  // App members (signed up from anywhere) have no gym door to scan.
  const gym = !useAppTier().data?.app_only
  // Inside a conversation the tab bar steps aside for the message box (as in any messaging app).
  const inChat = /^\/app\/chat\/.+/.test(pathname)
  const badge = (to: string) => (to === '/app/chat' && unread > 0
    ? <span className="absolute -top-1 -right-2 min-w-[18px] rounded-full bg-gold px-1 text-center text-[10px] leading-[18px] font-bold text-on-gold" data-chat-badge>{unread > 9 ? '9+' : unread}</span> : null)
  const items = [
    { to: '/app', label: t('nav.home'), icon: 'home', end: true },
    { to: '/app/community', label: t('nav.community'), icon: 'people' },
    { to: '/app/plan', label: t('nav.plan'), icon: 'dumbbell' },
    { to: '/app/chat', label: t('nav.chat'), icon: 'chat' },
    { to: '/app/profile', label: t('nav.profile'), icon: 'person' },
  ]
  if (det.data && det.data.has_plan && det.data.missing.length > 0 && !OPEN_WITHOUT_DETAILS.test(pathname)) {
    return <Navigate to={`/app/details?next=${encodeURIComponent(pathname + search)}`} replace />
  }
  if (hc.data && !hc.data.checked_at && !OPEN_WITHOUT_CHECK.test(pathname)) {
    return <Navigate to={`/app/health-check?next=${encodeURIComponent(pathname + search)}`} replace />
  }
  return (
    <div className="min-h-dvh">
      <header className="sticky top-0 z-40 hidden border-b border-line bg-nav/95 backdrop-blur lg:block">
        <div className="mx-auto flex h-16 max-w-[1100px] items-center justify-between gap-6 px-8">
          <BrandMark />
          <nav aria-label="App" className="flex items-center gap-1">
            {items.map((it) => (
              <NavLink key={it.to} to={it.to} end={it.end}
                className={({ isActive }) => `flex min-h-10 items-center gap-2 rounded-xl px-3.5 text-[14px] font-semibold no-underline ${isActive ? 'bg-surface-2 text-gold' : 'text-muted hover:text-ink'}`}>
                <span className="relative inline-flex"><Icon name={it.icon} size={18} />{badge(it.to)}</span>{it.label}
              </NavLink>
            ))}
          </nav>
          <div className="flex items-center gap-4">
            {gym && <button type="button" className="btn btn-sm" onClick={() => setScan(true)} aria-label={t('nav.scanLabel')}><Icon name="qr" size={16} />{t('nav.scan')}</button>}
            <NotificationBell />
            <Link to="/" className="text-[13px] font-semibold text-muted no-underline hover:text-ink">{t('app.website')}</Link>
            <Link to="/app/profile" aria-label={t('nav.profile')} className="no-underline"><Avatar name={me.name} size={36} gold /></Link>
          </div>
        </div>
      </header>
      <main className={`mx-auto max-w-[1100px] ${inChat ? '' : 'has-tabbar pb-28 lg:pb-14'}`}>
        <Outlet />
      </main>
      {!inChat && <nav aria-label="App" className={`fixed inset-x-0 bottom-0 z-40 grid ${gym ? 'grid-cols-6' : 'grid-cols-5'} border-t border-line bg-nav/95 px-1 pt-2 pb-[calc(10px+env(safe-area-inset-bottom))] backdrop-blur lg:hidden`}>
        {items.map((it, i) => (
          <span key={it.to} className="contents">
            {i === 2 && gym && (
              <button type="button" className="tab tab-scan" onClick={() => setScan(true)} aria-label={t('nav.scanLabel')} aria-haspopup="dialog">
                <span className="tab-scan-disc"><Icon name="qr" size={24} stroke={2} /></span><span className="tab-label">{t('nav.scan')}</span>
              </button>
            )}
            <NavLink to={it.to} end={it.end} className={({ isActive }) => `tab ${isActive ? 'active' : ''}`}>
              <span className="tab-icon relative"><Icon name={it.icon} />{badge(it.to)}</span><span className="tab-label">{it.label}</span>
            </NavLink>
          </span>
        ))}
      </nav>}
      <Sheet open={scan} onClose={() => setScan(false)} title={t('member.checkIn')}>
        {scan && <Suspense fallback={<Loading />}><CheckInSheet onDone={() => setScan(false)} /></Suspense>}
      </Sheet>
    </div>
  )
}
