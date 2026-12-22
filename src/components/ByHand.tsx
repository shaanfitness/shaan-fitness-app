import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { Link } from 'react-router-dom'
import { markByHand, messagesByHand, type ByHandItem } from '../db/messages'
import { waLink } from '../lib/format'
import { fmtDate } from '../lib/format'
import { Icon } from './ui'

// When WhatsApp can't send (the Green API plan used up, the service off), every message that's waiting shows here:
// receipts for bills, welcomes for enquiries, login links, reminders. One tap opens WhatsApp on this device with the
// message ready; the app then never sends it again. Nothing shows while WhatsApp is working.
const WHAT: Record<string, string> = {
  bill: 'Receipt for a bill', enquiry: 'Welcome for an enquiry', paid_balance: 'Payment received', account: 'App login link',
  birthday: 'Birthday wish', balance_due: 'Balance reminder', on_expiry: 'Plan ends today', before_expiry: 'Renewal reminder',
  after_expiry: 'Plan ended', irregular: 'We miss you', bulk: 'Message to many', single: 'Message', session: 'Session', door: 'Door',
}

export function ByHandPanel({ studioId, compact }: { studioId: string; compact?: boolean }) {
  const qc = useQueryClient()
  const [all, setAll] = useState(false)
  const q = useQuery({ queryKey: ['by-hand', studioId], queryFn: () => messagesByHand(studioId), refetchInterval: 120_000, retry: false })
  const mark = useMutation({
    mutationFn: ({ id, action }: { id: string; action: 'sent' | 'skip' }) => markByHand(id, action),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['by-hand', studioId] }),
  })
  const items = q.data?.items ?? []
  if (!items.length) return null
  const shown = all ? items : items.slice(0, compact ? 3 : 5)
  return (
    <section className={`card flex flex-col gap-3 border-gold/60 p-5 ${compact ? '' : 'mx-5 mt-4 lg:mx-8'}`} aria-labelledby="by-hand-h" data-by-hand>
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0">
          <h2 id="by-hand-h" className="m-0 text-[17px] font-bold">{items.length} WhatsApp {items.length === 1 ? 'message is' : 'messages are'} waiting</h2>
          <p className="m-0 mt-1 text-[13px] text-muted">{q.data?.why ?? 'WhatsApp couldn’t send these.'} Send each from this device: one tap opens WhatsApp with the message ready.</p>
        </div>
        {!compact && <Link to="/whatsapp/qr" className="btn btn-sm">WhatsApp connection</Link>}
      </div>
      <ul className="m-0 flex list-none flex-col gap-2 p-0">
        {shown.map((m) => <Row key={m.id} m={m} busy={mark.isPending && mark.variables?.id === m.id} onMark={(action) => mark.mutate({ id: m.id, action })} />)}
      </ul>
      {items.length > shown.length && <button type="button" className="btn btn-sm self-start" onClick={() => setAll(true)}>Show all {items.length}</button>}
    </section>
  )
}

function Row({ m, busy, onMark }: { m: ByHandItem; busy: boolean; onMark: (a: 'sent' | 'skip') => void }) {
  return (
    <li className="flex flex-col gap-2 rounded-xl bg-surface-2 p-3 sm:flex-row sm:items-center" data-by-hand-item={m.source}>
      <div className="min-w-0 flex-1">
        <div className="flex flex-wrap items-baseline gap-x-2 text-[14px]"><strong>{m.to_name ?? m.to_address}</strong>
          <span className="text-[12px] text-muted">{WHAT[m.source] ?? m.source} · {fmtDate(m.created_at, 'd MMM, h:mm a')}</span></div>
        <p className="m-0 mt-1 line-clamp-2 text-[13px] text-ink-soft">{m.body.replace(/\s+/g, ' ')}</p>
      </div>
      <div className="flex flex-none gap-2">
        <a className="btn-gold btn-sm no-underline" href={waLink(m.to_address, m.body)} target="_blank" rel="noopener noreferrer" data-send-by-hand
          onClick={() => onMark('sent')} aria-disabled={busy}><Icon name="whatsapp" size={15} />Send on WhatsApp</a>
        <button type="button" className="btn btn-sm" disabled={busy} onClick={() => onMark('skip')}>Not needed</button>
      </div>
    </li>
  )
}
