import { useEffect, useRef, useState } from 'react'
import { useParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { BillView, type BillRow, type BillStudio, type BillSub } from './Print'

// The client's own receipt, opened from the link in their bill message (www.shaanfitness.com/receipt/…). No sign-in:
// the link is the key. Shows the bill and its receipts, with Download PDF and Print.
interface BillReceipt { studio: BillStudio; bill: BillSub & { cancelled: boolean }; receipts: BillRow[]; signed_by: string | null }

export default function BillLink() {
  const { token = '' } = useParams()
  const q = useQuery({
    queryKey: ['bill-link', token], retry: 1,
    queryFn: async () => {
      const r = await supabase.rpc('bill_receipt', { p_token: token })
      if (r.error) throw new Error(r.error.message)
      return r.data as BillReceipt | null
    },
  })
  const page = useRef<HTMLDivElement>(null)
  const [pdf, setPdf] = useState<'idle' | 'making' | 'failed'>('idle')
  useEffect(() => { document.title = q.data ? `Receipt · ${q.data.studio.name}` : 'Receipt' }, [q.data])
  const box = { maxWidth: 520, margin: '15vh auto', padding: 24, font: '15px/1.6 system-ui, sans-serif', color: '#111', textAlign: 'center' as const }
  if (q.isLoading) return <div style={box}>Opening your receipt…</div>
  if (q.isError) return <div style={box} role="alert">The receipt couldn’t open just now. Check your connection and try the link again.</div>
  const d = q.data
  if (!d) return <div style={box} role="alert">This receipt link isn’t valid. Ask the front desk to send it again.</div>
  const download = async () => {
    if (!page.current || pdf === 'making') return
    setPdf('making')
    try {
      const { downloadReceiptPdf } = await import('../site/book/receiptPdf')
      await downloadReceiptPdf(page.current, `${d.studio.name.replace(/[^A-Za-z0-9]+/g, '-')}-invoice-${(d.bill.invoice_no ?? 'bill').replace(/[^A-Za-z0-9-]+/g, '-')}.pdf`)
      setPdf('idle')
    } catch { setPdf('failed') }
  }
  return (
    <div style={{ background: '#fff', minHeight: '100dvh' }} data-bill-link>
      <style>{'body { background: #fff !important; color: #111 !important; }'}</style>
      {d.bill.cancelled && <p role="status" style={{ maxWidth: 760, margin: '0 auto', padding: '16px 32px 0', color: '#B3132A', font: '600 14px system-ui, sans-serif' }}>This bill was cancelled.</p>}
      <BillView kind="invoice" pageRef={page} studio={d.studio} s={d.bill} r={null} rows={d.receipts.filter((x) => x.kind !== 'refund')}
        signedBy={d.signed_by} pdf={pdf} onDownload={() => { void download() }} onPrint={() => window.print()} />
    </div>
  )
}
