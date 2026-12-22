import type { ReactNode } from 'react'
import { Link } from 'react-router-dom'
import type { DashboardDesignData } from '../../db/dashboard'
import type { DashboardSummary } from '../../db/types'
import type { FollowUpOverview } from '../../db/types'
import { fmtClock, fmtDateTime, fmtDay, plusDays } from '../../lib/dates'
import { money } from '../../lib/format'
import { ClientCell } from '../../components/client'
import { Icon } from '../../components/ui'
import { ColumnChart, Meter } from './analysis/kit'

// Fitness Center Settings › Dashboard Homepage Design. YDL's nine choices keep their names; each is our own layout of
// the dashboard's parts, so the same numbers and lists appear wherever they are used.

export type SectionKey = 'shortcuts' | 'alerts' | 'cards' | 'expected' | 'mine' | 'missed' | 'batches' | 'traffic' | 'renewals' | 'celebrations'
  | 'today' | 'compare' | 'trends' | 'groups' | 'board' | 'funnel' | 'classes' | 'pulse' | 'actions' | 'atrisk' | 'growth'
export type DesignKey = 'D' | 'H' | 'N' | 'S' | 'S2' | 'E' | 'P' | 'PI' | 'ND' | 'G'

export const DESIGNS: Record<DesignKey, { label: string; about: string; sections: SectionKey[] }> = {
  D: { label: 'Old UI/Default UI', about: 'Every number and list, one after another.',
    sections: ['shortcuts', 'alerts', 'atrisk', 'cards', 'expected', 'mine', 'batches', 'traffic', 'renewals', 'celebrations'] },
  H: { label: 'Old UI/Default UI- with Missed Follow-ups', about: 'The default page, with missed follow-ups under yours.',
    sections: ['shortcuts', 'alerts', 'atrisk', 'cards', 'expected', 'mine', 'missed', 'batches', 'traffic', 'renewals', 'celebrations'] },
  N: { label: 'New UI', about: 'Today first, then your follow-ups and who renews next.',
    sections: ['today', 'shortcuts', 'alerts', 'atrisk', 'mine', 'renewals', 'cards', 'celebrations'] },
  S: { label: 'New UI with Summaries', about: 'Today, this month against last month, and the trends.',
    sections: ['today', 'atrisk', 'shortcuts', 'compare', 'trends', 'mine', 'renewals', 'cards', 'celebrations'] },
  S2: { label: 'New UI with Summaries Type 2', about: 'A summary for money, members, enquiries and attendance, then the lists.',
    sections: ['groups', 'atrisk', 'shortcuts', 'mine', 'missed', 'renewals', 'celebrations'] },
  E: { label: 'UI with Enquiry,Tasks,Transaction,FollowUP', about: 'Four boards: new enquiries, your tasks, payments and missed follow-ups.',
    sections: ['shortcuts', 'today', 'atrisk', 'board', 'celebrations'] },
  P: { label: 'UI with Prospects,Trials,Paid Clients', about: 'The path from enquiry to trial to paid client.',
    sections: ['shortcuts', 'funnel', 'atrisk', 'mine', 'renewals'] },
  PI: { label: 'Pilates UI', about: 'Classes, appointments and who is in today.',
    sections: ['shortcuts', 'today', 'atrisk', 'classes', 'batches', 'renewals', 'celebrations'] },
  G: { label: 'Growth (Shaan Fitness)', about: 'This month against the target, the money still to bring in, today’s moves by money, coaching seats and where paying clients come from.',
    sections: ['growth', 'atrisk', 'shortcuts', 'mine', 'renewals'] },
  ND: { label: 'New Dashboard Design', about: 'A greeting, the 14-day pulse and what needs doing.',
    sections: ['pulse', 'actions', 'atrisk', 'shortcuts', 'cards', 'celebrations'] },
}

export function designOf(v: unknown): DesignKey {
  return typeof v === 'string' && v in DESIGNS ? (v as DesignKey) : 'H'
}

