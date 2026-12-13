import { Link } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { kindOf } from '../data/challenge66'
import { useMyChallenge } from '../db/challenge'
import { Icon } from './ui'

// Home's card for the 66-Day Hybrid Challenge (part 60): an invitation before the start, then the next day and how far
// they are. Finished, it stays out of the way.
export function ChallengeCard({ className = '' }: { className?: string }) {
  const { t } = useTranslation()
  const run = useMyChallenge()
  if (run.isLoading || run.isError || run.data?.finished_at) return null
  const r = run.data
  const n = r?.next ?? 1
  return (
    <Link to={r ? `/app/66-day/${n}` : '/app/66-day'} className={`card flex items-center gap-4 p-5 text-ink no-underline ${className}`} data-c66-home={r ? n : 'invite'}>
      <span className="flex h-12 w-12 flex-none flex-col items-center justify-center rounded-2xl bg-accent-tint text-gold" aria-hidden="true">
        {r ? <><span className="text-[17px] leading-none font-bold tabular-nums">{r.days_done}</span><span className="text-[10px] leading-none text-muted">/66</span></> : <Icon name="trophy" size={22} />}
      </span>
      <span className="min-w-0 flex-1">
        <span className="block text-[16px] font-bold">{t('c66.title')}</span>
        <span className="block text-[13px] text-muted">{r ? t('c66.homeDay', { n, kind: t(`c66.kind.${kindOf(n)}`) }) : t('c66.homeSub')}</span>
      </span>
      <Icon name="chevronRight" size={18} className="text-faint" />
    </Link>
  )
}
