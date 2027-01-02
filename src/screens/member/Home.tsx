import { PartnerCard } from '../../components/PartnerCard'
import { CareCard } from './Care'
import { Suspense, lazy, useEffect, useState, type ReactNode } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { useMutation, useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { addDays, format, parseISO } from 'date-fns'
import { useMe } from '../../auth'
import { memberHome } from '../../db/care'
import { mapsLink, prettyPhone, requestCallback, telLink, useSite, whatsappLink } from '../../db/site'
import { fmtClock, fmtDay, fmtTime, studioToday } from '../../lib/dates'
import { myDetails, myTimes, mySession } from '../../db/access'
import { TimesPanel } from './Times'
import { CheckInSheet } from '../../components/CheckInSheet'
import { initials, isoWeekday, money, moneyIn } from '../../lib/format'
import { useAppTier, useHealthCheck } from '../../db/healthCheck'
import { BrandMark, Icon, Loading, Sheet } from '../../components/ui'
import { Notice } from '../../components/controls'
import { SalePlans } from './Plans'
import { LangToggle } from '../../site/chrome'
import { useStudio } from '../../db/studio'
import { useTheme } from '../../theme'
import { useClientLook } from '../../looks/look'
import type { Batch, SubscriptionOverview } from '../../db/types'
import { HomeExtras } from './AppPages'
import { useSwitches } from '../../lib/switches'
import { ChallengeCard } from '../../components/ChallengeCard'
import { TodayRings } from './TodayRings'
import { NotificationBell } from './Notifications'
import { myProgram } from '../../db/programsApi'
import { PushPrompt } from '../../components/PushCard'

// The home in Dawn and Night (src/looks): the client's print, the one thing to do now, and their week.
const SpotHome = lazy(() => import('./SpotHome'))
const TrafficCard = lazy(() => import('./Account').then((m) => ({ default: m.TrafficCard })))
const TodayCard = lazy(() => import('./Health').then((m) => ({ default: m.TodayCard })))
const ProgramHomeCard = lazy(() => import('./Program').then((m) => ({ default: m.ProgramHomeCard })))
// Clients who train online (part 90): their online coaching instead of the studio's cycle, session and start time.
const OnlineHomeCard = lazy(() => import('./Online').then((m) => ({ default: m.OnlineHomeCard })))
const StudioChoiceCard = lazy(() => import('./Online').then((m) => ({ default: m.StudioChoiceCard })))

/** The coach program's card (part 74), only for clients with one: the program's screens load only then. */
export function ProgramSlot({ popups = true }: { popups?: boolean }) {
  const q = useQuery({ queryKey: ['my-program'], queryFn: myProgram, staleTime: 30_000 })
  if (!q.data || q.data.status === 'ended') return null
  return <Suspense fallback={null}><ProgramHomeCard popups={popups} /></Suspense>
}

// Member home in the member's own look (Settings › Look):
//   A · Noir and gold   ring of sessions, serif headings
//   B · Club sport      "Ready, Ananya?", stripes, big session time, red renewal card
//   C · Clinic light    good-morning greeting, progress bar with facts, date tile
// Same facts in each: this cycle, the next session, renewal when it is near.
type T = (k: string, o?: Record<string, unknown>) => string

interface Next { date: string; today: boolean; time: string; batch: Batch }
/** The next time this member's batch meets (today if it hasn't started yet). */
function nextSession(batches: Batch[]): Next | null {
  const today = studioToday()
  const now = format(new Date(), 'HH:mm')
  let best: Next | null = null
  for (const b of batches) {
    for (let i = 0; i < 8; i++) {
      const d = format(addDays(parseISO(today), i), 'yyyy-MM-dd')
      if (!b.days.includes(isoWeekday(d)) || (i === 0 && b.start_time.slice(0, 5) < now)) continue
      if (!best || d < best.date || (d === best.date && b.start_time < best.batch.start_time)) best = { date: d, today: i === 0, time: b.start_time, batch: b }
      break
    }
  }
  return best
}

function useHomeData() {
  const me = useMe()
  const q = useQuery({ queryKey: ['memberHome', me.memberId], queryFn: () => memberHome(me.memberId!) })
  return q
}

export default function MemberHome() {
  const me = useMe()
  const { t } = useTranslation()
  const { theme, clientLook } = useTheme()
  const spot = useClientLook(clientLook) !== 'classic'
  const { data: d, error } = useHomeData()
  const sw = useSwitches()
  const [qr, setQr] = useState(false)
  const tier = useAppTier()
  const online = tier.data?.mode === 'online'
  if (error) return <div className="p-8 text-red">{(error as Error).message}</div>
  // In Dawn and Night the page comes in one go: nothing below appears first and then jumps down.
  if (!d || (spot && tier.isLoading)) return <Loading />
  const c = d.subscriptions.find((s) => s.state === 'active' || s.state === 'frozen') ?? d.subscriptions[0]
  const first = me.name.split(' ')[0]
  const next = nextSession(d.batches)
  const look = theme === 'club' ? 'club' : theme === 'clinic' ? 'clinic' : 'noir'
  const pt = d.subscriptions.some((x) => x.kind === 'pt' && (x.state === 'active' || x.state === 'frozen'))
  // The switches (part 83): the QR check-in, the minimal home, live traffic, the start-time card, recipes, a banner.
  const props = { c, first, next, t: t as T, onCheckIn: sw.app('is_QR_Tab_Allowed') ? () => setQr(true) : undefined }
  const minimal = sw.app('show_other_home_page', false)
  const banner = sw.appText('custom_screen_banner')
  const page = (
    <div className="pb-6 lg:mx-auto lg:max-w-[720px] lg:pt-4">
      <header className="flex items-center justify-between gap-3 px-5 pt-6 lg:hidden">
        <BrandMark logo={look === 'clinic'} />
        <div className="flex items-center gap-2.5">
          <NotificationBell />
          <div className="hidden min-[380px]:block"><LangToggle /></div>
          <span className="me-avatar" aria-hidden="true">{initials(me.name)}</span>
        </div>
      </header>
      {sw.app('is_signup_on_boarding_flow') && <SetupCard online={online} />}
      <PushPrompt className="px-5 pt-3" />
      <PartnerCard className="px-5 pt-3" />
      <CareCard className="px-5 pt-3" />
      {banner && <div className="px-5 pt-3"><img src={banner} alt="" className="block max-h-[220px] w-full rounded-2xl object-cover" data-home-banner /></div>}
      {spot && <>
        <SpotHome memberId={me.memberId!} first={first} c={c} next={next} gym={!online && !tier.data?.app_only} onCheckIn={props.onCheckIn} />
        {online ? <OnlineHomeCard /> : showRenew(c) && <SpotRenew c={c!} />}
      </>}
      {tier.isLoading || spot ? null : online ? <>
        <h1 className="title m-0 px-5 pt-5 text-[30px]" data-online-hi>{t('member.hi', { name: first })}</h1>
        <Suspense fallback={null}><OnlineHomeCard /></Suspense>
      </> : look === 'club' ? <ClubHome {...props} /> : look === 'clinic' ? <ClinicHome {...props} /> : <NoirHome {...props} />}
      <div className="px-5 pt-3 empty:hidden"><ProgramSlot /></div>
      {!c && tier.data?.app_only && <AppWelcome />}
      {c && !minimal && <TodayRings />}
      {c && !minimal && !online && sw.traffic && (
        <div className="px-5 pt-3"><Link to="/app/traffic" className="block text-ink no-underline"><Suspense fallback={null}><TrafficCard compact /></Suspense></Link></div>
      )}
      {!online && <SessionCard />}
      {c && !minimal && !online && sw.app('is_show_batchInfo') && <TimeCard />}
      {!minimal && <div className="px-5 pt-3"><Suspense fallback={null}><TodayCard /></Suspense></div>}
      {!minimal && sw.app('allow_recipe') && sw.app('allow_recipes') && sw.diet && (
        <div className="px-5 pt-3"><Link to="/app/recipes" className="card flex items-center gap-3 p-4 text-ink no-underline" data-home-recipes>
          <Icon name="plate" size={22} /><span className="flex-1"><b className="block text-[15px]">{t('recipes.title')}</b><span className="text-[13px] text-muted">{t('sw.recipesHome')}</span></span><Icon name="chevronRight" size={16} /></Link></div>
      )}
      {!tier.data?.app_only && !tier.isLoading && <div className="px-5 pt-3"><ChallengeCard /></div>}
      <HomeExtras paid={!!c} pt={pt} appOnly={!!tier.data?.app_only || online} />
      {!c && !tier.data?.app_only && !online && !tier.isLoading && <Welcome memberId={me.memberId!} />}
      {online && <Suspense fallback={null}><StudioChoiceCard className="px-5 pt-3" /></Suspense>}
      <Sheet open={qr} onClose={() => setQr(false)} title={t('member.checkIn')}>{qr && <CheckInSheet onDone={() => setQr(false)} />}</Sheet>
    </div>
  )
  return spot ? <Suspense fallback={<Loading />}>{page}</Suspense> : page
}

interface LookProps { c: SubscriptionOverview | undefined; first: string; next: Next | null; t: T; onCheckIn?: () => void }

const daysText = (c: SubscriptionOverview, t: T) =>
  c.days_left > 0 ? t('member.daysLeft', { count: c.days_left }) : c.days_left === 0 ? t('member.endsToday') : t('member.ended')
const whenLabel = (n: Next, t: T) => (n.today ? t('member.today') : format(parseISO(n.date), 'EEE d MMM'))

/** Renew from the app: the front desk gets a follow-up to take the payment. */
function useRenew(c: SubscriptionOverview | undefined) {
  const me = useMe()
  const { t } = useTranslation()
  const { data: site } = useSite()
  const [msg, setMsg] = useState<string | null>(null)
  const m = useMutation({
    mutationFn: () => requestCallback(me.memberId!, 'plan', c?.plan_name),
    onSuccess: (r) => setMsg(r === 'already' ? t('app.already') : t('member.renewSent', { plan: c?.plan_name })),
    onError: (e: Error) => setMsg(e.message),
  })
  const price = site?.plans.find((p) => p.id === c?.plan_id)?.total_price ?? c?.total_amount ?? null
  return { renew: () => m.mutate(), busy: m.isPending, msg, price }
}

/** The renewal in Dawn and Night, in the last week: the exact day and price, then the choice. */
function SpotRenew({ c }: { c: SubscriptionOverview }) {
  const { t } = useTranslation()
  const r = useRenew(c)
  return (
    <section aria-labelledby="s-renew-h" className="px-5 pt-3">
      <div className="flex flex-col gap-3 rounded-[26px] border border-accent-line bg-accent-tint p-5">
        <h2 id="s-renew-h" className="title text-[24px]">{t('member.cycleEndsOn', { date: fmtDay(c.end_date, 'EEE d MMM') })}</h2>
        <p className="m-0 text-[15px] text-ink-soft">{t('member.renewPlain', { plan: c.plan_name })}</p>
        <div className="flex items-center justify-between gap-3.5">
          {r.price !== null && <span className="font-display text-[28px] font-semibold">{money(r.price)}</span>}
          <button type="button" className="btn-gold flex-1" disabled={r.busy} onClick={r.renew}>{t('member.renew')}</button>
        </div>
        {r.msg && <p className="m-0 text-[14px] font-semibold">{r.msg}</p>}
      </div>
    </section>
  )
}

const showRenew = (c: SubscriptionOverview | undefined) => !!c && c.days_left <= 7

// Look A · Noir and gold --------------------------------------------------------------------------------------
function NoirHome({ c, first, next, t, onCheckIn }: LookProps) {
  const total = c?.sessions_total ?? 0
  const pct = c && total ? Math.min(c.sessions_used / total, 1) : 0
  const circ = 2 * Math.PI * 50
  const r = useRenew(c)
  return (
    <>
      <h1 className="title px-5 pt-5 text-[42px]">{c ? t('member.hi', { name: first }) : t('app.welcome', { name: first })}</h1>
      {c && (
        <section aria-label={t('member.thisCycle')} className="px-5 pt-4">
          <div className="card flex items-center gap-5 p-5">
            <div className="relative h-[116px] w-[116px] flex-none">
              <svg width="116" height="116" viewBox="0 0 116 116" aria-hidden="true">
                <circle cx="58" cy="58" r="50" fill="none" stroke="var(--color-line)" strokeWidth="8" />
                <circle cx="58" cy="58" r="50" fill="none" stroke="var(--color-gold)" strokeWidth="8" strokeLinecap="round" strokeDasharray={`${circ * pct} ${circ}`} transform="rotate(-90 58 58)" />
              </svg>
              <div className="absolute inset-0 flex flex-col items-center justify-center">
                <span className="font-display text-[34px] leading-none">{total ? c.sessions_used : Math.max(c.days_left, 0)}</span>
                <span className="text-[12px] text-muted">{total ? t('member.of', { total }) : t('member.daysLeftLabel')}</span>
              </div>
            </div>
            <div className="flex flex-col gap-2">
              <p className="eyebrow">{t('member.thisCycle')}</p>
              <div className="text-[18px] leading-snug font-bold">{daysText(c, t)}</div>
              <div className="text-[13px] leading-snug text-muted">{t('member.summary', { plan: c.plan_name, date: fmtDay(c.end_date, 'EEE d MMM') })}</div>
            </div>
          </div>
        </section>
      )}
      {c && (
        <section aria-labelledby="next-h" className="px-5 pt-3">
          <div className="card flex flex-col gap-3.5 p-5">
            <h2 id="next-h" className="eyebrow">{t('member.nextSession')}</h2>
            {next ? (
              <>
                <div className="flex items-baseline justify-between gap-3">
                  <span className="font-display text-[30px] leading-tight">{whenLabel(next, t)}, {fmtClock(next.time).replace(/ (AM|PM)$/, '')}</span>
                  <span className="text-[14px] text-muted">{fmtClock(next.time).slice(-2)}</span>
                </div>
                <div className="text-[14px] text-muted">{next.batch.name}</div>
                {onCheckIn && <button type="button" className="btn-gold" onClick={onCheckIn}><Icon name="qr" size={18} stroke={1.7} />{t('member.checkIn')}</button>}
              </>
            ) : <div className="text-[14px] text-muted">{t('member.noSlot')}</div>}
          </div>
        </section>
      )}
      {showRenew(c) && (
        <section aria-labelledby="renew-h" className="px-5 pt-3">
          <div className="flex flex-col gap-3 rounded-[20px] border border-gold/50 bg-accent-tint p-5">
            <h2 id="renew-h" className="title text-[24px]">{t('member.momentum')}</h2>
            <p className="m-0 text-[14px] leading-normal text-ink-soft">{t('member.renewKeep', { date: fmtDay(c!.end_date, 'EEE d MMM'), plan: c!.plan_name })}</p>
            <div className="flex items-center gap-3">
              {r.price !== null && <span className="font-display text-[28px]">{money(r.price)}</span>}
              <button type="button" className="btn-gold flex-1" disabled={r.busy} onClick={r.renew}>{t('member.renew')}</button>
            </div>
            {r.msg && <p className="m-0 text-[13px] font-semibold text-gold-light">{r.msg}</p>}
          </div>
        </section>
      )}
    </>
  )
}

// Look B · Club sport -----------------------------------------------------------------------------------------
function ClubHome({ c, first, next, t, onCheckIn }: LookProps) {
  const total = c?.sessions_total ?? 0
  const r = useRenew(c)
  return (
    <>
      <section aria-label={t('member.greeting')} className="relative flex flex-col gap-2 px-5 pt-6">
        <div aria-hidden="true" className="stripes absolute top-[30px] right-[30px]"><span /><span /><span /></div>
        <p className="eyebrow relative">{c ? c.plan_name : 'Shaan Fitness'}</p>
        <h1 className="headline relative max-w-[78%] text-[56px]">{c ? t('member.ready', { name: first }) : t('app.welcome', { name: first })}</h1>
      </section>
      {c && (
        <section aria-label={t('member.thisCycle')} className="px-5 pt-4">
          <div className="card flex flex-col gap-3 p-5">
            <div className="flex items-center justify-between">
              <h2 className="eyebrow">{t('member.thisCycle')}</h2>
              <span className="font-display text-[22px] leading-none font-bold">{total ? `${c.sessions_used}/${total}` : daysText(c, t)}</span>
            </div>
            {total > 0 && total <= 36 ? (
              <div aria-hidden="true" className="grid gap-1.5" style={{ gridTemplateColumns: `repeat(${Math.min(total, 12)}, minmax(0, 1fr))` }}>
                {Array.from({ length: total }, (_, i) => (
                  <span key={i} className={`h-[18px] rounded-[3px] ${i < c.sessions_used ? 'bg-gold' : 'border border-line bg-surface-3'}`} />
                ))}
              </div>
            ) : (
              <div className="bar" aria-hidden="true"><span style={{ width: `${total ? Math.min(c.sessions_used / total, 1) * 100 : 50}%` }} /></div>
            )}
            <div className="text-[13px] text-muted">{t('member.summary', { plan: c.plan_name, date: fmtDay(c.end_date, 'EEE d MMM') })}</div>
          </div>
        </section>
      )}
      {c && (
        <section aria-labelledby="b-next-h" className="px-5 pt-3">
          <div className="card flex flex-col gap-3.5 p-5">
            <div className="flex items-center justify-between">
              <h2 id="b-next-h" className="eyebrow">{t('member.nextSession')}</h2>
              {next && <span className="inline-flex h-6 items-center rounded-[6px] bg-gold px-2.5 text-[11px] font-bold tracking-[.1em] text-on-gold uppercase">{whenLabel(next, t)}</span>}
            </div>
            {next ? (
              <>
                <div className="flex items-end gap-3">
                  <span className="font-display text-[clamp(50px,17vw,68px)] leading-[.82] font-extrabold whitespace-nowrap">{fmtClock(next.time).replace(/ (AM|PM)$/, '')}</span>
                  <span className="flex min-w-0 flex-col gap-0.5 pb-0.5">
                    <span className="font-display text-[22px] font-bold">{fmtClock(next.time).slice(-2)}</span>
                    <span className="text-[14px] text-muted">{next.batch.name}</span>
                  </span>
                </div>
                {onCheckIn && <button type="button" className="btn-gold" onClick={onCheckIn}><Icon name="qr" size={18} stroke={1.8} />{t('member.checkInShort')}</button>}
              </>
            ) : <div className="text-[14px] text-muted">{t('member.noSlot')}</div>}
          </div>
        </section>
      )}
      {showRenew(c) && (
        <section aria-labelledby="b-renew-h" className="px-5 pt-3">
          <div className="relative flex flex-col gap-3 overflow-hidden rounded-[14px] bg-gold px-5 py-[22px] text-on-gold">
            <div aria-hidden="true" className="absolute -top-[30px] -right-10 h-[260px] w-[140px] skew-x-[-20deg] bg-[rgba(10,16,32,.2)]" />
            <h2 id="b-renew-h" className="headline relative text-[36px]">{t('member.momentum')}</h2>
            <p className="relative m-0 text-[15px] leading-normal">{t('member.renewKeep', { date: fmtDay(c!.end_date, 'EEE d MMM'), plan: c!.plan_name })}</p>
            <div className="relative flex items-center justify-between gap-3.5">
              {r.price !== null && <span className="font-display text-[38px] font-extrabold">{money(r.price)}</span>}
              <button type="button" disabled={r.busy} onClick={r.renew}
                className="inline-flex min-h-[50px] flex-1 cursor-pointer items-center justify-center rounded-[10px] border-0 bg-white text-[14px] font-bold tracking-[.06em] text-[#0A1020] uppercase">{t('member.renew')}</button>
            </div>
            {r.msg && <p className="relative m-0 text-[14px] font-semibold">{r.msg}</p>}
          </div>
        </section>
      )}
    </>
  )
}

// Look C · Clinic light ---------------------------------------------------------------------------------------
function ClinicHome({ c, first, next, t, onCheckIn }: LookProps) {
  const total = c?.sessions_total ?? 0
  const r = useRenew(c)
  const hour = new Date().getHours()
  const greet = hour < 12 ? 'member.goodMorning' : hour < 17 ? 'member.goodAfternoon' : 'member.goodEvening'
  const fact = (label: string, value: ReactNode, first?: boolean) => (
    <div className={`flex flex-col gap-1 px-3 ${first ? '' : 'border-l border-line'}`}><small className="text-[12px] font-semibold text-muted">{label}</small><span className="text-[16px] font-semibold">{value}</span></div>
  )
  return (
    <>
      <section aria-label={t('member.greeting')} className="flex flex-col gap-1.5 px-5 pt-6">
        <span className="text-[15px] font-semibold text-muted">{format(new Date(), 'EEEE, d MMMM')}</span>
        <h1 className="headline text-[32px]">{c ? t(greet, { name: first }) : t('app.welcome', { name: first })}</h1>
      </section>
      {c && (
        <section aria-label={t('member.thisCycle')} className="px-5 pt-5">
          <div className="card flex flex-col gap-3.5 p-5">
            <div className="flex items-center justify-between gap-3">
              <span className="text-[14px] font-semibold text-muted">{t('member.thisCycle')}</span>
              <span className="inline-flex h-7 items-center rounded-full bg-accent-tint px-3 text-[13px] font-semibold text-gold">{c.plan_name}</span>
            </div>
            <div className="flex items-baseline gap-2">
              <span className="font-display text-[56px] leading-none font-bold">{total ? c.sessions_used : Math.max(c.days_left, 0)}</span>
              <span className="text-[17px] text-muted">{total ? t('member.sessionsDone', { total }) : t('member.daysLeftLabel')}</span>
            </div>
            <div aria-hidden="true" className="h-2.5 overflow-hidden rounded-full bg-line">
              <div className="h-full rounded-full bg-gold" style={{ width: `${total ? Math.min(c.sessions_used / total, 1) * 100 : 100}%` }} />
            </div>
            <div className="-mx-3 mt-1 grid grid-cols-3">
              {fact(t('member.cycleEnds'), fmtDay(c.end_date, 'EEE d MMM'), true)}
              {fact(t('member.sessionsLeft'), total ? Math.max(total - c.sessions_used, 0) : '—')}
              {fact(t('member.daysLeftLabel'), Math.max(c.days_left, 0))}
            </div>
          </div>
        </section>
      )}
      {c && (
        <section aria-labelledby="c-next-h" className="px-5 pt-3">
          <div className="card flex flex-col gap-4 p-5">
            {next ? (
              <>
                <div className="flex items-center gap-3.5">
                  <div className="flex h-[68px] w-16 flex-none flex-col items-center justify-center gap-0.5 rounded-2xl bg-accent-tint">
                    <span className="text-[12px] font-bold tracking-[.08em] text-gold uppercase">{format(parseISO(next.date), 'EEE')}</span>
                    <span className="font-display text-[28px] leading-none font-bold">{format(parseISO(next.date), 'd')}</span>
                  </div>
                  <div className="flex flex-col gap-1">
                    <h2 id="c-next-h" className="font-display m-0 text-[20px] font-semibold">{whenLabel(next, t)}, {fmtClock(next.time)}</h2>
                    <span className="text-[15px] text-muted">{next.batch.name}</span>
                  </div>
                </div>
                {onCheckIn && <button type="button" className="btn-gold" onClick={onCheckIn}><Icon name="qr" size={18} stroke={1.8} />{t('member.checkIn')}</button>}
              </>
            ) : <><h2 id="c-next-h" className="eyebrow">{t('member.nextSession')}</h2><div className="text-[14px] text-muted">{t('member.noSlot')}</div></>}
          </div>
        </section>
      )}
      {showRenew(c) && (
        <section aria-labelledby="c-renew-h" className="px-5 pt-3">
          <div className="flex flex-col gap-3 rounded-[20px] bg-accent-tint px-5 py-[22px]">
            <span className="text-[13px] font-bold text-gold">{t('member.renewal')}</span>
            <h2 id="c-renew-h" className="font-display m-0 text-[22px] leading-tight font-semibold">{t('member.cycleEndsOn', { date: fmtDay(c!.end_date, 'EEE d MMM') })}</h2>
            <p className="m-0 text-[15px] leading-normal text-muted">{t('member.renewPlain', { plan: c!.plan_name })}</p>
            <div className="flex items-center justify-between gap-3.5">
              {r.price !== null && <span className="font-display text-[28px] font-bold">{money(r.price)}</span>}
              <button type="button" className="btn-gold flex-1" disabled={r.busy} onClick={r.renew}>{t('member.renew')}</button>
            </div>
            {r.msg && <p className="m-0 text-[14px] font-semibold text-gold">{r.msg}</p>}
          </div>
        </section>
      )}
    </>
  )
}

// While checked in: when the session ends, and how long is left (a reminder comes on WhatsApp too).
function SessionCard() {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['my-session'], queryFn: mySession, refetchInterval: 60_000, retry: false })
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => { const x = window.setInterval(() => setNow(Date.now()), 20_000); return () => window.clearInterval(x) }, [])
  const s = q.data
  if (!s) return null
  const left = Math.ceil((new Date(s.ends_at).getTime() - now) / 60000)
  const soon = left <= s.remind_minutes
  return (
    <div className="px-5 pt-3">
      <div className={`card flex items-center justify-between gap-3 p-4 ${soon ? 'border-amber/60' : ''}`} role="status" data-session>
        <div className="min-w-0">
          <div className="text-[13px] font-semibold text-muted">{t('door.inGym')} · {t('door.checkedAt', { time: fmtTime(s.checked_in_at) })}</div>
          <div className="text-[16px] font-bold">{left > 0 ? t('door.session', { time: fmtTime(s.ends_at) }) : t('door.ended')}</div>
        </div>
        {left > 0 && <span className={`chip ${soon ? 'chip-amber' : 'chip-green'}`}>{t('door.left', { n: left })}</span>}
      </div>
    </div>
  )
}

