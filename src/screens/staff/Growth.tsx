import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { dashboardGrowth, setGrowthTarget, type Growth as G } from '../../db/growth'
import { fmtDay } from '../../lib/dates'
import { money } from '../../lib/format'
import { ContactButtons } from '../../components/client'
import { Sheet } from '../../components/ui'

// The Growth design (part 78): is this month on track, where the rest of the money is, and what to do first today.

const n = (v: unknown) => Number(v ?? 0) || 0
const inr = (v: unknown) => money(Math.round(n(v)))
const MOVE: Record<string, string> = { renew: 'Renewal', balance: 'Balance', followup: 'Follow-up' }

function TargetBar({ g }: { g: G }) {
  const max = Math.max(g.target, g.collected, 1)
  const pct = (v: number) => `${Math.min(100, (v / max) * 100)}%`
  const toTarget = Math.max(0, g.target - g.collected), toBreak = Math.max(0, g.breakeven - g.collected)
  const days = Math.max(1, g.days_left)
  const ahead = g.collected - g.last_month_same_day
  return (
    <div className="card flex min-w-0 flex-col gap-4 p-5" data-growth-target>
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <p className="m-0 text-[13px] text-muted">{g.month} so far</p>
          <p className="m-0 text-[32px] font-bold leading-tight">{inr(g.collected)} <span className="text-[16px] font-semibold text-muted">of {inr(g.target)}</span></p>
        </div>
        <p className={`m-0 text-[13px] font-semibold ${ahead >= 0 ? 'text-green' : 'text-red'}`}>
          {ahead >= 0 ? '▲' : '▼'} {inr(Math.abs(ahead))} {ahead >= 0 ? 'ahead of' : 'behind'} last month by this day
        </p>
      </div>
      <div className="relative h-4 w-full overflow-hidden rounded-full bg-[color-mix(in_srgb,var(--color-gold)_16%,transparent)]" role="meter"
        aria-label={`Collected ${inr(g.collected)} of the ${inr(g.target)} target`} aria-valuemin={0} aria-valuemax={g.target} aria-valuenow={g.collected}>
        <div className="h-full rounded-full bg-gold" style={{ width: pct(g.collected) }} />
        <div className="absolute inset-y-0 w-[2px] bg-ink" style={{ left: pct(g.breakeven) }} title="Break-even" />
      </div>
      <p className="m-0 flex flex-wrap gap-x-4 text-[12px] text-muted"><span><span className="me-1 inline-block h-3 w-[2px] align-middle bg-ink" aria-hidden />Break-even {inr(g.breakeven)}</span><span>Target {inr(g.target)}</span><span>Last month {inr(g.last_month_total)}</span></p>
      <div className="grid gap-3 sm:grid-cols-2">
        <div className="rounded-xl border border-line p-3">
          <p className="m-0 text-[12px] text-muted">To reach the target</p>
          <p className="m-0 text-[18px] font-bold">{toTarget ? `${inr(toTarget / days)} a day` : 'Target reached'}</p>
          <p className="m-0 text-[12px] text-muted">{toTarget ? `${inr(toTarget)} in ${g.days_left} training day${g.days_left === 1 ? '' : 's'} left` : `${inr(g.collected - g.target)} above it`}</p>
        </div>
        <div className="rounded-xl border border-line p-3">
          <p className="m-0 text-[12px] text-muted">To break even</p>
          <p className="m-0 text-[18px] font-bold">{toBreak ? `${inr(toBreak / days)} a day` : 'Covered'}</p>
          <p className="m-0 text-[12px] text-muted">{toBreak ? `${inr(toBreak)} still to collect` : `${inr(g.collected - g.breakeven)} above break-even`}</p>
        </div>
      </div>
    </div>
  )
}

