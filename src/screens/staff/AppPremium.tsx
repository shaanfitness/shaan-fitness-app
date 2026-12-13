import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import { premiumAdmin, premiumSettingsSave, type PremiumRegion, type PremiumRow, type PremiumTerm } from '../../db/healthCheck'
import { countryName } from '../../db/worldwide'
import { challengeStats, type ChallengeStats } from '../../db/challenge'
import { fmtDateTime, fmtDay } from '../../lib/dates'
import { moneyIn } from '../../lib/format'
import { Checkbox, Notice, Select, TextInput } from '../../components/controls'
import { DataTable } from '../../components/table'
import { useToast } from '../../components/toast'
import { Loading, PageHeader } from '../../components/ui'

// Dashboard › App Premium (part 52). App Premium is not coaching: the app itself plans more precisely around the client's
// body, health check and goals. Clients buy it in the app (Razorpay, the same keys as online booking) or the desk gives
// it from the client's profile. The owner sets the lengths and prices here; everyone sees who has it.

const STATUS: Record<PremiumRow['status'], { label: string; chip: string }> = {
  paid: { label: 'Paid', chip: 'chip-green' }, pending: { label: 'Started, not paid', chip: 'chip-amber' }, cancelled: { label: 'Didn’t go through', chip: 'chip-muted' },
}
const METHOD: Record<string, string> = { online: 'Online (Razorpay)', cash: 'Cash', upi: 'UPI', card: 'Card', free: 'Free' }

export default function AppPremiumPage() {
  const me = useMe()
  const q = useQuery({ queryKey: ['premium-admin', me.studioId], queryFn: () => premiumAdmin(me.studioId), refetchInterval: 60_000 })
  return (
    <>
      <PageHeader title="App Premium" sub="The app plans more precisely around each client’s body, health check and goals. Not coaching." />
      <div className="flex flex-col gap-4 px-5 pt-5 pb-10 lg:px-8" data-premium-admin>
        {q.isLoading ? <Loading /> : q.error ? <Notice tone="error">{(q.error as Error).message}</Notice> : q.data && <>
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            <div className="card p-4"><div className="text-[12px] text-muted">Clients with Premium today</div><div className="text-[26px] font-bold tabular-nums" data-premium-active>{q.data.active}</div></div>
            <div className="card p-4"><div className="text-[12px] text-muted">On sale in the app</div><div className="text-[18px] font-bold">{q.data.enabled ? 'Yes' : 'No'}</div></div>
            <div className="card p-4"><div className="text-[12px] text-muted">Online payment</div><div className="text-[18px] font-bold">{q.data.pay ? 'Ready' : 'Not set up'}</div>
              {!q.data.pay && me.role === 'owner' && <Link to="/settings/online-booking" className="text-[12px]">Set up Razorpay</Link>}</div>
            <div className="card p-4"><div className="text-[12px] text-muted">App members (anywhere)</div><div className="text-[26px] font-bold tabular-nums" data-app-members>{q.data.app_members ?? 0}</div>
              {!!q.data.app_members_week && <div className="text-[12px] text-muted">{q.data.app_members_week} new this week</div>}</div>
          </div>
          {!!q.data.countries?.length && (
            <p className="m-0 flex flex-wrap gap-1.5 text-[12px]" aria-label="App members by country" data-app-countries>
              {q.data.countries.map((c) => <span key={c.country} className="chip">{countryName(c.country)} · {c.members}</span>)}
            </p>
          )}
          <ChallengeStatsCard />
          {me.role === 'owner' && <Settings enabled={q.data.enabled} terms={q.data.terms} saved={q.data.saved} />}
          {me.role === 'owner' && q.data.regions && <Worldwide worldwide={q.data.worldwide !== false} regions={q.data.regions} />}
          <section className="card flex flex-col gap-3 p-5" aria-label="Sold and given">
            <h2 className="m-0 text-[16px] font-bold">Sold and given</h2>
            <DataTable<PremiumRow> rows={q.data.rows} rowKey={(r) => r.id} caption="App Premium sold and given"
              empty="None yet. Clients buy Premium in the app under Your app level; the desk can give it from a client’s profile."
              columns={[
                { key: 'when', header: 'When', cell: (r) => <span className="whitespace-nowrap">{fmtDateTime(r.created_at)}</span> },
                { key: 'who', header: 'Client', cell: (r) => <Link to={`/clients/${r.member_id}`} className="font-semibold">{r.name}{r.code ? ` · ${r.code}` : ''}</Link> },
                { key: 'len', header: 'Length', cell: (r) => r.label },
                { key: 'dates', header: 'Dates', cell: (r) => r.starts ? <span className="whitespace-nowrap">{fmtDay(r.starts, 'd MMM yyyy')} – {fmtDay(r.ends!, 'd MMM yyyy')}</span> : '—' },
                { key: 'amt', header: 'Amount', cell: (r) => <span className="tabular-nums">{moneyIn(Number(r.amount), r.currency)}{r.country && r.country !== 'IN' && <span className="block text-[12px] text-muted">{countryName(r.country)}</span>}</span> },
                { key: 'how', header: 'How', cell: (r) => <div>{r.method ? METHOD[r.method] ?? r.method : '—'}{r.by && <div className="text-[12px] text-muted">by {r.by}</div>}{r.payment && <div className="text-[12px] text-muted">{r.payment}</div>}</div> },
                { key: 'st', header: 'Status', cell: (r) => <div><span className={`chip ${STATUS[r.status].chip}`}>{STATUS[r.status].label}</span>{r.error && <div className="max-w-[220px] text-[12px] text-red">{r.error}</div>}</div> },
              ]}
              card={(r) => (
                <div className="flex flex-col gap-1">
                  <div className="flex items-center justify-between gap-2"><Link to={`/clients/${r.member_id}`} className="font-semibold">{r.name}</Link><span className={`chip ${STATUS[r.status].chip}`}>{STATUS[r.status].label}</span></div>
                  <span className="text-[13px]">{r.label} · {moneyIn(Number(r.amount), r.currency)}{r.country && r.country !== 'IN' ? ` · ${countryName(r.country)}` : ''} · {r.method ? METHOD[r.method] ?? r.method : '—'}</span>
                  {r.starts && <span className="text-[12px] text-muted">{fmtDay(r.starts, 'd MMM yyyy')} – {fmtDay(r.ends!, 'd MMM yyyy')}</span>}
                </div>
              )} />
          </section>
        </>}
      </div>
    </>
  )
}

