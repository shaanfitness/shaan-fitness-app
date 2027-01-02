import { lazy, Suspense, useLayoutEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { useSwitches } from '../lib/switches'
import { Link, Navigate, NavLink, Outlet, useLocation } from 'react-router-dom'
import { PageLoading } from './PageLoading'
import { useHealthCheck } from '../db/healthCheck'
import { useTranslation } from 'react-i18next'
import { useStudio } from '../db/studio'
import { setCurrency } from '../lib/format'
import { useMe } from '../auth'
import { Avatar, BrandMark, Icon, Loading, Sheet } from './ui'
import { NotificationBell } from '../screens/member/Notifications'
import { useChatUnread } from '../db/chat'
import { useAppTier } from '../db/healthCheck'
import { useTheme } from '../theme'
import { useClientLook, wearLook } from '../looks/look'
import '../looks/client.css'
import '../looks/styles.css'
import '../looks/skins.css'

const Backdrop = lazy(() => import('../looks/Backdrop').then((m) => ({ default: m.Backdrop })))

// The member app (/app): phone-first with tabs along the bottom; on a computer the same
// tabs sit in a top bar and the pages stay in a comfortable reading width.
// Clients go straight in after signing in (23 Dec 2026: the questions before the app were too many). What's still to
// fill shows as one "Finish setting up" card on Home: the details (needed at the door, which asks for them there) and
// the health check (needed before a workout or diet is made for them, so only Plan and Train now ask first).
// Scan the door QR (or show the member code), from the middle of the tab bar on any page.
const CheckInSheet = lazy(() => import('./CheckInSheet').then((m) => ({ default: m.CheckInSheet })))
// Making a workout or diet needs the health check first (part 51): these pages ask for it.
/** App Permission › Show Terms And Condition in Customer App (After Login) (part 83): agree once, then never again. */
function TermsGate() {
  const { t } = useTranslation()
  const sw = useSwitches()
  const qc = useQueryClient()
  const agreed = useQuery({ queryKey: ['my-terms'], queryFn: async () => { const r = await supabase.rpc('my_terms_agreed'); return r.error ? 'unknown' : (r.data as string | null) } })
  const agree = useMutation({ mutationFn: async () => { const r = await supabase.rpc('agree_terms'); if (r.error) throw new Error(r.error.message) }, onSuccess: () => qc.invalidateQueries({ queryKey: ['my-terms'] }) })
  if (agreed.isLoading || agreed.data !== null) return null
  const msg = sw.appText('terms_message'), terms = sw.appText('terms_url'), privacy = sw.appText('privacy_url')
  return (
    <div className="fixed inset-0 z-[80] flex items-end justify-center bg-black/60 p-4 sm:items-center" role="dialog" aria-modal="true" aria-labelledby="terms-h" data-terms-gate>
      <div className="card flex max-h-[85dvh] w-full max-w-[480px] flex-col gap-3 overflow-y-auto p-5">
        <h2 id="terms-h" className="m-0 text-[20px] font-bold">{t('sw.termsTitle')}</h2>
        <p className="m-0 text-[14px] whitespace-pre-line">{msg ?? t('sw.termsDefault')}</p>
        <p className="m-0 flex flex-wrap gap-4 text-[14px]">
          {terms && <a href={terms} target="_blank" rel="noreferrer">{t('sw.termsLink')}</a>}
          {privacy && privacy !== terms && <a href={privacy} target="_blank" rel="noreferrer">{t('sw.privacyLink')}</a>}
        </p>
        {agree.error && <p className="m-0 text-[13px] text-red">{(agree.error as Error).message}</p>}
        <button type="button" className="btn-gold" disabled={agree.isPending} onClick={() => agree.mutate()} data-terms-agree>{t('sw.termsAgree')}</button>
      </div>
    </div>
  )
}

const NEEDS_CHECK = /^\/app\/(plan|train|recipe-maker)(\/|$)/
export function MemberShell() {
  const me = useMe()
  const { pathname, search } = useLocation()
  const hc = useHealthCheck()
  const { data: studio } = useStudio()
  setCurrency(studio?.currency)
  const { t } = useTranslation()
  const [scan, setScan] = useState(false)
  const unread = useChatUnread(me.studioId)
  // Dawn or Night, on every page of the client app (and only here).
  const look = useClientLook(useTheme().clientLook)
  useLayoutEffect(() => { wearLook(look); return () => wearLook(null) }, [look])
  // App members (signed up from anywhere) have no gym door to scan; nor do clients who train online (part 90): the middle
  // of their tab bar is their weekly check-in with their coach.
  const sw = useSwitches()
  const tierData = useAppTier().data
  const online = tierData?.mode === 'online'
  const gym = !tierData?.app_only && !online && sw.app('is_QR_Tab_Allowed')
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
  if (hc.data && !hc.data.checked_at && NEEDS_CHECK.test(pathname)) {
    return <Navigate to={`/app/health-check?next=${encodeURIComponent(pathname + search)}`} replace />
  }
  return (
    <div className={`min-h-dvh ${look === 'classic' ? '' : 'relative isolate'}`}>
      {look !== 'classic' && <Suspense fallback={null}><div aria-hidden className="pointer-events-none fixed inset-0 -z-10 overflow-hidden"><Backdrop look={look} /></div></Suspense>}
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
            {online && <Link to="/app/online?checkin=1" className="btn btn-sm no-underline" aria-label={t('nav.checkInLabel')} data-tab-checkin><Icon name="check" size={16} />{t('nav.checkIn')}</Link>}
            <NotificationBell />
            <Link to="/" className="text-[13px] font-semibold text-muted no-underline hover:text-ink">{t('app.website')}</Link>
            <Link to="/app/profile" aria-label={t('nav.profile')} className="no-underline"><Avatar name={me.name} size={36} gold /></Link>
          </div>
        </div>
      </header>
      <main className={`mx-auto max-w-[1100px] ${inChat ? '' : 'has-tabbar pb-28 lg:pb-14'}`}>
        <Suspense fallback={<PageLoading />}><Outlet /></Suspense>
        {sw.app('show_terms_and_condition', false) && sw.app('terms_active') && <TermsGate />}
      </main>
      {!inChat && <nav aria-label="App" className={`fixed inset-x-0 bottom-0 z-40 grid ${gym || online ? 'grid-cols-6' : 'grid-cols-5'} border-t border-line bg-nav/95 px-1 pt-2 pb-[calc(10px+env(safe-area-inset-bottom))] backdrop-blur lg:hidden`}>
        {items.map((it, i) => (
          <span key={it.to} className="contents">
            {i === 2 && gym && (
              <button type="button" className="tab tab-scan" onClick={() => setScan(true)} aria-label={t('nav.scanLabel')} aria-haspopup="dialog">
                <span className="tab-scan-disc"><Icon name="qr" size={24} stroke={2} /></span><span className="tab-label">{t('nav.scan')}</span>
              </button>
            )}
            {i === 2 && online && (
              <Link to="/app/online?checkin=1" className="tab tab-scan no-underline" aria-label={t('nav.checkInLabel')} data-tab-checkin>
                <span className="tab-scan-disc"><Icon name="check" size={24} stroke={2} /></span><span className="tab-label">{t('nav.checkIn')}</span>
              </Link>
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
