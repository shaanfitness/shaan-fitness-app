import { useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { Link } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import { requestCallback } from '../../db/site'
import { failKind, payWithRazorpay } from '../../db/booking'
import { premiumConfirm, premiumStart, useAppTier, useHealthCheck, type CoachingProgram, type PremiumTerm } from '../../db/healthCheck'
import { recommend, TIER_RANK, type Tier } from '../../lib/health'
import { fmtDay } from '../../lib/dates'
import { money, moneyIn } from '../../lib/format'
import { shareLink } from '../../components/BookingLinks'
import { Notice } from '../../components/controls'
import { Icon, Loading } from '../../components/ui'
import { TierBadge } from '../../components/Tier'
import { haptic } from '../../lib/haptics'
import { MemberPage } from './Health'
import { useSwitches } from '../../lib/switches'

// Member app › Your app level (parts 51–52). Coaching at the top: a coach plans the workouts and diet around the client
// (the studio's coaching plans, 4 and 12 weeks, booked online). App Premium below: not a coach, but the app itself plans
// more precisely around their body, health check and goals; bought here with Razorpay, or given by the desk. Basic (free)
// below. What their health check recommends is marked.

const TIERS: Tier[] = ['coaching', 'premium', 'basic']
const FEATURES: Record<Tier, string[]> = {
  coaching: ['c1', 'c2', 'c3', 'c4', 'c5'],
  premium: ['p6', 'p0', 'p1', 'p2', 'p3', 'p4', 'p5'],
  basic: ['b1', 'b2', 'b3', 'b4'],
}

export default function UpgradePage() {
  const { t } = useTranslation()
  const me = useMe()
  const qc = useQueryClient()
  const tier = useAppTier()
  const hc = useHealthCheck()
  const online = useSwitches().app('is_online_training', false)
  const [msg, setMsg] = useState<{ tone: 'success' | 'error'; text: string } | null>(null)
  const ask = useMutation({
    mutationFn: (plan: string) => requestCallback(me.memberId!, 'plan', plan),
    onSuccess: (r, plan) => setMsg({ tone: 'success', text: r === 'already' ? t('app.already') : t('app.sentPlan', { plan }) }),
    onError: (e: Error) => setMsg({ tone: 'error', text: e.message }),
  })
  const buy = useMutation({
    mutationFn: async (term: PremiumTerm) => {
      const p = await premiumStart(term.code)
      if (p.mode === 'unavailable') throw new Error(p.message)
      let failed: string | null = null
      // A bank that stops the payment gets a calm explanation, not its raw message (part 53).
      const paid = await payWithRazorpay({ ...p, hold_until: '' }, { color: '#C9A227', onFail: (m, e) => { failed = failKind(e) === 'bank' ? t('prem.bankStopped') : m } })
      if (!paid) throw new Error(failed ?? t('prem.cancelled'))
      return premiumConfirm({ token: p.token, order_id: paid.razorpay_order_id, payment_id: paid.razorpay_payment_id, signature: paid.razorpay_signature })
    },
    onSuccess: async (r) => {
      haptic('success')
      setMsg({ tone: 'success', text: t('prem.paid', { date: fmtDay(r.until) }) })
      await qc.invalidateQueries({ queryKey: ['app-tier'] })
    },
    onError: (e: Error) => setMsg({ tone: 'error', text: e.message }),
  })
  if (tier.isLoading || hc.isLoading) return <MemberPage title={t('up.title')}><Loading /></MemberPage>
  const d = tier.data
  const now = d?.tier ?? 'basic'
  const cur = d?.premium.currency ?? 'INR'
  const appOnly = !!d?.app_only
  const rec = recommend(hc.data?.risk ?? null)
  const busy = ask.isPending || buy.isPending
  return (
    <MemberPage title={t('up.title')}>
      <div className="flex flex-col gap-4" data-upgrade>
        <p className="m-0 flex flex-wrap items-center gap-2 text-[14px]">{t('up.yourLevel')} <TierBadge tier={now} />
          {d?.premium_until && now === 'premium' && <span className="text-[13px] text-muted" data-premium-until>{t('prem.until', { date: fmtDay(d.premium_until) })}</span>}</p>
        {hc.data?.risk && rec !== 'basic' && TIER_RANK[now] < TIER_RANK[rec] && <Notice tone="warn">{t(`up.recNote.${rec}`)}</Notice>}
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        {TIERS.map((k) => {
          const mine = k === now, recd = k === rec && TIER_RANK[now] < TIER_RANK[rec]
          const higher = TIER_RANK[now] < TIER_RANK[k]
          return (
            <section key={k} className={`card flex flex-col gap-3 p-5 ${k === 'coaching' ? 'border-gold' : ''} ${mine ? 'ring-2 ring-gold/40' : ''}`} data-tier-card={k}>
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h2 className="m-0 text-[20px] font-bold">{t(`up.tier.${k}`)}</h2>
                {mine ? <span className="chip" data-tier-current>{t('up.current')}</span> : recd ? <span className="chip chip-red" data-tier-recommended>{t('up.recommended')}</span> : null}
              </div>
              <p className="m-0 text-[13px] text-muted">{t(`up.sub.${k}`)}</p>
              <ul className="m-0 flex list-none flex-col gap-1.5 p-0">
                {FEATURES[k].map((f) => <li key={f} className="flex items-start gap-2 text-[14px]"><Icon name="check" size={16} className="mt-0.5 shrink-0 text-gold" />{t(`up.f.${f}`)}</li>)}
              </ul>
              {k === 'coaching' && online && <Link to="/app/online" className="btn-gold btn-sm self-start no-underline" data-want="online"><Icon name="globe" size={16} />{t('onl.title')}</Link>}
              {k === 'coaching' && appOnly && higher && !online && <Link to="/app/chat" className="btn btn-sm self-start no-underline" data-want="coaching-chat"><Icon name="chat" size={16} />{t('wa.coachChat')}</Link>}
              {k === 'coaching' && !appOnly && (d?.coaching.length
                ? <div className="flex flex-col gap-3" data-coaching-plans>{d.coaching.map((p) => <CoachingPlan key={p.code} p={p} busy={busy} onAsk={(x) => ask.mutate(x)} />)}</div>
                : higher && <button type="button" className="btn btn-sm self-start" disabled={busy} onClick={() => ask.mutate(t('up.tier.coaching'))} data-want="coaching">{t('up.askDesk')}</button>)}
              {k === 'premium' && (now === 'premium' || higher) && (
                d?.premium.enabled && d.premium.terms.length > 0
                  ? <ul className="m-0 flex list-none flex-col gap-2 p-0" data-premium-terms>
                      {d.premium.terms.map((x) => (
                        <li key={x.code} className="flex items-center justify-between gap-3 rounded-xl border border-line px-3 py-2.5" data-premium-term={x.code}>
                          <span className="min-w-0"><span className="block text-[14px] font-semibold">{x.label}</span>
                            <span className="text-[12px] tabular-nums text-muted">{moneyIn(Number(x.price), cur)} · {t('prem.perDay', { amount: moneyIn(Math.round((Number(x.price) / x.days) * 100) / 100, cur) })}</span></span>
                          {d.premium.pay
                            ? <button type="button" className="btn-gold btn-sm shrink-0" disabled={busy} onClick={() => { setMsg(null); buy.mutate(x) }} data-buy-premium={x.code}>
                                {now === 'premium' ? t('prem.extend') : t('prem.buy')}</button>
                            : <button type="button" className="btn btn-sm shrink-0" disabled={busy} onClick={() => ask.mutate(`App Premium · ${x.label}`)} data-want={`premium-${x.code}`}>{t('up.askDesk')}</button>}
                        </li>
                      ))}
                      {!d.premium.pay && <li className="text-[12px] text-muted">{t('prem.noPay')}</li>}
                    </ul>
                  : higher && <button type="button" className="btn btn-sm self-start" disabled={busy} onClick={() => ask.mutate('App Premium')} data-want="premium">{t('up.askDesk')}</button>
              )}
            </section>
          )
        })}
        <p className="m-0 text-[12px] text-muted">{t('up.safety')}</p>
      </div>
    </MemberPage>
  )
}

/** A coaching plan (Advanced, Elite, VIP …) with its lengths: book online, or ask the desk to call. */
export function CoachingPlan({ p, busy, onAsk, book = true }: { p: CoachingProgram; busy: boolean; onAsk: (what: string) => void; book?: boolean }) {
  const { t } = useTranslation()
  return (
    <div className="flex flex-col gap-2 rounded-xl border border-line p-3" data-coaching-plan={p.code}>
      <div>
        <h3 className="m-0 text-[15px] font-bold">{p.name}</h3>
        {p.summary && <p className="m-0 text-[12px] text-muted">{p.summary}</p>}
      </div>
      <ul className="m-0 flex list-none flex-col gap-1.5 p-0">
        {p.terms.map((x) => (
          <li key={x.code} className="flex items-center justify-between gap-2" data-coaching-term={`${p.code}-${x.code}`}>
            <span className="min-w-0"><span className="block whitespace-nowrap text-[14px]">{x.label}</span>{x.price != null && <b className="block whitespace-nowrap text-[15px] tabular-nums">{money(Number(x.price))}</b>}</span>
            <span className="flex shrink-0 gap-1.5">
              {book && <a className="btn-gold btn-sm no-underline" href={shareLink(p.code, x.code)} target="_blank" rel="noreferrer" data-book={`${p.code}-${x.code}`}>{t('up.book')}</a>}
              <button type="button" className="btn btn-sm" disabled={busy} onClick={() => onAsk(`${p.name} · ${x.label}`)} data-want={`${p.code}-${x.code}`}>{t('up.want')}</button>
            </span>
          </li>
        ))}
      </ul>
    </div>
  )
}
