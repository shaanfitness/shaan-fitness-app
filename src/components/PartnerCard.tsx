import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { Link } from 'react-router-dom'
import { myPartnerDashboard } from '../db/memberApp'
import { Icon } from './ui'

/** For a referral partner (part 88), the way into their dashboard from Home and Profile; nothing for anyone else. */
export function PartnerCard({ className = '' }: { className?: string }) {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['my-partner'], queryFn: myPartnerDashboard, staleTime: 60_000, retry: false })
  const d = q.data
  if (!d) return null
  const joined = d.referrals.filter((r) => r.status !== 'pending').length
  return (
    <div className={className}>
      <Link to="/app/partner" className="card flex items-center gap-3 p-4 text-ink no-underline" data-partner-card>
        <Icon name="userPlus" size={22} />
        <span className="flex-1">
          <b className="block text-[15px]">{t(`partner.kind.${d.kind}`)}</b>
          <span className="text-[13px] text-muted">
            {d.kind === 'influencer' ? `${t('partner.opened')}: ${d.opened} · ${t('partner.came')}` : t('partner.referred')}: {d.referrals.length} · {t('partner.rate')}: {joined}
          </span>
        </span>
        <Icon name="chevronRight" size={16} />
      </Link>
    </div>
  )
}
