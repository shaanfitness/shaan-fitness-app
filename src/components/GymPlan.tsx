import { useState, type ReactNode } from 'react'
import { Link, useLocation } from 'react-router-dom'
import { useAuth, useMe } from '../auth'
import { useSubscription, type MySubscription } from '../db/platform'
import { moduleForPath, moduleLabel } from '../lib/modules'
import { fmtDate } from '../lib/format'
import { BrandMark, PageHeader } from './ui'
import { Notice } from './controls'

// What a gym sees of its subscription to this software (part 95): the warning before the end date, the lock once the
// grace days are over, and the page a plan doesn't include. YDL shows the same three: "Your YDL subscription is
// expiring on … and will get auto-deactivated post expiry", the deactivated account, and "FEATURE LOCKED".

const day = (iso?: string | null) => (iso ? fmtDate(iso, 'd MMM yyyy') : '')

function Contact({ sub }: { sub: MySubscription }) {
  const p = sub.provider
  if (!p?.phone && !p?.email) return null
  return (
    <p className="m-0 text-[14px] text-muted">
      {p.name ?? 'Support'}: {p.phone && <a href={`tel:${p.phone.replace(/[^\d+]/g, '')}`}>{p.phone}</a>}
      {p.phone && p.email && ' or '}
      {p.email && <a href={`mailto:${p.email}`}>{p.email}</a>}
    </p>
  )
}

/** How to renew: the provider's UPI ID, bank details and note (the owner only; the database gives these to no one else). */
export function RenewHow({ sub }: { sub: MySubscription }) {
  const p = sub.provider
  if (!sub.owner) return <p className="m-0 text-[14px] text-muted">The gym owner can renew it from My Subscription.</p>
  return (
    <div className="flex flex-col gap-2 text-[14px]" data-renew>
      {p?.upi_id && <p className="m-0">UPI: <b className="select-all">{p.upi_id}</b></p>}
      {p?.bank_details && <p className="m-0 whitespace-pre-line">{p.bank_details}</p>}
      {p?.renew_note && <p className="m-0 whitespace-pre-line text-muted">{p.renew_note}</p>}
      {!p?.upi_id && !p?.bank_details && !p?.renew_note && <p className="m-0 text-muted">Contact {p?.name ?? 'us'} to renew.</p>}
      <Contact sub={sub} />
    </div>
  )
}

function LockCard({ title, children }: { title: string; children: ReactNode }) {
  const { signOut } = useAuth()
  return (
    <div className="mx-auto flex min-h-[70dvh] max-w-[520px] flex-col justify-center gap-5 px-5 py-10" data-gym-locked>
      <BrandMark size={34} />
      <div className="card flex flex-col gap-4 p-6">
        <h1 className="title m-0 text-[30px] leading-tight">{title}</h1>
        {children}
      </div>
      <button type="button" className="btn self-start" onClick={() => void signOut()}>Sign out</button>
    </div>
  )
}

/** The team's screen while the gym is locked (suspended, cancelled, or past its end date and grace days). */
export function GymLocked({ sub }: { sub: MySubscription }) {
  const why = sub.status === 'suspended' ? 'This gym’s account is paused.'
    : sub.status === 'cancelled' ? 'This gym’s account is closed.'
    : `The subscription ended on ${day(sub.ends_on)}${sub.grace_until ? ` and its grace days ran out on ${day(sub.grace_until)}` : ''}.`
  return (
    <LockCard title="Your gym’s app is locked">
      <p className="m-0 text-[15px]">{why} Your clients, plans and records are kept safe. Everything opens again as soon as it’s renewed.</p>
      <RenewHow sub={sub} />
    </LockCard>
  )
}

/** A client's app while their gym is locked, or the gym's plan has no client app. */
export function ClientAppPaused() {
  return (
    <LockCard title="Your gym’s app is paused">
      <p className="m-0 text-[15px]">Your gym hasn’t switched the app on right now. Your details and memberships are kept safe. Please speak to your gym.</p>
    </LockCard>
  )
}

/** The warning on top of every page: 15 days before the end date, and in the grace days after it. */
export function PlanBanner() {
  const { sub } = useSubscription()
  const { pathname } = useLocation()
  const [hidden, setHidden] = useState(() => { try { return sessionStorage.getItem('sf.planBannerHidden') === '1' } catch { return false } })
  if (!sub || sub.locked || hidden || pathname === '/subscription') return null
  const soon = (sub.status === 'active' || sub.status === 'trial') && sub.days_left != null && sub.days_left <= 15
  if (sub.status !== 'grace' && !soon) return null
  const text = sub.status === 'grace'
    ? `Your subscription ended on ${day(sub.ends_on)}. The app locks on ${day(sub.grace_until)} unless it’s renewed.`
    : sub.days_left === 0 ? `Your ${sub.status === 'trial' ? 'trial' : 'subscription'} ends today. Renew to keep using the app.`
    : `Your ${sub.status === 'trial' ? 'trial' : 'subscription'} ends on ${day(sub.ends_on)} (${sub.days_left} day${sub.days_left === 1 ? '' : 's'} left). Renew to keep using the app.`
  return (
    <div className="mx-4 mt-3 flex flex-wrap items-center gap-3 rounded-2xl border border-gold/60 bg-accent-tint p-4 text-[14px] lg:mx-8" role="status" data-plan-banner>
      <p className="m-0 min-w-0 flex-1">{text}</p>
      {sub.owner && <Link to="/subscription" className="btn btn-sm btn-gold no-underline">How to renew</Link>}
      <button type="button" className="btn btn-sm" onClick={() => { setHidden(true); try { sessionStorage.setItem('sf.planBannerHidden', '1') } catch { /* this visit only */ } }}>Hide</button>
    </div>
  )
}

/** A page whose module isn't in the gym's plan (YDL: "FEATURE LOCKED"). */
export function FeatureLocked({ title }: { title?: string }) {
  const { pathname } = useLocation()
  const me = useMe()
  const { sub } = useSubscription()
  const key = moduleForPath(pathname)
  return (
    <>
      <PageHeader title={title ?? 'Feature locked'} />
      <div className="flex flex-col gap-3 px-5 pt-5 lg:px-8" data-feature-locked={key ?? ''}>
        <Notice tone="warn">{moduleLabel(key ?? '')} isn’t in your gym’s plan{sub?.plan ? ` (${sub.plan})` : ''}.{' '}
          {me.role === 'owner' ? 'Contact us to add it.' : 'Ask the gym owner to add it.'}</Notice>
        {me.role === 'owner' && <Link to="/subscription" className="btn self-start no-underline">My Subscription</Link>}
      </div>
    </>
  )
}