/** The parts that need the extra numbers (one call, part 73). */
export const NEEDS_DESIGN_DATA: SectionKey[] = ['today', 'compare', 'trends', 'groups', 'board', 'funnel', 'classes', 'pulse', 'actions']

export function Block({ title, right, children, id }: { title: ReactNode; right?: ReactNode; children: ReactNode; id: string }) {
  return (
    <section aria-labelledby={id} className="flex flex-col gap-3 px-5 pt-7 lg:px-8">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <h2 id={id} className="m-0 text-[17px] font-bold">{title}</h2>
        {right}
      </div>
      {children}
    </section>
  )
}

// ---- small pieces -------------------------------------------------------------------------------------------------

const n = (v: unknown) => Number(v ?? 0) || 0
const count = (v: unknown) => new Intl.NumberFormat('en-IN').format(n(v))

/** This month so far against the same days last month. */
function Change({ now, before }: { now: number; before: number }) {
  if (before === 0 && now === 0) return <span className="text-[12px] text-muted">Same as last month</span>
  if (before === 0) return <span className="text-[12px] font-semibold text-green">New this month</span>
  const p = Math.round(((now - before) / before) * 100)
  if (p === 0) return <span className="text-[12px] text-muted">Same as last month</span>
  const up = p > 0
  return (
    <span className={`inline-flex items-center gap-1 text-[12px] font-semibold ${up ? 'text-green' : 'text-red'}`}>
      <span aria-hidden>{up ? '▲' : '▼'}</span>{Math.abs(p)}% <span className="font-normal text-muted">vs last month</span>
    </span>
  )
}

/** A 14-day trace for a tile; the numbers are in the tile's label for screen readers. */
function Spark({ values, label }: { values: number[]; label: string }) {
  const w = 120, h = 34
  const max = Math.max(1, ...values)
  const step = values.length > 1 ? w / (values.length - 1) : w
  const pts = values.map((v, i) => `${(i * step).toFixed(1)},${(h - 3 - (v / max) * (h - 6)).toFixed(1)}`).join(' ')
  return (
    <svg width={w} height={h} viewBox={`0 0 ${w} ${h}`} role="img" aria-label={label} className="block overflow-visible">
      <polyline points={pts} fill="none" stroke="var(--color-gold)" strokeWidth={2} strokeLinejoin="round" strokeLinecap="round" />
      {values.length > 0 && <circle cx={(values.length - 1) * step} cy={h - 3 - (values[values.length - 1] / max) * (h - 6)} r={3} fill="var(--color-gold)" />}
    </svg>
  )
}

function Tile({ label, value, to, hint, tone }: { label: string; value: ReactNode; to?: string; hint?: ReactNode; tone?: 'red' | 'amber' | 'gold' | 'green' }) {
  const body = (
    <>
      <span className="kpi-label">{label}</span>
      <span className={`kpi-value ${tone ? `text-${tone}` : ''}`}>{value}</span>
      {hint && <span className="text-[12px] text-muted">{hint}</span>}
    </>
  )
  return to ? <Link to={to} className="kpi">{body}</Link> : <div className="kpi">{body}</div>
}

function ListCard({ title, count: total, note, action, children, empty, id }: { title: string; count?: number; note?: string; action?: ReactNode; children: ReactNode[]; empty: string; id: string }) {
  return (
    <section aria-labelledby={id} className="card flex min-w-0 flex-col overflow-hidden">
      <div className="flex items-center justify-between gap-2 border-b border-line-soft px-4 py-3">
        <h3 id={id} className="m-0 text-[15px] font-bold">{title}{total !== undefined && <span className="ml-2 font-semibold text-muted">{count(total)}{note ? ` ${note}` : ''}</span>}</h3>
        {action}
      </div>
      {children.length ? children : <p className="m-0 px-4 py-6 text-center text-[14px] text-muted">{empty}</p>}
    </section>
  )
}