type Row = { code: string; label: string; days: string; price: string }
const toRows = (ts: PremiumTerm[]): Row[] => ts.map((x) => ({ code: x.code, label: x.label, days: String(x.days), price: String(x.price) }))

function Settings({ enabled, terms, saved }: { enabled: boolean; terms: PremiumTerm[]; saved: boolean }) {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const [on, setOn] = useState(enabled)
  const [rows, setRows] = useState<Row[]>(() => toRows(terms))
  useEffect(() => { setOn(enabled); setRows(toRows(terms)) }, [enabled, terms])
  const save = useMutation({
    mutationFn: () => premiumSettingsSave(me.studioId, { enabled: on, terms: rows.map((r) => ({ code: r.code, label: r.label.trim(), days: Number(r.days), price: Number(r.price) })) }),
    onSuccess: async () => { toast('App Premium saved'); await qc.invalidateQueries({ queryKey: ['premium-admin'] }); await qc.invalidateQueries({ queryKey: ['app-tier'] }) },
    onError: (e: Error) => toast(e.message),
  })
  const set = (i: number, k: keyof Row, v: string) => setRows((xs) => xs.map((r, j) => (j === i ? { ...r, [k]: v } : r)))
  const nextCode = () => { for (let n = 1; ; n++) { const c = `t${n}`; if (!rows.some((r) => r.code === c)) return c } }
  return (
    <section className="card flex flex-col gap-3 p-5" aria-label="Lengths and prices" data-premium-settings>
        <h2 className="m-0 text-[16px] font-bold">India: lengths and prices</h2>
        {!saved && <Notice tone="warn">These are starting prices, not saved yet: ₹499 for 1 month, ₹1,299 for 3 months, ₹3,999 for 12 months. Change them and press Save.</Notice>}
        <Checkbox checked={on} onChange={setOn} label="Sell App Premium in the app" />
        <div className="flex flex-col gap-2">
          {rows.map((r, i) => (
            <div key={r.code} className="grid grid-cols-[1fr_1fr_auto] items-end gap-2 border-b border-line-soft pb-3 last:border-0 sm:grid-cols-[1fr_90px_110px_auto] sm:border-0 sm:pb-0" data-premium-row={r.code}>
              <label className="col-span-3 flex flex-col gap-1 text-[12px] font-semibold sm:col-span-1">Name<TextInput small value={r.label} onChange={(v) => set(i, 'label', v)} ariaLabel="Name" /></label>
              <label className="flex flex-col gap-1 text-[12px] font-semibold">Days<TextInput small inputMode="numeric" value={r.days} onChange={(v) => set(i, 'days', v)} ariaLabel="Days" /></label>
              <label className="flex flex-col gap-1 text-[12px] font-semibold">Price ₹<TextInput small inputMode="decimal" value={r.price} onChange={(v) => set(i, 'price', v)} ariaLabel="Price" /></label>
              <button type="button" className="btn btn-sm" disabled={rows.length <= 1} onClick={() => setRows((xs) => xs.filter((_, j) => j !== i))} aria-label={`Remove ${r.label}`}>Remove</button>
            </div>
          ))}
        </div>
        <div className="flex flex-wrap gap-2">
          {rows.length < 6 && <button type="button" className="btn btn-sm" onClick={() => setRows((xs) => [...xs, { code: nextCode(), label: '', days: '30', price: '' }])}>Add a length</button>}
          <button type="button" className="btn-gold btn-sm" disabled={save.isPending} onClick={() => save.mutate()} data-premium-save>Save</button>
        </div>
        <p className="m-0 text-[12px] text-muted">Clients pay with the same Razorpay account as online booking. Premium bought again adds on after the current one ends.</p>
    </section>
  )
}

