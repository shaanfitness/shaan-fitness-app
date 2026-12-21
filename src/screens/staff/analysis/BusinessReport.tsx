import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../../auth'
import { getSupabase } from '../../../lib/rest'
import { downloadCsv } from '../../../lib/csv'
import { Checkbox, Notice, TextInput } from '../../../components/controls'
import { Icon, Loading } from '../../../components/ui'
import { useToast } from '../../../components/toast'
import { AnalysisPage, Block, Card, Tiles } from './kit'

// Analysis › Business report (part 69): counts and totals only, no client names or numbers. "As of today" tables
// (active clients, plans ending, balances, who hasn't come in) and tables for the chosen dates (money collected,
// sales and renewals, leads, visits). Each table downloads as CSV; "Download all" puts them in one file. The same
// report for last week goes to the gym's email every Monday at 7 AM, once the gym's email is connected.

type Cell = string | number | null
interface ReportTable { key: string; title: string; note: string | null; columns: string[]; rows: Cell[][] }
interface Report {
  studio: string; from: string; to: string; today: string; made_at: string; tables: ReportTable[]
  email: { weekly: boolean; to: string | null; connected: boolean }
}

async function rpc<T>(fn: string, args: Record<string, unknown>) {
  const res = await (await getSupabase()).rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}

const iso = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
const day = (s: string) => new Date(`${s}T00:00:00`)
const nice = (s: string) => day(s).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })
const fmt = (v: Cell) => (typeof v === 'number' ? v.toLocaleString('en-IN') : v ?? '')

function presets(today: Date) {
  const lastSun = new Date(today); lastSun.setDate(today.getDate() - (today.getDay() === 0 ? 7 : today.getDay()))
  const lastMon = new Date(lastSun); lastMon.setDate(lastSun.getDate() - 6)
  const monthStart = new Date(today.getFullYear(), today.getMonth(), 1)
  const q = new Date(today.getFullYear(), today.getMonth() - 2, 1)
  return [
    { key: 'week', label: 'Last week (Mon–Sun)', from: iso(lastMon), to: iso(lastSun) },
    { key: 'month', label: 'This month so far', from: iso(monthStart), to: iso(today) },
    { key: 'quarter', label: `${q.toLocaleString('en-IN', { month: 'short' })}–${today.toLocaleString('en-IN', { month: 'short' })} (baseline)`, from: iso(q), to: iso(today) },
  ]
}

const AS_OF = new Set(['active', 'reconcile', 'expiries', 'outstanding', 'inactive'])