function Row({ children, right }: { children: ReactNode; right?: ReactNode }) {
  return (
    <div className="row">
      <div className="min-w-0 flex-1">{children}</div>
      {right && <div className="flex shrink-0 flex-col items-end gap-1 text-right text-[12px] text-muted">{right}</div>}
    </div>
  )
}

const dayLabel = (iso: string) => fmtDay(iso, 'EEE d')
const monthLabel = (ym: string) => fmtDay(`${ym}-01`, 'MMM')
const monthTitle = (ym: string) => fmtDay(`${ym}-01`, 'MMMM yyyy')

// ---- the parts ----------------------------------------------------------------------------------------------------

interface Common { d?: DashboardDesignData; s?: DashboardSummary; money: { today: boolean; month: boolean; balance: boolean } }

/** Today in six tiles. */
export function TodayStrip({ d, s, money: can }: Common) {
  const t = d?.today_counts
  const today = d?.today ?? ''
  return (
    <section aria-label="Today" className="grid grid-cols-2 gap-3 px-5 pt-5 sm:grid-cols-3 xl:grid-cols-6 lg:px-8">
      {can.today && <Tile label="Collected today" value={money(n(t?.collected ?? s?.today_collection))} to="/registers/receipts" hint={t ? `${count(t.receipts)} ${t.receipts === 1 ? 'payment' : 'payments'}` : undefined} />}
      <Tile label="Checked in today" value={count(s?.checkins_today)} to="/attendance/clients?day=today" hint={s ? `${count(s.present_checkins)} in now` : undefined} />
      <Tile label="New enquiries today" value={count(t?.enquiries)} to="/enquiries" />
      <Tile label="Follow-ups due today" value={count(t?.due)} to={`/follow-ups?mode=due&from=${today}&to=${today}`}
        hint={t ? `${count(t.done)} done today${t.overdue ? ` · ${count(t.overdue)} overdue` : ''}` : undefined} tone={t && t.overdue > 0 ? 'amber' : undefined} />
      <Tile label="New clients today" value={count(t?.new_clients)} to="/members" />
      <Tile label="Appointments today" value={count(t?.appointments)} to="/appointments" />
    </section>
  )
}

/** This month so far against the same days last month. */
export function MonthCompare({ d, money: can }: Common) {
  const c = d?.compare
  const items: { label: string; v?: [number, number]; fmt: (x: number) => string; to: string }[] = [
    ...(can.month ? [{ label: 'Collected', v: c?.collected, fmt: (x: number) => money(x), to: '/registers/receipts' }] : []),
    { label: 'New clients', v: c?.new_clients, fmt: count, to: '/members' },
    { label: 'Renewals', v: c?.renewals, fmt: count, to: '/subscriptions' },
    { label: 'Enquiries', v: c?.enquiries, fmt: count, to: '/enquiries' },
    { label: 'Check-ins', v: c?.checkins, fmt: count, to: '/attendance/clients' },
  ]
  return (
    <Block id="compare-h" title="This month so far" right={c && <span className="text-[13px] text-muted">The first {c.days} {c.days === 1 ? 'day' : 'days'}, against the same days last month</span>}>
      <div className="grid grid-cols-2 gap-3 md:grid-cols-3 xl:grid-cols-5">
        {items.map((i) => (
          <Link key={i.label} to={i.to} className="kpi">
            <span className="kpi-label">{i.label}</span>
            <span className="kpi-value">{i.v ? i.fmt(n(i.v[0])) : '–'}</span>
            {i.v && <Change now={n(i.v[0])} before={n(i.v[1])} />}
            {i.v && <span className="text-[12px] text-muted">Last month: {i.fmt(n(i.v[1]))}</span>}
          </Link>
        ))}
      </div>
    </Block>
  )
}