export function GrowthDesign({ studioId }: { studioId: string }) {
  const qc = useQueryClient()
  const q = useQuery({ queryKey: ['dashboard', 'growth', studioId], queryFn: () => dashboardGrowth(studioId), staleTime: 60_000 })
  const [edit, setEdit] = useState(false)
  const [t, setT] = useState(''), [b, setB] = useState('')
  const save = useMutation({
    mutationFn: () => setGrowthTarget(studioId, Number(t), Number(b)),
    onSuccess: () => { setEdit(false); qc.invalidateQueries({ queryKey: ['dashboard', 'growth', studioId] }) },
  })
  if (q.error) return <p className="m-0 px-5 pt-6 text-[13px] text-amber lg:px-8" role="status">{(q.error as Error).message}</p>
  const g = q.data
  if (!g) return <div className="px-5 pt-6 text-[14px] text-muted lg:px-8" role="status">Loading the month…</div>
  const come = g.can_come
  const comeTotal = n(come.renewals.amount) + n(come.balances.amount) + n(come.followups.amount)
  const gap = Math.max(0, g.target - g.collected)
  const freeSeats = g.seats.map((s) => ({ ...s, free: Math.max(0, s.capacity - s.taken) })).filter((s) => s.free > 0)
  const unsold = freeSeats.reduce((a, s) => a + s.free * n(s.price), 0)
  const byProgram = Object.values(g.seats.reduce<Record<string, { program: string; name: string; free: number; capacity: number; worth: number; times: { time: string; free: number }[] }>>((acc, s) => {
    const free = Math.max(0, s.capacity - s.taken)
    const p = (acc[s.program] ??= { program: s.program, name: s.name, free: 0, capacity: 0, worth: 0, times: [] })
    p.free += free; p.capacity += s.capacity; p.worth += free * n(s.price)
    if (free > 0) p.times.push({ time: s.time, free })
    return acc
  }, {})).filter((p) => p.free > 0)
  const coachingNow = g.coaching.clients.reduce((a, c) => a + c.clients, 0)
  return (
    <section aria-labelledby="growth-h" className="flex min-w-0 flex-col gap-5 px-5 pt-6 lg:px-8" data-growth>
      <div className="flex flex-wrap items-end justify-between gap-3">
        <h2 id="growth-h" className="m-0 text-[17px] font-bold">Growth</h2>
        {g.can_edit && <button type="button" className="text-[13px] font-semibold text-muted underline" onClick={() => { setT(String(g.target)); setB(String(g.breakeven)); setEdit(true) }} data-growth-edit>Change the target</button>}
      </div>
      <TargetBar g={g} />

      <div className="grid min-w-0 grid-cols-1 gap-5 xl:grid-cols-2">
        <div className="card flex min-w-0 flex-col gap-3 p-5" data-growth-come>
          <div>
            <h3 className="m-0 text-[15px] font-bold">Money that can still come in this month</h3>
            <p className="m-0 text-[12px] text-muted">{comeTotal >= gap ? `${inr(comeTotal)}: enough to close the ${inr(gap)} gap if it comes in` : `${inr(comeTotal)} against a ${inr(gap)} gap: new clients make up the rest`}</p>
          </div>
          {([['renewals', 'Renewals due by month end', '/registers/expired'], ['balances', 'Balances on running plans', '/registers/balance-due'], ['followups', 'Follow-ups with an expected amount', '/follow-ups']] as const).map(([k, label, to]) => (
            <Link key={k} to={to} className="flex items-center justify-between gap-3 rounded-xl border border-line p-3 no-underline">
              <span className="text-[14px] text-ink">{label}<span className="block text-[12px] text-muted">{come[k].count} client{come[k].count === 1 ? '' : 's'}</span></span>
              <span className="text-[16px] font-bold text-ink">{inr(come[k].amount)}</span>
            </Link>
          ))}
        </div>

        <div className="card flex min-w-0 flex-col gap-3 p-5" data-growth-moves>
          <div>
            <h3 className="m-0 text-[15px] font-bold">Today's moves, by money</h3>
            <p className="m-0 text-[12px] text-muted">Start at the top: renewals this week, balances, and follow-ups due.</p>
          </div>
          {g.moves.length === 0 && <p className="m-0 text-[14px] text-muted">Nothing with an amount due today.</p>}
          <ol className="m-0 flex list-none flex-col gap-2 p-0">
            {g.moves.map((m, i) => (
              <li key={`${m.kind}-${m.member_id}-${i}`} className="flex items-center gap-3 rounded-xl border border-line p-3" data-move={m.kind}>
                <span className="min-w-0 flex-1">
                  <Link to={`/clients/${m.member_id}`} className="block truncate font-semibold text-ink no-underline hover:text-gold">{m.name}</Link>
                  <span className="block truncate text-[12px] text-muted">{MOVE[m.kind]} · {m.text}</span>
                </span>
                <span className="shrink-0 text-[15px] font-bold">{inr(m.amount)}</span>
                <ContactButtons countryCode={m.country_code} phone={m.phone} />
              </li>
            ))}
          </ol>
        </div>

        <div className="card flex min-w-0 flex-col gap-3 p-5" data-growth-coaching>
          <div>
            <h3 className="m-0 text-[15px] font-bold">Coaching</h3>
            <p className="m-0 text-[12px] text-muted">{coachingNow} client{coachingNow === 1 ? '' : 's'} on coaching now{g.coaching.clients.length ? `: ${g.coaching.clients.map((c) => `${c.program} ${c.clients}`).join(' · ')}` : ''}</p>
          </div>
          <p className="m-0 text-[13px] font-semibold">Renewals at stake in the next 2 weeks</p>
          {g.coaching.at_stake.length === 0 && <p className="m-0 text-[14px] text-muted">None due.</p>}
          <ul className="m-0 flex list-none flex-col gap-1.5 p-0">
            {g.coaching.at_stake.map((c) => (
              <li key={c.member_id + c.ends} className="flex items-center justify-between gap-2 text-[14px]">
                <Link to={`/clients/${c.member_id}`} className="min-w-0 truncate font-semibold text-ink no-underline hover:text-gold">{c.name}</Link>
                <span className="shrink-0 text-[12px] text-muted">{c.program} · ends {fmtDay(c.ends, 'd MMM')} · <b className="text-ink">{inr(c.amount)}</b></span>
              </li>
            ))}
          </ul>
        </div>

        <div className="card flex min-w-0 flex-col gap-3 p-5" data-growth-seats>
          <div>
            <h3 className="m-0 text-[15px] font-bold">Empty coaching seats today</h3>
            <p className="m-0 text-[12px] text-muted">{freeSeats.length ? `${freeSeats.reduce((a, s) => a + s.free, 0)} seats free, worth ${inr(unsold)} a month at the 4-week price` : 'Every coaching seat is taken.'} Seats count online bookings and the clients on each start time's batch.</p>
          </div>
          <ul className="m-0 flex list-none flex-col gap-3 p-0">
            {byProgram.map((p) => (
              <li key={p.program} className="flex flex-col gap-1.5" data-seat-program={p.program}>
                <div className="flex items-baseline justify-between gap-2 text-[14px]">
                  <span className="font-semibold">{p.name}</span>
                  <span className="text-[13px]">{p.free} of {p.capacity} free{p.worth ? <span className="text-muted"> · {inr(p.worth)}</span> : null}</span>
                </div>
                <span className="h-2 overflow-hidden rounded-full bg-[color-mix(in_srgb,var(--color-gold)_16%,transparent)]" aria-hidden>
                  <span className="block h-full rounded-full bg-gold" style={{ width: `${((p.capacity - p.free) / p.capacity) * 100}%` }} />
                </span>
                <span className="flex flex-wrap gap-1.5">{p.times.map((t) => <span key={t.time} className="chip chip-muted">{t.time} · {t.free} free</span>)}</span>
              </li>
            ))}
          </ul>
        </div>
      </div>

      <div className="card flex min-w-0 flex-col gap-3 p-5" data-growth-sources>
        <div>
          <h3 className="m-0 text-[15px] font-bold">Where paying clients come from</h3>
          <p className="m-0 text-[12px] text-muted">People added in the last 90 days, by where they heard of us. Spend more where leads turn into paying clients.</p>
        </div>
        {g.sources.length === 0 ? <p className="m-0 text-[14px] text-muted">No new people in the last 90 days.</p> : (
          <div className="overflow-x-auto">
            <table className="w-full min-w-[460px] text-[13px]">
              <thead><tr className="text-left text-muted"><th className="py-1.5 font-semibold">Source</th><th className="font-semibold">Leads</th><th className="font-semibold">Paid</th><th className="font-semibold">Turned</th><th className="text-right font-semibold">Collected</th></tr></thead>
              <tbody>
                {g.sources.map((s) => (
                  <tr key={s.source} className="border-t border-line">
                    <td className="py-2 font-semibold">{s.source}</td><td>{s.leads}</td><td>{s.joined}</td>
                    <td>{s.leads ? `${Math.round((s.joined / s.leads) * 100)}%` : '–'}</td><td className="text-right font-semibold">{inr(s.revenue)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      <Sheet open={edit} onClose={() => setEdit(false)} title="This month's target">
        <form className="flex flex-col gap-3" onSubmit={(e) => { e.preventDefault(); save.mutate() }}>
          <label className="flex flex-col gap-1 text-[13px] font-semibold">Target (₹ a month)<input className="input" inputMode="numeric" value={t} onChange={(e) => setT(e.target.value.replace(/\D/g, ''))} data-growth-target-input /></label>
          <label className="flex flex-col gap-1 text-[13px] font-semibold">Break-even (₹ a month)<input className="input" inputMode="numeric" value={b} onChange={(e) => setB(e.target.value.replace(/\D/g, ''))} /></label>
          {save.error && <p className="m-0 text-[13px] text-red" role="alert">{(save.error as Error).message}</p>}
          <button type="submit" className="btn-gold" disabled={save.isPending || !t || !b}>Save</button>
        </form>
      </Sheet>
    </section>
  )
}
