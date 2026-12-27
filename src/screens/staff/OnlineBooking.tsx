import { ShareLinks, TeamBookingLinks } from '../../components/BookingLinks'
import { MetaAds } from '../../components/MetaAds'
import { Justdial } from '../../components/Justdial'
import { AssistantCard } from '../../components/AssistantCard'
import { useState, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import {
  bookingAdmin, bookingFunnel, messageChannels, onlineBookings, razorpayCheck, recheckBooking, saveBookingSettings, saveOnlineSlots, setStudioSecret, websiteEnquiries,
  type AdminSlot, type BookingAdmin, type BookingProgram, type Channels, type DepositRule, type OnlineBooking, type SentMessage, type WebsiteEnquiry,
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
      <Section><ShareLinks studioId={studioId} /></Section>
      <Section><MetaAds studioId={studioId} /></Section>
      <Section><Justdial studioId={studioId} /></Section>
      <Section><AssistantCard studioId={studioId} /></Section>
      <Section>
        <div className="card flex flex-wrap items-center justify-between gap-3 p-5" data-partners-moved>
          <div><h2 className="eyebrow">Referral partners</h2><p className="m-0 mt-1 text-[13px] text-muted">Influencers, doctors and other partners, their links and codes, and everyone they brought are in the Partners menu.</p></div>
          <Link to="/partners" className="btn btn-sm no-underline">Open Partners</Link>
        </div>
      </Section>
      <Section><TeamBookingLinks studioId={studioId} /></Section>
      <Programs a={a} studioId={studioId} />
      <Deposits a={a} studioId={studioId} />
      <Slots a={a} studioId={studioId} />
    </div>
  )
}

function Status({ a }: { a: BookingAdmin }) {
  const mode = a.settings.key_id?.startsWith('rzp_live_') ? 'live' : a.settings.key_id?.startsWith('rzp_test_') ? 'test' : null
  const ch = a.channels
  const steps: [boolean, string, ReactNode][] = [
    [mode === 'live', 'Razorpay live Key Id', mode === 'test' ? 'Test key saved: switch to the live one (Razorpay › Live mode › API Keys).' : 'Razorpay › switch to Live mode › Account & Settings › API Keys › Generate key.'],
    [!!a.secrets.razorpay_key_secret, 'Razorpay Key Secret', 'Shown once by Razorpay when you generate the key.'],
    [!!a.secrets.razorpay_webhook_secret, 'Razorpay webhook', <>Razorpay › Webhooks › Add: <code className="break-all">{WEBHOOK}</code>, events payment.captured, payment.failed, order.paid.</>],
    [!!ch?.whatsapp, 'WhatsApp connected', <>Receipts and welcomes on WhatsApp: <Link to="/whatsapp/qr">QR Manager</Link>.</>],
    [!!ch?.email, 'Email connected', <>Receipts by email from your mailbox: <Link to="/centers/email">Email Manager</Link>.</>],
  ]
  return (
    <Section>
      {!a.settings.enabled ? <Notice tone="warn">Online booking is off. The website asks visitors to call or WhatsApp instead.</Notice>
        : a.pay ? <Notice tone="success">Online payments are on, in <b>{mode} mode</b>{mode === 'test' ? ': no real money is taken. Switch to the live keys when you are ready.' : ': real payments, straight to your bank account.'}</Notice>
        : <Notice tone="warn">Payments are not set up yet{!a.http ? ' (the database needs the http extension: Supabase › Database › Extensions › http)' : ''}. Until they are, bookings come to you as requests to call, with everything the person chose.</Notice>}
      <div className="card flex flex-col gap-2 p-5" data-golive>
        <strong className="text-[15px]">Going live</strong>
        <ul className="m-0 flex list-none flex-col gap-2 p-0">
          {steps.map(([ok, label, how]) => (
            <li key={label} className="grid grid-cols-[22px_1fr] gap-2 text-[13px]">
              <span aria-hidden="true" className={ok ? 'text-green' : 'text-muted'}>{ok ? '✓' : '○'}</span>
              <span><b>{label}</b>{ok ? '' : <span className="text-muted"> · {how}</span>}</span>
            </li>
          ))}
        </ul>
        {ch && ch.waiting > 0 && <p className="m-0 text-[12px] text-muted">{ch.waiting} message{ch.waiting === 1 ? '' : 's'} waiting to send.</p>}
      </div>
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
    onSuccess: () => { setSecret(''); setHook(''); toast('Razorpay saved'); check.reset(); void qc.invalidateQueries({ queryKey: ['booking-admin'] }) },
    onError: (e: Error) => toast(e.message),
  })
  const check = useMutation({ mutationFn: () => razorpayCheck(studioId) })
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
        <div className="flex flex-wrap items-center gap-3">
          <button type="button" className="btn-gold" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save Razorpay'}</button>
          <button type="button" className="btn" disabled={check.isPending || save.isPending} onClick={() => check.mutate()}>{check.isPending ? 'Checking…' : 'Check Razorpay'}</button>
        </div>
        {check.data || check.error ? (
          <p role="status" data-rzp-check={check.data?.ok ? 'ok' : 'fail'} className={`m-0 text-[13px] ${check.data?.ok ? 'text-[var(--ok,#16a34a)]' : 'text-[var(--danger,#dc2626)]'}`}>
            {check.data?.message ?? (check.error as Error).message}
          </p>
        ) : null}
      </div>
    </Section>
  )
}

