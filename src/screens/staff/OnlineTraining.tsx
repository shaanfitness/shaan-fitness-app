import { useEffect, useMemo, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import { supabase } from '../../lib/supabase'
import {
  onlineBoard, onlineEnrol, onlineMakeBill, onlinePackages, onlineReply, onlineUpdate, savePackage, WEEKDAYS,
  type OnlineCheckin, type OnlineClient, type OnlinePackage, type OnlineStatus,
} from '../../db/online'
import { countryName } from '../../db/worldwide'
import { fmtDay, studioToday } from '../../lib/dates'
import { moneyIn } from '../../lib/format'
import { ActionMenu, Checkbox, Field, Notice, Select, TextArea, TextInput } from '../../components/controls'
import { DataTable } from '../../components/table'
import { useToast } from '../../components/toast'
import { Loading, PageHeader, Sheet } from '../../components/ui'

// Dashboard › Online Training (part 84). Coaching for clients anywhere: the packages the gym sells (bought in the app,
// or started here after a call), the clients with their coach and dates, and the weekly check-ins the coach answers.
// Coaches see their own online clients and check-ins; the desk sees everyone and the packages.
// Part 90: every package is also a plan in billing; each online client links to their bill, renewals are billed.

type Tab = 'clients' | 'checkins' | 'packages'
const STATUS: Record<OnlineStatus, { label: string; chip: string }> = {
  requested: { label: 'Asked: call them', chip: 'chip-amber' }, pending: { label: 'Started paying', chip: 'chip-muted' },
  active: { label: 'Active', chip: 'chip-green' }, paused: { label: 'Paused', chip: 'chip-amber' }, ended: { label: 'Ended', chip: 'chip-muted' },
  cancelled: { label: 'Didn’t go through', chip: 'chip-muted' },
}
const METHOD: Record<string, string> = { razorpay: 'Online (Razorpay)', cash: 'Cash', upi: 'UPI', card: 'Card', bank: 'Bank transfer', free: 'Free' }
const CURRENCIES = ['INR', 'USD', 'GBP', 'EUR', 'AED', 'AUD', 'CAD', 'SGD']
/** How it was paid, as the list shows it: billed at the desk too (part 90: Add or Renew Subscription with an online plan). */
const PAID: Record<string, string> = { ...METHOD, bill: 'Billed at the desk' }

export default function OnlineTrainingPage({ tab: first = 'clients' }: { tab?: Tab }) {
  const me = useMe()
  const nav = useNavigate()
  const desk = me.role === 'owner' || me.role === 'front_desk'
  const board = useQuery({ queryKey: ['online-board', me.studioId], queryFn: () => onlineBoard(me.studioId), refetchInterval: 60_000 })
  const tab: Tab = !desk && first === 'packages' ? 'clients' : first
  const go = (t: Tab) => nav(t === 'clients' ? '/online' : `/online/${t}`)
  const d = board.data
  const active = d?.clients.filter((c) => c.status === 'active').length ?? 0
  const asks = d?.clients.filter((c) => c.status === 'requested').length ?? 0
  const due = d?.clients.filter((c) => c.due).length ?? 0
  return (
    <>
      <PageHeader title="Online Training" sub="Coaching for clients anywhere: a coach, plans made for them, a check-in every week and video calls." />
      <div className="flex flex-col gap-4 px-5 pt-5 pb-10 lg:px-8" data-online-page>
        {board.isLoading ? <Loading /> : board.error ? <Notice tone="error">{(board.error as Error).message}</Notice> : d && <>
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            <Stat label="Coaching now" value={active} data="active" />
            <Stat label="Asked about it: call them" value={asks} data="asks" tone={asks ? 'amber' : undefined} />
            <Stat label="Check-ins to answer" value={d.checkins.length} data="open" tone={d.checkins.length ? 'amber' : undefined} />
            <Stat label="No check-in for a week" value={due} data="due" />
          </div>
          <div role="tablist" aria-label="Online training" className="flex flex-wrap gap-2">
            {(['clients', 'checkins', ...(desk ? ['packages'] : [])] as Tab[]).map((t) => (
              <button key={t} type="button" role="tab" aria-selected={tab === t} onClick={() => go(t)} data-online-tab={t}
                className={`min-h-10 rounded-full border px-4 text-[13px] font-semibold ${tab === t ? 'border-gold bg-gold text-on-gold' : 'border-line text-ink'}`}>
                {t === 'clients' ? 'Clients' : t === 'checkins' ? `Check-ins${d.checkins.length ? ` (${d.checkins.length})` : ''}` : 'Packages'}
              </button>
            ))}
          </div>
          {tab === 'clients' && <Clients rows={d.clients} coaches={d.coaches} desk={desk} />}
          {tab === 'checkins' && <Checkins rows={d.checkins} />}
          {tab === 'packages' && desk && <Packages />}
        </>}
      </div>
    </>
  )
}

export const OnlineCheckinsPage = () => <OnlineTrainingPage tab="checkins" />
export const OnlinePackagesPage = () => <OnlineTrainingPage tab="packages" />

function Stat({ label, value, data, tone }: { label: string; value: number; data: string; tone?: 'amber' }) {
  return <div className="card p-4"><div className="text-[12px] text-muted">{label}</div>
    <div className={`text-[26px] font-bold tabular-nums ${tone === 'amber' ? 'text-amber' : ''}`} data-online-stat={data}>{value}</div></div>
}

const dates = (c: OnlineClient) => c.start_date ? `${fmtDay(c.start_date, 'd MMM')} – ${fmtDay(c.end_date, 'd MMM yyyy')}` : '—'

function Clients({ rows, coaches, desk }: { rows: OnlineClient[]; coaches: { id: string; name: string }[]; desk: boolean }) {
  const me = useMe()
  const nav = useNavigate()
  const [start, setStart] = useState<{ member?: { id: string; name: string }; packageName?: string } | null>(null)
  const [edit, setEdit] = useState<{ c: OnlineClient; what: 'coach' | 'link' | 'extend' | 'day' | 'notes' } | null>(null)
  const [show, setShow] = useState<'now' | 'all'>('now')
  const qc = useQueryClient()
  const toast = useToast()
  const set = useMutation({
    mutationFn: ({ id, p }: { id: string; p: Record<string, unknown> }) => onlineUpdate(id, p),
    onSuccess: async () => { await qc.invalidateQueries({ queryKey: ['online-board'] }); toast('Saved') },
    onError: (e: Error) => toast(e.message),
  })
  const bill = useMutation({
    mutationFn: (c: OnlineClient) => onlineMakeBill(c.id),
    onSuccess: async (_, c) => { await qc.invalidateQueries({ queryKey: ['online-board'] }); toast(`${c.name.split(' ')[0]}’s bill is made`) },
    onError: (e: Error) => toast(e.message),
  })
  const list = show === 'now' ? rows.filter((c) => ['requested', 'active', 'paused', 'pending'].includes(c.status)) : rows
  const actions = (c: OnlineClient) => [
    { label: 'Start it (they paid)', onClick: () => setStart({ member: { id: c.member_id, name: c.name }, packageName: c.package }), hidden: !desk || c.status !== 'requested' },
    { label: 'Open their plans', href: `/coach/clients/${c.member_id}`, hidden: me.role === 'front_desk' },
    { label: 'Change coach', onClick: () => setEdit({ c, what: 'coach' }), hidden: !desk || !['active', 'paused'].includes(c.status) },
    { label: 'Video call link', onClick: () => setEdit({ c, what: 'link' }), hidden: !['active', 'paused'].includes(c.status) },
    { label: 'Check-in day', onClick: () => setEdit({ c, what: 'day' }), hidden: c.status !== 'active' },
    { label: 'Renew (makes a bill)', onClick: () => nav(`/clients/${c.member_id}?action=renew`), hidden: !desk || !['active', 'paused', 'ended'].includes(c.status) },
    { label: 'See the bill', onClick: () => nav(`/clients/${c.member_id}/payments/${c.subscription_id}`), hidden: !desk || !c.subscription_id },
    { label: 'Make the bill', onClick: () => bill.mutate(c), hidden: !desk || !!c.subscription_id || !['active', 'paused'].includes(c.status) },
    { label: 'Notes', onClick: () => setEdit({ c, what: 'notes' }) },
    { label: 'Pause', onClick: () => set.mutate({ id: c.id, p: { status: 'paused' } }), hidden: c.status !== 'active' },
    { label: 'Go on again', onClick: () => set.mutate({ id: c.id, p: { status: 'active' } }), hidden: c.status !== 'paused' },
    { label: 'End it now', onClick: () => set.mutate({ id: c.id, p: { status: 'ended', end_date: studioToday() } }), hidden: !desk || !['active', 'paused'].includes(c.status), danger: true },
    { label: 'Not going ahead', onClick: () => set.mutate({ id: c.id, p: { status: 'cancelled' } }), hidden: !desk || c.status !== 'requested', danger: true },
  ]
  return (
    <section className="card flex flex-col gap-3 p-5" aria-label="Online clients">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h2 className="m-0 text-[16px] font-bold">Clients</h2>
        <div className="flex flex-wrap items-center gap-2">
          <Select small className="w-[200px]" value={show} onChange={(v) => setShow(v as 'now' | 'all')} ariaLabel="Show" options={[{ value: 'now', label: 'Now and asking' }, { value: 'all', label: 'Everyone, ended too' }]} />
          {desk && <button type="button" className="btn-gold btn-sm" onClick={() => setStart({})} data-online-start>Start online training</button>}
        </div>
      </div>
      <DataTable<OnlineClient> rows={list} rowKey={(r) => r.id} caption="Online training clients"
        empty="No online clients yet. Clients ask or buy in the app (Profile › Online training); after a call, start it here."
        columns={[
          { key: 'who', header: 'Client', cell: (r) => <div><Link to={`/clients/${r.member_id}`} className="font-semibold">{r.name}</Link>
            <div className="text-[12px] text-muted">{[r.code, r.country && r.country !== 'IN' ? countryName(r.country) : null].filter(Boolean).join(' · ')}</div></div> },
          { key: 'pk', header: 'Package', cell: (r) => <div>{r.package}{r.amount != null && <div className="text-[12px] tabular-nums text-muted">{moneyIn(Number(r.amount), r.currency)}{r.method ? ` · ${PAID[r.method] ?? r.method}` : ''}</div>}
            {r.subscription_id
              ? <Link to={`/clients/${r.member_id}/payments/${r.subscription_id}`} className="text-[12px]" data-online-bill={r.invoice_no ?? ''}>Bill {r.invoice_no ?? ''}</Link>
              : ['active', 'paused'].includes(r.status) && <span className="chip chip-amber mt-0.5" data-online-nobill>No bill yet</span>}</div> },
          { key: 'dt', header: 'Dates', cell: (r) => <span className="whitespace-nowrap">{dates(r)}</span> },
          { key: 'co', header: 'Coach', cell: (r) => r.coach ?? '—' },
          { key: 'ci', header: 'Last check-in', cell: (r) => <div>{r.last_checkin ? fmtDay(r.last_checkin, 'd MMM') : '—'}{r.open > 0 && <span className="chip chip-amber ml-1">{r.open} to answer</span>}
            {r.due && <div className="text-[12px] text-amber">No check-in this week</div>}</div> },
          { key: 'st', header: 'Status', cell: (r) => <span className={`chip ${STATUS[r.status].chip}`} data-online-status={r.status}>{STATUS[r.status].label}</span> },
          { key: 'ac', header: '', cell: (r) => <ActionMenu actions={actions(r)} /> },
        ]}
        card={(r) => (
          <div className="flex flex-col gap-1">
            <div className="flex items-center justify-between gap-2"><Link to={`/clients/${r.member_id}`} className="font-semibold">{r.name}</Link><span className={`chip ${STATUS[r.status].chip}`}>{STATUS[r.status].label}</span></div>
            <span className="text-[13px]">{r.package}{r.coach ? ` · ${r.coach}` : ''}</span>
            <span className="text-[12px] text-muted">{dates(r)}{r.last_checkin ? ` · checked in ${fmtDay(r.last_checkin, 'd MMM')}` : ''}</span>
            <div className="pt-1"><ActionMenu actions={actions(r)} align="left" /></div>
          </div>
        )} />
      <Sheet open={!!start} onClose={() => setStart(null)} title="Start online training">
        {start && <StartForm coaches={coaches} member={start.member} packageName={start.packageName} onDone={() => setStart(null)} />}
      </Sheet>
      <Sheet open={!!edit} onClose={() => setEdit(null)} title={edit ? EDIT_TITLE[edit.what] : ''}>
        {edit && <EditForm c={edit.c} what={edit.what} coaches={coaches} busy={set.isPending}
          onSave={(p) => set.mutate({ id: edit.c.id, p }, { onSuccess: () => setEdit(null) })} />}
      </Sheet>
    </section>
  )
}
const EDIT_TITLE = { coach: 'Change coach', link: 'Video call link', extend: 'Add weeks', day: 'Check-in day', notes: 'Notes' }

function EditForm({ c, what, coaches, busy, onSave }: { c: OnlineClient; what: keyof typeof EDIT_TITLE; coaches: { id: string; name: string }[]; busy: boolean; onSave: (p: Record<string, unknown>) => void }) {
  const [v, setV] = useState(what === 'coach' ? c.coach_id ?? '' : what === 'link' ? c.call_link ?? '' : what === 'extend' ? '4' : what === 'day' ? String(c.checkin_weekday ?? 1) : c.notes ?? '')
  const p = what === 'coach' ? { coach_id: v } : what === 'link' ? { call_link: v.trim() } : what === 'extend' ? { add_weeks: Number(v) } : what === 'day' ? { checkin_weekday: Number(v) } : { notes: v }
  const bad = what === 'link' && v.trim() !== '' && !/^https:\/\//.test(v.trim())
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); if (!bad) onSave(p) }} data-online-edit={what}>
      <p className="m-0 text-[14px]">{c.name} · {c.package}</p>
      {what === 'coach' && <Field label="Coach"><Select value={v} onChange={setV} placeholder="Choose a coach" options={coaches.map((x) => ({ value: x.id, label: x.name }))} /></Field>}
      {what === 'link' && <Field label="Link the client opens for video calls" hint="Google Meet, Zoom or WhatsApp call link, starting https://" error={bad ? 'Start the link with https://' : undefined}>
        <TextInput value={v} onChange={setV} placeholder="https://meet.google.com/…" /></Field>}
      {what === 'extend' && <Field label="Weeks to add" hint={`Now ends ${fmtDay(c.end_date, 'd MMM yyyy')}`}><Select value={v} onChange={setV} options={['1', '2', '4', '8', '12', '24'].map((x) => ({ value: x, label: `${x} weeks` }))} /></Field>}
      {what === 'day' && <Field label="The day they check in"><Select value={v} onChange={setV} options={WEEKDAYS.map((x, i) => ({ value: String(i + 1), label: x }))} /></Field>}
      {what === 'notes' && <Field label="Notes for the team"><TextArea value={v} onChange={setV} rows={4} /></Field>}
      <button type="submit" className="btn-gold" disabled={busy || (what === 'coach' && !v)}>Save</button>
    </form>
  )
}

