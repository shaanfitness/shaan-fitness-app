import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { atRiskCheckNow, atRiskClients, atRiskHandle, type RiskRow } from '../db/risk'
import { fmtDay } from '../lib/dates'
import { ContactButtons } from './client'
import { Icon, Sheet } from './ui'

// Clients at risk (part 77): who may be slipping away, why, and one tap to reach them. The desk sees everyone; a coach
// sees the clients they train. Coming back or renewing takes them off by themselves.

const LEVEL: Record<number, [string, string]> = { 3: ['Urgent', 'chip-red'], 2: ['At risk', 'chip-amber'], 1: ['Watch', 'chip-muted'] }

/** The words for the client, warm and short (thanks, never sorry). */
function nudge(r: RiskRow) {
  const first = r.member.first || r.member.name.split(' ')[0]
  const codes = r.reasons.map((x) => x.code)
  if (codes.includes('never')) return `Hi ${first}, thank you for joining Shaan Fitness! We're keeping your spot ready${r.time ? ` at ${r.time}` : ''}. When would you like to come in for your first session?`
  if (codes.includes('away')) return `Hi ${first}, we've missed you at Shaan Fitness! Everything okay? Your spot${r.time ? ` at ${r.time}` : ''} is waiting, and we'll ease you back in.`
  if (codes.includes('slowing')) return `Hi ${first}, thank you for training with us! We noticed it's been harder to come in lately. Is a different time easier for you? We'll plan around it.`
  return `Hi ${first}, thank you for training with us! Your plan ends ${r.plan_end ? fmtDay(r.plan_end, 'd MMM') : 'soon'}. Shall we keep your spot going?`
}