type TermRow = {
  code: string; label: string; days: string; sessions: string; extension_days: string; price: string; general_price: string; steam: string
  sale: 'on' | 'shown' | 'off'; auto: boolean
}
type ProgRow = Omit<BookingProgram, 'terms' | 'window' | 'includes' | 'sale_from' | 'start_from' | 'flexible' | 'pricing' | 'group'> & {
  sale_from: string; start_from: string; includes: string; terms: TermRow[]
  /** Clients choose their own length; a day pass and a week as a % of 1 month. */
  flexible: boolean; day: string; week: string
  /** A coached group's calendar (part 89): the first group's first day and the weeks between groups. */
  group_first: string; group_gap: string
}
/** Coached groups (gym, not personal training) and general programs can sell a day, a week and own lengths. */
const shortOk = (p: Pick<ProgRow, 'family' | 'kind'>) => p.family === 'general' || (p.family === 'coaching' && p.kind === 'gym')
const AUTO_TERMS: TermRow[] = [
  { code: '1d', label: '1 day', days: '1', sessions: '1', extension_days: '0', price: '', general_price: '', steam: '', sale: 'on', auto: true },
  { code: '1w', label: '1 week', days: '7', sessions: '', extension_days: '0', price: '', general_price: '', steam: '', sale: 'on', auto: true },
]
const str = (v: unknown) => (v == null ? '' : String(v))
const SALE_OPTIONS = [{ value: 'on', label: 'On sale' }, { value: 'shown', label: 'Shown, not sold' }, { value: 'off', label: 'Hidden' }]
const sharePct = (v: number | undefined, d: number) => String(Math.round((v ?? d) * 100))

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
    terms: p.terms.map((t) => ({ code: t.code, label: t.label, days: str(t.days), sessions: str(t.sessions), extension_days: str(t.extension_days), price: str(t.price), general_price: str(t.general_price), steam: t.steam ?? '',
      sale: t.sale ?? 'on', auto: !!t.auto })),
    flexible: p.flexible === true || (!!p.flexible && typeof p.flexible === 'object'), day: sharePct(p.pricing?.day, 0.22), week: sharePct(p.pricing?.week, 0.45),
    group_first: p.group?.first ?? '', group_gap: str(p.group?.gap_weeks ?? 1),
  })))
  const setP = (i: number, patch: Partial<ProgRow>) => setProgs((xs) => xs.map((x, j) => (j === i ? { ...x, ...patch } : x)))
  // Unsaved changes: the save bar stays in view (at the bottom of the screen) while this section is on screen.
  const snapshot = JSON.stringify({ enabled, hold, ahead, found, progs })
  const [saved] = useState(snapshot)
  const dirty = snapshot !== saved
  const setT = (i: number, k: number, patch: Partial<TermRow>) => setP(i, { terms: progs[i].terms.map((t, j) => (j === k ? { ...t, ...patch } : t)) })
  const save = useMutation({
    mutationFn: () => saveBookingSettings(studioId, {
      enabled, hold_minutes: Number(hold) || 15, days_ahead: Number(ahead) || 60,
      founding: found.program ? { program: found.program, from: found.from, to: found.to, limit: Number(found.limit) || 0 } : null,
      programs: progs.map(({ day, week, group_first, group_gap, ...p }) => ({ ...p, includes: p.includes.split('\n').map((x) => x.trim()).filter(Boolean), sale_from: p.sale_from || null, start_from: p.start_from || null,
        pricing: { day: (Number(day) || 22) / 100, week: (Number(week) || 45) / 100 },
        group: group_first ? { first: group_first, gap_weeks: Number(group_gap || 1) } : null,
        terms: p.terms.map((t) => ({ ...t, days: Number(t.days), sessions: t.sessions ? Number(t.sessions) : null, extension_days: Number(t.extension_days || 0), price: t.price ? Number(t.price) : null, general_price: t.general_price ? Number(t.general_price) : null, steam: t.steam || null })) })) as unknown as BookingProgram[],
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
              <thead><tr className="text-left text-muted"><th className="py-1 pr-2">Length</th><th className="pr-2">On the website</th><th className="pr-2">Days</th><th className="pr-2">Sessions</th><th className="pr-2">Extension days</th>
                <th className="pr-2">{p.family === 'coaching' ? 'Price' : 'General price (struck through)'}</th><th>Steam included</th></tr></thead>
              <tbody>
                {p.terms.map((t, k) => (
                  <tr key={t.code} className={t.sale === 'on' ? '' : 'opacity-60'}>
                    <td className="py-1 pr-2"><TextInput small ariaLabel={`${p.name} length name`} value={t.label} onChange={(v) => setT(i, k, { label: v })} /></td>
                    <td className="pr-2"><Select small ariaLabel={`${p.name} ${t.label} on the website`} value={t.sale} onChange={(v) => setT(i, k, { sale: v as TermRow['sale'] })} options={SALE_OPTIONS} className="w-40" /></td>
                    <td className="pr-2"><TextInput small ariaLabel={`${t.label} days`} inputMode="numeric" value={t.days} onChange={(v) => setT(i, k, { days: v })} className="w-20" /></td>
                    <td className="pr-2"><TextInput small ariaLabel={`${t.label} sessions`} inputMode="numeric" value={t.sessions} onChange={(v) => setT(i, k, { sessions: v })} placeholder="Daily" className="w-20" /></td>
                    <td className="pr-2"><TextInput small ariaLabel={`${t.label} extension days`} inputMode="numeric" value={t.extension_days} onChange={(v) => setT(i, k, { extension_days: v })} className="w-20" /></td>
                    <td className="pr-2">{p.family === 'coaching' && t.auto
                      ? <span className="text-muted" title="Priced by the system from the lengths around it">Auto</span>
                      : p.family === 'coaching'
                      ? <TextInput small ariaLabel={`${t.label} price`} inputMode="numeric" value={t.price} onChange={(v) => setT(i, k, { price: v })} className="w-28" />
                      : <TextInput small ariaLabel={`${t.label} general price`} inputMode="numeric" value={t.general_price} onChange={(v) => setT(i, k, { general_price: v })} className="w-28" />}</td>
                    <td><TextInput small ariaLabel={`${t.label} steam`} value={t.steam} onChange={(v) => setT(i, k, { steam: v })} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {p.family === 'coaching' && p.kind === 'gym' && (
            <div className="flex flex-col gap-3 rounded-xl border border-line p-3" data-group-calendar={p.code}>
              <strong className="text-[14px]">Group calendar</strong>
              <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                <Field label="First group starts" id={`p-gf-${i}`} hint="A Monday. Empty: no groups, any start date"><TextInput id={`p-gf-${i}`} type="date" value={p.group_first} onChange={(v) => setP(i, { group_first: v })} /></Field>
                <Field label="Weeks between groups" id={`p-gg-${i}`}><TextInput id={`p-gg-${i}`} inputMode="numeric" value={p.group_gap} onChange={(v) => setP(i, { group_gap: v })} /></Field>
              </div>
              <p className="m-0 text-[12px] text-muted">
                Each group runs for the longest length on sale (12 weeks), then the weeks between, then the next group. 12 weeks start only on a group's first day, and
                the next one can always be pre-booked. 4 weeks start only at a 4-week block of a group. A day, a week and own lengths start once the first group has begun
                and finish by the end of that group, or within the weeks between.
              </p>
              {!p.terms.some((t) => t.code === '1d') && (
                <button type="button" className="btn btn-sm self-start" onClick={() => setP(i, { terms: [...AUTO_TERMS, ...p.terms.filter((t) => !AUTO_TERMS.some((x) => x.code === t.code))] })}>
                  Add 1 day and 1 week
                </button>
              )}
            </div>
          )}
          {shortOk(p) && (
            <div className="flex flex-col gap-3 rounded-xl border border-line p-3">
              <Checkbox checked={p.flexible} onChange={(v) => setP(i, { flexible: v })} label="Clients can choose their own length (any number of days, or months), up to the longest length on sale" />
              <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                <Field label="1 day, as a % of 1 month" id={`p-day-${i}`} hint="Used when a start time has no 1 day price"><TextInput id={`p-day-${i}`} inputMode="numeric" value={p.day} onChange={(v) => setP(i, { day: v })} /></Field>
                <Field label="1 week, as a % of 1 month" id={`p-week-${i}`} hint="Used when a start time has no 1 week price"><TextInput id={`p-week-${i}`} inputMode="numeric" value={p.week} onChange={(v) => setP(i, { week: v })} /></Field>
              </div>
              <p className="m-0 text-[12px] text-muted">The system prices every other number of days between the lengths around it, rounded up to end in 9: a longer plan never costs less, and never less a day than the next standard length, so 1 and 3 months stay the best value. Prices by start time are set under Start times below.</p>
            </div>
          )}
        </div>
      ))}
      <div className={`sticky bottom-3 z-20 flex flex-col gap-2 ${dirty ? 'rounded-2xl border border-gold/50 bg-surface/95 p-3 shadow-lg backdrop-blur' : ''}`}>
        <div className="flex flex-wrap items-center gap-3">
          <button type="button" className="btn-gold" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save what the website sells'}</button>
          {dirty && !save.isPending && <span className="text-[13px] font-semibold text-gold" role="status">Changes not saved yet</span>}
        </div>
        {/* The reason stays on screen until the next try (a toast is easy to miss). */}
        {save.isError && <Notice tone="error">Not saved: {(save.error as Error).message}</Notice>}
      </div>
    </Section>
  )
}

// Pay part now to hold a seat, the rest by a date (part 68). The balance is an ordinary balance due: it shows in the
// Balance Due Register, with a "Balance due" follow-up for the front desk two days before it is due.
type DepRow = { program: string; term: string; amount: string; due: string; from: string; to: string; active: boolean }
const depRow = (d: DepositRule): DepRow => ({ program: d.program, term: d.term, amount: str(d.amount), due: d.due ?? '', from: d.from ?? '', to: d.to ?? '', active: d.active !== false })
function Deposits({ a, studioId }: { a: BookingAdmin; studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const progs = a.settings.programs
  const [rows, setRows] = useState<DepRow[]>(() => (a.settings.deposits ?? []).map(depRow))
  const [saved] = useState(() => JSON.stringify((a.settings.deposits ?? []).map(depRow)))
  const dirty = JSON.stringify(rows) !== saved
  const setR = (i: number, patch: Partial<DepRow>) => setRows((xs) => xs.map((x, j) => (j === i ? { ...x, ...patch } : x)))
  const termsOf = (code: string) => (progs.find((p) => p.code === code)?.terms ?? []).filter((t) => (t.sale ?? 'on') === 'on')
  const priceOf = (r: DepRow) => termsOf(r.program).find((t) => t.code === r.term)?.price ?? null
  const save = useMutation({
    mutationFn: () => saveBookingSettings(studioId, { deposits: rows.map((r) => ({ ...r, amount: Number(r.amount), from: r.from || null, to: r.to || null })) }),
    onSuccess: () => { toast('Deposits saved'); void qc.invalidateQueries({ queryKey: ['booking-admin'] }) },
    onError: (e: Error) => toast(e.message),
  })
  const add = () => {
    const p = progs.find((x) => x.family === 'coaching') ?? progs[0]
    setRows((xs) => [...xs, { program: p?.code ?? '', term: termsOf(p?.code ?? '')[0]?.code ?? '', amount: '', due: '', from: '', to: '', active: true }])
  }
  return (
    <Section title="Pay part now to hold a seat" id="deposits">
      <div className="card flex flex-col gap-4 p-5" data-deposits>
        <p className="m-0 text-[13px] text-muted">
          On the website&rsquo;s payment step the client chooses: pay this part now, or pay in full. The bill is for the whole plan; the rest shows in the{' '}
          <Link to="/registers/balance-due">Balance Due Register</Link>, with a follow-up for the front desk two days before it is due. The balance is due the day before the start at the latest.
        </p>
        {rows.length === 0 && <p className="m-0 text-[14px]">No deposits: every booking is paid in full.</p>}
        {rows.map((r, i) => {
          const price = priceOf(r)
          const amt = Number(r.amount) || 0
          return (
            <div key={i} className={`flex flex-col gap-3 rounded-xl border border-line p-3 ${r.active ? '' : 'opacity-60'}`} data-deposit-row={i}>
              <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
                <Field label="Program" id={`d-p-${i}`}><Select id={`d-p-${i}`} value={r.program} onChange={(v) => setR(i, { program: v, term: termsOf(v)[0]?.code ?? '' })} options={progs.map((p) => ({ value: p.code, label: p.name }))} /></Field>
                <Field label="Plan length" id={`d-t-${i}`}><Select id={`d-t-${i}`} value={r.term} onChange={(v) => setR(i, { term: v })} options={termsOf(r.program).map((t) => ({ value: t.code, label: `${t.label}${t.price ? ` · ${money(t.price)}` : ''}` }))} /></Field>
                <Field label="Pay now (₹)" id={`d-a-${i}`} hint={price && amt > 0 ? (amt < price ? `Balance ${money(price - amt)}` : 'Must be less than the price') : undefined}>
                  <TextInput id={`d-a-${i}`} inputMode="numeric" value={r.amount} onChange={(v) => setR(i, { amount: v.replace(/\D/g, '') })} /></Field>
                <Field label="Balance due by" id={`d-d-${i}`}><TextInput id={`d-d-${i}`} type="date" value={r.due} onChange={(v) => setR(i, { due: v })} /></Field>
                <Field label="For start dates from" id={`d-f-${i}`} hint="Empty: any"><TextInput id={`d-f-${i}`} type="date" value={r.from} onChange={(v) => setR(i, { from: v })} /></Field>
                <Field label="To" id={`d-to-${i}`} hint="Empty: any"><TextInput id={`d-to-${i}`} type="date" value={r.to} onChange={(v) => setR(i, { to: v })} /></Field>
              </div>
              <div className="flex flex-wrap items-center justify-between gap-2">
                <Checkbox checked={r.active} onChange={(v) => setR(i, { active: v })} label="Offered on the website" />
                <button type="button" className="btn btn-sm" onClick={() => setRows((xs) => xs.filter((_, j) => j !== i))}>Remove</button>
              </div>
            </div>
          )
        })}
        <div className="flex flex-wrap items-center gap-3">
          <button type="button" className="btn btn-sm" onClick={add}>Add a deposit</button>
          <button type="button" className="btn-gold" disabled={save.isPending || !dirty} onClick={() => save.mutate()} data-deposits-save>{save.isPending ? 'Saving…' : 'Save deposits'}</button>
          {dirty && !save.isPending && <span className="text-[13px] font-semibold text-gold" role="status">Changes not saved yet</span>}
        </div>
        {save.isError && <Notice tone="error">Not saved: {(save.error as Error).message}</Notice>}
      </div>
    </Section>
  )
}

type SlotRow = {
  id: string | null; program: string; label: string; start: string; end: string; capacity: string; prices: Record<string, string>; list: Record<string, string>
  note: string; batch_id: string; active: boolean; restricted: boolean; taken: number
  /** The system's prices (a day pass, a week) where the start time has none of its own. */
  auto: Record<string, number>
}
const toRow = (s: AdminSlot): SlotRow => ({
  id: s.id, program: s.program, label: s.label, start: s.start, end: s.end, capacity: str(s.capacity), note: s.note ?? '', batch_id: s.batch_id ?? '', active: s.active,
  restricted: !!s.restricted, taken: s.taken, auto: s.auto_prices ?? {},
  prices: Object.fromEntries(Object.entries(s.prices ?? {}).map(([k, v]) => [k, str(v)])),
  list: Object.fromEntries(Object.entries(s.list_prices ?? {}).map(([k, v]) => [k, str(v)])),
})
const numbers = (o: Record<string, string>) => (Object.values(o).some(Boolean) ? Object.fromEntries(Object.entries(o).filter(([, v]) => v).map(([k, v]) => [k, Number(v)])) : null)
/** "1:30 PM" ends: a new start time ends 90 minutes later until changed. */
const plus = (t: string, min: number) => { const [h, m] = t.split(':').map(Number); const x = h * 60 + m + min; return `${String(Math.floor(x / 60) % 24).padStart(2, '0')}:${String(x % 60).padStart(2, '0')}` }

function Slots({ a, studioId }: { a: BookingAdmin; studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const [rows, setRows] = useState<SlotRow[]>(() => a.slots.map(toRow))
  const set = (i: number, patch: Partial<SlotRow>) => setRows((xs) => xs.map((x, j) => (j === i ? { ...x, ...patch } : x)))
  const snapshot = JSON.stringify(rows)
  const [saved] = useState(snapshot)
  const dirty = snapshot !== saved
  const save = useMutation({
    mutationFn: () => saveOnlineSlots(studioId, rows.map((r) => ({
      id: r.id, program: r.program, label: r.label, start: r.start, end: r.end, capacity: Number(r.capacity), note: r.note || null, batch_id: r.batch_id || null, active: r.active,
      restricted: r.restricted, prices: numbers(r.prices), list_prices: numbers(r.list),
    }))),
    onSuccess: () => { toast('Start times saved'); void qc.invalidateQueries({ queryKey: ['booking-admin'] }) },
    onError: (e: Error) => toast(e.message),
  })
  const batchOpts = a.batches.map((b) => ({ value: b.id, label: `${b.name} (${b.start}–${b.end})` }))
  return (
    <Section title="Start times" id="slots">
      <p className="m-0 text-[13px] text-muted">Seats are counted live on the website: paid online bookings, seats held while someone pays, and, when a start time is linked to a batch, members on that batch sold at the desk. Taken shows today (or the first start date).
        For general programs each length has two prices: <b>Pay</b> (what the member pays) and <b>Actual</b> (shown struck through when it is more). Leave 1 day and 1 week empty and the system prices them from 1 month (shown as Auto); type a price to set your own. <b>Filled</b> times show on the website with their price and no seats, and can't be booked; untick to open one.</p>
      {a.settings.programs.map((p) => {
        const list = rows.map((r, i) => ({ r, i })).filter((x) => x.r.program === p.code)
        return (
          <div key={p.code} className="card flex flex-col gap-2 p-5">
            <strong className="text-[15px]">{p.name}</strong>
            <div className="overflow-x-auto">
              <table className="w-full min-w-[900px] text-[13px]">
                <thead><tr className="text-left text-muted"><th className="py-1 pr-2">Name</th><th className="pr-2">Starts</th><th className="pr-2">Ends</th><th className="pr-2">Seats</th><th className="pr-2">Taken</th>
                  {p.family === 'general' && p.terms.filter((t) => t.sale !== 'off').map((t) => <th key={t.code} className="pr-2">{t.label}<div className="font-normal">{t.sale === 'shown' ? 'Not sold now' : 'Pay / Actual'}</div></th>)}
                  <th className="pr-2">Filled</th><th className="pr-2">Batch</th><th className="pr-2">Note</th><th>On</th></tr></thead>
                <tbody>
                  {list.map(({ r, i }) => (
                    <tr key={r.id ?? `new-${i}`} className={r.active ? '' : 'opacity-60'}>
                      <td className="py-1 pr-2"><TextInput small ariaLabel="Name" value={r.label} onChange={(v) => set(i, { label: v })} className="w-36" maxLength={40} /></td>
                      <td className="pr-2"><TextInput small ariaLabel="Starts" type="time" value={r.start} onChange={(v) => set(i, { start: v })} /></td>
                      <td className="pr-2"><TextInput small ariaLabel="Ends" type="time" value={r.end} onChange={(v) => set(i, { end: v })} /></td>
                      <td className="pr-2"><TextInput small ariaLabel="Seats" inputMode="numeric" value={r.capacity} onChange={(v) => set(i, { capacity: v })} className="w-16" /></td>
                      <td className="pr-2 tabular-nums">{r.id ? `${r.taken}/${r.capacity}` : '—'}</td>
                      {p.family === 'general' && p.terms.filter((t) => t.sale !== 'off').map((t) => (
                        <td key={t.code} className="pr-2 align-top">
                          <div className="flex flex-col gap-1">
                            <TextInput small ariaLabel={`${r.start} ${t.label} price paid`} inputMode="numeric" value={r.prices[t.code] ?? ''} onChange={(v) => set(i, { prices: { ...r.prices, [t.code]: v } })}
                              placeholder={t.auto && r.auto[t.code] != null ? `Auto ${r.auto[t.code]}` : undefined} className="w-24" />
                            <TextInput small ariaLabel={`${r.start} ${t.label} actual price`} inputMode="numeric" value={r.list[t.code] ?? ''} onChange={(v) => set(i, { list: { ...r.list, [t.code]: v } })} placeholder={str(t.general_price)} className="w-24 opacity-80" />
                          </div>
                        </td>
                      ))}
                      <td className="pr-2"><input type="checkbox" className="check" aria-label={`${r.start} filled`} checked={r.restricted} onChange={(e) => set(i, { restricted: e.target.checked })} /></td>
                      <td className="pr-2"><Select small ariaLabel="Batch" value={r.batch_id} onChange={(v) => set(i, { batch_id: v })} placeholder="Not linked" options={batchOpts} className="w-44" /></td>
                      <td className="pr-2"><TextInput small ariaLabel="Note" value={r.note} onChange={(v) => set(i, { note: v })} maxLength={160} /></td>
                      <td><input type="checkbox" className="check" aria-label="Offered" checked={r.active} onChange={(e) => set(i, { active: e.target.checked })} /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <div className="flex flex-wrap gap-2">
              <button type="button" className="btn btn-sm" onClick={() => {
                const last = list[list.length - 1]?.r
                const start = last?.start ? plus(last.start, 30) : '10:00'
                setRows((xs) => [...xs, { id: null, program: p.code, label: p.code === 'dayclub' ? 'Day Club' : p.name, start, end: plus(start, p.code === 'dayclub' ? 90 : 60),
                  capacity: last?.capacity ?? '10', prices: { ...(last?.prices ?? {}) }, list: { ...(last?.list ?? {}) }, note: '', batch_id: '', active: true, restricted: false, taken: 0, auto: {} }])
              }}>Add a start time</button>
              {p.family === 'general' && list.length > 1 && (
                <button type="button" className="btn btn-sm" onClick={() => {
                  const first = list[0].r
                  setRows((xs) => xs.map((x) => (x.program === p.code ? { ...x, list: { ...first.list } } : x)))
                }}>Use the first time’s actual prices for all</button>
              )}
            </div>
          </div>
        )
      })}
      <div className={`sticky bottom-3 z-20 flex flex-col gap-2 ${dirty ? 'rounded-2xl border border-gold/50 bg-surface/95 p-3 shadow-lg backdrop-blur' : ''}`}>
        <div className="flex flex-wrap items-center gap-3">
          <button type="button" className="btn-gold" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save start times'}</button>
          {dirty && !save.isPending && <span className="text-[13px] font-semibold text-gold" role="status">Changes not saved yet</span>}
        </div>
        {/* The reason stays on screen until the next try (a toast is easy to miss). */}
        {save.isError && <Notice tone="error">Not saved: {(save.error as Error).message}</Notice>}
      </div>
    </Section>
  )
}

// The bookings list ----------------------------------------------------------------------------------------------------
const STATUS: Record<OnlineBooking['status'], { label: string; chip: string }> = {
  paid: { label: 'Paid', chip: 'chip-green' }, held: { label: 'Paying now (not paid yet)', chip: 'chip-info' }, requested: { label: 'Request (call)', chip: 'chip-amber' },
  expired: { label: 'Not paid', chip: 'chip-muted' }, replaced: { label: 'Replaced', chip: 'chip-muted' }, failed: { label: 'Failed', chip: 'chip-red' },
}
const TABS = [{ v: '', l: 'All' }, { v: 'paid', l: 'Paid' }, { v: 'requested', l: 'Requests' }, { v: 'expired', l: 'Not paid' }, { v: 'held', l: 'Paying now' }, { v: 'enquiries', l: 'Website enquiries' }]
const SENT: Record<SentMessage['status'], { l: string; c: string }> = {
  sent: { l: 'sent', c: 'chip-green' }, queued: { l: 'waiting', c: 'chip-muted' }, sending: { l: 'sending', c: 'chip-info' }, failed: { l: 'failed', c: 'chip-red' }, skipped: { l: 'not sent', c: 'chip-muted' },
}
/** What went to the person: the receipt or welcome, on WhatsApp and by email. */
function Sent({ list }: { list: SentMessage[] }) {
  if (!list?.length) return <span className="text-[12px] text-muted">—</span>
  return (
    <div className="flex flex-col gap-1">
      {list.map((m, i) => (
        <span key={i} className={`chip ${SENT[m.status].c} whitespace-nowrap`} title={m.error ?? undefined}>{m.channel === 'whatsapp' ? 'WhatsApp' : 'Email'} {SENT[m.status].l}</span>
      ))}
    </div>
  )
}
function ChannelNote({ ch }: { ch: Channels | undefined }) {
  if (!ch || (ch.whatsapp && ch.email)) return null
  const missing = [!ch.whatsapp && <Link key="w" to="/whatsapp/qr">WhatsApp (QR Manager)</Link>, !ch.email && <Link key="e" to="/centers/email">email (Email Manager)</Link>].filter(Boolean)
  return <Notice tone="warn">Receipts and welcome messages wait until you connect {missing.reduce<ReactNode[]>((a, x, i) => (i ? [...a, ' and ', x] : [x]), [])}. They go out within a minute of connecting.</Notice>
}

export function OnlineBookingsList() {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const [status, setStatus] = useState('')
  const enq = status === 'enquiries'
  const q = useQuery({ queryKey: ['online-bookings', me.studioId, status], queryFn: () => onlineBookings(me.studioId, status || null), refetchInterval: 60_000, enabled: !enq })
  const e = useQuery({ queryKey: ['website-enquiries', me.studioId], queryFn: () => websiteEnquiries(me.studioId, 60), refetchInterval: 60_000, enabled: enq })
  const ch = useQuery({ queryKey: ['message-channels', me.studioId], queryFn: () => messageChannels(me.studioId), staleTime: 60_000 })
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
      {b.status === 'held' && b.pay_later_at && <span className="chip chip-amber mt-1" data-pay-later-chip>Will pay at the studio: seat kept until {fmtDateTime(b.hold_until!)}</span>}
      {(b.fail_count ?? 0) > 0 && <span className="chip chip-muted mt-1">Bank stopped {b.fail_count === 1 ? 'one try' : `${b.fail_count} tries`}</span>}
    </div>
  )
  return (
    <>
      <PageHeader title="Online bookings" sub="Everyone who booked on the website, or started to"
        actions={me.role === 'owner' && <Link to="/settings/online-booking" className="btn btn-sm no-underline">Settings</Link>} />
      <div className="flex flex-col gap-4 px-5 pt-5 pb-10 lg:px-8">
        <ChannelNote ch={ch.data} />
        <FunnelPanel studioId={me.studioId} />
        <div role="tablist" aria-label="Status" className="flex flex-wrap gap-1.5">
          {TABS.map((t) => (
            <button key={t.l} type="button" role="tab" aria-selected={status === t.v} onClick={() => setStatus(t.v)}
              className={`rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${status === t.v ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t.l}</button>
          ))}
        </div>
        {enq ? <Enquiries rows={e.data ?? []} loading={e.isLoading} /> : <DataTable<OnlineBooking> loading={q.isLoading} rows={q.data ?? []} rowKey={(b) => b.id} caption="Online bookings"
          empty="No online bookings yet. They appear here as soon as someone presses Pay on the website."
          columns={[
            { key: 'when', header: 'When', cell: (b) => <span className="whitespace-nowrap">{fmtDateTime(b.created_at)}</span> },
            { key: 'who', header: 'Name', cell: (b) => <div><div className="font-semibold">{b.name}</div><div className="text-[12px] text-muted">{b.phone}{b.email ? ` · ${b.email}` : ''}</div>{(b.member_code || b.enquiry_code) && <div className="text-[12px] text-muted">{b.member_code ?? b.enquiry_code}</div>}</div> },
            { key: 'plan', header: 'Plan', cell: plan },
            { key: 'amt', header: 'Amount', cell: (b) => <div className="whitespace-nowrap tabular-nums">{money(b.amount)}<Balance b={b} />{b.receipt_no && <div className="text-[12px] text-muted">{b.receipt_no}</div>}</div> },
            { key: 'st', header: 'Status', cell: (b) => <div><span className={`chip ${STATUS[b.status].chip}`}>{STATUS[b.status].label}</span>{b.paid_at && <div className="text-[12px] text-muted">{b.rzp_method ?? 'Razorpay'}{b.captured_at ? '' : ' · capture pending'}</div>}{b.last_error && <div className="max-w-[220px] text-[12px] text-red">{b.last_error}</div>}</div> },
            { key: 'src', header: 'Came from', cell: (b) => <span className="chip chip-muted whitespace-nowrap" title={b.source_detail ? Object.entries(b.source_detail).map(([k, v]) => `${k}: ${v}`).join(', ') : undefined}>{b.source}</span> },
            { key: 'told', header: 'What they told us', cell: (b) => <div className="line-clamp-3 max-w-[320px] text-[12px] text-muted">{b.summary || '—'}</div> },
            { key: 'sent', header: 'Sent to them', cell: (b) => <Sent list={b.messages} /> },
            { key: 'act', header: 'Action', cell: actions },
          ]}
          card={(b) => (
            <div className="flex flex-col gap-1.5">
              <div className="flex items-center justify-between gap-2"><strong>{b.name}</strong><span className={`chip ${STATUS[b.status].chip}`}>{STATUS[b.status].label}</span></div>
              <span className="text-[13px] text-muted">{b.phone} · {fmtDateTime(b.created_at)}</span>
              {plan(b)}
              <span className="text-[14px] font-semibold">{money(b.amount)}<Balance b={b} /></span>
              {b.summary && <span className="line-clamp-3 text-[12px] text-muted">{b.summary}</span>}
              <Sent list={b.messages} />
              {actions(b)}
            </div>
          )} />}
      </div>
    </>
  )
}

// A deposit: of the plan's price, and what is left (or that it has been paid).
function Balance({ b }: { b: OnlineBooking }) {
  if (b.full_price == null || b.full_price <= b.amount) return null
  const left = b.status === 'paid' ? b.balance_left ?? b.full_price - b.amount : b.full_price - b.amount
  return (
    <div className="text-[12px] font-normal" data-booking-balance>
      <span className="text-muted">Deposit of {money(b.full_price)}</span>
      {b.status === 'paid' && (left > 0
        ? <div className="font-semibold text-red">{money(left)} due by {b.balance_due ? fmtDay(b.balance_due, 'd MMM') : '—'}</div>
        : <div className="font-semibold text-green">Balance paid</div>)}
    </div>
  )
}

// Everyone who enquired on the website (requests, plan on WhatsApp, the call-back form, unfinished payments).
function Enquiries({ rows, loading }: { rows: WebsiteEnquiry[]; loading: boolean }) {
  return (
    <DataTable<WebsiteEnquiry> loading={loading} rows={rows} rowKey={(x) => x.id} caption="Website enquiries"
      empty="No website enquiries in the last 60 days."
      columns={[
        { key: 'when', header: 'When', cell: (x) => <span className="whitespace-nowrap">{fmtDateTime(x.created_at)}</span> },
        { key: 'who', header: 'Name', cell: (x) => <div><div className="font-semibold">{x.name}</div><div className="text-[12px] text-muted">{x.phone}{x.email ? ` · ${x.email}` : ''}</div>
          <div className="text-[12px] text-muted">{x.kind === 'member' ? `Member ${x.member_code ?? ''}` : `Enquiry ${x.enquiry_code ?? ''}`}</div></div> },
        { key: 'want', header: 'Wanted', cell: (x) => <div className="max-w-[300px] text-[13px]">{x.wanted ?? '—'}</div> },
        { key: 'note', header: 'Front desk', cell: (x) => <div className="line-clamp-3 max-w-[340px] text-[12px] text-muted">{x.note ?? '—'}</div> },
        { key: 'sent', header: 'Welcome', cell: (x) => <Sent list={x.messages} /> },
        { key: 'act', header: 'Action', cell: (x) => <Link to={`/clients/${x.id}`} className="btn btn-sm no-underline">Open</Link> },
      ]}
      card={(x) => (
        <div className="flex flex-col gap-1.5">
          <div className="flex items-center justify-between gap-2"><strong>{x.name}</strong><span className="text-[12px] text-muted">{fmtDateTime(x.created_at)}</span></div>
          <span className="text-[13px] text-muted">{x.phone}{x.email ? ` · ${x.email}` : ''}</span>
          {x.wanted && <span className="text-[13px]">{x.wanted}</span>}
          {x.note && <span className="line-clamp-3 text-[12px] text-muted">{x.note}</span>}
          <Sent list={x.messages} />
          <Link to={`/clients/${x.id}`} className="btn btn-sm self-start no-underline">Open</Link>
        </div>
      )} />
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
