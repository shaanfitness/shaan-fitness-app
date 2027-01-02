import { useMyCare } from '../db/careApps'
import { limitsAsInjuries } from '../lib/care'
import { useMemo } from 'react'
import { Link } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { useAppTier, useHealthCheck } from '../db/healthCheck'
import { allConditions, workoutCare } from '../lib/coaching'
import { briefOf, lockedGoals, TIER_RANK, type Tier } from '../lib/health'
import { Icon } from './ui'

// The app's three levels on screen (part 51): a badge for where the client is, and the line under a locked choice that
// says what unlocks it.

export function TierBadge({ tier, className = '' }: { tier: Tier; className?: string }) {
  const { t } = useTranslation()
  const tone = tier === 'coaching' ? 'border-gold bg-gold text-on-gold' : tier === 'premium' ? 'border-gold text-gold' : 'border-line text-muted'
  return <span className={`inline-flex items-center gap-1 rounded-full border px-2.5 py-0.5 text-[11px] font-bold ${tone} ${className}`} data-tier={tier}>
    {tier !== 'basic' && <Icon name="sparkle" size={11} />}{t(`up.tier.${tier}`)}
  </span>
}

/** "More with Premium or coaching", under a maker whose choices are locked. */
export function LockNote({ why = 'premium', className = '' }: { why?: 'premium' | 'coach'; className?: string }) {
  const { t } = useTranslation()
  return (
    <Link to="/app/upgrade" className={`flex items-center justify-between gap-2 rounded-xl border border-line bg-surface-2 px-3 py-2 text-[12px] no-underline ${className}`} data-lock-note={why}>
      <span className="flex items-center gap-1.5"><Icon name="lock" size={13} />{t(why === 'coach' ? 'up.lockedCoachNote' : 'up.lockedNote')}</span>
      <span className="font-semibold text-gold">{t('up.see')}</span>
    </Link>
  )
}

/** What a client's own makers keep to: their level (what's locked) and their health check (what's left out, the caps). */
export function useMakerRules() {
  const tier = useAppTier()
  const hc = useHealthCheck()
  const h = hc.data ?? null
  const sex = h?.gender ?? 'other'
  const level: Tier = tier.data?.tier ?? 'basic'
  const conds = useMemo(() => (h ? allConditions(briefOf(h), sex) : new Set<string>()), [h, sex])
  // A limit from their doctor or physiotherapist keeps those moves out of what they make for themselves, too.
  const mine = useMyCare()
  const limits = mine.data?.limits
  const injuries = useMemo(() => [...(h?.injuries ?? []), ...limitsAsInjuries(limits ?? [])], [h, limits])
  const care = useMemo(() => workoutCare(conds, injuries), [conds, injuries])
  const locked = useMemo(() => lockedGoals(level, h, sex), [level, h, sex])
  return { loading: tier.isLoading || hc.isLoading || mine.isLoading, tier: level, premium: TIER_RANK[level] >= 1, h, sex, conds, injuries, care, locked }
}