/** Three charts: money by month, check-ins and enquiries by day. */
export function Trends({ d, money: can }: Common) {
  const days = d?.days ?? []
  const months = d?.months ?? []
  return (
    <Block id="trends-h" title="Trends">
      <div className={`grid grid-cols-1 gap-3 ${can.month ? 'xl:grid-cols-3' : 'lg:grid-cols-2'}`}>
        {can.month && (
          <div className="card flex flex-col gap-2 p-4">
            <h3 className="m-0 text-[14px] font-bold">Collected, last 6 months</h3>
            <ColumnChart caption="Money collected by month" labels={months.map((m) => monthLabel(m.month))} titles={months.map((m) => monthTitle(m.month))}
              series={[{ name: 'Collected', values: months.map((m) => n(m.collected)) }]} format={(x) => money(x)} height={180} />
          </div>
        )}
        <div className="card flex flex-col gap-2 p-4">
          <h3 className="m-0 text-[14px] font-bold">Check-ins, last 14 days</h3>
          <ColumnChart caption="Check-ins by day" labels={days.map((x) => dayLabel(x.date))} titles={days.map((x) => fmtDay(x.date, 'EEEE d MMMM'))}
            series={[{ name: 'Check-ins', values: days.map((x) => n(x.checkins)) }]} height={180} />
        </div>
        <div className="card flex flex-col gap-2 p-4">
          <h3 className="m-0 text-[14px] font-bold">Enquiries, last 14 days</h3>
          <ColumnChart caption="New enquiries by day" labels={days.map((x) => dayLabel(x.date))} titles={days.map((x) => fmtDay(x.date, 'EEEE d MMMM'))}
            series={[{ name: 'Enquiries', values: days.map((x) => n(x.enquiries)) }]} height={180} />
        </div>
      </div>
    </Block>
  )
}