interface Pick { id: string; name: string; sub: string }
function StartForm({ coaches, member, packageName, onDone }: { coaches: { id: string; name: string }[]; member?: { id: string; name: string }; packageName?: string; onDone: () => void }) {
  const me = useMe()
  const qc = useQueryClient()
  const toast = useToast()
  const pk = useQuery({ queryKey: ['online-packages', me.studioId], queryFn: () => onlinePackages(me.studioId) })
  const [step, setStep] = useState(member ? 1 : 0)
  const [who, setWho] = useState<Pick | null>(member ? { ...member, sub: '' } : null)
  const [find, setFind] = useState('')
  const [pkg, setPkg] = useState('')
  const [method, setMethod] = useState('upi')
  const [amount, setAmount] = useState('')
  const [currency, setCurrency] = useState('INR')
  const [coach, setCoach] = useState(coaches[0]?.id ?? '')
  const [startOn, setStartOn] = useState(studioToday())
  const [link, setLink] = useState('')
  const found = useQuery({
    queryKey: ['online-find', me.studioId, find], enabled: find.trim().length >= 2,
    queryFn: async () => {
      const s = find.replace(/[,()*"\\%]/g, ' ').trim()
      const r = await supabase.from('members').select('id,full_name,phone,member_code,enquiry_code,app_country').eq('studio_id', me.studioId).is('deleted_at', null)
        .or(`full_name.ilike.*${s}*,phone.ilike.*${s}*,member_code.ilike.*${s}*`).order('full_name').limit(8)
      if (r.error) throw new Error(r.error.message)
      return (r.data ?? []).map((m) => ({ id: m.id as string, name: m.full_name as string, sub: [m.member_code ?? m.enquiry_code, m.phone, m.app_country && m.app_country !== 'IN' ? countryName(m.app_country as string) : null].filter(Boolean).join(' · ') }))
    },
  })
  const pkgs = (pk.data ?? []).filter((p) => p.active)
  const chosen = pkgs.find((p) => p.id === pkg) ?? null
  const pickPkg = (id: string) => {
    setPkg(id)
    const p = pkgs.find((x) => x.id === id)
    const cur = p && Object.keys(p.prices)[0]
    if (p && cur) { setCurrency(cur); setAmount(String(p.prices[cur])) }
  }
  // The package they asked for is chosen for them.
  const askedFor = pkgs.find((p) => p.name === packageName)?.id
  useEffect(() => { if (askedFor && !pkg) pickPkg(askedFor) }, [askedFor]) // eslint-disable-line react-hooks/exhaustive-deps
  const go = useMutation({
    mutationFn: () => onlineEnrol({ member_id: who!.id, package_id: pkg, method, amount: method === 'free' ? 0 : amount.trim() === '' ? null : Number(amount), currency, coach_id: coach || null, start_date: startOn, call_link: link.trim(), notes: '' }),
    onSuccess: async () => { await qc.invalidateQueries({ queryKey: ['online-board'] }); toast(`${who!.name}’s online training has started`); onDone() },
    onError: (e: Error) => toast(e.message),
  })
  const badLink = link.trim() !== '' && !/^https:\/\//.test(link.trim())
  return (
    <div className="flex flex-col gap-4" data-online-start-form data-step={step}>
      <p className="m-0 text-[12px] text-muted">Step {step + 1} of 4</p>
      {step === 0 && <>
        <Field label="Which client?" hint="Name, mobile or member code"><TextInput value={find} onChange={setFind} placeholder="Search" ariaLabel="Search clients" /></Field>
        <ul className="m-0 flex list-none flex-col gap-2 p-0">
          {(found.data ?? []).map((m) => (
            <li key={m.id}><button type="button" className="w-full rounded-xl border border-line px-3 py-2.5 text-left hover:border-gold" onClick={() => { setWho(m); setStep(1) }} data-online-pick={m.id}>
              <span className="block text-[14px] font-semibold">{m.name}</span><span className="text-[12px] text-muted">{m.sub}</span></button></li>
          ))}
          {find.trim().length >= 2 && found.data?.length === 0 && <li className="text-[13px] text-muted">No client found. Add them as a member or enquiry first.</li>}
        </ul>
      </>}
      {step === 1 && <>
        <p className="m-0 text-[14px]">For <b>{who?.name}</b></p>
        <Field label="Which package?">
          {pk.isLoading ? <Loading rows={2} /> : <div className="flex flex-col gap-2">{pkgs.map((p) => (
            <button key={p.id} type="button" onClick={() => pickPkg(p.id)} aria-pressed={pkg === p.id} data-online-pkg={p.name}
              className={`rounded-xl border px-3 py-2.5 text-left ${pkg === p.id ? 'border-gold ring-2 ring-gold/30' : 'border-line'}`}>
              <span className="block text-[14px] font-semibold">{p.name}</span>
              <span className="text-[12px] text-muted">{p.weeks} weeks{Object.keys(p.prices).length ? ` · ${Object.entries(p.prices).map(([c, n]) => moneyIn(n, c)).join(' / ')}` : ' · no price set'}</span>
            </button>))}
            {!pkgs.length && <Notice tone="warn">No packages yet. Add one under Packages.</Notice>}</div>}
        </Field>
        <div className="flex gap-2">{!member && <button type="button" className="btn" onClick={() => setStep(0)}>Back</button>}<button type="button" className="btn-gold flex-1" disabled={!pkg} onClick={() => setStep(2)}>Next</button></div>
      </>}
      {step === 2 && <>
        <Field label="How did they pay?"><Select value={method} onChange={setMethod} options={Object.entries(METHOD).map(([value, label]) => ({ value, label }))} /></Field>
        {method !== 'free' && <div className="grid grid-cols-[110px_1fr] gap-2">
          <Field label="Currency"><Select value={currency} onChange={setCurrency} options={CURRENCIES.map((c) => ({ value: c, label: c }))} /></Field>
          <Field label="Amount paid"><TextInput value={amount} onChange={(x) => setAmount(x.replace(/[^\d.]/g, ''))} inputMode="decimal" ariaLabel="Amount paid" placeholder={chosen?.prices[currency] != null ? String(chosen.prices[currency]) : ''} /></Field>
        </div>}
        <div className="flex gap-2"><button type="button" className="btn" onClick={() => setStep(1)}>Back</button><button type="button" className="btn-gold flex-1" disabled={method !== 'free' && !amount} onClick={() => setStep(3)}>Next</button></div>
      </>}
      {step === 3 && <>
        <Field label="Coach"><Select value={coach} onChange={setCoach} placeholder="Choose a coach" options={coaches.map((x) => ({ value: x.id, label: x.name }))} /></Field>
        <Field label="Starts on"><TextInput type="date" value={startOn} onChange={setStartOn} /></Field>
        <Field label="Video call link (you can add it later)" error={badLink ? 'Start the link with https://' : undefined}><TextInput value={link} onChange={setLink} placeholder="https://meet.google.com/…" /></Field>
        <Notice>{who?.name} gets {chosen?.name} for {chosen?.weeks} weeks from {fmtDay(startOn, 'd MMM yyyy')}. Their bill and receipt are made too. The coach is told to make their workout and diet; the client checks in every {WEEKDAYS[(new Date(`${startOn}T12:00:00`).getDay() + 6) % 7]} in the app.</Notice>
        <div className="flex gap-2"><button type="button" className="btn" onClick={() => setStep(2)}>Back</button>
          <button type="button" className="btn-gold flex-1" disabled={go.isPending || badLink || !coach} onClick={() => go.mutate()} data-online-go>Start online training</button></div>
      </>}
    </div>
  )
}

function Checkins({ rows }: { rows: OnlineCheckin[] }) {
  const [open, setOpen] = useState<OnlineCheckin | null>(null)
  if (!rows.length) return <section className="card p-5"><p className="m-0 text-[14px] text-muted">Every check-in has an answer. New ones show here, and on the coach’s home.</p></section>
  return (
    <section className="flex flex-col gap-3" aria-label="Check-ins to answer">
      {rows.map((k) => (
        <article key={k.id} className="card flex flex-col gap-2 p-4" data-online-checkin={k.id}>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div><Link to={`/clients/${k.member_id}`} className="text-[15px] font-bold">{k.name}</Link><div className="text-[12px] text-muted">Week {k.week_no} · {fmtDay(k.checked_on, 'EEE d MMM')} · {k.package}</div></div>
            <button type="button" className="btn-gold btn-sm" onClick={() => setOpen(k)} data-online-answer>Answer</button>
          </div>
          <Numbers k={k} />
          {k.question && <p className="m-0 text-[14px]"><b>Question:</b> {k.question}</p>}
        </article>
      ))}
      <Sheet open={!!open} onClose={() => setOpen(null)} title={open ? `Answer ${open.name?.split(' ')[0] ?? ''}` : ''} wide>
        {open && <ReplyForm k={open} onDone={() => setOpen(null)} />}
      </Sheet>
    </section>
  )
}

export function Numbers({ k }: { k: OnlineCheckin }) {
  const bits = [
    k.weight != null && `Weight ${k.weight} kg`, k.waist != null && `Waist ${k.waist} cm`, k.workouts_done != null && `${k.workouts_done} workouts`,
    k.sleep_hours != null && `Sleep ${k.sleep_hours} h`, k.energy != null && `Energy ${k.energy}/5`, k.diet_score != null && `Diet ${k.diet_score}/5`,
  ].filter(Boolean) as string[]
  return <>
    {bits.length > 0 && <p className="m-0 flex flex-wrap gap-1.5">{bits.map((b) => <span key={b} className="chip">{b}</span>)}</p>}
    {k.wins && <p className="m-0 text-[14px]"><b>Went well:</b> {k.wins}</p>}
    {k.struggles && <p className="m-0 text-[14px]"><b>Hard:</b> {k.struggles}</p>}
  </>
}

export function ReplyForm({ k, onDone }: { k: OnlineCheckin; onDone: () => void }) {
  const qc = useQueryClient()
  const toast = useToast()
  const [text, setText] = useState('')
  const send = useMutation({
    mutationFn: () => onlineReply(k.id, text),
    onSuccess: async () => { await qc.invalidateQueries({ queryKey: ['online-board'] }); toast('Sent to the client’s app'); onDone() },
    onError: (e: Error) => toast(e.message),
  })
  return (
    <div className="flex flex-col gap-3" data-online-reply>
      <div className="flex flex-col gap-2 rounded-xl border border-line p-3"><Numbers k={k} />{k.question && <p className="m-0 text-[14px]"><b>Question:</b> {k.question}</p>}</div>
      <Field label="Your answer" hint="What to keep, what to change this week. They see it in the app."><TextArea value={text} onChange={setText} rows={6} /></Field>
      <p className="m-0 text-[12px] text-muted">To change their plans, open <Link to={`/coach/clients/${k.member_id}`}>their workout and diet</Link>.</p>
      <button type="button" className="btn-gold" disabled={send.isPending || text.trim().length < 2} onClick={() => send.mutate()}>Send answer</button>
    </div>
  )
}

function Packages() {
  const me = useMe()
  const pk = useQuery({ queryKey: ['online-packages', me.studioId], queryFn: () => onlinePackages(me.studioId) })
  const [open, setOpen] = useState<OnlinePackage | 'new' | null>(null)
  if (pk.isLoading) return <Loading />
  return (
    <section className="flex flex-col gap-3" aria-label="Packages">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex max-w-[640px] flex-col gap-1 text-[13px] text-muted">
          <p className="m-0">Clients see these in the app under Online training. With a price in their currency and online payment set up, they buy it there; without one, they ask and you get an alert to call them.</p>
          <p className="m-0" data-online-billing-note>Each package is also a plan in billing (Membership Plans, category Online Training), with its rupee price and weeks, kept in step both ways. Bill it from a client’s profile with Add or Renew Subscription: that starts or renews their online training.</p>
        </div>
        {me.role === 'owner' && <button type="button" className="btn btn-sm" onClick={() => setOpen('new')} data-online-pkg-new>Add a package</button>}
      </div>
      {(pk.data ?? []).map((p) => (
        <article key={p.id} className={`card flex flex-col gap-2 p-4 ${p.active ? '' : 'opacity-60'}`} data-online-package={p.name}>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h3 className="m-0 text-[16px] font-bold">{p.name}</h3>
            <div className="flex items-center gap-2">{!p.active && <span className="chip chip-muted">Not on sale</span>}
              {me.role === 'owner' && <button type="button" className="btn btn-sm" onClick={() => setOpen(p)} data-online-pkg-edit>Edit</button>}</div>
          </div>
          <p className="m-0 text-[13px] text-muted">{p.weeks} weeks{p.calls_per_month ? ` · ${p.calls_per_month} video calls a month` : ''}</p>
          {p.summary && <p className="m-0 text-[14px]">{p.summary}</p>}
          {p.includes.length > 0 && <p className="m-0 flex flex-wrap gap-1.5">{p.includes.map((x) => <span key={x} className="chip">{x}</span>)}</p>}
          <p className="m-0 text-[13px]" data-online-prices>{Object.keys(p.prices).length
            ? Object.entries(p.prices).map(([c, n]) => moneyIn(n, c)).join(' · ')
            : <span className="text-amber">No price yet: clients can only ask about it.</span>}</p>
        </article>
      ))}
      <Sheet open={!!open} onClose={() => setOpen(null)} title={open === 'new' ? 'Add a package' : 'Edit package'} wide>
        {open && <PackageForm p={open === 'new' ? null : open} onDone={() => setOpen(null)} />}
      </Sheet>
    </section>
  )
}

function PackageForm({ p, onDone }: { p: OnlinePackage | null; onDone: () => void }) {
  const me = useMe()
  const qc = useQueryClient()
  const toast = useToast()
  const [name, setName] = useState(p?.name ?? '')
  const [summary, setSummary] = useState(p?.summary ?? '')
  const [weeks, setWeeks] = useState(String(p?.weeks ?? 4))
  const [calls, setCalls] = useState(String(p?.calls_per_month ?? 2))
  const [includes, setIncludes] = useState((p?.includes ?? []).join('\n'))
  const [active, setActive] = useState(p?.active ?? true)
  const initial = useMemo(() => Object.fromEntries(CURRENCIES.map((c) => [c, p?.prices[c] != null ? String(p.prices[c]) : ''])), [p])
  const [prices, setPrices] = useState<Record<string, string>>(initial)
  const save = useMutation({
    mutationFn: () => savePackage(me.studioId, {
      id: p?.id, name: name.trim(), summary: summary.trim() || null, weeks: Number(weeks), calls_per_month: Number(calls) || 0, active, sort: p?.sort ?? 9,
      includes: includes.split('\n').map((x) => x.trim()).filter(Boolean).slice(0, 12),
      prices: Object.fromEntries(Object.entries(prices).filter(([, v]) => v.trim() !== '' && Number(v) > 0).map(([c, v]) => [c, Number(v)])),
    }),
    onSuccess: async () => { await qc.invalidateQueries({ queryKey: ['online-packages'] }); toast('Package saved'); onDone() },
    onError: (e: Error) => toast(e.message),
  })
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); save.mutate() }} data-online-pkg-form>
      <Field label="Name" required><TextInput value={name} onChange={setName} maxLength={80} /></Field>
      <Field label="What it is, in a sentence or two"><TextArea value={summary} onChange={setSummary} rows={3} /></Field>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Weeks"><TextInput value={weeks} onChange={(x) => setWeeks(x.replace(/\D/g, ''))} inputMode="numeric" /></Field>
        <Field label="Video calls a month"><TextInput value={calls} onChange={(x) => setCalls(x.replace(/\D/g, ''))} inputMode="numeric" /></Field>
      </div>
      <Field label="What’s included" hint="One on each line"><TextArea value={includes} onChange={setIncludes} rows={5} /></Field>
      <fieldset className="m-0 flex flex-col gap-2 border-0 p-0">
        <legend className="mb-1 text-[13px] font-semibold">Price</legend>
        <p className="m-0 text-[12px] text-muted">Rupees for India. A client abroad pays in their own currency when it has a price, else in US dollars. Leave a box empty to not sell in it.</p>
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
          {CURRENCIES.map((c) => <Field key={c} label={c}><TextInput value={prices[c]} onChange={(x) => setPrices({ ...prices, [c]: x.replace(/[^\d.]/g, '') })} inputMode="decimal" ariaLabel={`Price in ${c}`} /></Field>)}
        </div>
      </fieldset>
      <Checkbox checked={active} onChange={setActive} label="On sale in the app" />
      <button type="submit" className="btn-gold" disabled={save.isPending || name.trim().length < 2 || !Number(weeks)}>Save package</button>
    </form>
  )
}
