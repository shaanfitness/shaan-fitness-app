import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import QRCode from 'qrcode'
import { Fragment, useState } from 'react'
import { Link } from 'react-router-dom'
import { bookingCatalog, onSale, referralPartners, saveReferralCodes, saveReferralPartner, staffBookingLinks, type ReferralPartner, type StaffLink } from '../db/booking'
import { Field, Notice, Select, TextInput } from './controls'
import { ROLE_LABEL, useMe } from '../auth'
import { ClientLoginCard } from './ClientLogin'
import { FIELD_LABEL, KIND_LABEL, PARTNER_KINDS, QUICK_FIELDS, type PartnerKind, type PartnerProfile } from '../lib/partners'
import { QrCard } from '../screens/staff/AppContent'
import { useToast } from './toast'
import { Icon, Sheet } from './ui'

// Team booking links: www.shaanfitness.com/book?ref=<code> (and the Day Club page). A client who opens a team member's
// link or scans their QR books online as usual; the receipt is then signed by that team member, and the sale is theirs
// (bill's sales rep, receipt's added by), as at the desk. Kept for 30 days on the client's phone.

const origin = () => (typeof window !== 'undefined' ? window.location.origin : 'https://www.shaanfitness.com')
export const bookingLink = (code: string, page: 'book' | 'day-club' = 'book') => `${origin()}/${page}?ref=${encodeURIComponent(code)}`
/** A referral partner's link: the coaching pop-up, remembering the partner for 30 days (?ref) and tagged for the funnel. */
export const partnerLink = (code: string) => `${origin()}/book?ref=${encodeURIComponent(code)}&utm_source=${encodeURIComponent(code)}&utm_medium=referral`

/** The signed-in team member's own link and QR (Settings). */
export function MyBookingLink({ studioId }: { studioId: string }) {
  const q = useQuery({ queryKey: ['staff-links', studioId], queryFn: () => staffBookingLinks(studioId), staleTime: 60_000 })
  const me = q.data?.find((x) => x.me)
  const toast = useToast()
  if (!me) return null
  return (
    <div className="flex flex-col gap-3">
      <QrCard title="Your booking link" url={bookingLink(me.code)} file={`shaan-fitness-booking-${me.code}`}
        text="Clients who scan this or open your link book and pay online; the receipt is signed with your name and the sale is yours." />
      <button type="button" className="btn btn-sm self-start" onClick={() => { void navigator.clipboard?.writeText(bookingLink(me.code, 'day-club')); toast('Day Club link copied') }}>
        <Icon name="copy" size={16} />Copy your Day Club link
      </button>
    </div>
  )
}