/** Type 2: one summary for each part of the business. */
export function SummaryGroups({ d, s, money: can }: Common) {
  const c = d?.compare
  const days = d?.days ?? []
  const months = d?.months ?? []
  const group = (title: string, to: string, lines: { label: string; value: ReactNode; sub?: ReactNode }[], chart: ReactNode) => (
    <section className="card flex min-w-0 flex-col gap-4 p-4" aria-label={title}>
      <div className="flex items-center justify-between gap-2">
        <h3 className="m-0 text-[15px] font-bold">{title}</h3>
        <Link to={to} className="text-[13px] font-semibold">Open</Link>
      </div>
      <dl className="m-0 grid grid-cols-2 gap-3">
        {lines.map((l) => (
          <div key={l.label} className="flex min-w-0 flex-col gap-0.5">
            <dt className="text-[12px] font-semibold text-muted">{l.label}</dt>
            <dd className="m-0 text-[20px] font-bold tabular-nums">{l.value}</dd>
            {l.sub && <dd className="m-0">{l.sub}</dd>}
          </div>
        ))}
      </dl>
      {chart}
    </section>
  )
  return (
    <section aria-label="Summaries" className="grid grid-cols-1 gap-3 px-5 pt-5 lg:grid-cols-2 lg:px-8">
      {(can.month || can.balance) && group('Money', '/registers/receipts', [
        ...(can.month ? [{ label: 'Collected this month', value: money(n(c?.collected[0] ?? s?.month_collection)), sub: c && <Change now={n(c.collected[0])} before={n(c.collected[1])} /> }] : []),
        ...(can.today ? [{ label: 'Collected today', value: money(n(s?.today_collection)) }] : []),
        ...(can.balance ? [{ label: 'Balances to collect', value: money(n(s?.balance_amount)), sub: s && <span className="text-[12px] text-muted">{count(s.balance_clients)} clients</span> }] : []),
      ], can.month ? <ColumnChart caption="Money collected by month" labels={months.map((m) => monthLabel(m.month))} titles={months.map((m) => monthTitle(m.month))}
        series={[{ name: 'Collected', values: months.map((m) => n(m.collected)) }]} format={(x) => money(x)} height={150} /> : null)}
      {group('Members', '/members', [
        { label: 'Active members', value: count(s?.active_members) },
        { label: 'New clients this month', value: count(c?.new_clients[0]), sub: c && <Change now={n(c.new_clients[0])} before={n(c.new_clients[1])} /> },
        { label: 'Renewals this month', value: count(c?.renewals[0]), sub: c && <Change now={n(c.renewals[0])} before={n(c.renewals[1])} /> },
        { label: 'Ending soon', value: count(s?.about_to_expire) },
      ], <ColumnChart caption="New clients and renewals by month" labels={months.map((m) => monthLabel(m.month))} titles={months.map((m) => monthTitle(m.month))}
        series={[{ name: 'New clients', values: months.map((m) => n(m.new_clients)) }, { name: 'Renewals', values: months.map((m) => n(m.renewals)) }]} height={150} />)}
      {group('Enquiries', '/enquiries', [
        { label: 'Open enquiries', value: count(s?.open_enquiries) },
        { label: 'New this month', value: count(c?.enquiries[0]), sub: c && <Change now={n(c.enquiries[0])} before={n(c.enquiries[1])} /> },
        { label: 'On a trial now', value: count(d?.funnel.trials) },
        { label: 'Became clients this month', value: count(d?.funnel.paid_month) },
      ], <ColumnChart caption="New enquiries by day" labels={days.map((x) => dayLabel(x.date))} titles={days.map((x) => fmtDay(x.date, 'EEEE d MMMM'))}
        series={[{ name: 'Enquiries', values: days.map((x) => n(x.enquiries)) }]} height={150} />)}
      {group('Attendance', '/attendance/clients', [
        { label: 'Checked in today', value: count(s?.checkins_today) },
        { label: 'In the gym now', value: count(s?.present_checkins), sub: s?.capacity ? <span className="text-[12px] text-muted">of {count(s.capacity)}</span> : undefined },
        { label: 'Check-ins this month', value: count(c?.checkins[0]), sub: c && <Change now={n(c.checkins[0])} before={n(c.checkins[1])} /> },
      ], <ColumnChart caption="Check-ins by day" labels={days.map((x) => dayLabel(x.date))} titles={days.map((x) => fmtDay(x.date, 'EEEE d MMMM'))}
        series={[{ name: 'Check-ins', values: days.map((x) => n(x.checkins)) }]} height={150} />)}
    </section>
  )
}