export default function BusinessReport() {
  const me = useMe()
  const ps = presets(new Date())
  const [range, setRange] = useState({ from: ps[2].from, to: ps[2].to })
  const [draft, setDraft] = useState(range)
  const q = useQuery({
    queryKey: ['business-report', me.studioId, range.from, range.to],
    queryFn: () => rpc<Report>('business_report', { p_studio: me.studioId, p_from: range.from, p_to: range.to }),
  })
  const r = q.data
  const name = (t: ReportTable) => `Shaan-Fitness-${t.key}-${AS_OF.has(t.key) ? r!.today : `${r!.from}-to-${r!.to}`}.csv`
  const csv = (t: ReportTable) => downloadCsv(name(t), t.rows, t.columns.map((c, i) => [c, (row: Cell[]) => row[i]] as [string, (row: Cell[]) => unknown]))
  // Everything in one file: each table under its title, a blank line between.
  const all = () => {
    if (!r) return
    const rows: Cell[][] = [[`${r.studio} business report`], [`Dates: ${r.from} to ${r.to}`], [`As of: ${r.today}`], []]
    for (const t of r.tables) rows.push([t.title + (AS_OF.has(t.key) ? ` (as of ${r.today})` : ` (${r.from} to ${r.to})`)], t.columns, ...t.rows, [])
    const width = Math.max(...rows.map((x) => x.length))
    downloadCsv(`Shaan-Fitness-business-report-${r.from}-to-${r.to}.csv`, rows, Array.from({ length: width }, (_, i) => [i === 0 ? 'Shaan Fitness' : '', (row: Cell[]) => row[i] ?? ''] as [string, (row: Cell[]) => unknown]))
  }
  const tile = (key: string, row: number, col: number) => {
    const t = r?.tables.find((x) => x.key === key)
    const v = row < 0 ? t?.rows[t.rows.length + row]?.[col] : t?.rows[row]?.[col]
    return typeof v === 'number' ? v : 0
  }
  const sum = (key: string, col: number, keep: (row: Cell[]) => boolean = () => true) =>
    (r?.tables.find((x) => x.key === key)?.rows ?? []).filter(keep).reduce((a, row) => a + (typeof row[col] === 'number' ? (row[col] as number) : 0), 0)

  return (
    <AnalysisPage title="Business report"
      actions={r && <button type="button" className="btn btn-sm" onClick={all} data-report-all><Icon name="download" size={16} />Download all (CSV)</button>}
      filters={
        <form className="flex flex-wrap items-end gap-2" onSubmit={(e) => { e.preventDefault(); setRange(draft) }}>
          <div className="flex flex-wrap gap-1.5" role="group" aria-label="Dates">
            {ps.map((p) => (
              <button key={p.key} type="button" aria-pressed={range.from === p.from && range.to === p.to}
                className={`rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${range.from === p.from && range.to === p.to ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}
                onClick={() => { setRange({ from: p.from, to: p.to }); setDraft({ from: p.from, to: p.to }) }} data-report-preset={p.key}>{p.label}</button>
            ))}
          </div>
          <label className="flex flex-col gap-1 text-[12px] font-semibold">From<TextInput type="date" small value={draft.from} onChange={(v) => setDraft({ ...draft, from: v })} ariaLabel="From" /></label>
          <label className="flex flex-col gap-1 text-[12px] font-semibold">To<TextInput type="date" small value={draft.to} onChange={(v) => setDraft({ ...draft, to: v })} ariaLabel="To" /></label>
          <button type="submit" className="btn btn-sm">Show</button>
        </form>
      }>
      {q.isLoading ? <Loading /> : q.isError ? (
        <div className="px-5 lg:px-8"><Notice tone="error">{(q.error as Error).message}. If this is new, paste supabase/update.sql into Supabase first.</Notice></div>
      ) : r && (
        <>
          <div className="px-5 lg:px-8" data-report-tiles>
            <Tiles items={[
              { label: 'Active clients today', value: tile('reconcile', 6, 1).toLocaleString('en-IN'), hint: `${tile('reconcile', 0, 1)} plans running` },
              { label: 'Ending in 14 days', value: sum('expiries', 1).toLocaleString('en-IN'), hint: `${sum('expiries', 2)} already renewed` },
              { label: 'Collected', value: `₹${tile('collected', -1, 4).toLocaleString('en-IN')}`, hint: `${nice(r.from)} – ${nice(r.to)}` },
              { label: 'To collect (running plans)', value: `₹${sum('outstanding', 4, (x) => x[1] !== 'Plan ended').toLocaleString('en-IN')}`, hint: `₹${sum('outstanding', 4, (x) => x[1] === 'Plan ended').toLocaleString('en-IN')} on ended plans` },
              { label: 'New people enquired', value: sum('leads', 1).toLocaleString('en-IN'), hint: `${sum('leads', 2)} joined` },
            ]} />
          </div>
          <WeeklyEmail r={r} />
          <Block title="Where things stand today" sub={`As of ${nice(r.today)}. Counts and totals only: no client names or numbers.`}>
            {r.tables.filter((t) => AS_OF.has(t.key)).map((t, i) => <TableCard key={t.key} t={t} open={i === 0} onCsv={() => csv(t)} />)}
          </Block>
          <Block title="In the dates" sub={`${nice(r.from)} to ${nice(r.to)}.`}>
            {r.tables.filter((t) => !AS_OF.has(t.key)).map((t, i) => <TableCard key={t.key} t={t} open={i === 0} onCsv={() => csv(t)} />)}
          </Block>
        </>
      )}
    </AnalysisPage>
  )
}

// One card per table, closed to its title until opened (the first of each part starts open).
function TableCard({ t, onCsv, open: first }: { t: ReportTable; onCsv: () => void; open?: boolean }) {
  const [open, setOpen] = useState(!!first)
  const id = `report-${t.key}`
  return (
    <Card title={<button type="button" className="flex items-center gap-2 text-left font-bold" aria-expanded={open} aria-controls={id} onClick={() => setOpen(!open)} data-report-open={t.key}>
        <span aria-hidden="true" className={`inline-flex transition-transform ${open ? 'rotate-90' : ''}`}><Icon name="chevronRight" size={16} /></span>{t.title}<span className="chip chip-muted">{t.rows.length}</span></button>}
      sub={open ? t.note ?? undefined : undefined}
      action={<button type="button" className="btn btn-sm" disabled={!t.rows.length} onClick={onCsv} data-report-csv={t.key}><Icon name="download" size={16} />CSV</button>}>
      <div id={id} data-report-table={t.key} hidden={!open}>
        {t.rows.length === 0 ? <p className="m-0 text-[13px] text-muted">Nothing in these dates.</p> : (
          <div className="overflow-x-auto rounded-xl border border-line">
            <table className="tbl">
              <caption className="sr-only">{t.title}</caption>
              <thead><tr>{t.columns.map((c, i) => <th key={c} className={i > 0 && typeof t.rows[0][i] === 'number' ? 'num' : ''}>{c}</th>)}</tr></thead>
              <tbody>
                {t.rows.map((row, k) => (
                  <tr key={k} className={row[0] === 'All' || row[0] === 'All programmes' || row[0] === 'Active clients' ? 'font-bold' : ''}>
                    {row.map((v, i) => <td key={i} className={typeof v === 'number' ? 'num' : ''}>{fmt(v)}</td>)}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </Card>
  )
}

function WeeklyEmail({ r }: { r: Report }) {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const [on, setOn] = useState(r.email.weekly)
  const set = useMutation({
    mutationFn: (on: boolean) => rpc<null>('business_report_email_set', { p_studio: me.studioId, p_on: on }),
    onSuccess: (_d, on) => { toast(on ? 'The Monday email is on' : 'The Monday email is off'); void qc.invalidateQueries({ queryKey: ['business-report'] }) },
    onError: (e: Error, v) => { setOn(!v); toast(e.message) },
  })
  return (
    <div className="px-5 lg:px-8" data-report-email>
      <div className="card flex flex-col gap-2 p-4">
        <Checkbox checked={on} onChange={(v) => { if (set.isPending) return; setOn(v); set.mutate(v) }}
          label={`Email last week's report every Monday at 7 AM${r.email.to ? ` to ${r.email.to}` : ''}`} />
        {!r.email.connected && on && (
          <p className="m-0 text-[13px] text-muted">The gym&rsquo;s email isn&rsquo;t connected yet, so nothing goes out. Connect it in <Link to="/centers/email">Email Manager</Link>.</p>
        )}
        {!r.email.to && <p className="m-0 text-[13px] text-muted">Add the gym&rsquo;s email address in the center&rsquo;s details first.</p>}
      </div>
    </div>
  )
}
