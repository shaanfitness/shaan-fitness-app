import { useQuery } from '@tanstack/react-query'
import QRCode from 'qrcode'
import { staffBookingLinks, type StaffLink } from '../db/booking'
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
