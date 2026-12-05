import { useQuery } from '@tanstack/react-query'
import QRCode from 'qrcode'
import { useState } from 'react'
import { bookingCatalog, onSale, staffBookingLinks, type StaffLink } from '../db/booking'
import { Select } from './controls'
import { ROLE_LABEL } from '../auth'
import { QrCard } from '../screens/staff/AppContent'
import { useToast } from './toast'
import { Icon } from './ui'

// Team booking links: www.shaanfitness.com/book?ref=<code> (and the Day Club page). A client who opens a team member's
// link or scans their QR books online as usual; the receipt is then signed by that team member, and the sale is theirs
// (bill's sales rep, receipt's added by), as at the desk. Kept for 30 days on the client's phone.

const origin = () => (typeof window !== 'undefined' ? window.location.origin : 'https://www.shaanfitness.com')
export const bookingLink = (code: string, page: 'book' | 'day-club' = 'book') => `${origin()}/${page}?ref=${encodeURIComponent(code)}`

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
