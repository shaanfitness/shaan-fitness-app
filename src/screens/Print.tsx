import { useEffect, useRef, useState } from 'react'
import { useParams, useSearchParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { throwIf, useStudio } from '../db/studio'
import { amt, getSubscription, subscriptionReceipts, type Receipt } from '../db/billing'
import { fmtDay } from '../lib/dates'
import { useAuth } from '../auth'

// Printable invoice (with its receipts) and single receipt, opened in a new tab and printed. The same bill shows in
// the member app's pop-up after paying online (BillDoc, embedded), with Download PDF and Print.
export default function Print({ kind }: { kind: 'invoice' | 'receipt' }) {
  const { id = '' } = useParams()
  return <BillDoc kind={kind} id={id} />
}

export function BillDoc({ kind, id, embedded }: { kind: 'invoice' | 'receipt'; id: string; embedded?: boolean }) {
  const { data: studio } = useStudio()
  const receipt = useQuery({
    queryKey: ['print', 'receipt', id], enabled: kind === 'receipt',
    queryFn: async () => throwIf(await supabase.from('payment_overview').select('*').eq('id', id).single()) as Receipt & { subscription_id: string | null },
  })
  const subId = kind === 'invoice' ? id : receipt.data?.subscription_id ?? null
  const sub = useQuery({ queryKey: ['print', 'sub', subId], enabled: !!subId, queryFn: () => getSubscription(subId!) })
  const recs = useQuery({ queryKey: ['print', 'recs', subId], enabled: kind === 'invoice' && !!subId, queryFn: () => subscriptionReceipts(subId!) })
  // Who signs, asked of the database: a client can't read the team's records, so the names above come back empty for them.
  const signer = useQuery({ queryKey: ['print', 'signer', kind, id], retry: false, queryFn: async () => throwIf(await supabase.rpc('bill_signer', { p_kind: kind, p_id: id })) as string | null })
  const ready = !!studio && !signer.isLoading && (kind === 'invoice' ? sub.data && recs.data : receipt.data && (!subId || sub.data))
  // The front desk prints straight away; a client in the app gets the page with Download PDF and Print.
  const client = useAuth().user?.role === 'member'
  useEffect(() => { if (ready && !client && !embedded) setTimeout(() => window.print(), 300) }, [ready, client, embedded])
  const page = useRef<HTMLDivElement>(null)
  const [pdf, setPdf] = useState<'idle' | 'making' | 'failed'>('idle')

  if (!ready) return <p style={{ padding: 24 }} className={embedded ? 'text-muted' : undefined}>Preparing…</p>
  const s = sub.data
  const r = receipt.data
  const rows: Receipt[] = kind === 'invoice' ? (recs.data ?? []).filter((x) => x.status === 'paid') : r ? [r] : []
  // Who signs: the team member who made the sale or took the payment at the desk (or whose booking link the client
  // came through); "Website Enrolled" when the client booked and paid online on their own.
  const online = kind === 'invoice' ? /^Booked online/i.test(s?.note ?? '') : r?.mode === 'RazorPay' || /^Paid online/i.test(r?.note ?? '')
  const signedBy = signer.data ?? (kind === 'invoice' ? s?.bill_rep_name : r?.added_by_name) ?? (online ? 'Website Enrolled' : null)
  const fileNo = (kind === 'invoice' ? s?.invoice_no : r?.receipt_no) ?? id.slice(0, 8)
  const download = async () => {
    if (!page.current || pdf === 'making') return
    setPdf('making')
    try {
      const { downloadReceiptPdf } = await import('../site/book/receiptPdf')
      await downloadReceiptPdf(page.current, `Shaan-Fitness-${kind}-${fileNo.replace(/[^A-Za-z0-9-]+/g, '-')}.pdf`)
      setPdf('idle')
    } catch { setPdf('failed') }
  }
  return (
    <BillView kind={kind} embedded={embedded} pageRef={page} studio={{ ...studio!, gst_number: studio!.settings.gst?.number ?? null, terms: ((studio!.settings as unknown as { center?: { enrollment_terms?: string | null } }).center?.enrollment_terms ?? null) }} s={s ?? null} r={r ?? null}
      rows={rows} signedBy={signedBy} pdf={pdf} onDownload={() => { void download() }}
      onPrint={() => { if (embedded) window.open(`/print/${kind}/${id}`, '_blank'); else window.print() }} />
  )
}

export interface BillStudio { name: string; branch_name?: string | null; street1?: string | null; street2?: string | null; city?: string | null; state?: string | null; pincode?: string | null; mobile?: string | null; email?: string | null; gst_number?: string | null
  /** Fitness Center Settings › Enrollment Terms, printed on the invoice for the client to agree to (part 83). */ terms?: string | null }
export interface BillSub {
  invoice_no: string | null; invoice_date: string; member_name: string | null; client_code: string | null; member_phone?: string | null; member_country_code?: string | null
  member_email?: string | null; customer_address?: string | null; plan_name: string | null; trainer_name?: string | null; start_date: string; end_date: string
  selling_price: number; sign_up_fee: number; coupon_discount: number; igst: boolean; gst_rate: number; gst_amount: number; total_amount: number
  paid_amount: number; balance_amount: number; balance_due_date: string | null
}
export interface BillRow { id: string; receipt_no: string | null; receipt_date: string; kind: string; mode: string | null; reference?: string | null; amount: number }

// The bill as it's printed: the desk's print, the member app's pop-up, and the client's receipt link.
export function BillView({ kind, embedded, pageRef, studio, s, r, rows, signedBy, pdf, onDownload, onPrint }: {
  kind: 'invoice' | 'receipt'; embedded?: boolean; pageRef?: React.Ref<HTMLDivElement>; studio: BillStudio; s: BillSub | null; r: BillRow | null
  rows: BillRow[]; signedBy: string | null; pdf: 'idle' | 'making' | 'failed'; onDownload: () => void; onPrint: () => void
}) {
  const address = [studio.street1, studio.street2, studio.city, studio.state, studio.pincode].filter(Boolean).join(', ')
  const gstNo = studio.gst_number
  return (
    <div className={`print-page${embedded ? ' is-embedded' : ''}`} ref={pageRef}>
      <style>{`
        ${embedded ? '.print-page.is-embedded { background: #fff; border-radius: 14px; padding: 18px !important; overflow-x: auto; }' : 'body { background: #fff !important; color: #111 !important; }'}
        .print-page { max-width: 760px; margin: 0 auto; padding: 32px; font: 13px/1.5 system-ui, sans-serif; color: #111; }
        .print-page h1 { font-size: 22px; margin: 0; } .print-page table { width: 100%; border-collapse: collapse; margin-top: 16px; }
        .print-page th, .print-page td { border: 1px solid #ccc; padding: 6px 8px; text-align: left; } .print-page .r { text-align: right; }
        .print-page .muted { color: #555; } @media print { .noprint { display: none; } }
        /* On a phone (or in the app's pop-up) the bill stacks: heading under heading, each table row as a card.
           By the bill's own width, so the PDF (made at paper width) keeps the paper layout. */
        .print-page { container-type: inline-size; width: 100%; box-sizing: border-box; min-width: 0; }
        @container (max-width: 600px) {
          .print-page .bill-head { flex-direction: column; }
          .print-page .bill-head > .bill-no { text-align: left !important; }
          .print-page h1 { font-size: 19px; }
          .print-page table.stack, .print-page table.stack tbody, .print-page table.stack tr { display: block; width: 100%; }
          .print-page table.stack thead { display: none; }
          .print-page table.stack tr { border: 1px solid #ccc; border-radius: 10px; padding: 6px 12px; margin-top: 10px; }
          .print-page table.stack td { display: flex; justify-content: space-between; gap: 12px; border: 0; padding: 4px 0; text-align: right; overflow-wrap: anywhere; }
          .print-page table.stack td::before { content: attr(data-label); color: #555; font-weight: 600; text-align: left; flex: none; }
          .print-page table.stack td:empty { display: none; }
          .print-page .bill-sign { width: 200px !important; }
        }
      `}</style>
      <div className="bill-head" style={{ display: 'flex', justifyContent: 'space-between', gap: 16, alignItems: 'flex-start' }}>
        <div style={{ display: 'flex', gap: 12, alignItems: 'center' }}>
          <img src="/icon-192.png" alt="" width={56} height={56} style={{ borderRadius: 12 }} />
          <div><h1>{studio.name}{studio.branch_name ? ` (${studio.branch_name})` : ''}</h1>
            <div className="muted">{address}</div><div className="muted">{[studio.mobile, studio.email].filter(Boolean).join(' · ')}</div>
            {gstNo && <div className="muted">GSTIN: {gstNo}</div>}</div>
        </div>
        <div className="bill-no" style={{ textAlign: 'right' }}>
          <strong style={{ fontSize: 16 }}>{kind === 'invoice' ? (gstNo ? 'TAX INVOICE' : 'INVOICE') : 'RECEIPT'}</strong>
          {kind === 'invoice' && s && <><div>Invoice No: {s.invoice_no ?? '—'}</div><div>Invoice Date: {fmtDay(s.invoice_date, 'dd-MM-yyyy')}</div></>}
          {kind === 'receipt' && r && <><div>Receipt No: {r.receipt_no ?? '—'}</div><div>Date: {fmtDay(r.receipt_date, 'dd-MM-yyyy')}</div></>}
        </div>
      </div>
      {s && (
        <>
          <p style={{ marginTop: 20 }}><strong>Bill to:</strong> {s.member_name} ({s.client_code})<br />
            <span className="muted">{s.member_phone ? `${s.member_country_code ?? ''} ${s.member_phone}` : ''} {s.member_email ?? ''} {s.customer_address ?? ''}</span></p>
          <table className="stack">
            <thead><tr><th>Membership</th><th>Period</th><th className="r">Plan Price</th><th className="r">Sign Up Fee</th><th className="r">Discount</th><th className="r">Taxes</th><th className="r">Total</th></tr></thead>
            <tbody><tr>
              <td data-label="Membership">{s.plan_name}{s.trainer_name ? ` · Trainer: ${s.trainer_name}` : ''}</td>
              <td data-label="Period">{fmtDay(s.start_date, 'dd-MM-yyyy')} to {fmtDay(s.end_date, 'dd-MM-yyyy')}</td>
              <td data-label="Plan Price" className="r">{amt(s.selling_price)}</td><td data-label="Sign Up Fee" className="r">{amt(s.sign_up_fee)}</td><td data-label="Discount" className="r">{amt(s.coupon_discount)}</td>
              <td data-label="Taxes" className="r"><span>{s.igst ? `IGST ${s.gst_rate}%` : `CGST ${s.gst_rate / 2}% + SGST ${s.gst_rate / 2}%`}<br />{amt(s.gst_amount)}</span></td>
              <td data-label="Total" className="r"><strong>{amt(s.total_amount)}</strong></td>
            </tr></tbody>
          </table>
        </>
      )}
      <table className="stack">
        <thead><tr><th>Receipt No</th><th>Date</th><th>Method</th><th>Notes</th><th className="r">Amount</th></tr></thead>
        <tbody>
          {rows.map((x) => <tr key={x.id}><td data-label="Receipt No">{x.receipt_no}</td><td data-label="Date">{fmtDay(x.receipt_date, 'dd-MM-yyyy')}</td><td data-label="Method">{x.kind === 'write_off' ? 'Write Off' : x.mode}</td><td data-label="Notes">{x.reference ?? ''}</td><td data-label="Amount" className="r">{amt(x.amount)}</td></tr>)}
          {!rows.length && <tr><td colSpan={5} className="muted">No receipts.</td></tr>}
        </tbody>
      </table>
      {s && <p className="r" style={{ marginTop: 12 }}>Paid {amt(s.paid_amount)} · Balance {amt(s.balance_amount)}{s.balance_due_date && s.balance_amount > 0 ? ` (due ${fmtDay(s.balance_due_date, 'dd-MM-yyyy')})` : ''}</p>}
      {signedBy && (
        <div className="bill-sign" style={{ marginTop: 36, marginLeft: 'auto', width: 240, textAlign: 'center' }}>
          <style>{"@font-face { font-family: 'SF Sign'; src: url('/fonts/dancing-script-600.woff2') format('woff2'); font-weight: 400 700; font-display: block; }"}</style>
          <div style={{ fontFamily: "'SF Sign', 'Segoe Script', cursive", fontWeight: 600, fontSize: 26, color: '#1F3A8A', borderBottom: '1.5px solid #111', paddingBottom: 4 }}>{signedBy}</div>
          <div className="muted" style={{ marginTop: 4 }}>Authorised signature</div>
        </div>
      )}
      {kind === 'invoice' && studio.terms?.trim() && (
        <section style={{ marginTop: 24, pageBreakInside: 'avoid' }} data-enrollment-terms>
          <h3 style={{ margin: '0 0 6px', fontSize: 14 }}>Terms the client agrees to</h3>
          <p style={{ margin: 0, whiteSpace: 'pre-line', fontSize: 12 }}>{studio.terms.trim()}</p>
          <p style={{ margin: '18px 0 0', fontSize: 12 }}>Client’s signature: ______________________</p>
        </section>
      )}
      <p className="muted" style={{ marginTop: 32 }}>This is a computer generated document. Thank you for training with {studio.name}.</p>
      <div className="noprint" data-pdf-skip style={{ marginTop: 16, display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
        <button type="button" onClick={onDownload} disabled={pdf === 'making'}
          style={{ padding: '10px 18px', fontWeight: 700, background: '#111', color: '#fff', border: '1px solid #111', borderRadius: 10, cursor: 'pointer' }}>
          {pdf === 'making' ? 'Preparing PDF…' : 'Download PDF'}
        </button>
        <button type="button" onClick={onPrint} style={{ padding: '10px 18px', background: '#fff', color: '#111', border: '1px solid #bbb', borderRadius: 10, cursor: 'pointer' }}>Print</button>
        {pdf === 'failed' && <span role="alert" style={{ color: '#B3132A' }}>The PDF couldn't be made here. Use Print and choose "Save as PDF".</span>}
      </div>
    </div>
  )
}

// Collection / Sales report "PDF": a printable summary for a date range.
export function PrintReport({ kind }: { kind: 'collection' | 'sales' }) {
  const [params] = useSearchParams()
  const from = params.get('from') ?? ''
  const to = params.get('to') ?? ''
  const { data: studio } = useStudio()
  const rows = useQuery({
    queryKey: ['print', kind, from, to, studio?.id], enabled: !!studio,
    queryFn: async () => kind === 'collection'
      ? throwIf(await supabase.from('payment_overview').select('*').eq('studio_id', studio!.id).gte('receipt_date', from).lte('receipt_date', to).order('receipt_date').limit(20000)) as Record<string, any>[] // eslint-disable-line @typescript-eslint/no-explicit-any
      : throwIf(await supabase.from('subscription_overview').select('*').eq('studio_id', studio!.id).is('deleted_at', null).is('cancelled_at', null).gte('invoice_date', from).lte('invoice_date', to).order('invoice_date').limit(20000)) as Record<string, any>[], // eslint-disable-line @typescript-eslint/no-explicit-any
  })
  useEffect(() => { if (rows.data) setTimeout(() => window.print(), 400) }, [rows.data])
  if (!rows.data || !studio) return <p style={{ padding: 24 }}>Preparing…</p>
  const data = kind === 'collection' ? rows.data.filter((r) => r.status === 'paid' && r.kind === 'payment') : rows.data
  const amount = (r: Record<string, number>) => Number(kind === 'collection' ? r.amount : r.total_amount)
  const group = (key: (r: Record<string, any>) => string) => { // eslint-disable-line @typescript-eslint/no-explicit-any
    const m = new Map<string, { n: number; total: number }>()
    for (const r of data) { const k = key(r) || '—'; const x = m.get(k) ?? { n: 0, total: 0 }; x.n++; x.total += amount(r); m.set(k, x) }
    return [...m.entries()].sort((a, b) => b[1].total - a[1].total)
  }
  const total = data.reduce((t, r) => t + amount(r), 0)
  const sections: [string, [string, { n: number; total: number }][]][] = kind === 'collection'
    ? [['By payment method', group((r) => r.mode)], ['By day', group((r) => fmtDay(r.receipt_date, 'dd-MM-yyyy')).sort()], ['By plan', group((r) => r.plan_name ?? r.purpose)], ['By staff (receipt added by)', group((r) => r.added_by_name)]]
    : [['By plan', group((r) => r.plan_name)], ['New vs renewal', group((r) => (r.is_renewal ? 'Renewal' : 'New'))], ['By type', group((r) => (r.kind === 'pt' ? 'Personal training' : r.kind === 'trial' ? 'Trial' : 'Gym'))], ['By bill rep', group((r) => r.bill_rep_name)]]
  return (
    <div className="print-page">
      <style>{`body { background: #fff !important; color: #111 !important; } .print-page { max-width: 800px; margin: 0 auto; padding: 32px; font: 13px/1.5 system-ui, sans-serif; color: #111; }
        .print-page h1 { font-size: 20px; margin: 0; } .print-page h2 { font-size: 15px; margin: 20px 0 6px; } .print-page table { width: 100%; border-collapse: collapse; }
        .print-page th, .print-page td { border: 1px solid #ccc; padding: 5px 8px; text-align: left; } .print-page .r { text-align: right; } @media print { .noprint { display: none; } }`}</style>
      <h1>{studio.name}{studio.branch_name ? ` (${studio.branch_name})` : ''} — {kind === 'collection' ? 'Collection report' : 'Sales report'}</h1>
      <p>{fmtDay(from, 'dd MMM yyyy')} to {fmtDay(to, 'dd MMM yyyy')} · {data.length} {kind === 'collection' ? 'receipts' : 'invoices'} · Total <strong>{amt(total)}</strong></p>
      {sections.map(([title, list]) => (
        <div key={title}>
          <h2>{title}</h2>
          <table><thead><tr><th>{title.replace('By ', '')}</th><th className="r">Count</th><th className="r">Amount</th></tr></thead>
            <tbody>{list.map(([k, v]) => <tr key={k}><td>{k}</td><td className="r">{v.n}</td><td className="r">{amt(v.total)}</td></tr>)}</tbody></table>
        </div>
      ))}
      <button type="button" className="noprint" onClick={() => window.print()} style={{ marginTop: 16, padding: '8px 16px' }}>Print</button>
    </div>
  )
}
