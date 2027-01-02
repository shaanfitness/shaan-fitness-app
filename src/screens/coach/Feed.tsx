import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import type { CoachClient } from '../../db/coaching'
import { clientFeed, type FeedRow } from '../../db/feed'
import { fmtDay, fmtTime, plusDays, studioToday } from '../../lib/dates'
import { Avatar, Icon } from '../../components/ui'

// Coach home: plans that end this week (each opens the client's plan), and what the clients just did.

const did = (r: FeedRow) => r.kind === 'in' ? 'checked in'
  : r.kind === 'workout' ? `did ${r.n} ${r.n === 1 ? 'exercise' : 'exercises'}`
  : r.kind === 'food' ? `logged ${r.n} ${r.n === 1 ? 'food' : 'foods'}, ${Math.round(r.total).toLocaleString('en-IN')} kcal`
  : `weighed ${r.total.toLocaleString('en-IN', { maximumFractionDigits: 1 })} kg`
const TAB = { in: 'brief', workout: 'workout', food: 'diet', weight: 'brief' } as const

export function PlansEnding({ clients }: { clients: CoachClient[] }) {
  const today = studioToday()
  const rows = clients.flatMap((c) => ([['workout', c.workout], ['diet', c.diet]] as const)
    .flatMap(([kind, p]) => (p?.coach && p.ends && p.ends >= plusDays(today, -7) && p.ends <= plusDays(today, 7) ? [{ c, kind, ends: p.ends }] : [])))
    .sort((a, b) => a.ends.localeCompare(b.ends))
  if (!rows.length) return null
  return (
    <section aria-labelledby="ending-h" className="flex flex-col gap-2.5" data-plans-ending={rows.length}>
      <h2 id="ending-h" className="m-0 text-[17px] font-bold">Plans ending <span className="text-muted">{rows.length}</span></h2>
      <div className="card overflow-hidden">
        {rows.map(({ c, kind, ends }) => (
          <Link key={c.id + kind} to={`/coach/clients/${c.id}?tab=${kind}`} className="row text-ink no-underline hover:text-gold">
            <span className="min-w-0 flex-1"><b className="block truncate text-[14px]">{c.name}</b><span className="text-[13px] text-muted">{kind === 'workout' ? 'Workout' : 'Diet'} {ends < today ? 'ended' : ends === today ? 'ends today' : 'ends'}{ends === today ? '' : ` ${fmtDay(ends, 'EEE d MMM')}`}</span></span>
            <span className="text-[13px] font-semibold">Make the next</span><Icon name="chevronRight" size={16} />
          </Link>
        ))}
      </div>
    </section>
  )
}

export function ClientFeed({ clients }: { clients: CoachClient[] }) {
  const today = studioToday()
  const from = plusDays(today, -2)
  const [all, setAll] = useState(false)
  // The newest 150 clients are plenty for one coach, and keep the request short.
  const ids = clients.slice(0, 150).map((c) => c.id)
  const q = useQuery({ queryKey: ['client-feed', from, ids.length], queryFn: () => clientFeed(ids, from), enabled: ids.length > 0, refetchInterval: 60_000 })
  if (!ids.length) return null
  const rows = q.data ?? []
  const shown = all ? rows.slice(0, 60) : rows.slice(0, 6)
  const day = (at: string) => { const d = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Kolkata' }).format(new Date(at)); return d === today ? '' : d === plusDays(today, -1) ? 'Yesterday, ' : `${fmtDay(d, 'EEE')}, ` }
  return (
    <section aria-labelledby="feed-h" className="flex flex-col gap-2.5" data-client-feed={rows.length}>
      <h2 id="feed-h" className="m-0 text-[17px] font-bold">What your clients just did</h2>
      {q.error && <p className="m-0 text-[13px] text-red" role="alert">{(q.error as Error).message}</p>}
      <div className="card overflow-hidden">
        {q.isSuccess && !rows.length && <p className="m-0 p-5 text-[14px] text-muted">Nothing since {fmtDay(from, 'EEEE')}. Check-ins, workouts, food and weigh-ins show here as they happen.</p>}
        {shown.map((r) => {
          const c = clients.find((x) => x.id === r.member)
          if (!c) return null
          return (
            <Link key={r.key} to={`/coach/clients/${c.id}?tab=${TAB[r.kind]}`} className="row text-ink no-underline hover:text-gold" data-feed={r.kind}>
              <Avatar name={c.name} size={34} />
              <span className="min-w-0 flex-1 text-[14px]"><b>{c.first || c.name}</b> {did(r)}</span>
              <span className="shrink-0 text-[12px] text-muted">{day(r.at)}{fmtTime(r.at)}</span>
            </Link>
          )
        })}
      </div>
      {rows.length > 6 && <button type="button" className="btn btn-sm self-start" aria-expanded={all} onClick={() => setAll(!all)}>{all ? 'Show less' : `Show all ${Math.min(rows.length, 60)}`}</button>}
    </section>
  )
}

/** The client's print on the coach's page for them: the same lines the client sees. */
export function ClientPrintLine({ days }: { days: string[] }) {
  const today = studioToday()
  const last = days.at(-1)
  const recent = days.filter((d) => d > plusDays(today, -28)).length
  return <>{days.length ? <><b className="block text-[16px]">{days.length} {days.length === 1 ? 'day' : 'days'} trained</b><span className="text-[13px] text-muted">{recent} in the last 4 weeks · last {last === today ? 'today' : fmtDay(last!, 'EEE d MMM')}</span></> : <span className="text-[14px] text-muted">No check-ins or workouts yet. Each day they train draws one line.</span>}</>
}
