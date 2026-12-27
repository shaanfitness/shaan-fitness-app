import { useMemo, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { useMe } from '../../auth'
import { PartnerLinks } from '../../components/BookingLinks'
import { Notice, Select } from '../../components/controls'
import { DataTable } from '../../components/table'
import { PageHeader } from '../../components/ui'
import { referralPartners } from '../../db/booking'
import { fmtDay } from '../../lib/dates'
import { KIND_LABEL, type PartnerKind } from '../../lib/partners'
import { supabase } from '../../lib/supabase'

// Dashboard › Partners (part 88 onwards): the referral partners in their own menu, as Sabir asked (27 Dec): all of them,
// each group of types on its own tab, and everyone they brought with how each came. Partners aren't staff: they sign in
// to the app as clients and see their own dashboard there.

export type PartnersTab = 'all' | 'influencers' | 'clinical' | 'others' | 'referrals'
const TABS: { tab: PartnersTab; label: string; path: string; kinds?: PartnerKind[] }[] = [
  { tab: 'all', label: 'All partners', path: '/partners' },
  { tab: 'influencers', label: 'Influencers', path: '/partners/influencers', kinds: ['influencer'] },
  { tab: 'clinical', label: 'Doctors & therapists', path: '/partners/clinical', kinds: ['doctor', 'physio', 'dietitian'] },
  { tab: 'others', label: 'Coaches & companies', path: '/partners/others', kinds: ['coach', 'corporate', 'other'] },
  { tab: 'referrals', label: 'Partner referrals', path: '/partners/referrals' },
]

export default function PartnersPage({ tab = 'all' }: { tab?: PartnersTab }) {
  const me = useMe()
  const nav = useNavigate()
  const t = TABS.find((x) => x.tab === tab) ?? TABS[0]
  return (
    <>
      <PageHeader title="Partners" sub="Influencers, doctors, therapists, coaches and companies who send people to you: their links, referral codes, app logins and everyone they brought." />
      <div className="flex flex-col gap-4 px-5 pt-5 pb-10 lg:px-8" data-partners-page={tab}>
        <div role="tablist" aria-label="Partners" className="flex flex-wrap gap-2">
          {TABS.map((x) => (
            <button key={x.tab} type="button" role="tab" aria-selected={x.tab === tab} onClick={() => nav(x.path)} data-partners-tab={x.tab}
              className={`min-h-10 rounded-full border px-4 text-[13px] font-semibold ${x.tab === tab ? 'border-gold bg-gold text-on-gold' : 'border-line text-ink'}`}>{x.label}</button>
          ))}
        </div>
        {tab === 'referrals'
          ? <PartnerReferrals studioId={me.studioId} />
          : <PartnerLinks key={tab} studioId={me.studioId} kinds={t.kinds} title={t.tab === 'all' ? 'Referral partners' : t.label} />}
      </div>
    </>
  )
}

export const PartnersInfluencers = () => <PartnersPage tab="influencers" />
export const PartnersClinical = () => <PartnersPage tab="clinical" />
export const PartnersOthers = () => <PartnersPage tab="others" />
export const PartnersReferrals = () => <PartnersPage tab="referrals" />

interface ReferredRow {
  id: string; full_name: string; member_code: string | null; enquiry_code: string | null; kind: 'member' | 'enquiry'
  source_promotion: string | null; referral_via: 'link' | 'code' | 'studio' | 'app' | null; created_at: string; referral_partner_id: string
}
const VIA: Record<string, string> = { link: 'Their link', code: 'Their code', studio: 'At the studio', app: 'They referred them in the app' }

/** Everyone the partners brought: who, through whom, how they came, and whether they've joined. */
function PartnerReferrals({ studioId }: { studioId: string }) {
  const partners = useQuery({ queryKey: ['referral-partners', studioId], queryFn: () => referralPartners(studioId), staleTime: 30_000 })
  const people = useQuery({
    queryKey: ['partner-referrals', studioId],
    queryFn: async () => {
      const r = await supabase.from('members').select('id, full_name, member_code, enquiry_code, kind, source_promotion, referral_via, created_at, referral_partner_id')
        .eq('studio_id', studioId).is('deleted_at', null).not('referral_partner_id', 'is', null).order('created_at', { ascending: false }).limit(2000)
      if (r.error) throw new Error(r.error.message)
      return (r.data ?? []) as ReferredRow[]
    },
  })
  const [who, setWho] = useState('')
  const [via, setVia] = useState('')
  const byId = useMemo(() => new Map((partners.data ?? []).map((p) => [p.id, p])), [partners.data])
  const rows = (people.data ?? []).filter((r) => (!who || r.referral_partner_id === who) && (!via || r.referral_via === via))
  if (people.error) return <Notice tone="error">{(people.error as Error).message}</Notice>
  const partnerCell = (r: ReferredRow) => {
    const p = byId.get(r.referral_partner_id)
    return p ? <div><Link to={`/clients/${p.member_id}`} className="font-semibold">{p.name}</Link><div className="text-[12px] text-muted">{KIND_LABEL[p.kind]}{p.promo_code ? ` · ${p.promo_code}` : ''}</div></div> : '—'
  }
  return (
    <section className="card flex flex-col gap-3 p-5" aria-label="Partner referrals" data-partner-referrals>
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h2 className="m-0 text-[16px] font-bold">Everyone partners brought ({rows.length})</h2>
        <div className="flex flex-wrap gap-2">
          <Select small className="w-[220px]" value={who} onChange={setWho} ariaLabel="Partner" placeholder="Every partner"
            options={(partners.data ?? []).map((p) => ({ value: p.id, label: `${p.name}${p.promo_code ? ` (${p.promo_code})` : ''}` }))} />
          <Select small className="w-[200px]" value={via} onChange={setVia} ariaLabel="How they came" placeholder="Any way"
            options={Object.entries(VIA).map(([value, label]) => ({ value, label }))} />
        </div>
      </div>
      <DataTable<ReferredRow> rows={rows} rowKey={(r) => r.id} loading={people.isLoading} caption="Partner referrals"
        empty="No one yet. People come through a partner's link, their referral code (on the website or at the studio), or the partner's Source of Promotion."
        columns={[
          { key: 'who', header: 'Client', cell: (r) => <div><Link to={`/clients/${r.id}`} className="font-semibold">{r.full_name}</Link>
            <div className="text-[12px] text-muted">{r.member_code ?? r.enquiry_code ?? ''}</div></div> },
          { key: 'p', header: 'Partner', cell: partnerCell },
          { key: 'via', header: 'How they came', cell: (r) => <span data-referral-via={r.referral_via ?? ''}>{r.referral_via ? VIA[r.referral_via] : '—'}</span> },
          { key: 'src', header: 'Source of Promotion', cell: (r) => r.source_promotion ?? '—' },
          { key: 'd', header: 'Came', cell: (r) => <span className="whitespace-nowrap">{fmtDay(r.created_at, 'd MMM yyyy')}</span> },
          { key: 'k', header: 'Now', cell: (r) => <span className={`chip ${r.kind === 'member' ? 'chip-green' : 'chip-muted'}`}>{r.kind === 'member' ? 'Member' : 'Enquiry'}</span> },
        ]}
        card={(r) => (
          <div className="flex flex-col gap-1">
            <div className="flex items-center justify-between gap-2"><Link to={`/clients/${r.id}`} className="font-semibold">{r.full_name}</Link>
              <span className={`chip ${r.kind === 'member' ? 'chip-green' : 'chip-muted'}`}>{r.kind === 'member' ? 'Member' : 'Enquiry'}</span></div>
            <span className="text-[13px]">{byId.get(r.referral_partner_id)?.name ?? ''}{r.referral_via ? ` · ${VIA[r.referral_via]}` : ''}</span>
            <span className="text-[12px] text-muted">{fmtDay(r.created_at, 'd MMM yyyy')}{r.source_promotion ? ` · ${r.source_promotion}` : ''}</span>
          </div>
        )} />
    </section>
  )
}
