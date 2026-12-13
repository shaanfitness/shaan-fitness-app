import { Link } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { AREAS, areaColor } from '../data/habits66'
import { ticksOn, useMyChallenge, useMyHabits66 } from '../db/challenge'
import { useAppTier } from '../db/healthCheck'
import { Icon } from './ui'

// Home's card for Challenges › 66 Days Challenge (part 61): today's habits when they're on it, the plan's next day when
// they've started it, otherwise what's inside (with App Premium).
export function ChallengeCard({ className = '' }: { className?: string }) {
  const { t } = useTranslation()
  const habits = useMyHabits66()
  const plan = useMyChallenge()
  const tier = useAppTier()
  if (habits.isLoading || plan.isLoading || habits.isError) return null
  const h = habits.data && !habits.data.over ? habits.data : null
  const r = plan.data && !plan.data.finished_at ? plan.data : null
  const premium = tier.data?.tier === 'premium' || tier.data?.tier === 'coaching'
  const done = h ? ticksOn(h, h.today) : 0
  const to = h ? '/app/challenges/66-days/habits' : r ? `/app/challenges/66-days/hybrid/${r.next ?? 1}` : '/app/challenges/66-days'
  return (
    <Link to={to} className={`card flex items-center gap-4 p-5 text-ink no-underline ${className}`} data-c66-home={h ? 'habits' : r ? 'plan' : 'invite'}>
      {h ? (
        <span className="flex h-12 w-12 flex-none flex-col justify-center gap-1.5 rounded-2xl bg-surface-2 px-2" aria-hidden="true">
          {AREAS.map((a, i) => <span key={a} className="h-1.5 rounded-full" style={{ background: areaColor[a], opacity: (h.ticks[h.today] ?? []).includes(h.picks[i]) ? 1 : 0.3 }} />)}
        </span>
      ) : (
        <span className="flex h-12 w-12 flex-none items-center justify-center rounded-2xl bg-accent-tint font-display text-[22px] text-gold" aria-hidden="true">66</span>
      )}
      <span className="min-w-0 flex-1">
        <span className="flex items-center gap-2 text-[16px] font-bold">
          {h ? t('c66.habitsCard') : r ? t('c66.title') : t('c66.folderTitle')}
          {!premium && !h && !r && <span className="rounded-full border border-gold px-2 py-0.5 text-[10px] font-bold text-gold">{t('c66.premiumBadge')}</span>}
        </span>
        <span className="block text-[13px] text-muted">
          {h ? t('c66.habitsCardDay', { n: h.day, done }) : r ? t('c66.planStarted', { n: r.next ?? 66 }) : t('c66.folderSub')}
        </span>
      </span>
      <Icon name="chevronRight" size={18} className="text-faint" />
    </Link>
  )
}
