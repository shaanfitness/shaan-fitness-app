import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { careLimits, careTeam, painReports, painSeen, setCareTeam } from '../db/careApps'
import { AVOID } from '../lib/coaching'
import { areaName, CARE, careKindOf, feelName, type CareLimit, type Pain } from '../lib/care'
import { fmtDay } from '../lib/dates'
import { Body } from './Body'
import { Checkbox, TextInput } from './controls'
import { useToast } from './toast'

// Pieces of a client's care that several apps show: their limits, their pain with an answer, and who looks after them.

export const avoidWords = (l: Pick<CareLimit, 'avoid'>) => l.avoid.map((a) => AVOID[a]?.[0] ?? a)

export function LimitCard({ l, children }: { l: CareLimit; children?: React.ReactNode }) {
  return (
    <li className="card flex flex-col gap-2 p-4" data-limit={l.id}>
      <div className="flex flex-wrap gap-1.5">{avoidWords(l).map((w) => <span key={w} className="chip chip-amber">No {w.toLowerCase()}</span>)}</div>
      {l.note && <p className="m-0 text-[15px]">{l.note}</p>}
      <p className="m-0 text-[13px] text-muted">{l.by}, {CARE[l.kind].who.toLowerCase()}. {l.until ? `Until ${fmtDay(l.until, 'd MMM')}.` : 'Until it’s lifted.'}</p>
      {children}
    </li>
  )
}

/** Pain on the body, newest first, each with its answer. Whoever trains or cares for the client can answer. */
export function PainPanel({ pain, memberId, first }: { pain: Pain[]; memberId: string; first: string }) {
  const qc = useQueryClient(), toast = useToast()
  const [words, setWords] = useState<Record<string, string>>({})
  const m = useMutation({
    mutationFn: ({ id, text }: { id: string; text?: string }) => painSeen(id, text),
    onSuccess: (_, v) => { for (const k of ['care-day', 'care-record', 'pain']) void qc.invalidateQueries({ queryKey: [k] }); void qc.invalidateQueries({ queryKey: ['care-record', memberId] }); toast(v.text ? `Sent to ${first}` : `${first} can see you’ve read it`) },
    onError: (e: Error) => toast(e.message),
  })
  if (!pain.length) return <p className="card m-0 p-5 text-[14px] text-muted" data-no-pain>{first} hasn’t reported any pain.</p>
  return (
    <div className="flex flex-wrap items-start gap-x-6 gap-y-4" data-pain-panel={pain.length}>
      <div className="mx-auto w-full max-w-[300px] flex-[1_1_240px]"><Body marks={pain.slice(0, 8)} /></div>
      <ol className="m-0 flex min-w-0 flex-[2_1_320px] list-none flex-col gap-2.5 p-0">
        {pain.slice(0, 12).map((p) => (
          <li key={p.id} className="card flex flex-col gap-2 p-4" data-pain={p.seen ? 'seen' : 'new'}>
            <div className="flex items-start justify-between gap-3">
              <div><b className="block text-[16px]">{areaName(p)}, {p.level} out of 10</b><span className="text-[13px] text-muted">{feelName(p.feel)}{p.doing ? `, during ${p.doing.toLowerCase()}` : ''}. {fmtDay(p.at, 'd MMM')}</span></div>
              {p.seen ? <span className="chip chip-green">Seen</span> : <span className="chip chip-red">New</span>}
            </div>
            {p.note && <p className="m-0 text-[14px]">“{p.note}”</p>}
            {p.answer ? <p className="m-0 border-l-2 border-gold pl-3 text-[14px]">{p.answer}</p> : (
              <form className="flex flex-wrap gap-2" onSubmit={(e) => { e.preventDefault(); const text = words[p.id]?.trim(); if (text) m.mutate({ id: p.id, text }) }}>
                <TextInput id={`ans-${p.id}`} className="min-w-[180px] flex-1" value={words[p.id] ?? ''} maxLength={500} onChange={(v) => setWords({ ...words, [p.id]: v })} placeholder="What should they do?" ariaLabel={`Answer ${first}`} />
                <button type="submit" className="btn-gold" disabled={!words[p.id]?.trim() || m.isPending}>Answer</button>
                {!p.seen && <button type="button" className="btn" disabled={m.isPending} onClick={() => m.mutate({ id: p.id })}>Just mark it seen</button>}
              </form>
            )}
          </li>
        ))}
      </ol>
    </div>
  )
}

/** The coach's view of a client's care: limits that are on (the workout maker already leaves those moves out) and pain. */
export function CoachCare({ memberId, first }: { memberId: string; first: string }) {
  const limits = useQuery({ queryKey: ['care-limits', memberId], queryFn: () => careLimits(memberId) })
  const pain = useQuery({ queryKey: ['pain', memberId], queryFn: () => painReports(memberId) })
  return (
    <div className="flex flex-col gap-6" data-coach-care>
      <section className="flex flex-col gap-2.5" aria-labelledby="cc-l"><h2 id="cc-l" className="m-0 text-[17px] font-bold">Limits</h2>
        {!limits.data?.length ? <p className="card m-0 p-5 text-[14px] text-muted">None. When a doctor or physiotherapist sets one, those moves leave {first}’s workouts by themselves.</p>
          : <><ul className="m-0 flex list-none flex-col gap-2.5 p-0">{limits.data.map((l) => <LimitCard key={l.id} l={l} />)}</ul><p className="m-0 text-[13px] text-muted">The workout and program makers leave these moves out. Only the person who set a limit can lift it.</p></>}
      </section>
      <section className="flex flex-col gap-2.5" aria-labelledby="cc-p"><h2 id="cc-p" className="m-0 text-[17px] font-bold">Pain</h2><PainPanel pain={pain.data ?? []} memberId={memberId} first={first} /></section>
    </div>
  )
}

/** On a client's profile: which doctor, physiotherapist and dietitian look after them. */
export function CareTeamCard({ studioId, memberId }: { studioId: string; memberId: string }) {
  const qc = useQueryClient(), toast = useToast()
  const q = useQuery({ queryKey: ['care-team', memberId], queryFn: () => careTeam(studioId, memberId) })
  const m = useMutation({ mutationFn: ({ id, on }: { id: string; on: boolean }) => setCareTeam(studioId, memberId, id, on), onSuccess: () => qc.invalidateQueries({ queryKey: ['care-team', memberId] }), onError: (e: Error) => toast(e.message) })
  if (!q.data?.staff.length) return null
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="ct-h" data-care-team>
      <div><h2 id="ct-h" className="m-0 text-[16px] font-bold">Care team</h2><p className="m-0 text-[13px] text-muted">They see this client in their own app, with what the client told us about their health.</p></div>
      {q.data.staff.map((s) => <Checkbox key={s.id} id={`ct-${s.id}`} checked={q.data.on.includes(s.id)} onChange={(on) => m.mutate({ id: s.id, on })} label={<>{s.full_name}, {CARE[careKindOf(s.employee_type)].who.toLowerCase()}</>} />)}
    </section>
  )
}