export function AtRiskPanel({ studioId, coach = false, limit }: { studioId: string; coach?: boolean; limit?: number }) {
  const qc = useQueryClient()
  const q = useQuery({ queryKey: ['at-risk', studioId], queryFn: () => atRiskClients(studioId), staleTime: 60_000 })
  const [talk, setTalk] = useState<RiskRow | null>(null)
  const [note, setNote] = useState('')
  const [showAll, setShowAll] = useState(false)
  const [snoozedOpen, setSnoozedOpen] = useState(false)
  const done = () => qc.invalidateQueries({ queryKey: ['at-risk', studioId] })
  const act = useMutation({
    mutationFn: (p: { id: string; action: 'talked' | 'snooze' | 'unsnooze'; note?: string; days?: number }) => atRiskHandle(p.id, p.action, p.note, p.days),
    onSuccess: () => { setTalk(null); setNote(''); done(); qc.invalidateQueries({ queryKey: ['alerts'] }) },
  })
  const check = useMutation({ mutationFn: () => atRiskCheckNow(studioId), onSuccess: done })
  const d = q.data
  const open = (d?.open ?? []).filter((r) => !r.snoozed)
  const snoozed = (d?.open ?? []).filter((r) => r.snoozed)
  const shown = showAll || !limit ? open : open.slice(0, limit)
  const urgent = open.filter((r) => r.level === 3).length
  return (
    <section aria-labelledby="atrisk-h" className="flex flex-col gap-3" data-at-risk>
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 id="atrisk-h" className="m-0 text-[17px] font-bold">{coach ? 'Your clients at risk' : 'Clients at risk'}{open.length > 0 && <span className="ms-2 text-muted">{open.length}</span>}</h2>
          <p className="m-0 text-[12px] text-muted">
            {d?.checked ? `Checked ${d.checked === d.today ? 'this morning' : fmtDay(d.checked, 'EEE d MMM')}` : 'Checked every morning at 9:15'}
            {urgent > 0 ? ` · ${urgent} urgent` : ''}
            {d && d.wins.length > 0 ? ` · ${d.wins.length} back in the last 2 weeks` : ''}
          </p>
        </div>
        {d?.desk && !coach && <button type="button" className="btn btn-sm" disabled={check.isPending} onClick={() => check.mutate()} data-risk-check>{check.isPending ? 'Checking…' : 'Check now'}</button>}
      </div>
      {q.error && <p className="m-0 text-[13px] text-amber" role="status">{(q.error as Error).message}</p>}
      {check.error && <p className="m-0 text-[13px] text-red" role="alert">{(check.error as Error).message}</p>}
      {d && open.length === 0 && <div className="card p-4 text-[14px] text-muted">No one at risk right now.{d.wins.length > 0 ? ` ${d.wins.map((w) => w.name.split(' ')[0]).slice(0, 4).join(', ')} ${d.wins.length === 1 ? 'is' : 'are'} back.` : ''}</div>}
      <div className="grid gap-3 md:grid-cols-2">
        {shown.map((r) => (
          <article key={r.id} className={`card flex flex-col gap-2 p-4 ${r.level === 3 ? 'border-red/40' : r.level === 2 ? 'border-amber/40' : ''}`} data-risk={r.member.id} data-level={r.level}>
            <div className="flex items-start justify-between gap-2">
              <div className="min-w-0">
                <Link to={`/clients/${r.member.id}`} className="block truncate font-semibold text-ink no-underline hover:text-gold">{r.member.name}</Link>
                <span className="text-[12px] text-muted">{[r.plan, r.time, r.trainer && !coach ? `Trainer ${r.trainer}` : null].filter(Boolean).join(' · ')}</span>
              </div>
              <span className={`chip shrink-0 ${LEVEL[r.level][1]}`}>{LEVEL[r.level][0]}</span>
            </div>
            <ul className="m-0 flex list-none flex-col gap-0.5 p-0 text-[13px]">{r.reasons.map((x) => <li key={x.code}>{x.text}</li>)}</ul>
            {r.handled_at && <p className="m-0 text-[12px] text-muted">{r.handled_by ?? 'Team'}, {fmtDay(r.handled_at.slice(0, 10), 'd MMM')}: {r.handled_note ?? 'talked to them'}</p>}
            <div className="flex flex-wrap items-center gap-2">
              <ContactButtons countryCode={r.member.country_code} phone={r.member.phone} message={nudge(r)} />
              <button type="button" className="btn btn-sm" onClick={() => { setTalk(r); setNote('') }} data-risk-talked>Talked to them</button>
              <button type="button" className="btn btn-sm" disabled={act.isPending} onClick={() => act.mutate({ id: r.id, action: 'snooze', days: 7 })} data-risk-snooze>Snooze 7 days</button>
            </div>
          </article>
        ))}
      </div>
      {limit && open.length > limit && !showAll && <button type="button" className="btn btn-sm self-start" onClick={() => setShowAll(true)}>Show all {open.length}</button>}
      {snoozed.length > 0 && (
        <div>
          <button type="button" className="text-[13px] font-semibold text-muted underline" aria-expanded={snoozedOpen} onClick={() => setSnoozedOpen(!snoozedOpen)}>Snoozed ({snoozed.length})</button>
          {snoozedOpen && <ul className="m-0 mt-2 flex list-none flex-col gap-1 p-0 text-[13px]">
            {snoozed.map((r) => <li key={r.id} className="flex items-center gap-2"><Link to={`/clients/${r.member.id}`}>{r.member.name}</Link>
              <span className="text-muted">until {fmtDay(r.snooze_until!, 'd MMM')}</span>
              <button type="button" className="text-[12px] text-gold underline" onClick={() => act.mutate({ id: r.id, action: 'unsnooze' })}>Bring back</button></li>)}
          </ul>}
        </div>
      )}
      <Sheet open={!!talk} onClose={() => setTalk(null)} title={talk ? `Talked to ${talk.member.first || talk.member.name}` : ''}>
        {talk && (
          <form className="flex flex-col gap-3" onSubmit={(e) => { e.preventDefault(); act.mutate({ id: talk.id, action: 'talked', note }) }}>
            <label className="flex flex-col gap-1 text-[13px] font-semibold">What did they say?
              <textarea className="input min-h-[90px]" value={note} maxLength={500} onChange={(e) => setNote(e.target.value)} placeholder="Back on Monday at 7:30" autoFocus data-risk-note />
            </label>
            {act.error && <p className="m-0 text-[13px] text-red" role="alert">{(act.error as Error).message}</p>}
            <button type="submit" className="btn-gold" disabled={act.isPending}><Icon name="check" size={16} />Save</button>
          </form>
        )}
      </Sheet>
    </section>
  )
}
