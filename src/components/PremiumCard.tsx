import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { memberPremium, premiumGrant } from '../db/healthCheck'
import { fmtDay } from '../lib/dates'
import { money } from '../lib/format'
import { Notice, Select, TextInput } from './controls'
import { useToast } from './toast'

// Client profile › App Premium (part 52): until when the client has it, and the desk gives it (paid at the desk, or free).
type How = 'cash' | 'upi' | 'card' | 'free'
export function PremiumCard({ memberId, name }: { memberId: string; name: string }) {
  const qc = useQueryClient()
  const toast = useToast()
  const q = useQuery({ queryKey: ['member-premium', memberId], queryFn: () => memberPremium(memberId) })
  const [open, setOpen] = useState(false)
  const [term, setTerm] = useState('')
  const [how, setHow] = useState<How>('cash')
  const [amount, setAmount] = useState('')
  const [note, setNote] = useState('')
  const terms = q.data?.terms ?? []
  const t = terms.find((x) => x.code === term) ?? terms[0]
  const give = useMutation({
    mutationFn: () => premiumGrant(memberId, t!.code, how, how === 'free' ? 0 : amount.trim() === '' ? null : Number(amount), note.trim() || null),
    onSuccess: async (r) => {
      toast(`App Premium on for ${name.split(' ')[0]}: ${fmtDay(r.starts, 'd MMM yyyy')} – ${fmtDay(r.ends, 'd MMM yyyy')}`)
      setOpen(false); setNote(''); setAmount('')
      await qc.invalidateQueries({ queryKey: ['member-premium', memberId] })
      await qc.invalidateQueries({ queryKey: ['premium-admin'] })
    },
    onError: (e: Error) => toast(e.message),
  })
  if (q.isLoading || q.error || !q.data) return null
  const d = q.data
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="client-premium-h" data-client-premium>
      <h2 id="client-premium-h" className="eyebrow">App Premium</h2>
      <p className="m-0 text-[14px]" data-premium-state>
        {d.until ? <>On until <b>{fmtDay(d.until, 'd MMM yyyy')}</b>.</> : d.tier === 'coaching' ? 'Not bought. They’re on a coaching plan, which includes everything in Premium.' : 'Not on Premium: the app gives them Basic (general) plans.'}
      </p>
      {!open ? (
        <button type="button" className="btn btn-sm self-start" disabled={!terms.length} onClick={() => { setOpen(true); setTerm(terms[0]?.code ?? '') }} data-premium-give>{d.until ? 'Add more Premium' : 'Give App Premium'}</button>
      ) : (
        <div className="flex flex-col gap-2">
          <div className="grid gap-2 sm:grid-cols-3">
            <label className="flex flex-col gap-1 text-[12px] font-semibold">Length
              <Select small value={t?.code ?? ''} onChange={setTerm} options={terms.map((x) => ({ value: x.code, label: `${x.label} · ${money(Number(x.price))}` }))} ariaLabel="Length" /></label>
            <label className="flex flex-col gap-1 text-[12px] font-semibold">Paid by
              <Select small value={how} onChange={(v) => setHow(v as How)} options={[{ value: 'cash', label: 'Cash' }, { value: 'upi', label: 'UPI' }, { value: 'card', label: 'Card' }, { value: 'free', label: 'Free (no charge)' }]} ariaLabel="Paid by" /></label>
            {how !== 'free' && <label className="flex flex-col gap-1 text-[12px] font-semibold">Amount ₹
              <TextInput small inputMode="decimal" value={amount} onChange={setAmount} placeholder={t ? String(t.price) : ''} ariaLabel="Amount" /></label>}
          </div>
          <label className="flex flex-col gap-1 text-[12px] font-semibold">Note (optional)
            <TextInput small value={note} onChange={setNote} maxLength={300} placeholder="e.g. paid with the Elite plan" ariaLabel="Note" /></label>
          <Notice>Premium starts today, or the day after their current Premium ends.</Notice>
          <div className="flex gap-2">
            <button type="button" className="btn-gold btn-sm" disabled={give.isPending || !t} onClick={() => give.mutate()} data-premium-confirm>Give Premium</button>
            <button type="button" className="btn btn-sm" onClick={() => setOpen(false)}>Cancel</button>
          </div>
        </div>
      )}
    </section>
  )
}
