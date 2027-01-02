import '../../looks/client.css'
import '../../looks/styles.css'
import '../../looks/skins.css'
import { lazy, Suspense, useLayoutEffect, useState } from 'react'
import { Link, NavLink, Outlet, useOutletContext } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useAuth } from '../../auth'
import { BrandMark, Icon, Loading } from '../../components/ui'
import { Notice } from '../../components/controls'
import { LookGrid } from '../../looks/LookPicker'
import { useLook, wearLook, type LookId } from '../../looks/look'
import { myPartnerDashboard, type PartnerDashboard } from '../../db/memberApp'
import { CodeCard, Counts, People, PosterCard, ProfileCard, ReferCard, ShareCard, ShareNow, styleOf } from '../member/Partner'

const Backdrop = lazy(() => import('../../looks/Backdrop').then((m) => ({ default: m.Backdrop })))

// The partner app: an influencer, a doctor or clinic, a company, anyone who sends people to the studio. Its own tabs and its
// own style, apart from the client app (a partner who also trains here switches between the two).
const START: Record<string, LookId> = { influencer: 'bloom', doctor: 'clinic', physio: 'ocean', dietitian: 'forest', corporate: 'relief', coach: 'volt' }

export function PartnerShell() {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['my-partner'], queryFn: myPartnerDashboard })
  const look = useLook(START[q.data?.kind ?? ''] ?? 'coast', 'client')
  useLayoutEffect(() => { wearLook(look); return () => wearLook(null) }, [look])
  const items = [{ to: '/partner', label: t('pa.home'), icon: 'home', end: true }, { to: '/partner/share', label: t('pa.share'), icon: 'share' }, { to: '/partner/people', label: t('pa.people'), icon: 'people' }, { to: '/partner/you', label: t('pa.you'), icon: 'person' }]
  return (
    <div className={`min-h-dvh ${look === 'classic' ? '' : 'relative isolate'}`} data-partner-app>
      {look !== 'classic' && <Suspense fallback={null}><div aria-hidden className="pointer-events-none fixed inset-0 -z-10 overflow-hidden"><Backdrop look={look} /></div></Suspense>}
      <header className="sticky top-0 z-40 hidden border-b border-line bg-nav/95 backdrop-blur lg:block">
        <div className="mx-auto flex h-16 max-w-[1000px] items-center justify-between gap-6 px-8"><BrandMark />
          <nav aria-label="App" className="flex gap-1">{items.map((it) => <NavLink key={it.to} to={it.to} end={it.end} className={({ isActive }) => `flex min-h-10 items-center gap-2 rounded-xl px-3.5 text-[14px] font-semibold no-underline ${isActive ? 'bg-surface-2 text-gold' : 'text-muted hover:text-ink'}`}><Icon name={it.icon} size={18} />{it.label}</NavLink>)}</nav>
        </div>
      </header>
      <main className="mx-auto flex max-w-[1000px] flex-col gap-6 px-5 pt-6 pb-28 lg:px-8 lg:pb-14" data-partner-dashboard>
        {q.isLoading ? <Loading /> : q.isError ? <Notice tone="error">{(q.error as Error).message}</Notice> : !q.data ? <><Notice>{t('partner.none')}</Notice><Link to="/app" className="btn self-start no-underline">{t('pa.clientApp')}</Link></> : <Suspense fallback={<Loading />}><Outlet context={q.data} /></Suspense>}
      </main>
      <nav aria-label="App" className="fixed inset-x-0 bottom-0 z-40 grid grid-cols-4 border-t border-line bg-nav/95 px-1 pt-2 pb-[calc(10px+env(safe-area-inset-bottom))] backdrop-blur lg:hidden">
        {items.map((it) => <NavLink key={it.to} to={it.to} end={it.end} className={({ isActive }) => `tab ${isActive ? 'active' : ''}`} data-partner-tab={it.to}><span className="tab-icon"><Icon name={it.icon} /></span><span className="tab-label">{it.label}</span></NavLink>)}
      </nav>
    </div>
  )
}
const useD = () => useOutletContext<PartnerDashboard>()