// Worldwide (part 59): anyone can sign up at /workouts; App Premium abroad is priced by tier. A tier has its countries
// (two-letter codes; * catches every country not listed), a currency, and a monthly and a yearly price.
const CURRENCIES = ['USD', 'EUR', 'GBP', 'AED', 'SAR', 'QAR', 'KWD', 'BHD', 'OMR', 'SGD', 'AUD', 'CAD', 'NZD', 'MYR', 'HKD', 'CHF']
type Tier = { code: string; name: string; currency: string; month: string; year: string; countries: string }
const toTiers = (rs: PremiumRegion[]): Tier[] => rs.map((r) => ({ code: r.code, name: r.name, currency: r.currency, month: String(r.month), year: String(r.year), countries: r.countries.join(', ') }))

function Worldwide({ worldwide, regions }: { worldwide: boolean; regions: PremiumRegion[] }) {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const [open, setOpen] = useState(worldwide)
  const [tiers, setTiers] = useState<Tier[]>(() => toTiers(regions))
  useEffect(() => { setOpen(worldwide); setTiers(toTiers(regions)) }, [worldwide, regions])
  const save = useMutation({
    mutationFn: () => premiumSettingsSave(me.studioId, { worldwide: open, regions: tiers.map((x) => ({
      code: x.code, name: x.name.trim(), currency: x.currency, month: Number(x.month), year: Number(x.year),
      countries: x.countries.split(/[\s,]+/).map((c) => c.trim().toUpperCase()).filter(Boolean) })) }),
    onSuccess: async () => { toast('Worldwide prices saved'); await qc.invalidateQueries({ queryKey: ['premium-admin'] }); await qc.invalidateQueries({ queryKey: ['app-tier'] }) },
    onError: (e: Error) => toast(e.message),
  })
  const set = (i: number, k: keyof Tier, v: string) => setTiers((xs) => xs.map((r, j) => (j === i ? { ...r, [k]: v } : r)))
  const nextCode = () => { for (let n = 1; ; n++) { const c = `tier${n}`; if (!tiers.some((r) => r.code === c)) return c } }
  return (
    <section className="card flex flex-col gap-3 p-5" aria-label="Worldwide" data-worldwide-settings>
      <h2 className="m-0 text-[16px] font-bold">Worldwide: sign-up and prices by country</h2>
      <Checkbox checked={open} onChange={setOpen} label="Anyone can make a free account at www.shaanfitness.com/workouts" />
      <p className="m-0 text-[13px] text-ink-soft">
        App members get the free workouts and plans. App Premium is priced by where they live (from their connection when they sign up).
        India uses the lengths above. Every other country uses its tier below; put <b>*</b> in one tier for every country not listed.
      </p>
      <div className="flex flex-col gap-3">
        {tiers.map((x, i) => (
          <div key={x.code} className="flex flex-col gap-2 rounded-2xl border border-line p-3" data-tier-row={x.code}>
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-[1fr_110px_110px_110px_auto] sm:items-end">
              <label className="col-span-2 flex flex-col gap-1 text-[12px] font-semibold sm:col-span-1">Tier name<TextInput small value={x.name} onChange={(v) => set(i, 'name', v)} ariaLabel="Tier name" /></label>
              <label className="flex flex-col gap-1 text-[12px] font-semibold">Currency<Select small value={x.currency} onChange={(v) => set(i, 'currency', v)} ariaLabel="Currency" options={CURRENCIES.map((c) => ({ value: c, label: c }))} /></label>
              <label className="flex flex-col gap-1 text-[12px] font-semibold">A month<TextInput small inputMode="decimal" value={x.month} onChange={(v) => set(i, 'month', v)} ariaLabel="Monthly price" /></label>
              <label className="flex flex-col gap-1 text-[12px] font-semibold">A year<TextInput small inputMode="decimal" value={x.year} onChange={(v) => set(i, 'year', v)} ariaLabel="Yearly price" /></label>
              <button type="button" className="btn btn-sm" disabled={tiers.length <= 1} onClick={() => setTiers((xs) => xs.filter((_, j) => j !== i))} aria-label={`Remove ${x.name}`}>Remove</button>
            </div>
            <label className="flex flex-col gap-1 text-[12px] font-semibold">Countries (two-letter codes, or * for the rest)
              <textarea className="input min-h-[60px] resize-y py-2 text-[13px]" value={x.countries} onChange={(e) => set(i, 'countries', e.target.value)} aria-label={`Countries in ${x.name}`} /></label>
          </div>
        ))}
      </div>
      <div className="flex flex-wrap gap-2">
        {tiers.length < 40 && <button type="button" className="btn btn-sm" onClick={() => setTiers((xs) => [...xs, { code: nextCode(), name: '', currency: 'USD', month: '', year: '', countries: '' }])}>Add a tier</button>}
        <button type="button" className="btn-gold btn-sm" disabled={save.isPending} onClick={() => save.mutate()} data-worldwide-save>Save</button>
        <a href="/workouts" target="_blank" rel="noreferrer" className="btn btn-sm no-underline">Open the sign-up page</a>
      </div>
      <Notice tone="warn">Payments in other currencies need Razorpay’s international payments switched on (Razorpay Dashboard › Account &amp; Settings › International payments). Until then, members abroad are told payment from their country isn’t on yet, and you get a notification.</Notice>
    </section>
  )
}