// The client's start time, and moving to another one that cost the same when they bought their plan (the door QR and
// the reminders follow it). Opens by itself from the door's "Change my start time" (/app?times=1).
function TimeCard() {
  const { t } = useTranslation()
  const [params, setParams] = useSearchParams()
  const q = useQuery({ queryKey: ['my-times'], queryFn: myTimes, retry: false })
  const [open, setOpen] = useState(() => params.get('times') === '1')
  const close = () => {
    setOpen(false)
    if (params.get('times')) { const next = new URLSearchParams(params); next.delete('times'); setParams(next, { replace: true }) }
  }
  const d = q.data
  if (!d) return null
  const others = d.options.filter((o) => !o.current)
  return (
    <div className="px-5 pt-3">
      <div className="card flex items-center justify-between gap-3 p-4" data-times>
        <div className="min-w-0">
          <div className="text-[13px] font-semibold text-muted">{t('times.title')}</div>
          <div className="text-[16px] font-bold">{fmtClock(d.start)} <span className="text-[14px] font-normal text-muted">· {t('times.until', { date: fmtDay(d.ends, 'd MMM') })}</span></div>
        </div>
        {others.length > 0 && <button type="button" className="btn btn-sm" onClick={() => setOpen(true)}>{t('times.change')}</button>}
      </div>
      <Sheet open={open} onClose={close} title={t('times.sheet')}>
        <TimesPanel d={d} />
      </Sheet>
    </div>
  )
}