/** Enquiries, tasks, payments and missed follow-ups side by side. */
export function Board({ d, mine, missed, money: can, onRespond }: Common & {
  mine: FollowUpOverview[]; missed: FollowUpOverview[]; onRespond: (r: FollowUpOverview) => void
}) {
  const fuRow = (r: FollowUpOverview) => (
    <Row key={r.id} right={<><span>{r.type}</span><span>{fmtDateTime(r.due_at)}</span>
      <button type="button" className="btn btn-sm" onClick={() => onRespond(r)}>Response</button></>}>
      <ClientCell id={r.member_id} name={r.member_name} code={r.client_code} countryCode={r.member_country_code} phone={r.member_phone} />
      {r.notes && <div className="mt-1 line-clamp-1 text-[12px] text-ink-soft">{r.notes}</div>}
    </Row>
  )
  return (
    <section aria-label="Boards" className="grid grid-cols-1 gap-3 px-5 pt-5 lg:grid-cols-2 lg:px-8">
      <ListCard id="b-enq" title="Enquiries" count={d?.today_counts.enquiries} note="today" empty="No enquiries yet."
        action={<div className="flex gap-2"><Link to="/enquiries/new" className="btn btn-sm">Add</Link><Link to="/enquiries" className="btn btn-sm">All</Link></div>}>
        {(d?.lists.enquiries ?? []).map((e) => (
          <Row key={e.id} right={<><span>{fmtDay(e.on_day, 'd MMM')}</span>{e.source_enquiry && <span>{e.source_enquiry}</span>}
            {e.convertibility && <span className="chip chip-muted">{e.convertibility}</span>}</>}>
            <ClientCell id={e.id} name={e.full_name} code={e.client_code} countryCode={e.country_code} phone={e.phone} />
          </Row>
        ))}
      </ListCard>
      <ListCard id="b-tasks" title="My tasks" count={mine.length} note="due" empty="Nothing due for you in these dates."
        action={<Link to="/follow-ups" className="btn btn-sm">All</Link>}>
        {mine.slice(0, 8).map(fuRow)}
      </ListCard>
      {can.today && (
        <ListCard id="b-pay" title="Payments" count={d?.today_counts.receipts} note="today" empty="No payments yet."
          action={<Link to="/registers/receipts" className="btn btn-sm">All</Link>}>
          {(d?.lists.receipts ?? []).map((p) => (
            <Row key={p.id} right={<><span className="text-[14px] font-bold text-ink">{money(n(p.amount))}</span><span>{p.mode ?? ''} · {fmtDay(p.receipt_date, 'd MMM')}</span></>}>
              <ClientCell id={p.member_id} name={p.member_name} code={p.client_code} countryCode={p.member_country_code} phone={p.member_phone} />
              {p.plan_name && <div className="mt-1 truncate text-[12px] text-ink-soft">{p.plan_name}</div>}
            </Row>
          ))}
        </ListCard>
      )}
      <ListCard id="b-missed" title="Missed follow-ups" count={missed.length} empty="No missed follow-ups. Well done."
        action={<Link to="/follow-ups?mode=due" className="btn btn-sm">All</Link>}>
        {missed.slice(0, 8).map(fuRow)}
      </ListCard>
    </section>
  )
}

/** Prospects → trials → paid clients. */
export function Funnel({ d }: Common) {
  const f = d?.funnel
  const stages = [
    { label: 'Prospects', value: f?.prospects, hint: f ? `${count(f.enquiries_month)} new this month` : '', to: '/enquiries' },
    { label: 'Trials', value: f?.trials, hint: f ? `${count(f.trials_month)} started this month` : '', to: '/registers/trials' },
    { label: 'Paid clients', value: f?.paid_month, hint: f ? `new this month · ${count(f.renewed_month)} renewed` : '', to: '/members' },
  ]
  return (
    <>
      <Block id="funnel-h" title="From enquiry to paid client"
        right={f && <span className="text-[13px] text-muted">This month: {count(f.enquiries_month)} enquiries, {count(f.trials_month)} trials, {count(f.paid_month)} new clients</span>}>
        <ol className="m-0 grid list-none grid-cols-1 gap-3 p-0 sm:grid-cols-3">
          {stages.map((st, i) => (
            <li key={st.label} className="relative">
              <Link to={st.to} className="kpi h-full">
                <span className="kpi-label">{i + 1}. {st.label}</span>
                <span className="kpi-value">{count(st.value)}</span>
                <span className="text-[12px] text-muted">{st.hint}</span>
                {i === 1 && f && <Meter value={f.trials_month} max={Math.max(1, f.enquiries_month)} label="Trials started against this month's enquiries" />}
                {i === 2 && f && <Meter value={f.paid_month} max={Math.max(1, f.enquiries_month)} label="New clients against this month's enquiries" />}
              </Link>
            </li>
          ))}
        </ol>
      </Block>
      <section aria-label="Lists" className="grid grid-cols-1 gap-3 px-5 pt-4 lg:grid-cols-3 lg:px-8">
        <ListCard id="p-pros" title="Prospects to call" empty="No open enquiries." action={<Link to="/enquiries" className="btn btn-sm">All</Link>}>
          {(d?.lists.prospects ?? []).map((p) => (
            <Row key={p.id} right={<>{p.convertibility && <span className="chip chip-muted">{p.convertibility}</span>}
              <span>{p.next_follow_up_at ? `Call ${fmtDay(p.next_follow_up_at, 'd MMM')}` : `Came ${fmtDay(p.on_day, 'd MMM')}`}</span></>}>
              <ClientCell id={p.id} name={p.full_name} code={p.client_code} countryCode={p.country_code} phone={p.phone} />
            </Row>
          ))}
        </ListCard>
        <ListCard id="p-trials" title="Trials" empty="No trials in the last 30 days." action={<Link to="/registers/trials" className="btn btn-sm">All</Link>}>
          {(d?.lists.trials ?? []).map((t) => (
            <Row key={t.id} right={<><span>{t.plan_name ?? 'Trial'}</span><span>{fmtDay(t.start_date, 'd MMM')} – {fmtDay(t.end_date, 'd MMM')}</span></>}>
              <ClientCell id={t.id} name={t.full_name} code={t.client_code} countryCode={t.country_code} phone={t.phone} />
            </Row>
          ))}
        </ListCard>
        <ListCard id="p-paid" title="New paid clients" empty="No new clients in the last 30 days." action={<Link to="/members" className="btn btn-sm">All</Link>}>
          {(d?.lists.paid ?? []).map((p) => (
            <Row key={p.id + p.invoice_date} right={<><span>{p.plan_name ?? ''}</span><span>{fmtDay(p.invoice_date, 'd MMM')}</span></>}>
              <ClientCell id={p.id} name={p.full_name} code={p.client_code} countryCode={p.country_code} phone={p.phone} />
            </Row>
          ))}
        </ListCard>
      </section>
    </>
  )
}