// Challenges › 66 Days Challenge (parts 60–61, App Premium): 66 days of habits and the hybrid plan. Who started, who's
// active, who finished.
function ChallengeStatsCard() {
  const me = useMe()
  const q = useQuery({ queryKey: ['challenge-stats', me.studioId], queryFn: () => challengeStats(me.studioId), refetchInterval: 120_000 })
  const hq = useQuery({ queryKey: ['challenge-stats', me.studioId, 'habits66'], queryFn: () => challengeStats(me.studioId, 'habits66'), refetchInterval: 120_000 })
  if (q.isLoading || q.error || !q.data) return null
  const s = q.data
  const hs = hq.data
  return (
    <section className="card flex flex-col gap-3 p-5" aria-label="66 Days Challenge" data-challenge-stats>
      <div className="flex flex-col gap-1">
        <h2 className="m-0 text-[16px] font-bold">66 Days Challenge (App Premium)</h2>
        {hs && <span className="text-[13px] text-muted" data-habits-stats>66 days of habits: {hs.started} joined · {hs.active_week} ticked this week · {hs.finished} finished</span>}
        <span className="text-[13px] text-muted">Hybrid plan: {s.started} started · {s.active_week} active this week · {s.finished} finished · {s.app_members} app members</span>
      </div>
      <DataTable<ChallengeStats['rows'][number]> rows={s.rows.slice(0, 20)} rowKey={(r) => r.member_id} caption="Latest on the 66-Day Hybrid Challenge"
        empty="No one has started the plan yet. It's in the app under Challenges › 66 Days Challenge, for clients with App Premium."
        columns={[
          { key: 'who', header: 'Client', cell: (r) => <Link to={`/clients/${r.member_id}`} className="font-semibold">{r.name}{r.code ? ` · ${r.code}` : ''}</Link> },
          { key: 'where', header: 'Where', cell: (r) => (r.app_only ? `App · ${countryName(r.country)}` : 'Gym') },
          { key: 'days', header: 'Days done', cell: (r) => <span className="tabular-nums">{r.days_done} / 66{r.finished_at ? ' · finished' : ''}</span> },
          { key: 'last', header: 'Last day ticked', cell: (r) => (r.last_done_at ? <span className="whitespace-nowrap">{fmtDateTime(r.last_done_at)}</span> : '—') },
        ]}
        card={(r) => (
          <div className="flex flex-col gap-0.5">
            <Link to={`/clients/${r.member_id}`} className="font-semibold">{r.name}</Link>
            <span className="text-[13px] text-muted">{r.days_done} / 66 days{r.finished_at ? ' · finished' : ''} · {r.app_only ? countryName(r.country) : 'Gym'}</span>
          </div>
        )} />
    </section>
  )
}
