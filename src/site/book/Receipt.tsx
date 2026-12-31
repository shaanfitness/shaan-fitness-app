import { useEffect, useRef, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { bookingCheck, bookingReceipt, bookingSetPassword, type BookingReceipt } from '../../db/booking'
import { startAuth, useAuth } from '../../auth'
import { prettyPhone, useSite, whatsappLink } from '../../db/site'
import { Ic } from '../art'
import { fill, PATHS } from '../content'
import { rupees } from '../data'
import { SiteLayout, useCopy } from '../layout'
import { pixelPurchase } from '../pixel'
import { BOOK_COPY, type BookCopy } from './copy'
import { clockOf, fmtDate } from './format'
import { downloadReceiptPdf } from './receiptPdf'
import { AccountPopup } from './AccountPopup'

// The receipt link (/booking/receipt/<token>): what the WhatsApp and email receipts point to. While a payment is
// still being confirmed it asks the database to check with Razorpay every few seconds; once paid, it is the receipt,
// downloaded as a PDF by itself right after paying, and with a button to download it again. It says whether the
// receipt has also gone out on WhatsApp and by email, and is signed by the website or the team member whose link the
// client came through ("Website Enrolled" otherwise). The client's app login was made when they paid: a pop-up asks
// them to choose its password, signs them in and opens the app on their purchases. The link itself is the key, so the
// mobile number shows only in part.

export default function ReceiptPage() {
  const { token = '' } = useParams()
  const { lang } = useCopy()
  const b = BOOK_COPY[lang]
  const site = useSite().data ?? null
  const [tries, setTries] = useState(0)
  const q = useQuery({
    queryKey: ['booking-receipt', token],
    queryFn: () => (tries === 0 ? bookingReceipt(token) : bookingCheck(token)),
    enabled: token.length >= 24,
    refetchInterval: (query) => {
      const d = query.state.data as BookingReceipt | null | undefined
      if (d?.status === 'held') return tries < 40 ? 4000 : false
      // Paid: look again for a minute while the receipt goes out on WhatsApp and by email.
      const going = (v?: string | null) => ['queued', 'sending'].includes(v ?? '')
      const waiting = d?.status === 'paid' && ((d.channels?.whatsapp && going(d.sent?.whatsapp)) || (d.channels?.email && going(d.sent?.email)))
      return waiting && query.state.dataUpdateCount < 12 ? 5000 : false
    },
  })
  useEffect(() => { if (q.data?.status === 'held') setTries((n) => n + 1) }, [q.dataUpdatedAt, q.data?.status])
  // Meta: paid. Once, and only where the payment started (pixelPurchase checks); the database sends it too, same ID.
  const paid = q.data?.status === 'paid' ? q.data : null
  useEffect(() => {
    if (!paid) return
    void pixelPurchase(paid.token, { value: Number(paid.amount), currency: 'INR', content_name: `${paid.program_name} · ${paid.term_label}`,
      content_ids: [`${paid.program}-${paid.term}`], content_type: 'product', content_category: paid.program, num_items: 1,
      ...(paid.receipt_no ? { order_id: paid.receipt_no } : {}) })
  }, [paid])
  useEffect(() => {
    document.title = `${b.receipt.receipt} | Shaan Fitness`
    const m = document.createElement('meta'); m.name = 'robots'; m.content = 'noindex'
    document.head.appendChild(m)
    return () => m.remove()
  }, [b])

  const r = q.data
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, fill(BOOK_COPY.en.receipt.waText, { no: r?.receipt_no ?? r?.token.slice(0, 8) ?? '' }))
  return (
    <SiteLayout>
      <section className="sf-book sf-receipt-page" aria-labelledby="sf-h1">
        <div className="sf-hero-bg" />
        <div className="sf-wrap">
          {token.length < 24 || (!q.isLoading && !r) ? (
            <Head title={b.receipt.notFound} sub="" b={b} />
          ) : q.isLoading || !r ? (
            <p className="sf-book-wait" role="status">{b.loading}</p>
          ) : r.status === 'paid' ? (
            <Paid r={r} b={b} lang={lang} wa={wa} />
          ) : r.status === 'held' ? (
            <div className="sf-receipt-head" role="status">
              <span className="sf-spinner" aria-hidden="true" />
              <h1 id="sf-h1" className="sf-h2">{b.receipt.pending}</h1>
              <p className="sf-lede">{tries > 8 ? b.receipt.slow : b.receipt.pendingSub}</p>
            </div>
          ) : r.status === 'requested' ? (
            r.plan?.request === 'restricted' ? <Head title={b.receipt.restricted} sub={b.receipt.restrictedSub} b={b} wa={wa} ok />
              : r.plan?.request === 'presale' ? <Head title={b.receipt.presale} sub={b.receipt.presaleSub} b={b} wa={wa} ok />
              : <Head title={b.receipt.requested} sub={b.receipt.requestedSub} b={b} wa={wa} ok />
          ) : (
            <Head title={b.receipt.expired} sub={b.receipt.expiredSub} b={b} wa={wa} again />
          )}
        </div>
      </section>
    </SiteLayout>
  )
}