/** Appointments today and who is in. */
export function Classes({ d, s }: Common) {
  const appts = d?.lists.appointments ?? []
  return (
    <section aria-label="Today in the studio" className="grid grid-cols-1 gap-3 px-5 pt-5 lg:grid-cols-[2fr_1fr] lg:px-8">
      <ListCard id="pi-appts" title="Appointments today" count={appts.length} empty="No appointments today."
        action={<Link to="/appointments" className="btn btn-sm">Schedule</Link>}>
        {appts.map((a) => (
          <Row key={a.id} right={<span className="chip chip-muted">{a.status.replace('_', ' ')}</span>}>
            <div className="font-semibold">{fmtClock(a.start_time)} – {fmtClock(a.end_time)} · {a.title}</div>
            {a.full_name && a.member_id && <Link to={`/clients/${a.member_id}`} className="text-[12px]">{a.full_name}</Link>}
          </Row>
        ))}
      </ListCard>
      <div className="card flex flex-col gap-3 p-4">
        <h3 className="m-0 text-[15px] font-bold">In the studio</h3>
        <div className="flex items-end gap-2"><span className="text-[40px] leading-none font-bold tabular-nums">{count(s?.present_checkins)}</span><span className="pb-1 text-[13px] text-muted">in now</span></div>
        {s?.capacity ? <Meter value={n(s.present_checkins)} max={s.capacity} label={`${count(s.present_checkins)} of ${count(s.capacity)} capacity`} /> : null}
        <p className="m-0 text-[13px] text-muted">{count(s?.checkins_today)} checked in today{s?.capacity ? ` · capacity ${count(s.capacity)}` : ''}</p>
        <Link to="/attendance/mark" className="btn btn-sm self-start">Mark attendance</Link>
      </div>
    </section>
  )
}

