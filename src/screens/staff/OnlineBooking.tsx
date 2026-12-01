import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import {
  bookingAdmin, bookingFunnel, onlineBookings, recheckBooking, saveBookingSettings, saveOnlineSlots, setStudioSecret,
  type AdminSlot, type BookingAdmin, type BookingProgram, type OnlineBooking,
} from '../../db/booking'
import { fmtDateTime, fmtDay } from '../../lib/dates'
import { Checkbox, Field, Notice, Select, TextInput } from '../../components/controls'
import { DataTable } from '../../components/table'
import { useToast } from '../../components/toast'
import { Loading, PageHeader, Section } from '../../components/ui'

// Settings › Online booking (Shaan Fitness addition): Razorpay's keys (the secret is write-only), what the website sells
// (programs, plan lengths and their prices), and the start times with their seats and prices. Online bookings lists
// everyone who booked or started to, with what they told the consultation.

const money = (n: number | null | undefined) => (n == null ? '—' : `₹${Math.round(n).toLocaleString('en-IN')}`)
const WEBHOOK = 'https://www.shaanfitness.com/razorpay/webhook'

export default function OnlineBookingSettings() {
  const me = useMe()
  const q = useQuery({ queryKey: ['booking-admin', me.studioId], queryFn: () => bookingAdmin(me.studioId) })
  return (
    <>
      <PageHeader title="Online booking" sub="Razorpay, what the website sells, and the start times with their seats"
        actions={<Link to="/online-bookings" className="btn btn-sm no-underline">Online bookings</Link>} />
      {q.isLoading ? <Loading /> : q.isError ? <div className="px-5 pt-5 lg:px-8"><Notice tone="error">{(q.error as Error).message}. If this is new, paste supabase/update.sql into Supabase first.</Notice></div>
        : q.data && <Forms key={q.dataUpdatedAt} a={q.data} studioId={me.studioId} />}
    </>
  )
}

function Forms({ a, studioId }: { a: BookingAdmin; studioId: string }) {
  return (
    <div className="flex flex-col gap-2 pb-12">
      <Status a={a} />
      <Razorpay a={a} studioId={studioId} />
      <Programs a={a} studioId={studioId} />
      <Slots a={a} studioId={studioId} />
    </div>
  )
}

function Status({ a }: { a: BookingAdmin }) {
  const mode = a.settings.key_id?.startsWith('rzp_live_') ? 'live' : a.settings.key_id?.startsWith('rzp_test_') ? 'test' : null
  return (
    <Section>
      {!a.settings.enabled ? <Notice tone="warn">Online booking is off. The website asks visitors to call or WhatsApp instead.</Notice>
        : a.pay ? <Notice tone="success">Online payments are on, in <b>{mode} mode</b>{mode === 'test' ? ': no real money is taken. Switch to the live keys when you are ready.' : '.'}</Notice>
        : <Notice tone="warn">Payments are not set up yet{!a.http ? ' (the database needs the http extension: Supabase › Database › Extensions › http)' : ''}. Until they are, bookings come to you as requests to call, with everything the person chose.</Notice>}
    </Section>
  )
}