export function PartnerHome() {
  const { t } = useTranslation()
  const d = useD(), style = styleOf(d.kind), creator = style === 'creator'
  const joined = d.referrals.filter((r) => r.status !== 'pending').length, paid = d.referrals.filter((r) => r.status === 'paid').length
  // From a tap to a payment, widest first: the real steps people go through.
  const steps: [string, number][] = [...(creator ? [[t('partner.opened'), d.opened] as [string, number]] : []), [creator ? t('partner.came') : t('partner.referred'), d.referrals.length], [t('partner.status.joined'), joined], [t('partner.status.paid'), paid]]
  const most = Math.max(1, ...steps.map(([, n]) => n))
  return (
    <>
      <header data-partner-style={style}>
        <p className="m-0 text-[15px] text-muted">{t('partner.hi', { name: d.name })}</p>
        <h1 className="m-0 mt-1 max-w-[14em] text-balance title [&:lang(te)]:leading-[1.35] text-[clamp(32px,6vw,56px)] leading-[1.05] font-semibold" data-partner-headline={joined}>{joined ? t('pa.joined', { count: joined }) : d.referrals.length ? t('pa.waiting', { count: d.referrals.length }) : t('pa.first')}</h1>
      </header>
      <section aria-label={t('pa.path')} data-partner-path>
        <ol className="m-0 flex list-none flex-col gap-2 p-0">
          {steps.map(([l, n], i) => (
            <li key={l} className="grid grid-cols-[minmax(0,1fr)_auto] items-center gap-3">
              <span className="block h-12 overflow-hidden rounded-r-full rounded-l-xl bg-surface-3"><span className="pa-step flex h-full items-center rounded-r-full bg-gold" style={{ width: `${Math.max(n ? 9 : 0, (n / most) * 100)}%`, animationDelay: `${i * 90}ms`, opacity: 1 - (steps.length - 1 - i) * .16 }} /></span>
              <span className="w-[132px] text-[14px] leading-tight"><b className="block text-[22px] leading-none tabular-nums">{n.toLocaleString('en-IN')}</b><span className="text-muted">{l}</span></span>
            </li>
          ))}
        </ol>
      </section>
      <div className="grid items-start gap-4 lg:grid-cols-2">{d.promo_code && <CodeCard d={d} />}{creator ? <ShareCard code={d.code} /> : <ReferCard d={d} />}</div>
      <Counts d={d} style={style} />
    </>
  )
}
export function PartnerShare() {
  const d = useD(), style = styleOf(d.kind), { t } = useTranslation()
  return <><h1 className="m-0 title [&:lang(te)]:leading-[1.35] text-[34px] leading-tight font-semibold">{t('pa.share')}</h1><div className="grid items-start gap-4 lg:grid-cols-2">{style === 'creator' ? <><ShareNow code={d.code} promo={d.promo_code ?? null} /><ShareCard code={d.code} /></> : <><ReferCard d={d} /><PosterCard d={d} /><ShareCard code={d.code} /></>}</div></>
}
export function PartnerPeople() {
  const d = useD()
  return <People d={d} style={styleOf(d.kind)} />
}
export function PartnerYou() {
  const d = useD(), { t } = useTranslation(), { signOut } = useAuth()
  const look = useLook(START[d.kind] ?? 'coast', 'client')
  const [open, setOpen] = useState(false)
  return (
    <>
      <h1 className="m-0 title [&:lang(te)]:leading-[1.35] text-[34px] leading-tight font-semibold">{d.full_name || d.name}</h1>
      <ProfileCard d={d} />
      <section className="card flex flex-col gap-3 p-4" aria-labelledby="pa-look"><h2 id="pa-look" className="m-0 text-[15px] font-bold">{t('pa.look')}</h2><p className="m-0 text-[13px] text-muted">{t('spot.lookHint')}</p>
        {open ? <LookGrid look={look} slot="client" /> : <button type="button" className="btn self-start" onClick={() => setOpen(true)} data-partner-look>{t('pa.change')}</button>}</section>
      <div className="flex flex-wrap gap-2.5"><Link to="/app" className="btn no-underline">{t('pa.clientApp')}</Link><button type="button" className="btn" onClick={() => signOut()}>{t('common.signOut')}</button></div>
    </>
  )
}