// Someone without a current plan (new from the website, or a past member): ask for a trial or a
// call, pick a plan, or reach the studio. Each request lands as a follow-up for the front desk.
/** An app member (signed up from anywhere, no gym plan): their free workouts, and App Premium at their price. */
function AppWelcome() {
  const { t } = useTranslation()
  const tier = useAppTier()
  const p = tier.data?.premium
  const month = p?.terms.find((x) => x.code === '1m') ?? p?.terms[0]
  const premium = tier.data?.tier === 'premium' || tier.data?.tier === 'coaching'
  return (
    <section className="flex flex-col gap-3 px-5 pt-4" aria-labelledby="wa-h" data-app-welcome>
      <ChallengeCard />
      <div className="card flex flex-col gap-3 p-5">
        <h2 id="wa-h" className="m-0 text-[18px] font-bold">{t('wa.homeTitle')}</h2>
        <p className="m-0 text-[14px] text-ink-soft">{t('wa.homeSub')}</p>
        <div className="grid gap-2 sm:grid-cols-3">
          <Link to="/app/train" className="btn-gold no-underline"><Icon name="bolt" size={17} />{t('wa.trainNow')}</Link>
          <Link to="/app/plan" className="btn no-underline"><Icon name="dumbbell" size={17} />{t('wa.myPlan')}</Link>
          <Link to="/app/library" className="btn no-underline"><Icon name="list" size={17} />{t('wa.library')}</Link>
        </div>
      </div>
      {!premium && p?.enabled && month && (
        <Link to="/app/upgrade" className="card flex items-center gap-4 border-accent-line p-5 text-ink no-underline" data-app-premium-card>
          <span className="flex h-12 w-12 flex-none items-center justify-center rounded-2xl bg-accent-tint text-gold" aria-hidden="true"><Icon name="sparkle" size={22} /></span>
          <span className="min-w-0 flex-1">
            <span className="block text-[16px] font-bold">{t('wa.homePremium', { price: moneyIn(month.price, p.currency) })}</span>
            <span className="block text-[13px] text-muted">{t('wa.homePremiumSub')}</span>
          </span>
          <Icon name="chevronRight" size={18} className="text-faint" />
        </Link>
      )}
    </section>
  )
}