function Head({ title, sub, b, wa, ok, again }: { title: string; sub: string; b: BookCopy; wa?: string | null; ok?: boolean; again?: boolean }) {
  return (
    <div className="sf-receipt-head">
      {ok && <Tick />}
      <h1 id="sf-h1" className="sf-h2">{title}</h1>
      {sub && <p className="sf-lede">{sub}</p>}
      <div className="sf-ctas">
        {again && <Link to={PATHS.book} className="sf-btn sf-btn-red">{b.receipt.again}</Link>}
        {wa && <a className="sf-btn" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}{b.receipt.whatsapp}</a>}
        <Link to="/" className="sf-btn">{b.receipt.home}</Link>
      </div>
    </div>
  )
}

const Tick = () => (
  <svg className="sf-tick" viewBox="0 0 64 64" aria-hidden="true"><circle cx="32" cy="32" r="30" fill="#E8283B" /><path className="sf-draw" d="m19 33 9 9 17-19" fill="none" stroke="#fff" strokeWidth="5" strokeLinecap="round" strokeLinejoin="round" /></svg>
)

function Paid({ r, b, lang, wa }: { r: BookingReceipt; b: BookCopy; lang: string; wa: string | null }) {
  const first = r.name.split(/\s+/)[0]
  const paper = useRef<HTMLElement>(null)
  const [pdf, setPdf] = useState<'idle' | 'making' | 'failed'>('idle')
  const auth = useAuth()
  const navigate = useNavigate()
  const login = r.login ?? null
  const canSet = !!login && login.can_set && login.state !== 'ready' && login.by === 'mobile'
  const [pwOpen, setPwOpen] = useState(false)
  const [signedIn, setSignedIn] = useState(false)
  const [openOn, setOpenOn] = useState('/app/memberships')
  const clientSignedIn = !!auth.user && auth.user.roles.every((x) => x.role === 'member')
  // The pop-up opens once, a moment after the receipt (and its PDF) appear.
  useEffect(() => {
    if (!canSet || clientSignedIn) return
    const t = window.setTimeout(() => setPwOpen(true), 1600)
    return () => window.clearTimeout(t)
  }, [r.token, canSet]) // eslint-disable-line react-hooks/exhaustive-deps
  // Signed in: once the app knows them, open it on their purchases.
  useEffect(() => {
    if (!signedIn) return
    if (clientSignedIn) { navigate(openOn, { replace: true }); return }
    const t = window.setTimeout(() => navigate('/app', { replace: true }), 8000)
    return () => window.clearTimeout(t)
  }, [signedIn, clientSignedIn, navigate, openOn])
  const createAccount = async (password: string) => {
    const res = await bookingSetPassword(r.token, password)
    if (res.payment_id) setOpenOn(`/app/memberships?receipt=${res.payment_id}`)
    const supabase = await startAuth()
    const { error } = await supabase.auth.signInWithPassword({ email: res.email, password })
    if (error) throw new Error(b.receipt.account.failed)
    setSignedIn(true)
  }
  const openApp = () => { if (clientSignedIn) navigate('/app/memberships'); else navigate('/login') }
  const download = async () => {
    if (!paper.current || pdf === 'making') return
    setPdf('making')
    try {
      await downloadReceiptPdf(paper.current, `Shaan-Fitness-receipt-${(r.receipt_no ?? r.token.slice(0, 8)).replace(/[^A-Za-z0-9-]+/g, '-')}.pdf`)
      setPdf('idle')
    } catch { setPdf('failed') }
  }
  // Straight after paying, the PDF downloads by itself once.
  // The mark is cleared only when the download starts, so a page that mounts twice still saves it (once).
  useEffect(() => {
    let wanted = false
    try { wanted = sessionStorage.getItem('sf-auto-pdf') === r.token } catch { /* private mode: the button is there */ }
    if (!wanted) return
    const t = window.setTimeout(() => {
      try { sessionStorage.removeItem('sf-auto-pdf') } catch { /* ignore */ }
      void download()
    }, 900)
    return () => window.clearTimeout(t)
  }, [r.token]) // eslint-disable-line react-hooks/exhaustive-deps
  const delivered = [
    r.channels?.whatsapp && r.sent?.whatsapp === 'sent' ? b.receipt.sentWa : r.channels?.whatsapp && ['queued', 'sending'].includes(r.sent?.whatsapp ?? '') ? b.receipt.sendingWa : null,
    r.channels?.email && r.sent?.email === 'sent' ? b.receipt.sentEmail : r.channels?.email && ['queued', 'sending'].includes(r.sent?.email ?? '') ? b.receipt.sendingEmail : null,
  ].filter(Boolean).join(' ')
  const long = (d: string) => fmtDate(d, lang, { day: 'numeric', month: 'long', year: 'numeric' })
  const paidOn = r.paid_at ? new Intl.DateTimeFormat(lang === 'te' ? 'te-IN' : 'en-IN', { day: 'numeric', month: 'long', year: 'numeric', hour: 'numeric', minute: '2-digit' }).format(new Date(r.paid_at)) : ''
  const general = r.plan.family === 'general'
  const term = general ? (Math.round((r.plan.days ?? 28) / 28) === 1 ? b.months.one : fill(b.months.many, { n: Math.round((r.plan.days ?? 28) / 28) })) : r.term_label
  const rows: [string, string][] = [
    [b.pay.program, r.program_name],
    [b.pay.length, `${term} · ${fill(b.times.days, { n: r.plan.days ?? 0 })}${r.plan.sessions ? ` · ${fill(b.times.sessions, { n: r.plan.sessions })}` : ''}`],
    [b.pay.time, r.plan.start && r.plan.end ? `${r.plan.label ?? ''} · ${clockOf(r.plan.start)}–${clockOf(r.plan.end)}` : r.slot_text],
    [b.receipt.period, `${long(r.start_date)} – ${long(r.end_date)}`],
  ]
  if (r.plan.extension_days) rows.push(['', fill(b.times.ext, { n: r.plan.extension_days })])
  if (r.plan.steam) rows.push([b.pay.steam, r.plan.steam])
  // A deposit (part 68): the plan's price, and the balance with its date (or that it has been paid since).
  const deposit = r.full_price != null && r.full_price > r.amount
  if (deposit) {
    rows.push([b.receipt.planPrice, rupees(r.full_price!)])
    rows.push(r.balance_left === 0 ? [b.receipt.balancePaid, rupees(r.full_price! - r.amount)]
      : [fill(b.receipt.balance, { date: r.balance_due ? long(r.balance_due) : '' }), rupees(r.balance_left ?? r.full_price! - r.amount)])
  }
  return (
    <div className="sf-receipt">
      <div className="sf-receipt-head sf-noprint">
        <Tick />
        <h1 id="sf-h1" className="sf-h2">{fill(b.receipt.paid, { name: first })}</h1>
        <p className="sf-lede">{deposit ? b.receipt.depositSub : b.receipt.paidSub}{delivered ? ` ${delivered}` : ''}</p>
        <div className="sf-ctas">
          <button type="button" className="sf-btn sf-btn-red" onClick={download} disabled={pdf === 'making'} aria-busy={pdf === 'making'}>
            {Ic.download(18)}{pdf === 'making' ? b.receipt.downloading : b.receipt.download}
          </button>
          <button type="button" className="sf-btn" onClick={() => window.print()}>{b.receipt.save}</button>
          {wa && <a className="sf-btn" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}{b.receipt.whatsapp}</a>}
          {canSet && !clientSignedIn && <button type="button" className="sf-btn" onClick={() => setPwOpen(true)}>{Ic.lock(18)}{b.receipt.account.setUp}</button>}
          {(login?.state === 'ready' || clientSignedIn) && (
            <button type="button" className="sf-btn" onClick={openApp}>{Ic.external(18)}{login?.by === 'email' && !clientSignedIn ? b.receipt.account.signInEmail : b.receipt.account.open}</button>
          )}
        </div>
        {pdf === 'failed' && <p className="sf-form-err" role="alert">{b.receipt.pdfFailed}</p>}
      </div>

      <article ref={paper} className="sf-paper" aria-label={b.receipt.receipt}>
        <header className="sf-paper-head">
          <div>
            <img src="/icon-192.png" alt="" width={48} height={48} />
            <div>
              <p className="sf-paper-studio">{r.studio.name}{r.studio.branch ? ` (${r.studio.branch})` : ''}</p>
              <p className="sf-paper-muted">{r.studio.address}</p>
              <p className="sf-paper-muted">{[r.studio.phone ? prettyPhone(r.studio.phone) : null, r.studio.email].filter(Boolean).join(' · ')}</p>
              {r.studio.gstin && <p className="sf-paper-muted">GSTIN {r.studio.gstin}</p>}
            </div>
          </div>
          <div className="sf-paper-no">
            <p className="sf-paper-kind">{b.receipt.receipt}</p>
            <p>{b.receipt.receiptNo} <b>{r.receipt_no ?? '—'}</b></p>
            {r.invoice_no && <p>{b.receipt.invoiceNo} {r.invoice_no}</p>}
            <p>{b.receipt.paidOn} {paidOn}</p>
          </div>
        </header>
        <dl className="sf-paper-to">
          <div><dt>{b.receipt.billed}</dt><dd>{r.name}{r.member_code ? ` · ${b.receipt.memberNo} ${r.member_code}` : ''}</dd></div>
          <div><dt>{b.pay.phone}</dt><dd>{r.phone}{r.email ? ` · ${r.email}` : ''}</dd></div>
        </dl>
        <dl className="sf-paper-rows">{rows.map(([k, v], i) => <div key={i}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>
        <div className="sf-paper-total">
          <span>{deposit ? b.receipt.deposit : b.receipt.amount}</span>
          <span>{!deposit && r.general_price && r.general_price > r.amount && <s>{rupees(r.general_price)}</s>}<b>{rupees(r.amount)}</b></span>
        </div>
        <p className="sf-paper-muted">
          {b.receipt.method}: Razorpay{r.method ? ` (${b.methods[r.method] ?? r.method})` : ''} · {b.receipt.ref} {r.payment_ref}. {b.receipt.taxNote}
        </p>
        {r.founding && <p className="sf-paper-founding">{Ic.star(16)}{b.receipt.founding}</p>}
        <div className="sf-paper-sign">
          <span className="sf-paper-signname">{r.signed_by ?? 'Website Enrolled'}</span>
          <span className="sf-paper-muted">{b.receipt.signedBy}</span>
        </div>
      </article>

      {canSet && <AccountPopup open={pwOpen && !signedIn} b={b} mobile={r.phone} onClose={() => { setPwOpen(false); window.setTimeout(() => paper.current?.scrollIntoView({ behavior: 'smooth', block: 'start' }), 120) }} onCreate={createAccount} />}

      <div className="sf-receipt-next sf-noprint">
        <h2 className="sf-h3">{b.receipt.next}</h2>
        <ol>{b.receipt.steps.map((s) => <li key={s}>{s}</li>)}</ol>
      </div>
    </div>
  )
}