function Razorpay({ a, studioId }: { a: BookingAdmin; studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const [keyId, setKeyId] = useState(a.settings.key_id ?? '')
  const [secret, setSecret] = useState('')
  const [hook, setHook] = useState('')
  const save = useMutation({
    mutationFn: async () => {
      if (keyId.trim() !== (a.settings.key_id ?? '')) await saveBookingSettings(studioId, { key_id: keyId.trim() || null })
      if (secret.trim()) await setStudioSecret(studioId, 'razorpay_key_secret', secret.trim())
      if (hook.trim()) await setStudioSecret(studioId, 'razorpay_webhook_secret', hook.trim())
    },
    onSuccess: () => { setSecret(''); setHook(''); toast('Razorpay saved'); void qc.invalidateQueries({ queryKey: ['booking-admin'] }) },
    onError: (e: Error) => toast(e.message),
  })
  const set = (k: 'razorpay_key_secret' | 'razorpay_webhook_secret') => a.secrets[k] ? `Saved ${fmtDateTime(a.secrets[k]!)}. Type a new one to replace it.` : 'Not set.'
  return (
    <Section title="Razorpay" id="rzp">
      <div className="card flex flex-col gap-4 p-5">
        <p className="m-0 text-[13px] text-muted">From Razorpay › Account &amp; Settings › API Keys. Test keys start with rzp_test_, live keys with rzp_live_. The secret is never shown again once saved, and only the database uses it.</p>
        <div className="grid gap-4 md:grid-cols-2">
          <Field label="Key Id" id="rzp-key"><TextInput id="rzp-key" value={keyId} onChange={setKeyId} placeholder="rzp_test_…" autoComplete="off" /></Field>
          <Field label="Key Secret" id="rzp-secret" hint={set('razorpay_key_secret')}><TextInput id="rzp-secret" type="password" value={secret} onChange={setSecret} autoComplete="new-password" /></Field>
        </div>
        <div className="grid gap-4 md:grid-cols-2">
          <Field label="Webhook secret (optional, recommended)" id="rzp-hook" hint={set('razorpay_webhook_secret')}><TextInput id="rzp-hook" type="password" value={hook} onChange={setHook} autoComplete="new-password" /></Field>
          <div className="text-[13px] text-muted">
            In Razorpay › Webhooks, add <code className="break-all">{WEBHOOK}</code> with the events <b>payment.captured</b>, <b>payment.failed</b> and <b>order.paid</b>, and the same secret. It confirms a payment even if the person closes their browser straight after paying. Without it, the database checks with Razorpay every 5 minutes.
          </div>
        </div>
        <div><button type="button" className="btn btn-gold" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save Razorpay'}</button></div>
      </div>
    </Section>
  )
}

type TermRow = { code: string; label: string; days: string; sessions: string; extension_days: string; price: string; general_price: string; steam: string }
type ProgRow = Omit<BookingProgram, 'terms' | 'window' | 'includes' | 'sale_from' | 'start_from'> & { sale_from: string; start_from: string; includes: string; terms: TermRow[] }
const str = (v: unknown) => (v == null ? '' : String(v))

function Programs({ a, studioId }: { a: BookingAdmin; studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const s = a.settings
  const [enabled, setEnabled] = useState(s.enabled)
  const [hold, setHold] = useState(str(s.hold_minutes))
  const [ahead, setAhead] = useState(str(s.days_ahead))
  const [found, setFound] = useState({ program: s.founding?.program ?? '', from: s.founding?.from ?? '', to: s.founding?.to ?? '', limit: str(s.founding?.limit ?? '') })
  const [progs, setProgs] = useState<ProgRow[]>(() => s.programs.map((p) => ({
    ...p, active: p.active !== false, sale_from: p.sale_from ?? '', start_from: p.start_from ?? '', includes: (p.includes ?? []).join('\n'),
    terms: p.terms.map((t) => ({ code: t.code, label: t.label, days: str(t.days), sessions: str(t.sessions), extension_days: str(t.extension_days), price: str(t.price), general_price: str(t.general_price), steam: t.steam ?? '' })),
  })))
  const setP = (i: number, patch: Partial<ProgRow>) => setProgs((xs) => xs.map((x, j) => (j === i ? { ...x, ...patch } : x)))
  const setT = (i: number, k: number, patch: Partial<TermRow>) => setP(i, { terms: progs[i].terms.map((t, j) => (j === k ? { ...t, ...patch } : t)) })
  const save = useMutation({
    mutationFn: () => saveBookingSettings(studioId, {
      enabled, hold_minutes: Number(hold) || 15, days_ahead: Number(ahead) || 60,
      founding: found.program ? { program: found.program, from: found.from, to: found.to, limit: Number(found.limit) || 0 } : null,
      programs: progs.map((p) => ({ ...p, includes: p.includes.split('\n').map((x) => x.trim()).filter(Boolean), sale_from: p.sale_from || null, start_from: p.start_from || null, terms: p.terms.map((t) => ({ ...t, days: Number(t.days), sessions: t.sessions ? Number(t.sessions) : null, extension_days: Number(t.extension_days || 0), price: t.price ? Number(t.price) : null, general_price: t.general_price ? Number(t.general_price) : null, steam: t.steam || null })) })) as unknown as BookingProgram[],
    }),
    onSuccess: () => { toast('Online booking saved'); void qc.invalidateQueries({ queryKey: ['booking-admin'] }) },
    onError: (e: Error) => toast(e.message),
  })
  return (
    <Section title="What the website sells" id="sells">
      <div className="card flex flex-col gap-4 p-5">
        <Checkbox checked={enabled} onChange={setEnabled} label="Take bookings on the website" />
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Hold a seat while paying (minutes)" id="b-hold"><TextInput id="b-hold" inputMode="numeric" value={hold} onChange={setHold} /></Field>
          <Field label="Book up to (days ahead)" id="b-ahead"><TextInput id="b-ahead" inputMode="numeric" value={ahead} onChange={setAhead} /></Field>
        </div>
        <fieldset className="m-0 grid gap-3 border-0 p-0 sm:grid-cols-2 lg:grid-cols-4">
          <legend className="mb-1 p-0 text-[13px] font-semibold">Founding-member offer (keeps the price on on-time renewals)</legend>
          <Field label="Program" id="f-prog"><Select id="f-prog" value={found.program} onChange={(v) => setFound({ ...found, program: v })} placeholder="No offer" options={progs.map((p) => ({ value: p.code, label: p.name }))} /></Field>
          <Field label="From" id="f-from"><TextInput id="f-from" type="date" value={found.from} onChange={(v) => setFound({ ...found, from: v })} /></Field>
          <Field label="To" id="f-to"><TextInput id="f-to" type="date" value={found.to} onChange={(v) => setFound({ ...found, to: v })} /></Field>
          <Field label={`Places${a.founding.limit != null ? ` (${a.founding.left ?? 0} left)` : ''}`} id="f-limit"><TextInput id="f-limit" inputMode="numeric" value={found.limit} onChange={(v) => setFound({ ...found, limit: v })} /></Field>
        </fieldset>
      </div>
      {progs.map((p, i) => (
        <div key={p.code} className="card flex flex-col gap-3 p-5">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <strong className="text-[16px]">{p.name} <span className="chip chip-muted ml-1">{p.family === 'coaching' ? 'Coaching' : 'General'}</span></strong>
            <Checkbox checked={p.active !== false} onChange={(v) => setP(i, { active: v })} label="Sold online" />
          </div>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Field label="Name" id={`p-n-${i}`}><TextInput id={`p-n-${i}`} value={p.name} onChange={(v) => setP(i, { name: v })} maxLength={60} /></Field>
            <Field label="Format" id={`p-f-${i}`}><TextInput id={`p-f-${i}`} value={p.format ?? ''} onChange={(v) => setP(i, { format: v })} maxLength={120} /></Field>
            <Field label="On sale from" id={`p-s-${i}`} hint="Empty: now"><TextInput id={`p-s-${i}`} type="date" value={p.sale_from} onChange={(v) => setP(i, { sale_from: v })} /></Field>
            <Field label="Earliest start" id={`p-st-${i}`} hint="Empty: tomorrow"><TextInput id={`p-st-${i}`} type="date" value={p.start_from} onChange={(v) => setP(i, { start_from: v })} /></Field>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full min-w-[720px] text-[13px]">
              <thead><tr className="text-left text-muted"><th className="py-1 pr-2">Length</th><th className="pr-2">Days</th><th className="pr-2">Sessions</th><th className="pr-2">Extension days</th>
                <th className="pr-2">{p.family === 'coaching' ? 'Price' : 'General price (struck through)'}</th><th>Steam included</th></tr></thead>
              <tbody>
                {p.terms.map((t, k) => (
                  <tr key={t.code}>
                    <td className="py-1 pr-2"><TextInput small ariaLabel={`${p.name} length name`} value={t.label} onChange={(v) => setT(i, k, { label: v })} /></td>
                    <td className="pr-2"><TextInput small ariaLabel={`${t.label} days`} inputMode="numeric" value={t.days} onChange={(v) => setT(i, k, { days: v })} className="w-20" /></td>
                    <td className="pr-2"><TextInput small ariaLabel={`${t.label} sessions`} inputMode="numeric" value={t.sessions} onChange={(v) => setT(i, k, { sessions: v })} placeholder="Daily" className="w-20" /></td>
                    <td className="pr-2"><TextInput small ariaLabel={`${t.label} extension days`} inputMode="numeric" value={t.extension_days} onChange={(v) => setT(i, k, { extension_days: v })} className="w-20" /></td>
                    <td className="pr-2">{p.family === 'coaching'
                      ? <TextInput small ariaLabel={`${t.label} price`} inputMode="numeric" value={t.price} onChange={(v) => setT(i, k, { price: v })} className="w-28" />
                      : <TextInput small ariaLabel={`${t.label} general price`} inputMode="numeric" value={t.general_price} onChange={(v) => setT(i, k, { general_price: v })} className="w-28" />}</td>
                    <td><TextInput small ariaLabel={`${t.label} steam`} value={t.steam} onChange={(v) => setT(i, k, { steam: v })} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {p.family === 'general' && <p className="m-0 text-[12px] text-muted">General prices by start time are set under Start times below.</p>}
        </div>
      ))}
      <div><button type="button" className="btn btn-gold" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save what the website sells'}</button></div>
    </Section>
  )
}

type SlotRow = { id: string | null; program: string; label: string; start: string; end: string; capacity: string; prices: Record<string, string>; note: string; batch_id: string; active: boolean; taken: number }
const toRow = (s: AdminSlot): SlotRow => ({
  id: s.id, program: s.program, label: s.label, start: s.start, end: s.end, capacity: str(s.capacity), note: s.note ?? '', batch_id: s.batch_id ?? '', active: s.active, taken: s.taken,
  prices: Object.fromEntries(Object.entries(s.prices ?? {}).map(([k, v]) => [k, str(v)])),
})

function Slots({ a, studioId }: { a: BookingAdmin; studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const [rows, setRows] = useState<SlotRow[]>(() => a.slots.map(toRow))
  const set = (i: number, patch: Partial<SlotRow>) => setRows((xs) => xs.map((x, j) => (j === i ? { ...x, ...patch } : x)))
  const save = useMutation({
    mutationFn: () => saveOnlineSlots(studioId, rows.map((r) => ({
      id: r.id, program: r.program, label: r.label, start: r.start, end: r.end, capacity: Number(r.capacity), note: r.note || null, batch_id: r.batch_id || null, active: r.active,
      prices: Object.keys(r.prices).some((k) => r.prices[k]) ? Object.fromEntries(Object.entries(r.prices).filter(([, v]) => v).map(([k, v]) => [k, Number(v)])) : null,
    }))),
    onSuccess: () => { toast('Start times saved'); void qc.invalidateQueries({ queryKey: ['booking-admin'] }) },
    onError: (e: Error) => toast(e.message),
  })
  const batchOpts = a.batches.map((b) => ({ value: b.id, label: `${b.name} (${b.start}–${b.end})` }))
  return (
    <Section title="Start times" id="slots">
      <p className="m-0 text-[13px] text-muted">Seats are counted live on the website: paid online bookings, seats held while someone pays, and, when a start time is linked to a batch, members on that batch sold at the desk. Taken shows today (or the first start date).</p>
      {a.settings.programs.map((p) => {
        const list = rows.map((r, i) => ({ r, i })).filter((x) => x.r.program === p.code)
        return (
          <div key={p.code} className="card flex flex-col gap-2 p-5">
            <strong className="text-[15px]">{p.name}</strong>
            <div className="overflow-x-auto">
              <table className="w-full min-w-[900px] text-[13px]">
                <thead><tr className="text-left text-muted"><th className="py-1 pr-2">Name</th><th className="pr-2">Starts</th><th className="pr-2">Ends</th><th className="pr-2">Seats</th><th className="pr-2">Taken</th>
                  {p.family === 'general' && p.terms.map((t) => <th key={t.code} className="pr-2">{t.label}</th>)}
                  <th className="pr-2">Batch</th><th className="pr-2">Note</th><th>On</th></tr></thead>
                <tbody>
                  {list.map(({ r, i }) => (
                    <tr key={r.id ?? `new-${i}`} className={r.active ? '' : 'opacity-60'}>
                      <td className="py-1 pr-2"><TextInput small ariaLabel="Name" value={r.label} onChange={(v) => set(i, { label: v })} className="w-36" maxLength={40} /></td>
                      <td className="pr-2"><TextInput small ariaLabel="Starts" type="time" value={r.start} onChange={(v) => set(i, { start: v })} /></td>
                      <td className="pr-2"><TextInput small ariaLabel="Ends" type="time" value={r.end} onChange={(v) => set(i, { end: v })} /></td>
                      <td className="pr-2"><TextInput small ariaLabel="Seats" inputMode="numeric" value={r.capacity} onChange={(v) => set(i, { capacity: v })} className="w-16" /></td>
                      <td className="pr-2 tabular-nums">{r.id ? `${r.taken}/${r.capacity}` : '—'}</td>
                      {p.family === 'general' && p.terms.map((t) => (
                        <td key={t.code} className="pr-2"><TextInput small ariaLabel={`${t.label} price`} inputMode="numeric" value={r.prices[t.code] ?? ''} onChange={(v) => set(i, { prices: { ...r.prices, [t.code]: v } })} className="w-24" /></td>
                      ))}
                      <td className="pr-2"><Select small ariaLabel="Batch" value={r.batch_id} onChange={(v) => set(i, { batch_id: v })} placeholder="Not linked" options={batchOpts} className="w-44" /></td>
                      <td className="pr-2"><TextInput small ariaLabel="Note" value={r.note} onChange={(v) => set(i, { note: v })} maxLength={160} /></td>
                      <td><input type="checkbox" className="check" aria-label="Offered" checked={r.active} onChange={(e) => set(i, { active: e.target.checked })} /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <div><button type="button" className="btn btn-sm" onClick={() => setRows((xs) => [...xs, { id: null, program: p.code, label: p.name, start: '', end: '', capacity: '6', prices: {}, note: '', batch_id: '', active: true, taken: 0 }])}>Add a start time</button></div>
          </div>
        )
      })}
      <div><button type="button" className="btn btn-gold" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save start times'}</button></div>
    </Section>
  )
}

// The bookings list ----------------------------------------------------------------------------------------------------
const STATUS: Record<OnlineBooking['status'], { label: string; chip: string }> = {
  paid: { label: 'Paid', chip: 'chip-green' }, held: { label: 'Paying now', chip: 'chip-info' }, requested: { label: 'Request (call)', chip: 'chip-amber' },
  expired: { label: 'Not paid', chip: 'chip-muted' }, replaced: { label: 'Replaced', chip: 'chip-muted' }, failed: { label: 'Failed', chip: 'chip-red' },
}
const TABS = [{ v: '', l: 'All' }, { v: 'paid', l: 'Paid' }, { v: 'requested', l: 'Requests' }, { v: 'expired', l: 'Not paid' }, { v: 'held', l: 'Paying now' }]

export function OnlineBookingsList() {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const [status, setStatus] = useState('')
  const q = useQuery({ queryKey: ['online-bookings', me.studioId, status], queryFn: () => onlineBookings(me.studioId, status || null), refetchInterval: 60_000 })
  const check = useMutation({
    mutationFn: recheckBooking,
    onSuccess: (s) => { toast(s === 'paid' ? 'Paid at Razorpay' : 'Not paid at Razorpay yet'); void qc.invalidateQueries({ queryKey: ['online-bookings'] }) },
    onError: (e: Error) => toast(e.message),
  })
  const actions = (b: OnlineBooking) => (
    <div className="flex flex-wrap gap-1.5">
      {b.member_id && <Link to={`/clients/${b.member_id}`} className="btn btn-sm no-underline">Client</Link>}
      {(b.status === 'paid' || b.status === 'requested') && <a href={`/booking/receipt/${b.token}`} target="_blank" rel="noreferrer" className="btn btn-sm no-underline">{b.status === 'paid' ? 'Receipt' : 'Page'}</a>}
      {b.rzp_order_id && (b.status !== 'paid' || !b.captured_at) && <button type="button" className="btn btn-sm" disabled={check.isPending} onClick={() => check.mutate(b.id)}>Check Razorpay</button>}
    </div>
  )
  const plan = (b: OnlineBooking) => (
    <div className="max-w-[340px]">
      <div className="font-semibold">{b.program_name} · {b.term_label}</div>
      <div className="text-[12px] text-muted">{b.slot_text} · from {fmtDay(b.start_date, 'd MMM yyyy')}</div>
      {b.founding && <span className="chip chip-amber mt-1">Founding member</span>}
      {b.over_capacity && <span className="chip chip-red mt-1">Time was full: offer another</span>}
    </div>
  )
  return (
    <>
      <PageHeader title="Online bookings" sub="Everyone who booked on the website, or started to"
        actions={me.role === 'owner' && <Link to="/settings/online-booking" className="btn btn-sm no-underline">Settings</Link>} />
      <div className="flex flex-col gap-4 px-5 pt-5 pb-10 lg:px-8">
        <FunnelPanel studioId={me.studioId} />
        <div role="tablist" aria-label="Status" className="flex flex-wrap gap-1.5">
          {TABS.map((t) => (
            <button key={t.l} type="button" role="tab" aria-selected={status === t.v} onClick={() => setStatus(t.v)}
              className={`rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${status === t.v ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t.l}</button>
          ))}
        </div>
        <DataTable<OnlineBooking> loading={q.isLoading} rows={q.data ?? []} rowKey={(b) => b.id} caption="Online bookings"
          empty="No online bookings yet. They appear here as soon as someone presses Pay on the website."
          columns={[
            { key: 'when', header: 'When', cell: (b) => <span className="whitespace-nowrap">{fmtDateTime(b.created_at)}</span> },
            { key: 'who', header: 'Name', cell: (b) => <div><div className="font-semibold">{b.name}</div><div className="text-[12px] text-muted">{b.phone}{b.email ? ` · ${b.email}` : ''}</div>{(b.member_code || b.enquiry_code) && <div className="text-[12px] text-muted">{b.member_code ?? b.enquiry_code}</div>}</div> },
            { key: 'plan', header: 'Plan', cell: plan },
            { key: 'amt', header: 'Amount', cell: (b) => <div className="whitespace-nowrap tabular-nums">{money(b.amount)}{b.receipt_no && <div className="text-[12px] text-muted">{b.receipt_no}</div>}</div> },
            { key: 'st', header: 'Status', cell: (b) => <div><span className={`chip ${STATUS[b.status].chip}`}>{STATUS[b.status].label}</span>{b.paid_at && <div className="text-[12px] text-muted">{b.rzp_method ?? 'Razorpay'}{b.captured_at ? '' : ' · capture pending'}</div>}{b.last_error && <div className="max-w-[220px] text-[12px] text-red">{b.last_error}</div>}</div> },
            { key: 'src', header: 'Came from', cell: (b) => <span className="chip chip-muted whitespace-nowrap" title={b.source_detail ? Object.entries(b.source_detail).map(([k, v]) => `${k}: ${v}`).join(', ') : undefined}>{b.source}</span> },
            { key: 'told', header: 'What they told us', cell: (b) => <div className="line-clamp-3 max-w-[320px] text-[12px] text-muted">{b.summary || '—'}</div> },
            { key: 'act', header: 'Action', cell: actions },
          ]}
          card={(b) => (
            <div className="flex flex-col gap-1.5">
              <div className="flex items-center justify-between gap-2"><strong>{b.name}</strong><span className={`chip ${STATUS[b.status].chip}`}>{STATUS[b.status].label}</span></div>
              <span className="text-[13px] text-muted">{b.phone} · {fmtDateTime(b.created_at)}</span>
              {plan(b)}
              <span className="text-[14px] font-semibold">{money(b.amount)}</span>
              {b.summary && <span className="line-clamp-3 text-[12px] text-muted">{b.summary}</span>}
              {actions(b)}
            </div>
          )} />
      </div>
    </>
  )
}

// The sales funnel: of the browser sessions that opened booking, how many reached each step and paid; the money; and
// which sources (campaigns, ad clicks, sites) bring visits and paying members.
const FUNNEL: [keyof import('../../db/booking').Funnel['steps'], string][] = [
  ['open', 'Opened booking'], ['consult', 'Answered the questions'], ['times', 'Saw times and prices'], ['slot', 'Chose a time'],
  ['details', 'Reached payment'], ['pay', 'Pressed Pay'], ['paid', 'Paid'],
]
const pct = (a: number, b: number) => (b > 0 ? `${Math.round((a / b) * 1000) / 10}%` : '—')

function FunnelPanel({ studioId }: { studioId: string }) {
  const [days, setDays] = useState(30)
  const q = useQuery({ queryKey: ['booking-funnel', studioId, days], queryFn: () => bookingFunnel(studioId, days) })
  const f = q.data
  const opened = f?.steps.open ?? 0
  return (
    <section className="card flex flex-col gap-4 p-5" data-funnel aria-labelledby="funnel-h">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 id="funnel-h" className="m-0 text-[16px] font-semibold">Sales funnel</h2>
        <div role="tablist" aria-label="Period" className="flex gap-1.5">
          {[7, 30, 90].map((d) => (
            <button key={d} type="button" role="tab" aria-selected={days === d} onClick={() => setDays(d)}
              className={`rounded-full border px-3 py-1 text-[12px] font-semibold ${days === d ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{d} days</button>
          ))}
        </div>
      </div>
      {q.isLoading ? <Loading /> : q.isError ? <Notice tone="error">{(q.error as Error).message}</Notice> : f && (
        <>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Stat label="Paid online" value={money(f.paid.revenue)} sub={`${f.paid.count} bookings`} />
            <Stat label="Visit to paid" value={pct(f.steps.paid ?? 0, opened)} sub={`${opened} opened booking`} />
            <Stat label="Leads to call" value={String((f.steps.lead ?? 0) + f.requests + f.abandoned)} sub={`${f.steps.lead ?? 0} asked for their plan · ${f.abandoned} didn’t finish paying${f.requests ? ` · ${f.requests} requests` : ''}`} />
            <Stat label="Average booking" value={f.paid.count ? money(f.paid.revenue / f.paid.count) : '—'} sub="per paid booking" />
          </div>
          <ol className="m-0 flex list-none flex-col gap-1.5 p-0">
            {FUNNEL.map(([k, label]) => {
              const n = f.steps[k] ?? 0
              return (
                <li key={k} className="grid grid-cols-[150px_1fr_90px] items-center gap-3 text-[13px] sm:grid-cols-[190px_1fr_110px]">
                  <span>{label}</span>
                  <span className="h-2.5 overflow-hidden rounded-full bg-line" aria-hidden="true"><span className="block h-full rounded-full bg-gold" style={{ width: opened ? `${Math.max(2, (n / opened) * 100)}%` : '0%' }} /></span>
                  <span className="tabular-nums text-right">{n} <span className="text-muted">· {pct(n, opened)}</span></span>
                </li>
              )
            })}
          </ol>
          <div className="grid gap-4 lg:grid-cols-2">
            <div className="overflow-x-auto">
              <table className="w-full text-[13px]">
                <caption className="pb-1 text-left text-[13px] font-semibold">Where they came from</caption>
                <thead><tr className="text-left text-muted"><th className="py-1">Source</th><th className="text-right">Visits</th><th className="text-right">Paid</th><th className="text-right">Revenue</th><th className="text-right">Visit to paid</th></tr></thead>
                <tbody>{f.sources.length ? f.sources.map((s) => (
                  <tr key={s.source} className="border-t border-line"><td className="py-1.5">{s.source}</td><td className="text-right tabular-nums">{s.visits}</td><td className="text-right tabular-nums">{s.bookings}</td>
                    <td className="text-right tabular-nums">{money(s.revenue)}</td><td className="text-right tabular-nums">{pct(s.bookings, s.visits)}</td></tr>
                )) : <tr><td colSpan={5} className="py-2 text-muted">No visits yet.</td></tr>}</tbody>
              </table>
              <p className="m-0 mt-2 text-[12px] text-muted">Tag your ad and post links with utm_source and utm_campaign (for example ?utm_source=instagram&amp;utm_campaign=dec-reel) to see each campaign here.</p>
            </div>
            <div className="overflow-x-auto">
              <table className="w-full text-[13px]">
                <caption className="pb-1 text-left text-[13px] font-semibold">What sells</caption>
                <thead><tr className="text-left text-muted"><th className="py-1">Program</th><th className="text-right">Bookings</th><th className="text-right">Revenue</th></tr></thead>
                <tbody>{f.by_program.length ? f.by_program.map((p) => (
                  <tr key={p.name} className="border-t border-line"><td className="py-1.5">{p.name}</td><td className="text-right tabular-nums">{p.bookings}</td><td className="text-right tabular-nums">{money(p.revenue)}</td></tr>
                )) : <tr><td colSpan={3} className="py-2 text-muted">No paid bookings yet.</td></tr>}</tbody>
              </table>
            </div>
          </div>
        </>
      )}
    </section>
  )
}

function Stat({ label, value, sub }: { label: string; value: string; sub: string }) {
  return (
    <div className="rounded-2xl border border-line bg-surface p-4">
      <div className="text-[12px] font-semibold text-muted">{label}</div>
      <div className="text-[22px] font-semibold tabular-nums">{value}</div>
      <div className="text-[12px] text-muted">{sub}</div>
    </div>
  )
}