/** Every active team member's link (owner and front desk, Online booking). */
export function TeamBookingLinks({ studioId }: { studioId: string }) {
  const q = useQuery({ queryKey: ['staff-links', studioId], queryFn: () => staffBookingLinks(studioId), staleTime: 60_000 })
  const toast = useToast()
  const copy = (text: string, what: string) => { void navigator.clipboard?.writeText(text); toast(`${what} copied`) }
  const qr = async (x: StaffLink) => {
    const data = await QRCode.toDataURL(bookingLink(x.code), { margin: 2, width: 1024 })
    const a = document.createElement('a'); a.href = data; a.download = `shaan-fitness-booking-${x.code}.png`; a.click()
  }
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="team-links-h">
      <h2 id="team-links-h" className="eyebrow">Team booking links</h2>
      <p className="m-0 text-[13px] leading-relaxed text-ink-soft">
        Each team member's own link and QR. A client who comes through one books and pays online as usual; the receipt is signed with that
        team member's name and the sale is theirs. Without a link, online receipts are signed "Website Enrolled".
      </p>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p> : !q.data?.length ? <p className="m-0 text-[13px] text-muted">No team members yet.</p> : (
        <div className="overflow-x-auto">
          <table className="w-full text-[13px]">
            <caption className="sr-only">Team booking links</caption>
            <thead><tr className="text-left text-muted"><th className="py-2 pr-3 font-semibold">Name</th><th className="py-2 pr-3 font-semibold">Link</th><th className="py-2 font-semibold"><span className="sr-only">Actions</span></th></tr></thead>
            <tbody>
              {q.data.map((x) => (
                <tr key={x.id} className="border-t border-line">
                  <td className="py-2 pr-3"><div className="font-semibold text-ink">{x.name}</div><div className="text-muted">{ROLE_LABEL[x.role as keyof typeof ROLE_LABEL] ?? x.role}</div></td>
                  <td className="py-2 pr-3"><code className="break-all text-[12px]">{bookingLink(x.code)}</code></td>
                  <td className="py-2">
                    <div className="flex flex-wrap justify-end gap-2">
                      <button type="button" className="btn btn-sm" onClick={() => copy(bookingLink(x.code), `${x.name}'s link`)} aria-label={`Copy ${x.name}'s booking link`}><Icon name="copy" size={15} />Link</button>
                      <button type="button" className="btn btn-sm" onClick={() => copy(bookingLink(x.code, 'day-club'), `${x.name}'s Day Club link`)} aria-label={`Copy ${x.name}'s Day Club link`}><Icon name="copy" size={15} />Day Club</button>
                      <button type="button" className="btn btn-sm" onClick={() => { void qr(x) }} aria-label={`Download ${x.name}'s QR`}><Icon name="qr" size={15} />QR</button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  )
}

// Links to share and for ads: each opens the booking pop-up straight on that choice. Day Club's go to its own page
// (www.shaanfitness.com/day-club), the rest to /book?program=<code>; &length=<code> picks the plan length (1d, 1w, 1m,
// 3m, own …); &ref=<code> signs the receipt with a team member's name. Meta adds its own tags through "URL parameters".
export const shareLink = (program: string | null, length?: string | null, ref?: string | null) => {
  const base = program === 'dayclub' ? `${origin()}/day-club` : program ? `${origin()}/book?program=${program}` : `${origin()}/book`
  const q = [length && `length=${length}`, ref && `ref=${encodeURIComponent(ref)}`].filter(Boolean).join('&')
  return q ? `${base}${base.includes('?') ? '&' : '?'}${q}` : base
}
const META_TAGS = 'utm_source={{site_source_name}}&utm_medium=paid&utm_campaign={{campaign.name}}&utm_content={{ad.name}}'

export function ShareLinks({ studioId }: { studioId: string }) {
  const cat = useQuery({ queryKey: ['booking-catalog'], queryFn: bookingCatalog, staleTime: 60_000 })
  const team = useQuery({ queryKey: ['staff-links', studioId], queryFn: () => staffBookingLinks(studioId), staleTime: 60_000 })
  const [ref, setRef] = useState('')
  const toast = useToast()
  const copy = (text: string, what: string) => { void navigator.clipboard?.writeText(text); toast(`${what} copied`) }
  const qr = async (url: string, file: string) => {
    const data = await QRCode.toDataURL(url, { margin: 2, width: 1024 })
    const a = document.createElement('a'); a.href = data; a.download = `shaan-fitness-${file}.png`; a.click()
  }
  const rows: { key: string; name: string; sub?: boolean; off?: boolean; url: string; file: string }[] = [
    { key: 'coaching', name: 'Booking pop-up · coaching questions', url: shareLink(null, null, ref), file: 'booking' },
  ]
  for (const p of cat.data?.programs ?? []) {
    rows.push({ key: p.code, name: p.code === 'dayclub' ? `${p.name} · start times (all lengths)` : p.name, url: shareLink(p.code, null, ref), file: p.code })
    // Every length the website shows. One shown but not sold opens the program on its first length on sale, until it's on sale.
    for (const t of p.terms) rows.push({ key: `${p.code}-${t.code}`, name: `${p.name} · ${t.label}`, sub: true, off: !onSale(t), url: shareLink(p.code, t.code, ref), file: `${p.code}-${t.code}` })
    if (p.flexible && typeof p.flexible === 'object') rows.push({ key: `${p.code}-own`, name: `${p.name} · your own length (days or months)`, sub: true, url: shareLink(p.code, 'own', ref), file: `${p.code}-own-length` })
  }
  const who = team.data?.find((x) => x.code === ref)
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="share-links-h">
      <h2 id="share-links-h" className="eyebrow">Links to share and for ads</h2>
      <p className="m-0 text-[13px] leading-relaxed text-ink-soft">
        Each link opens the booking pop-up straight on that program, or that plan length. Use them as the Website URL in Meta ads, on WhatsApp
        and Instagram, or as a QR on a poster. Hidden lengths have no link.
      </p>
      <div className="grid gap-3 sm:grid-cols-2">
        <Select ariaLabel="Receipt signed by" value={ref} onChange={setRef}
          options={[{ value: '', label: 'Receipt signed "Website Enrolled"' }, ...(team.data ?? []).map((x) => ({ value: x.code, label: `Signed by ${x.name}` }))]} />
      </div>
      {cat.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p> : (
        <div className="overflow-x-auto">
          <table className="w-full text-[13px]">
            <caption className="sr-only">Links to share{who ? `, signed by ${who.name}` : ''}</caption>
            <thead><tr className="text-left text-muted"><th className="py-2 pr-3 font-semibold">Opens</th><th className="py-2 pr-3 font-semibold">Link</th><th className="py-2 font-semibold"><span className="sr-only">Actions</span></th></tr></thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.key} className="border-t border-line">
                  <td className={`py-2 pr-3 ${r.sub ? 'pl-4 text-ink-soft' : 'font-semibold text-ink'}`}>{r.name}
                    {r.off && <div className="text-[12px] text-muted">Not on sale now: opens on the first length on sale until you put it on sale</div>}</td>
                  <td className="py-2 pr-3"><code className="break-all text-[12px]">{r.url}</code></td>
                  <td className="py-2">
                    <div className="flex flex-wrap justify-end gap-2">
                      <button type="button" className="btn btn-sm" onClick={() => copy(r.url, `${r.name} link`)} aria-label={`Copy the link: ${r.name}`}><Icon name="copy" size={15} />Copy</button>
                      <button type="button" className="btn btn-sm" onClick={() => { void qr(r.url, r.file + (ref ? `-${ref}` : '')) }} aria-label={`Download the QR: ${r.name}`}><Icon name="qr" size={15} />QR</button>
                      <a className="btn btn-sm" href={r.url} target="_blank" rel="noreferrer" aria-label={`Open: ${r.name}`}>Open</a>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <div className="flex flex-col gap-2 rounded-xl border border-line p-3">
        <p className="m-0 text-[13px] text-ink-soft">
          <b className="text-ink">Meta ads:</b> paste a link above as the ad's Website URL, and this under URL parameters, so the Online bookings funnel shows which ad each booking came from.
        </p>
        <div className="flex flex-wrap items-center gap-2">
          <code className="break-all text-[12px]">{META_TAGS}</code>
          <button type="button" className="btn btn-sm" onClick={() => copy(META_TAGS, 'URL parameters')}><Icon name="copy" size={15} />Copy</button>
        </div>
      </div>
    </section>
  )
}

// Referral partners (part 88): influencers, doctors, therapists, coaches, companies and others who send people. Each has a
// client account (they sign in to the app like any client and see the dashboard for their profession) and a link to the
// coaching pop-up. Everyone who comes through a partner's link, or whom they refer from the app, is that partner's
// referral (Client Referrals, and the partner's profile).
const codeFrom = (name: string) => name.trim().toLowerCase().replace(/^dr\.?\s+/, '').split(/\s+/)[0]?.replace(/[^a-z0-9]/g, '').slice(0, 24) ?? ''
const blank = { name: '', phone: '', kind: 'influencer' as PartnerKind, code: '', codeTouched: false, profile: {} as PartnerProfile }

/** The partners (Partners menu): all of them, or one group of types (influencers; doctors and therapists; coaches,
 *  companies and others), with the add form for the owner. */

export function PartnerLinks({ studioId, kinds, title = 'Referral partners' }: { studioId: string; kinds?: PartnerKind[]; title?: string }) {
  const me = useMe()
  const owner = me.role === 'owner'
  const qc = useQueryClient()
  const toast = useToast()
  const q = useQuery({ queryKey: ['referral-partners', studioId], queryFn: () => referralPartners(studioId), staleTime: 30_000 })
  const rows = (q.data ?? []).filter((x) => !kinds || kinds.includes(x.kind))
  const typeOptions = kinds ?? PARTNER_KINDS
  const fresh = () => ({ ...blank, kind: typeOptions[0] })
  const [f, setF] = useState(fresh)
  const [open, setOpen] = useState<string | null>(null)
  const [codes, setCodes] = useState<ReferralPartner | null>(null)
  const [error, setError] = useState<string | null>(null)
  const add = useMutation({
    mutationFn: () => saveReferralPartner(studioId, { name: f.name, phone: f.phone, kind: f.kind, code: f.code, profile: f.profile }),
    onSuccess: (r) => {
      void qc.invalidateQueries({ queryKey: ['referral-partners', studioId] })
      toast(r.added ? `${r.name} added, with ${r.added} ${r.added === 1 ? 'person' : 'people'} who came through the link already` : `${r.name} added`)
      setF(fresh()); setError(null); setOpen(r.id)   // next: their app login
    },
    onError: (e: Error) => setError(e.message),
  })
  const pause = useMutation({
    mutationFn: (x: ReferralPartner) => saveReferralPartner(studioId, { id: x.id, kind: x.kind, active: !x.active }),
    onSuccess: () => void qc.invalidateQueries({ queryKey: ['referral-partners', studioId] }),
    onError: (e: Error) => toast(e.message),
  })
  const copy = (x: ReferralPartner) => { void navigator.clipboard?.writeText(partnerLink(x.code)); toast(`${x.name}'s link copied`) }
  const qr = async (x: ReferralPartner) => {
    const data = await QRCode.toDataURL(partnerLink(x.code), { margin: 2, width: 1024 })
    const a = document.createElement('a'); a.href = data; a.download = `shaan-fitness-partner-${x.code}.png`; a.click()
  }
  const detail = (x: ReferralPartner) => QUICK_FIELDS[x.kind].map((k) => x.profile?.[k]).filter(Boolean).join(' · ')
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="partner-links-h" data-partner-links>
      <h2 id="partner-links-h" className="eyebrow">{title}</h2>
      <p className="m-0 text-[13px] leading-relaxed text-ink-soft">
        Influencers, doctors, physiotherapists, dietitians, coaches, companies and others who send people to you. Each one has a link to the coaching
        plans and a short referral code (like YOUGAFIT). Whoever uses either is their referral, whatever plan they choose: through the link, typing the
        code on the website, or giving it at the studio (a walk-in or a WhatsApp chat: type it in the enquiry's Referral code, or pick the partner as
        the Source of Promotion). Their Source of Promotion becomes the partner's (an influencer's Instagram handle). Doctors, therapists, coaches and
        companies can also refer someone from the app. Partners sign in to the app like any client and see the dashboard for their profession, with
        no one's mobile, email or photo.
      </p>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p> : q.isError ? <Notice tone="error">{(q.error as Error).message}</Notice>
        : !rows.length ? <p className="m-0 text-[13px] text-muted">No partners yet.</p> : (
        <div className="overflow-x-auto">
          <table className="w-full text-[13px]">
            <caption className="sr-only">Referral partners</caption>
            <thead><tr className="text-left text-muted">
              <th className="py-2 pr-3 font-semibold">Partner</th><th className="py-2 pr-3 font-semibold">Link</th>
              <th className="py-2 pr-3 text-right font-semibold">Came</th><th className="py-2 pr-3 text-right font-semibold">Pending</th>
              <th className="py-2 pr-3 text-right font-semibold">Joined</th><th className="py-2 pr-3 text-right font-semibold">Paid</th>
              <th className="py-2 font-semibold"><span className="sr-only">Actions</span></th>
            </tr></thead>
            <tbody>
              {rows.map((x) => (
                <Fragment key={x.id}>
                  <tr className={`border-t border-line ${x.active ? '' : 'opacity-60'}`} data-partner={x.code}>
                    <td className="py-2 pr-3">
                      <Link to={`/clients/${x.member_id}`} className="font-semibold text-ink">{x.name}</Link>
                      {detail(x) && <div className="text-[12px] text-muted">{detail(x)}</div>}
                      {x.source_label && <div className="text-[12px] text-muted" data-partner-source>Source of Promotion: {x.source_label}</div>}
                      <div className="mt-0.5 flex flex-wrap items-center gap-1.5 text-muted">
                        <span className="chip chip-gold">{KIND_LABEL[x.kind]}</span>
                        {x.promo_code && <span className="chip" data-partner-code={x.promo_code} title="Their referral code">Code {x.promo_code}</span>}
                        {!x.active && <span className="chip chip-muted">Paused</span>}
                        <span className={`chip ${x.has_login ? 'chip-green' : 'chip-muted'}`}>{x.has_login ? 'App login' : 'No app login yet'}</span>
                      </div>
                    </td>
                    <td className="py-2 pr-3"><code className="text-[12px]">?ref={x.code}</code></td>
                    <td className="py-2 pr-3 text-right tabular-nums">{x.came}</td>
                    <td className="py-2 pr-3 text-right tabular-nums">{x.pending}</td>
                    <td className="py-2 pr-3 text-right tabular-nums">{x.joined}</td>
                    <td className="py-2 pr-3 text-right tabular-nums">{x.paid}</td>
                    <td className="py-2">
                      <div className="flex flex-wrap justify-end gap-2">
                        <button type="button" className="btn btn-sm" onClick={() => copy(x)} aria-label={`Copy ${x.name}'s link`}><Icon name="copy" size={15} />Link</button>
                        <button type="button" className="btn btn-sm" onClick={() => { void qr(x) }} aria-label={`Download ${x.name}'s QR`}><Icon name="qr" size={15} />QR</button>
                        <button type="button" className="btn btn-sm" aria-expanded={open === x.id} onClick={() => setOpen(open === x.id ? null : x.id)}>
                          <Icon name="lock" size={15} />App login
                        </button>
                        {owner && x.promo_code && <button type="button" className="btn btn-sm" onClick={() => setCodes(x)} data-partner-codes={x.code}>Code</button>}
                        {owner && <button type="button" className="btn btn-sm" disabled={pause.isPending} onClick={() => pause.mutate(x)}>{x.active ? 'Pause' : 'Restart'}</button>}
                      </div>
                    </td>
                  </tr>
                  {open === x.id && (
                    <tr data-partner-login={x.code}><td colSpan={7} className="pb-3">
                      <ClientLoginCard memberId={x.member_id} name={x.name} />
                    </td></tr>
                  )}
                </Fragment>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {owner && (
        <form className="grid gap-3 border-t border-line pt-3 sm:grid-cols-2" noValidate data-partner-add
          onSubmit={(e) => { e.preventDefault(); setError(null); add.mutate() }}>
          <h3 className="m-0 text-[14px] font-bold sm:col-span-2">Add a partner</h3>
          <Field label="Type" id="pt-kind"><Select id="pt-kind" value={f.kind} onChange={(v) => setF({ ...f, kind: v as PartnerKind, profile: {} })}
            options={typeOptions.map((k) => ({ value: k, label: KIND_LABEL[k] }))} /></Field>
          <Field label="Name" required id="pt-name"><TextInput id="pt-name" value={f.name} maxLength={60}
            onChange={(v) => setF({ ...f, name: v, code: f.codeTouched ? f.code : codeFrom(v) })} /></Field>
          <Field label="Mobile number" required id="pt-phone" hint="Their client account and app login use this number">
            <TextInput id="pt-phone" type="tel" inputMode="tel" value={f.phone} maxLength={16} onChange={(v) => setF({ ...f, phone: v })} /></Field>
          <Field label="Link code" required id="pt-code" hint={f.code ? partnerLink(f.code) : 'Small letters, numbers or dashes. It can’t change once the link is shared.'}>
            <TextInput id="pt-code" value={f.code} maxLength={24} onChange={(v) => setF({ ...f, code: v.toLowerCase().replace(/[^a-z0-9-]/g, ''), codeTouched: true })} /></Field>
          {QUICK_FIELDS[f.kind].map((k) => (
            <Field key={k} label={FIELD_LABEL[k]} id={`pt-${k}`}>
              <TextInput id={`pt-${k}`} value={f.profile[k] ?? ''} maxLength={120} onChange={(v) => setF({ ...f, profile: { ...f.profile, [k]: v } })} />
            </Field>
          ))}
          {error && <div className="sm:col-span-2"><Notice tone="error">{error}</Notice></div>}
          <p className="m-0 text-[12px] text-muted sm:col-span-2">A referral code is made from their name (like YOUGAFIT), and an influencer's Instagram handle is their Source of Promotion; change either with Code. Next, their app login (a password link on WhatsApp). They fill in the rest of their profile in the app.</p>
          <button type="submit" className="btn btn-gold justify-self-start sm:col-span-2" disabled={add.isPending}>{add.isPending ? 'Adding…' : 'Add partner'}</button>
        </form>
      )}
      <Sheet open={!!codes} onClose={() => setCodes(null)} title={codes ? `${codes.name}’s code` : ''}>
        {codes && <CodesForm p={codes} onDone={() => { setCodes(null); void qc.invalidateQueries({ queryKey: ['referral-partners', studioId] }) }} />}
      </Sheet>
    </section>
  )
}

/** Part 92: a partner's referral code and their Source of Promotion label (the owner). */
function CodesForm({ p, onDone }: { p: ReferralPartner; onDone: () => void }) {
  const toast = useToast()
  const [code, setCode] = useState(p.promo_code ?? '')
  const [label, setLabel] = useState(p.source_label ?? '')
  const [error, setError] = useState<string | null>(null)
  const save = useMutation({
    mutationFn: () => saveReferralCodes(p.id, code, label),
    onSuccess: (r) => { toast(`Saved: code ${r.promo_code}, Source of Promotion ${r.source_label}`); onDone() },
    onError: (e: Error) => setError(e.message),
  })
  return (
    <form className="flex flex-col gap-4" noValidate data-codes-form onSubmit={(e) => { e.preventDefault(); setError(null); save.mutate() }}>
      <Field label="Referral code" id="pc-code" hint="4 to 12 letters or numbers. People give it at the studio, type it on the website, or use it in the link.">
        <TextInput id="pc-code" value={code} maxLength={12} onChange={(v) => setCode(v.toUpperCase().replace(/[^A-Z0-9]/g, ''))} />
      </Field>
      <Field label="Shows as Source of Promotion" id="pc-label" hint="Their referrals' Source of Promotion. Leave empty for their Instagram handle, or their name.">
        <TextInput id="pc-label" value={label} maxLength={60} onChange={setLabel} />
      </Field>
      <p className="m-0 text-[12px] text-muted">Their link stays {partnerLink(p.code)}; the code also works as {partnerLink(code || p.promo_code || '')}.</p>
      {error && <Notice tone="error">{error}</Notice>}
      <button type="submit" className="btn-gold self-start" disabled={save.isPending}>{save.isPending ? 'Saving…' : 'Save'}</button>
    </form>
  )
}