function Welcome({ memberId }: { memberId: string }) {
  const { t } = useTranslation()
  const { data: site } = useSite()
  const { data: studio } = useStudio()
  const app = ((studio?.settings as unknown as { app?: Record<string, unknown> })?.app ?? {})
  const [msg, setMsg] = useState<{ tone: 'success' | 'error'; text: string } | null>(null)
  const ask = useMutation({
    mutationFn: (v: { what: 'trial' | 'callback' | 'plan'; plan?: string }) => requestCallback(memberId, v.what, v.plan),
    onSuccess: (res, v) => setMsg({ tone: 'success', text: res === 'already' ? t('app.already')
      : v.what === 'trial' ? t('app.sentTrial') : v.what === 'plan' ? t('app.sentPlan', { plan: v.plan }) : t('app.sentCall') }),
    onError: (e: Error) => setMsg({ tone: 'error', text: e.message }),
  })
  const s = site?.studio
  const phone = s?.mobile
  return (
    <>
      <section className="px-5 pt-4" aria-label={t('app.talk')}>
        <div className="card flex flex-col gap-4 p-5">
          <p className="m-0 text-[15px] leading-relaxed text-ink-soft">{t('app.ready')}</p>
          <div className="grid gap-2.5 sm:grid-cols-2">
            <button type="button" className="btn-gold" disabled={ask.isPending} onClick={() => ask.mutate({ what: 'trial' })}>{t('app.bookTrial')}</button>
            <button type="button" className="btn" disabled={ask.isPending} onClick={() => ask.mutate({ what: 'callback' })}><Icon name="phone" size={18} />{t('app.callMe')}</button>
          </div>
          {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        </div>
      </section>
      {app.show_membership_plans !== false && (
        <section aria-labelledby="plans-h" className="flex flex-col gap-3 px-5 pt-6">
          <h2 id="plans-h" className="eyebrow">{t('app.plans')}</h2>
          <SalePlans busy={ask.isPending} hidePrice={app.show_membership_plans_prices === false} onWant={(plan) => ask.mutate({ what: 'plan', plan })} />
        </section>
      )}
      {s && phone && (
        <section aria-labelledby="talk-h" className="flex flex-col gap-3 px-5 pt-6">
          <h2 id="talk-h" className="eyebrow">{t('app.talk')}</h2>
          <div className="card flex flex-wrap gap-2.5 p-4">
            <a href={telLink(phone) ?? undefined} className="btn"><Icon name="phone" size={18} />{prettyPhone(phone)}</a>
            <a href={whatsappLink(site.website.whatsapp || phone) ?? undefined} target="_blank" rel="noreferrer" className="btn"><Icon name="whatsapp" size={18} />WhatsApp</a>
            <a href={mapsLink(s, site.website)} target="_blank" rel="noreferrer" className="btn">{t('site.directions')}</a>
          </div>
        </section>
      )}
    </>
  )
}

// What's still to fill, on one card (the app no longer stops clients for these when they sign in): the details for the
// door and the health check for their plans. Gone once both are done.
function SetupCard({ online = false }: { online?: boolean }) {
  const { t } = useTranslation()
  const det = useQuery({ queryKey: ['my-details'], queryFn: myDetails, staleTime: 5 * 60_000, retry: false })
  const hc = useHealthCheck()
  const needDetails = !!det.data?.has_plan && (det.data?.missing.length ?? 0) > 0
  const needCheck = !!hc.data && !hc.data.checked_at
  if (!needDetails && !needCheck) return null
  const afterDetails = needCheck ? '/app/health-check?next=%2Fapp' : '/app'
  const rows = [
    needDetails && { key: 'details', to: `/app/details?next=${encodeURIComponent(afterDetails)}`, icon: 'person', title: t('details.setupDetails'), hint: online ? t('details.setupDetailsOnline') : t('details.setupDetailsH'), cta: t('details.setupAdd') },
    needCheck && { key: 'health', to: '/app/health-check?next=%2Fapp', icon: 'heart', title: t('details.setupHc'), hint: t('details.setupHcH'), cta: t('details.setupGo') },
  ].filter(Boolean) as { key: string; to: string; icon: string; title: string; hint: string; cta: string }[]
  return (
    <section className="mx-5 mt-4 rounded-2xl border border-gold/50 bg-surface p-4" aria-labelledby="setup-h" data-setup-card>
      <h2 id="setup-h" className="m-0 text-[16px] font-bold">{t('details.setupTitle')}</h2>
      <p className="m-0 mt-1 text-[13px] text-muted">{t('details.setupSub')}</p>
      <ul className="m-0 mt-3 flex list-none flex-col gap-2 p-0">
        {rows.map((r) => (
          <li key={r.key}>
            <Link to={r.to} className="flex items-center gap-3 rounded-xl bg-surface-2 p-3 text-ink no-underline" data-setup={r.key}>
              <span className="grid h-10 w-10 flex-none place-items-center rounded-xl bg-gold/15 text-gold"><Icon name={r.icon} size={18} /></span>
              <span className="min-w-0 flex-1"><strong className="block text-[14px]">{r.title}</strong><span className="block text-[12px] text-muted">{r.hint}</span></span>
              <span className="btn-gold btn-sm flex-none">{r.cta}</span>
            </Link>
          </li>
        ))}
      </ul>
    </section>
  )
}
