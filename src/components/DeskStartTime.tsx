import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { fmtClock } from '../lib/clock'
import { fmtDate, money } from '../lib/format'
import { fmtDateTime } from '../lib/dates'
import { Notice } from './controls'
import { Sheet } from './ui'
import { useToast } from './toast'

// Client profile › Start time: the desk moves a client to any start time of their program (part 41). Clients move
// themselves only between same-price times; every other move is made here, with the price difference shown so the desk
// can collect it.
interface Option {
  id: string; program: string; program_name: string | null; label: string | null; start: string; end: string
  current: boolean; filled: boolean; left: number | null; price: number | null; same: boolean; diff: number | null
}
interface DeskTimes {
  plan: { id: string; name: string | null; starts: string; ends: string; term: string | null; state: string } | null
  current: { slot: string | null; name: string; start: string; end: string; price: number | null } | null
  trained_today: boolean
  options: Option[]
  history: { at: string; from: string | null; to: string | null; by: string | null; note: string | null; price_from: number | null; price_to: number | null }[]
}
const older = (m: string) => /could not find the function|schema cache/i.test(m)

function diffText(o: Option) {
  if (o.current) return 'Their time now'
  if (o.diff == null) return o.price != null ? money(o.price) : ''
  if (o.diff === 0 || o.same) return 'Same price'
  return o.diff > 0 ? `${money(o.diff)} more` : `${money(-o.diff)} less`
}

