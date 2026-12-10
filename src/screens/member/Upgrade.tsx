import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import { requestCallback } from '../../db/site'
import { useAppTier, useHealthCheck, type TierPlan } from '../../db/healthCheck'
import { recommend, TIER_RANK, type Tier } from '../../lib/health'
import { money } from '../../lib/format'
import { Notice } from '../../components/controls'
import { Icon, Loading } from '../../components/ui'
import { TierBadge } from '../../components/Tier'
import { MemberPage } from './Health'

// Member app › Your app level (part 51): Coaching at the top (a coach plans the workouts and diet around the client),
// Premium below (the app plans around their health check, every training style, the best recipes), Basic (free) below.
// What their health check recommends is marked; "I want this" asks the front desk to call them about a plan with it.

const TIERS: Tier[] = ['coaching', 'premium', 'basic']
const FEATURES: Record<Tier, string[]> = {
  coaching: ['c1', 'c2', 'c3', 'c4', 'c5'],
  premium: ['p1', 'p2', 'p3', 'p4', 'p5'],
  basic: ['b1', 'b2', 'b3', 'b4'],
}

export default function UpgradePage() {
  const { t } = useTranslation()
  const me = useMe()
  const tier = useAppTier()
  const hc = useHealthCheck()
  const [msg, setMsg] = useState<string | null>(null)
  const ask = useMutation({
    mutationFn: (plan: string) => requestCallback(me.memberId!, 'plan', plan),
    onSuccess: (r, plan) => setMsg(r === 'already' ? t('app.already') : t('app.sentPlan', { plan })),
    onError: (e: Error) => setMsg(e.message),
  })
  if (tier.isLoading || hc.isLoading) return <MemberPage title={t('up.title')}><Loading /></MemberPage>
  const now = tier.data?.tier ?? 'basic'
  const rec = recommend(hc.data?.risk ?? null)
  const plans = (k: Tier): TierPlan[] => (k === 'coaching' ? tier.data?.coaching ?? [] : k === 'premium' ? tier.data?.premium ?? [] : [])
  return (
    <MemberPage title={t('up.title')}>
      <div className="flex flex-col gap-4" data-upgrade>
        <p className="m-0 flex flex-wrap items-center gap-2 text-[14px]">{t('up.yourLevel')} <TierBadge tier={now} /></p>
        {hc.data?.risk && rec !== 'basic' && TIER_RANK[now] < TIER_RANK[rec] && <Notice tone="warn">{t(`up.recNote.${rec}`)}</Notice>}
        {msg && <Notice tone="success">{msg}</Notice>}
        {TIERS.map((k) => {
          const mine = k === now, recd = k === rec && TIER_RANK[now] < TIER_RANK[rec]
          const ps = plans(k)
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
              {k !== 'basic' && !mine && TIER_RANK[now] < TIER_RANK[k] && (
                ps.length > 0
                  ? <ul className="m-0 flex list-none flex-col gap-2 p-0">
                      {ps.map((p) => (
                        <li key={p.id} className="flex items-center justify-between gap-3 rounded-xl border border-line px-3 py-2.5" data-tier-plan={p.name}>
                          <span className="min-w-0"><span className="block text-[14px] font-semibold">{p.name}</span>
                            {p.price != null && <span className="text-[12px] text-muted">{money(Number(p.price))}{p.tenure ? ` · ${p.tenure} ${p.unit ?? ''}` : ''}</span>}</span>
                          <button type="button" className="btn btn-sm shrink-0" disabled={ask.isPending} onClick={() => ask.mutate(p.name)} data-want={p.name}>{t('up.want')}</button>
                        </li>
                      ))}
                    </ul>
                  : <div className="flex flex-wrap gap-2">
                      <button type="button" className="btn btn-sm" disabled={ask.isPending} onClick={() => ask.mutate(t(`up.tier.${k}`))} data-want={k}>{t('up.askDesk')}</button>
                      <Link to="/app/plans" className="btn btn-sm no-underline">{t('up.allPlans')}</Link>
                    </div>
              )}
            </section>
          )
        })}
        <p className="m-0 text-[12px] text-muted">{t('up.safety')}</p>
      </div>
    </MemberPage>
  )
}
