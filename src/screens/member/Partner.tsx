import { useQuery } from '@tanstack/react-query'
import QRCode from 'qrcode'
import { useTranslation } from 'react-i18next'
import { Link } from 'react-router-dom'
import { partnerLink } from '../../components/BookingLinks'
import { Notice } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading } from '../../components/ui'
import { myPartnerDashboard, type PartnerDashboard, type PartnerReferral } from '../../db/memberApp'
import { fmtDay } from '../../lib/dates'
import { money } from '../../lib/format'

// A referral partner's dashboard (part 88), by profession: influencers first (their link at work: who opened it, left
// their details, joined and paid). Doctors and others see their referrals until their own dashboards come. Read only,
// and never a referral's mobile, email, photo or other personal detail (the database leaves them out).

export function MemberPartner() {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['my-partner'], queryFn: myPartnerDashboard })
  return (
    <div className="flex flex-col gap-4 px-5 pt-6 pb-6 lg:mx-auto lg:max-w-[720px]" data-partner-dashboard>
      <Link to="/app/profile" className="flex items-center gap-1 self-start text-[13px] font-semibold no-underline lg:hidden"><Icon name="chevronLeft" size={16} />{t('app.back')}</Link>
      {q.isLoading ? <Loading /> : q.isError ? <Notice tone="error">{(q.error as Error).message}</Notice>
        : !q.data ? <Notice>{t('partner.none')}</Notice>
        : <Dashboard d={q.data} />}
    </div>
  )
}

function Dashboard({ d }: { d: PartnerDashboard }) {
  const { t } = useTranslation()
  const influencer = d.kind === 'influencer'
  const count = (s: PartnerReferral['status']) => d.referrals.filter((r) => r.status === s).length
  const joined = count('joined') + count('paid')
  const rate = d.opened > 0 ? Math.round((joined / d.opened) * 100) : null
  return (
    <>
      <header className="flex flex-col gap-1">
        <p className="m-0 text-[13px] font-bold text-gold">{t(`partner.kind.${d.kind}`)}</p>
        <h1 className="title m-0 text-[34px]">{t('partner.hi', { name: d.name })}</h1>
        <p className="m-0 text-[14px] text-muted">{influencer ? t('partner.influencerIntro') : t('partner.intro')}</p>
      </header>

      {influencer && <ShareCard code={d.code} />}

      <section aria-labelledby="pt-funnel-h" className="flex flex-col gap-2">
        <h2 id="pt-funnel-h" className="m-0 text-[15px] font-bold">{influencer ? t('partner.funnelTitle') : t('partner.countsTitle')}</h2>
        <ul className="m-0 grid list-none grid-cols-2 gap-2.5 p-0 sm:grid-cols-3" data-partner-counts>
          {influencer && <Stat label={t('partner.opened')} value={d.opened} sub={t('partner.thisWeek', { n: d.opened_week })} k="opened" />}
          <Stat label={t('partner.came')} value={d.referrals.length} sub={t('partner.cameSub')} k="came" />
          <Stat label={t('partner.status.pending')} value={count('pending')} sub={t('partner.pendingSub')} k="pending" />
          <Stat label={t('partner.status.joined')} value={count('joined')} sub={t('partner.joinedSub')} k="joined" />
          <Stat label={t('partner.status.paid')} value={count('paid')} sub={t('partner.paidSub')} k="paid" />
          {influencer && rate != null && <Stat label={t('partner.rate')} value={`${rate}%`} sub={t('partner.rateSub')} k="rate" />}
        </ul>
      </section>

      <section aria-labelledby="pt-list-h" className="flex flex-col gap-2">
        <h2 id="pt-list-h" className="m-0 text-[15px] font-bold">{t('partner.listTitle')}</h2>
        {!d.referrals.length ? <div className="card px-5 py-8 text-center text-[14px] text-muted">{influencer ? t('partner.emptyInfluencer') : t('partner.empty')}</div> : (
          <ul className="card m-0 list-none p-0" data-partner-list>
            {d.referrals.map((r) => <Row key={r.n} r={r} />)}
          </ul>
        )}
        <p className="m-0 text-[12px] text-muted">{t('partner.privacy')}</p>
      </section>
    </>
  )
}

function Stat({ label, value, sub, k }: { label: string; value: number | string; sub: string; k: string }) {
  return (
    <li className="card flex flex-col gap-0.5 p-3.5" data-stat={k}>
      <span className="text-[12px] font-semibold text-muted">{label}</span>
      <strong className="text-[26px] leading-tight">{value}</strong>
      <span className="text-[12px] text-muted">{sub}</span>
    </li>
  )
}

const TONE: Record<PartnerReferral['status'], string> = { pending: 'chip-muted', joined: 'chip-amber', paid: 'chip-green' }

function Row({ r }: { r: PartnerReferral }) {
  const { t } = useTranslation()
  return (
    <li className="flex items-start justify-between gap-3 border-b border-line-soft px-4 py-3 last:border-b-0" data-referral={r.n}>
      <div className="flex min-w-0 flex-col gap-0.5">
        <strong className="text-[14px]">{r.name}</strong>
        <span className="text-[12px] text-muted">{t('partner.cameOn', { date: fmtDay(r.came, 'd MMM yyyy') })}</span>
        {r.plan && <span className="text-[12px] text-muted">{r.start ? t('partner.planFrom', { plan: r.plan, date: fmtDay(r.start, 'd MMM yyyy') }) : r.plan}</span>}
      </div>
      <div className="flex shrink-0 flex-col items-end gap-1">
        <span className={`chip ${TONE[r.status]}`}>{t(`partner.status.${r.status}`)}</span>
        {r.paid > 0 && <span className="text-[12px] font-semibold">{t('partner.paidAmount', { amount: money(r.paid) })}</span>}
        {r.status === 'joined' && r.due > 0 && <span className="text-[12px] text-muted">{t('partner.dueAmount', { amount: money(r.due) })}</span>}
      </div>
    </li>
  )
}

/** An influencer's link: copy it, share it on WhatsApp, or download its QR for a story or a poster. */
function ShareCard({ code }: { code: string }) {
  const { t } = useTranslation()
  const toast = useToast()
  const link = partnerLink(code)
  const qr = async () => {
    const data = await QRCode.toDataURL(link, { margin: 2, width: 1024 })
    const a = document.createElement('a'); a.href = data; a.download = `shaan-fitness-${code}.png`; a.click()
  }
  return (
    <section className="card flex flex-col gap-3 p-4" aria-labelledby="pt-link-h">
      <h2 id="pt-link-h" className="m-0 text-[15px] font-bold">{t('partner.linkTitle')}</h2>
      <p className="m-0 text-[13px] text-muted">{t('partner.linkText')}</p>
      <code className="break-all rounded-xl border border-line px-3 py-2 text-[12px]" data-partner-link>{link}</code>
      <div className="flex flex-wrap gap-2">
        <button type="button" className="btn-gold" onClick={() => { void navigator.clipboard?.writeText(link); toast(t('partner.copied')) }}><Icon name="copy" size={16} />{t('partner.copy')}</button>
        <a className="btn" href={`https://wa.me/?text=${encodeURIComponent(t('partner.shareText', { link }))}`} target="_blank" rel="noreferrer"><Icon name="share" size={16} />{t('partner.whatsapp')}</a>
        <button type="button" className="btn" onClick={() => { void qr() }}><Icon name="qr" size={16} />{t('partner.qr')}</button>
      </div>
    </section>
  )
}