export function DeskStartTime({ memberId, name }: { memberId: string; name: string }) {
  const qc = useQueryClient()
  const toast = useToast()
  const [open, setOpen] = useState(false)
  const [pick, setPick] = useState<Option | null>(null)
  const [note, setNote] = useState('')
  const q = useQuery({
    queryKey: ['desk-times', memberId], retry: false,
    queryFn: async () => {
      const r = await supabase.rpc('desk_times', { p_member: memberId })
      if (r.error) { if (older(r.error.message)) return null; throw new Error(r.error.message) }
      return r.data as DeskTimes
    },
  })
  const move = useMutation({
    mutationFn: async (o: Option) => {
      const r = await supabase.rpc('desk_move_time', { p_member: memberId, p_slot: o.id, p_note: note.trim() || null })
      if (r.error) throw new Error(r.error.message)
      return r.data as DeskTimes
    },
    onSuccess: (d, o) => {
      qc.setQueryData(['desk-times', memberId], d)
      qc.invalidateQueries({ queryKey: ['entry-status', memberId] })
      qc.invalidateQueries({ queryKey: ['subscriptions'] })
      toast(`Moved to ${fmtClock(o.start)}`)
      setPick(null); setNote(''); setOpen(false)
    },
  })
  const d = q.data
  if (!d || !d.plan) return null
  const close = () => { setOpen(false); setPick(null); setNote(''); move.reset() }
  const groups = d.options.reduce<Record<string, Option[]>>((acc, o) => { (acc[o.program_name ?? o.program] ??= []).push(o); return acc }, {})

  return (
    <div className="flex flex-col gap-2" data-desk-time>
      <h2 className="eyebrow pt-2">Start time</h2>
      <p className="m-0 text-[13px]" data-desk-time-now>
        {d.current
          ? <><span className="font-semibold">{fmtClock(d.current.start)} to {fmtClock(d.current.end)}</span> · {d.current.name}</>
          : <span className="text-muted">No start time on their plan yet.</span>}
        <span className="block text-[12px] text-muted">{d.plan.name ?? 'Plan'}{d.plan.term ? ` (${d.plan.term})` : ''}, until {fmtDate(d.plan.ends, 'd MMM yyyy')}</span>
      </p>
      <button type="button" className="btn btn-sm self-start" onClick={() => setOpen(true)} data-desk-time-open>
        {d.current ? 'Move to another time' : 'Give them a start time'}
      </button>

      <Sheet open={open} onClose={close} title={pick ? 'Move start time' : 'Pick a start time'} wide>
        {!pick ? (
          <div className="flex flex-col gap-4">
            <p className="m-0 text-[13px] text-muted">
              Seats are counted for the rest of {name}’s plan. Prices are for their plan’s length{d.plan.term ? ` (${d.plan.term})` : ''}.
              {d.trained_today ? ' They trained today; the new time counts from now.' : ''}
            </p>
            {Object.entries(groups).map(([prog, list]) => (
              <div key={prog} className="flex flex-col gap-1">
                <h3 className="m-0 text-[13px] font-semibold text-muted">{prog}</h3>
                <ul className="m-0 flex list-none flex-col gap-1 p-0">
                  {list.map((o) => {
                    const full = !o.current && (o.left ?? 0) <= 0
                    return (
                      <li key={o.id}>
                        <button type="button" disabled={o.current || full} onClick={() => setPick(o)} data-desk-time-option={o.start}
                          className={`flex w-full items-center justify-between gap-3 rounded-xl border px-3 py-2.5 text-left text-[14px] ${o.current ? 'border-gold/60 bg-surface-3' : 'border-line hover:border-gold/50'} disabled:opacity-60`}>
                          <span>
                            <span className="font-semibold">{fmtClock(o.start)}</span>
                            <span className="text-muted"> to {fmtClock(o.end)}</span>
                            {o.filled && <span className="text-muted"> · Filled on the website</span>}
                          </span>
                          <span className="text-right text-[12px]">
                            <span className={`block font-semibold ${o.diff && o.diff > 0 ? 'text-gold' : ''}`}>{diffText(o)}</span>
                            {!o.current && <span className="block text-muted">{full ? 'Full' : `${o.left} ${o.left === 1 ? 'seat' : 'seats'} left`}</span>}
                          </span>
                        </button>
                      </li>
                    )
                  })}
                </ul>
              </div>
            ))}
            {d.options.length === 0 && <Notice>No start times are on sale for their program. Add them in Online booking.</Notice>}
          </div>
        ) : (
          <div className="flex flex-col gap-3">
            <p className="m-0 text-[14px]" data-desk-time-confirm>
              Move {name} {d.current ? <>from <b>{fmtClock(d.current.start)}</b> </> : ''}to <b>{fmtClock(pick.start)}</b>, from today to the end of their plan.
            </p>
            {pick.diff != null && pick.diff > 0 && !pick.same && (
              <Notice tone="warn">
                {fmtClock(pick.start)} costs {money(pick.diff)} more for their plan’s length ({money(pick.price ?? 0)} instead of {money(d.current?.price ?? 0)}).
                Moving doesn’t bill anything: collect the difference at the desk and write the receipt in the note.
              </Notice>
            )}
            {pick.diff != null && pick.diff < 0 && !pick.same && (
              <Notice>{fmtClock(pick.start)} costs {money(-pick.diff)} less for their plan’s length. Nothing is refunded by itself.</Notice>
            )}
            <p className="m-0 text-[12px] text-muted">Their seat, door QR window, reminders and fingerprint time move with them. They get an app notice and a WhatsApp.</p>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="desk-time-note">Note (optional)
              <input id="desk-time-note" className="input" value={note} maxLength={200} onChange={(e) => setNote(e.target.value)} placeholder="For example: paid ₹500 more, receipt 123" />
            </label>
            {move.error && <Notice tone="error">{(move.error as Error).message}</Notice>}
            <div className="flex flex-wrap gap-2">
              <button type="button" className="btn btn-gold" disabled={move.isPending} onClick={() => move.mutate(pick)} data-desk-time-move>
                {move.isPending ? 'Moving…' : `Move to ${fmtClock(pick.start)}`}
              </button>
              <button type="button" className="btn" onClick={() => { setPick(null); move.reset() }}>Back</button>
            </div>
          </div>
        )}
        {!pick && d.history.length > 0 && (
          <div className="mt-5 flex flex-col gap-1" data-desk-time-history>
            <h3 className="m-0 text-[13px] font-semibold text-muted">Earlier changes</h3>
            {d.history.map((h) => (
              <p key={h.at} className="m-0 text-[12px]">
                {fmtDateTime(h.at)}: {h.from ?? '—'} to {h.to ?? '—'}, {h.by ? `by ${h.by}` : 'in the app'}{h.note ? ` · ${h.note}` : ''}
              </p>
            ))}
          </div>
        )}
      </Sheet>
    </div>
  )
}