/** A greeting and the 14-day pulse. */
export function Pulse({ d, s, money: can, name }: Common & { name: string }) {
  const hour = Number(new Intl.DateTimeFormat('en-IN', { hour: 'numeric', hourCycle: 'h23', timeZone: 'Asia/Kolkata' }).format(new Date()))
  const hello = hour < 12 ? 'Good morning' : hour < 17 ? 'Good afternoon' : 'Good evening'
  const days = d?.days ?? []
  const c = d?.compare
  const last = days[days.length - 1]
  const tiles = [
    ...(can.today ? [{ label: 'Collected', today: money(n(last?.collected)), values: days.map((x) => n(x.collected)), to: '/registers/receipts',
      change: c && can.month ? <Change now={n(c.collected[0])} before={n(c.collected[1])} /> : null, fmt: (x: number) => money(x) }] : []),
    { label: 'Check-ins', today: count(s?.checkins_today ?? last?.checkins), values: days.map((x) => n(x.checkins)), to: '/attendance/clients',
      change: c ? <Change now={n(c.checkins[0])} before={n(c.checkins[1])} /> : null, fmt: count },
    { label: 'Enquiries', today: count(last?.enquiries), values: days.map((x) => n(x.enquiries)), to: '/enquiries',
      change: c ? <Change now={n(c.enquiries[0])} before={n(c.enquiries[1])} /> : null, fmt: count },
  ]
  return (
    <section aria-labelledby="pulse-h" className="flex flex-col gap-4 px-5 pt-6 lg:px-8">
      <div>
        <h2 id="pulse-h" className="m-0 text-[26px] leading-tight font-bold">{hello}, {name.split(' ')[0]}</h2>
        <p className="m-0 mt-1 text-[14px] text-muted">The last 14 days, and today at the end of each line.</p>
      </div>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
        {tiles.map((t) => (
          <Link key={t.label} to={t.to} className="kpi">
            <div className="flex items-start justify-between gap-3">
              <div className="flex min-w-0 flex-col gap-1">
                <span className="kpi-label">{t.label} today</span>
                <span className="kpi-value">{t.today}</span>
              </div>
              <Spark values={t.values} label={`${t.label} over the last 14 days: ${t.values.map(t.fmt).join(', ')}`} />
            </div>
            {t.change}
          </Link>
        ))}
      </div>
    </section>
  )
}

/** What needs doing, with the count and where to do it. */
export function Actions({ d, s, money: can, soonDays }: Common & { soonDays: number }) {
  const t = d?.today_counts
  const today = d?.today ?? ''
  const items = [
    { label: 'Follow-ups due today', n: t?.due, to: `/follow-ups?mode=due&from=${today}&to=${today}`, icon: 'list' as const },
    { label: 'Overdue follow-ups', n: t?.overdue, to: `/follow-ups?mode=due&to=${today ? plusDays(today, -1) : ''}`, icon: 'history' as const, tone: 'amber' },
    { label: `Plans ending in the next ${soonDays} days`, n: s?.about_to_expire, to: '/registers/expired?preset=next_7&f_expiry=soon', icon: 'calendar' as const },
    { label: 'In today with an ended plan', n: s?.present_expired, to: '/attendance/clients?day=today&with=expired', icon: 'alert' as const, tone: 'red' },
    ...(can.balance ? [{ label: 'Clients with a balance to pay', n: s?.balance_clients, to: '/registers/balance-due', icon: 'receipt' as const, note: s ? money(n(s.balance_amount)) : undefined }] : []),
    { label: 'Open enquiries', n: s?.open_enquiries, to: '/enquiries', icon: 'userPlus' as const },
    { label: 'Appointments today', n: t?.appointments, to: '/appointments', icon: 'clock' as const },
  ]
  return (
    <Block id="actions-h" title="To do">
      <div className="card overflow-hidden">
        {items.map((i) => (
          <Link key={i.label} to={i.to} className="row no-underline">
            <span className="grid h-9 w-9 shrink-0 place-items-center rounded-xl bg-surface-2 text-gold"><Icon name={i.icon} size={18} /></span>
            <span className="min-w-0 flex-1 text-[14px]">{i.label}{'note' in i && i.note ? <span className="ml-2 text-muted">{i.note}</span> : null}</span>
            <span className={`chip ${n(i.n) > 0 && i.tone ? `chip-${i.tone}` : 'chip-muted'}`}>{count(i.n)}</span>
            <Icon name="chevronRight" size={16} />
          </Link>
        ))}
      </div>
    </Block>
  )
}
