import { useMemo, useState, type ReactNode } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { PageHeader, Section, Loading, Sheet, Empty } from '../../components/ui'
import { Checkbox, Field, Notice, Select, TextArea, TextInput } from '../../components/controls'
import { DataTable, type Column } from '../../components/table'
import { useToast } from '../../components/toast'
import {
  crLogList, crOverview, crPaymentAdd, crPayments, crPlanSave, crPlans, crSettings, crSettingsSave, crStudioCreate, crSubscriptionSave,
  STATUS_LABEL, usePlatformAdmin, type Gym, type GymState, type GymSub, type Limits, type PlatformPlan, type PlatformSettings, type SubStatus,
} from '../../db/platform'
import { MODULES, moduleLabel } from '../../lib/modules'
import { addMonths, parseISO } from 'date-fns'
import { addDays, fmtDate, moneyIn, toISO, todayISO } from '../../lib/format'

// The Control Room (part 95): Shaan Fitness providing this software to other gyms, the way YDL provides its software to
// Shaan Fitness. YDL's provider side, as seen from a subscribed gym on 31 Dec 2026: a subscription with an end date and
// auto-deactivation after it, renewal by bank or UPI, paid add-ons, features locked by plan, and a new gym given its
// login. Here: every gym, its plan and modules, its end date and grace days, payments that extend it, suspending and
// reopening, new gyms with their owner's login, the plans on offer, the provider's payment details and a log of changes.

type Tab = 'gyms' | 'plans' | 'payments' | 'settings' | 'log'
const TABS: [Tab, string][] = [['gyms', 'Gyms'], ['plans', 'Plans'], ['payments', 'Payments'], ['settings', 'Payment details'], ['log', 'Log']]
const day = (iso?: string | null) => (iso ? fmtDate(iso, 'd MMM yyyy') : '—')
const inr = (n: number) => moneyIn(Number(n), 'INR')
const STATUSES: SubStatus[] = ['trial', 'active', 'lifetime', 'suspended', 'cancelled']
const METHODS = [['upi', 'UPI'], ['bank', 'Bank transfer'], ['cash', 'Cash'], ['card', 'Card'], ['razorpay', 'Razorpay'], ['other', 'Other']] as const

function tone(s: GymState): string {
  if (s.locked) return 'chip-red'
  if (s.status === 'grace' || s.status === 'trial') return 'chip-amber'
  if (s.days_left != null && s.days_left <= 15 && s.status === 'active') return 'chip-amber'
  return 'chip-green'
}
function StateChip({ s }: { s: GymState }) {
  return <span className={`chip ${tone(s)}`} data-gym-status={s.status}>{STATUS_LABEL[s.status]}</span>
}
function endsLine(s: GymState) {
  if (s.status === 'lifetime' || s.status === 'unmanaged' || !s.ends_on) return 'No end date'
  if (s.days_left != null && s.days_left >= 0) return `${day(s.ends_on)} · ${s.days_left} day${s.days_left === 1 ? '' : 's'} left`
  return `Ended ${day(s.ends_on)}`
}
const num = (v: string) => (v.trim() === '' ? undefined : Number(v))
const limitsOf = (l: { staff: string; members: string; branches: string }): Limits => {
  const out: Limits = {}
  if (num(l.staff) != null) out.staff = num(l.staff)
  if (num(l.members) != null) out.members = num(l.members)
  if (num(l.branches) != null) out.branches = num(l.branches)
  return out
}
const limitText = (l?: Limits) => [l?.staff != null && `${l.staff} team`, l?.members != null && `${l.members} members`, l?.branches != null && `${l.branches} branches`].filter(Boolean).join(', ') || 'No limits'

function ModuleChecks({ values, onChange, disabled }: { values: Set<string>; onChange: (next: Set<string>) => void; disabled?: boolean }) {
  return (
    <fieldset className="m-0 grid gap-1 border-0 p-0 sm:grid-cols-2" disabled={disabled} data-module-checks>
      <legend className="mb-1 text-[13px] font-semibold">Modules</legend>
      {MODULES.map((m) => (
        <Checkbox key={m.key} label={m.label} checked={values.has(m.key)}
          onChange={(v) => { const n = new Set(values); if (v) n.add(m.key); else n.delete(m.key); onChange(n) }} />
      ))}
    </fieldset>
  )
}

/** Limits; on a gym, an empty box keeps the plan's limit (shown greyed). */
function LimitFields({ value, onChange, plan }: { value: { staff: string; members: string; branches: string }; onChange: (v: { staff: string; members: string; branches: string }) => void; plan?: Limits }) {
  const ph = (n?: number) => (n != null ? `Plan: ${n}` : 'Any')
  return (
    <div className="grid grid-cols-3 gap-3">
      <Field label="Team accounts" id="lim-staff"><TextInput id="lim-staff" inputMode="numeric" value={value.staff} onChange={(v) => onChange({ ...value, staff: v.replace(/\D/g, '') })} placeholder={ph(plan?.staff)} /></Field>
      <Field label="Members" id="lim-members"><TextInput id="lim-members" inputMode="numeric" value={value.members} onChange={(v) => onChange({ ...value, members: v.replace(/\D/g, '') })} placeholder={ph(plan?.members)} /></Field>
      <Field label="Branches" id="lim-branches"><TextInput id="lim-branches" inputMode="numeric" value={value.branches} onChange={(v) => onChange({ ...value, branches: v.replace(/\D/g, '') })} placeholder={ph(plan?.branches)} /></Field>
    </div>
  )
}
const limitStrings = (l?: Limits) => ({ staff: l?.staff?.toString() ?? '', members: l?.members?.toString() ?? '', branches: l?.branches?.toString() ?? '' })

// Gyms --------------------------------------------------------------------------------------------------------------
function GymSheet({ gym, plans, onClose }: { gym: Gym; plans: PlatformPlan[]; onClose: () => void }) {
  const qc = useQueryClient()
  const toast = useToast()
  const sub: GymSub = gym.sub ?? { status: 'lifetime', plan_id: null, started_on: todayISO(), ends_on: null, grace_days: 7, modules_on: [], modules_off: [], limits: {}, notes: null }
  const [planId, setPlanId] = useState(sub.plan_id ?? '')
  const [status, setStatus] = useState<SubStatus>(sub.status)
  const [ends, setEnds] = useState(sub.ends_on ?? '')
  const [grace, setGrace] = useState(String(sub.grace_days ?? 7))
  const [notes, setNotes] = useState(sub.notes ?? '')
  const [limits, setLimits] = useState(limitStrings(sub.limits))
  const plan = plans.find((p) => p.id === planId)
  const base = useMemo(() => new Set(plan?.modules ?? []), [plan])
  const [mods, setMods] = useState<Set<string>>(() => {
    const p = plans.find((x) => x.id === sub.plan_id)
    return new Set([...(p?.modules ?? []), ...sub.modules_on].filter((m) => !sub.modules_off.includes(m)))
  })
  const everything = status === 'lifetime' && !planId
  const [pay, setPay] = useState({ amount: '', method: 'upi', reference: '', paid_on: todayISO(), months: '12', note: '' })
  const payments = useQuery({ queryKey: ['cr-payments', gym.id], queryFn: () => crPayments(gym.id) })
  const done = (msg: string) => { void qc.invalidateQueries({ queryKey: ['cr-overview'] }); void qc.invalidateQueries({ queryKey: ['cr-payments'] }); void qc.invalidateQueries({ queryKey: ['cr-log'] }); toast(msg) }

  const save = useMutation({
    mutationFn: (over?: Partial<GymSub>) => crSubscriptionSave({
      studio_id: gym.id, plan_id: planId || null, status, ends_on: ends || null, grace_days: Number(grace || 0), notes,
      limits: limitsOf(limits),
      modules_on: everything ? [] : [...mods].filter((m) => !base.has(m)),
      modules_off: everything ? [] : [...base].filter((m) => !mods.has(m)),
      ...over,
    }),
    onSuccess: (st) => { setStatus((st.set_status ?? status) as SubStatus); done(`Saved: ${STATUS_LABEL[st.status]}`) },
  })
  const addPay = useMutation({
    mutationFn: () => crPaymentAdd({ studio_id: gym.id, amount: Number(pay.amount), method: pay.method, reference: pay.reference, paid_on: pay.paid_on, months: Number(pay.months || 0), note: pay.note }),
    onSuccess: (r) => {
      if (r.state.ends_on) setEnds(r.state.ends_on)
      if (r.state.set_status) setStatus(r.state.set_status)
      setPay({ ...pay, amount: '', reference: '', note: '' })
      done(r.payment.months ? `Payment saved. Now ends ${day(r.state.ends_on)}` : 'Payment saved')
    },
  })
  const extend = (months: number) => {
    const from = ends && ends > todayISO() ? ends : todayISO()
    const next = toISO(addMonths(parseISO(from), months))
    setEnds(next)
    const st: SubStatus = status === 'trial' || status === 'suspended' || status === 'cancelled' ? 'active' : status
    setStatus(st)
    save.mutate({ ends_on: next, status: st })
  }
  const err = (save.error ?? addPay.error) as Error | null

  return (
    <Sheet open onClose={onClose} title={gym.name} wide>
      <div className="flex flex-col gap-5" data-gym-sheet={gym.slug}>
        <div className="flex flex-wrap items-center gap-2 text-[13px] text-muted">
          <StateChip s={gym.state} /><span>{endsLine(gym.state)}</span>
          <span>· {gym.members} members · {gym.staff} team</span>
        </div>
        {gym.owner && (
          <p className="m-0 text-[14px]">Owner: <b>{gym.owner.name}</b>{gym.owner.phone ? ` · ${gym.owner.phone}` : ''}{gym.owner.email ? ` · ${gym.owner.email}` : ''}
            {!gym.owner.login && <span className="text-amber"> · no login yet</span>}</p>
        )}

        <section className="flex flex-col gap-3" aria-labelledby="gs-sub">
          <h3 id="gs-sub" className="eyebrow m-0">Subscription</h3>
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="Plan" id="gs-plan">
              <Select id="gs-plan" value={planId} onChange={(v) => { setPlanId(v); const p = plans.find((x) => x.id === v); setMods(new Set(p?.modules ?? [])) }}
                options={plans.map((p) => ({ value: p.id, label: `${p.name}${p.active ? '' : ' (not offered)'}` }))} placeholder="No plan" />
            </Field>
            <Field label="Status" id="gs-status">
              <Select id="gs-status" value={status} onChange={(v) => setStatus(v as SubStatus)} options={STATUSES.map((s) => ({ value: s, label: STATUS_LABEL[s] }))} />
            </Field>
            <Field label="Ends on" id="gs-ends" hint={status === 'lifetime' ? 'Lifetime: no end date' : 'The app warns 15 days before, then locks after the grace days'}>
              <TextInput id="gs-ends" type="date" value={ends} onChange={setEnds} disabled={status === 'lifetime'} />
            </Field>
            <Field label="Grace days" id="gs-grace" hint="Days it keeps working after the end date">
              <TextInput id="gs-grace" inputMode="numeric" value={grace} onChange={(v) => setGrace(v.replace(/\D/g, '').slice(0, 2))} />
            </Field>
          </div>
          {everything ? <Notice>Lifetime with no plan: every module is on.</Notice> : <ModuleChecks values={mods} onChange={setMods} />}
          <LimitFields value={limits} onChange={setLimits} plan={plan?.limits} />
          <Field label="Notes" id="gs-notes"><TextArea id="gs-notes" value={notes} onChange={setNotes} rows={2} /></Field>
          <div className="flex flex-wrap gap-2">
            <button type="button" className="btn btn-gold" disabled={save.isPending} onClick={() => save.mutate(undefined)} data-gym-save>Save</button>
            <button type="button" className="btn" disabled={save.isPending} onClick={() => extend(1)}>Add 1 month</button>
            {status !== 'suspended'
              ? <button type="button" className="btn btn-danger" disabled={save.isPending} onClick={() => { setStatus('suspended'); save.mutate({ status: 'suspended' }) }} data-gym-suspend>Suspend</button>
              : <button type="button" className="btn" disabled={save.isPending} onClick={() => { setStatus('active'); save.mutate({ status: 'active' }) }} data-gym-reopen>Reopen</button>}
          </div>
        </section>

        <section className="flex flex-col gap-3" aria-labelledby="gs-pay">
          <h3 id="gs-pay" className="eyebrow m-0">Record a payment</h3>
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Amount (₹)" id="gp-amount" required><TextInput id="gp-amount" inputMode="decimal" value={pay.amount} onChange={(v) => setPay({ ...pay, amount: v.replace(/[^\d.]/g, '') })} /></Field>
            <Field label="Paid by" id="gp-method"><Select id="gp-method" value={pay.method} onChange={(v) => setPay({ ...pay, method: v })} options={METHODS.map(([value, label]) => ({ value, label }))} /></Field>
            <Field label="Paid on" id="gp-date"><TextInput id="gp-date" type="date" value={pay.paid_on} onChange={(v) => setPay({ ...pay, paid_on: v })} /></Field>
            <Field label="Months it adds" id="gp-months" hint="0 for an add-on such as SMS"><TextInput id="gp-months" inputMode="numeric" value={pay.months} onChange={(v) => setPay({ ...pay, months: v.replace(/\D/g, '').slice(0, 2) })} /></Field>
            <Field label="Reference" id="gp-ref" hint="UPI or bank reference"><TextInput id="gp-ref" value={pay.reference} onChange={(v) => setPay({ ...pay, reference: v })} /></Field>
            <Field label="Note" id="gp-note"><TextInput id="gp-note" value={pay.note} onChange={(v) => setPay({ ...pay, note: v })} /></Field>
          </div>
          <button type="button" className="btn self-start" disabled={!Number(pay.amount) || addPay.isPending} onClick={() => addPay.mutate()} data-pay-add>Save payment</button>
          {payments.data && payments.data.length > 0 && (
            <ul className="m-0 flex list-none flex-col gap-1.5 p-0 text-[13px]" data-gym-payments>
              {payments.data.map((p) => (
                <li key={p.id} className="flex flex-wrap justify-between gap-2 border-b border-line pb-1.5">
                  <span>{day(p.paid_on)} · {METHODS.find((m) => m[0] === p.method)?.[1] ?? p.method}{p.reference ? ` · ${p.reference}` : ''}{p.note ? ` · ${p.note}` : ''}</span>
                  <b>{inr(p.amount)}{p.months ? ` · ${p.months} mo` : ''}</b>
                </li>
              ))}
            </ul>
          )}
        </section>
        {err && <Notice tone="error">{err.message}</Notice>}
      </div>
    </Sheet>
  )
}

function NewGymSheet({ plans, onClose }: { plans: PlatformPlan[]; onClose: () => void }) {
  const qc = useQueryClient()
  const toast = useToast()
  const [f, setF] = useState({ name: '', branch_name: '', city: '', state: 'Andhra Pradesh', owner_first_name: '', owner_last_name: '', owner_phone: '', owner_email: '', password: '', plan_id: '', trial_days: '', ends_on: addDays(todayISO(), 30) })
  const plan = plans.find((p) => p.id === f.plan_id)
  const set = (k: keyof typeof f) => (v: string) => setF({ ...f, [k]: v })
  const make = useMutation({
    mutationFn: () => crStudioCreate({
      name: f.name, branch_name: f.branch_name, city: f.city, state: f.state, owner_first_name: f.owner_first_name, owner_last_name: f.owner_last_name,
      owner_phone: f.owner_phone, owner_email: f.owner_email, password: f.password || undefined, plan_id: f.plan_id || undefined,
      trial_days: f.trial_days === '' ? undefined : Number(f.trial_days), ends_on: f.ends_on,
    }),
    onSuccess: (r) => {
      void qc.invalidateQueries({ queryKey: ['cr-overview'] }); void qc.invalidateQueries({ queryKey: ['cr-log'] })
      toast(r.login ? `Gym added. The owner signs in with ${r.mobile ?? r.login}` : 'Gym added')
      onClose()
    },
  })
  const trial = f.trial_days !== '' ? Number(f.trial_days) : plan?.trial_days ?? 0
  return (
    <Sheet open onClose={onClose} title="Add a gym" wide>
      <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); make.mutate() }} data-new-gym>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Gym name" id="ng-name" required><TextInput id="ng-name" value={f.name} onChange={set('name')} /></Field>
          <Field label="Branch" id="ng-branch"><TextInput id="ng-branch" value={f.branch_name} onChange={set('branch_name')} /></Field>
          <Field label="City" id="ng-city"><TextInput id="ng-city" value={f.city} onChange={set('city')} /></Field>
          <Field label="State" id="ng-state"><TextInput id="ng-state" value={f.state} onChange={set('state')} /></Field>
        </div>
        <h3 className="eyebrow m-0">Owner</h3>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="First name" id="ng-first" required><TextInput id="ng-first" value={f.owner_first_name} onChange={set('owner_first_name')} /></Field>
          <Field label="Last name" id="ng-last"><TextInput id="ng-last" value={f.owner_last_name} onChange={set('owner_last_name')} /></Field>
          <Field label="Mobile number" id="ng-phone" hint="Their login, with the password below"><TextInput id="ng-phone" inputMode="tel" value={f.owner_phone} onChange={set('owner_phone')} /></Field>
          <Field label="Email" id="ng-email"><TextInput id="ng-email" type="email" plain value={f.owner_email} onChange={set('owner_email')} /></Field>
          <Field label="Password" id="ng-pass" hint="At least 8 characters. Leave empty to set it later"><TextInput id="ng-pass" type="password" autoComplete="new-password" plain value={f.password} onChange={set('password')} /></Field>
        </div>
        <h3 className="eyebrow m-0">Subscription</h3>
        <div className="grid gap-3 sm:grid-cols-3">
          <Field label="Plan" id="ng-plan"><Select id="ng-plan" value={f.plan_id} onChange={set('plan_id')} options={plans.filter((p) => p.active).map((p) => ({ value: p.id, label: p.name }))} placeholder="No plan" /></Field>
          <Field label="Trial days" id="ng-trial" hint={plan ? `The plan's: ${plan.trial_days}` : undefined}><TextInput id="ng-trial" inputMode="numeric" value={f.trial_days} onChange={(v) => setF({ ...f, trial_days: v.replace(/\D/g, '').slice(0, 2) })} placeholder={String(plan?.trial_days ?? 0)} /></Field>
          {trial === 0 && <Field label="Ends on" id="ng-ends"><TextInput id="ng-ends" type="date" value={f.ends_on} onChange={set('ends_on')} /></Field>}
        </div>
        {make.error && <Notice tone="error">{(make.error as Error).message}</Notice>}
        <button type="submit" className="btn btn-gold self-start" disabled={make.isPending || !f.name.trim() || !f.owner_first_name.trim()}>Add the gym</button>
      </form>
    </Sheet>
  )
}

function GymsTab({ gyms, plans }: { gyms: Gym[]; plans: PlatformPlan[] }) {
  const [open, setOpen] = useState<string | null>(null)
  const [adding, setAdding] = useState(false)
  const [q, setQ] = useState('')
  const rows = gyms.filter((g) => !q || `${g.name} ${g.city ?? ''} ${g.owner?.name ?? ''} ${g.owner?.phone ?? ''}`.toLowerCase().includes(q.toLowerCase()))
  const planName = (id?: string | null) => plans.find((p) => p.id === id)?.name ?? '—'
  const cols: Column<Gym>[] = [
    { key: 'gym', header: 'Gym', cell: (g) => <><b>{g.name}</b>{g.branch ? ` (${g.branch})` : ''}<div className="text-[12px] text-muted">{g.city ?? ''}</div></> },
    { key: 'owner', header: 'Owner', cell: (g) => <>{g.owner?.name ?? '—'}<div className="text-[12px] text-muted">{g.owner?.phone ?? g.owner?.email ?? ''}</div></> },
    { key: 'plan', header: 'Plan', cell: (g) => planName(g.sub?.plan_id) },
    { key: 'status', header: 'Status', cell: (g) => <StateChip s={g.state} /> },
    { key: 'ends', header: 'Ends', cell: (g) => endsLine(g.state) },
    { key: 'size', header: 'Members', cell: (g) => `${g.members} · ${g.staff} team` },
    { key: 'paid', header: 'Paid', cell: (g) => (g.last_payment ? <>{inr(g.paid_total)}<div className="text-[12px] text-muted">last {day(g.last_payment.paid_on)}</div></> : '—') },
    { key: 'open', header: '', cell: (g) => <button type="button" className="btn btn-sm" onClick={() => setOpen(g.id)} data-gym-open={g.slug}>Open</button> },
  ]
  const current = gyms.find((g) => g.id === open)
  return (
    <>
      <div className="flex flex-wrap items-center gap-3">
        <TextInput value={q} onChange={setQ} placeholder="Search gyms" ariaLabel="Search gyms" small className="max-w-[280px]" />
        <button type="button" className="btn btn-gold ml-auto" onClick={() => setAdding(true)} data-gym-add>Add a gym</button>
      </div>
      <DataTable columns={cols} rows={rows} rowKey={(g) => g.id} caption="Gyms" empty="No gyms yet"
        card={(g) => (
          <button type="button" className="flex w-full flex-col gap-1 text-left" onClick={() => setOpen(g.id)} data-gym-open={g.slug}>
            <span className="flex items-center justify-between gap-2"><b className="text-[15px]">{g.name}</b><StateChip s={g.state} /></span>
            <span className="text-[13px] text-muted">{g.sub?.plan_id ? `${planName(g.sub.plan_id)} · ` : ''}{endsLine(g.state)}</span>
            <span className="text-[13px] text-muted">{g.owner?.name ?? ''} · {g.members} members</span>
          </button>
        )} />
      {current && <GymSheet key={current.id} gym={current} plans={plans} onClose={() => setOpen(null)} />}
      {adding && <NewGymSheet plans={plans} onClose={() => setAdding(false)} />}
    </>
  )
}

// Plans --------------------------------------------------------------------------------------------------------------
function PlanSheet({ plan, onClose }: { plan: PlatformPlan | null; onClose: () => void }) {
  const qc = useQueryClient()
  const toast = useToast()
  const [f, setF] = useState({
    name: plan?.name ?? '', description: plan?.description ?? '', price_month: plan ? String(plan.price_month) : '', price_year: plan?.price_year != null ? String(plan.price_year) : '',
    trial_days: plan ? String(plan.trial_days) : '0', active: plan?.active ?? true,
  })
  const [mods, setMods] = useState(new Set(plan?.modules ?? []))
  const [limits, setLimits] = useState(limitStrings(plan?.limits))
  const save = useMutation({
    mutationFn: () => crPlanSave({
      ...(plan ? { id: plan.id } : {}), name: f.name, description: f.description, price_month: Number(f.price_month || 0),
      price_year: f.price_year === '' ? null : Number(f.price_year), trial_days: Number(f.trial_days || 0), active: f.active,
      modules: [...mods], limits: limitsOf(limits), sort: plan?.sort ?? 0,
    }),
    onSuccess: () => { void qc.invalidateQueries({ queryKey: ['cr-plans'] }); void qc.invalidateQueries({ queryKey: ['cr-overview'] }); toast('Plan saved'); onClose() },
  })
  const money = (k: 'price_month' | 'price_year') => (v: string) => setF({ ...f, [k]: v.replace(/[^\d.]/g, '') })
  return (
    <Sheet open onClose={onClose} title={plan ? plan.name : 'Add a plan'} wide>
      <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); save.mutate() }} data-plan-form>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Plan name" id="pl-name" required><TextInput id="pl-name" value={f.name} onChange={(v) => setF({ ...f, name: v })} /></Field>
          <Field label="Trial days" id="pl-trial" hint="0 for no trial"><TextInput id="pl-trial" inputMode="numeric" value={f.trial_days} onChange={(v) => setF({ ...f, trial_days: v.replace(/\D/g, '').slice(0, 2) })} /></Field>
          <Field label="Price a month (₹)" id="pl-month"><TextInput id="pl-month" inputMode="decimal" value={f.price_month} onChange={money('price_month')} /></Field>
          <Field label="Price a year (₹)" id="pl-year"><TextInput id="pl-year" inputMode="decimal" value={f.price_year} onChange={money('price_year')} /></Field>
        </div>
        <Field label="Description" id="pl-desc"><TextArea id="pl-desc" value={f.description} onChange={(v) => setF({ ...f, description: v })} rows={2} /></Field>
        <ModuleChecks values={mods} onChange={setMods} />
        <LimitFields value={limits} onChange={setLimits} />
        <Checkbox label="Offered to new gyms" checked={f.active} onChange={(v) => setF({ ...f, active: v })} />
        {save.error && <Notice tone="error">{(save.error as Error).message}</Notice>}
        <button type="submit" className="btn btn-gold self-start" disabled={save.isPending || !f.name.trim()}>Save plan</button>
      </form>
    </Sheet>
  )
}

function PlansTab({ plans }: { plans: PlatformPlan[] }) {
  const [open, setOpen] = useState<PlatformPlan | null | 'new'>(null)
  return (
    <>
      <div className="flex"><button type="button" className="btn btn-gold ml-auto" onClick={() => setOpen('new')} data-plan-add>Add a plan</button></div>
      {plans.length === 0 ? <Empty>No plans yet. A plan is the set of modules and the price a gym subscribes to.</Empty> : (
        <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
          {plans.map((p) => (
            <button key={p.id} type="button" className="card flex flex-col gap-2 p-5 text-left hover:border-gold" onClick={() => setOpen(p)} data-plan={p.name}>
              <span className="flex items-center justify-between gap-2"><b className="text-[17px]">{p.name}</b>{!p.active && <span className="chip chip-muted">Not offered</span>}</span>
              <span className="text-[15px] font-semibold">{inr(p.price_month)} a month{p.price_year != null ? ` · ${inr(p.price_year)} a year` : ''}</span>
              <span className="text-[13px] text-muted">{p.modules.length ? p.modules.map(moduleLabel).join(', ') : 'Core only'}</span>
              <span className="text-[13px] text-muted">{limitText(p.limits)}{p.trial_days ? ` · ${p.trial_days}-day trial` : ''} · {p.gyms ?? 0} gym{p.gyms === 1 ? '' : 's'}</span>
            </button>
          ))}
        </div>
      )}
      {open && <PlanSheet plan={open === 'new' ? null : open} onClose={() => setOpen(null)} />}
    </>
  )
}

// Payments, settings, log -------------------------------------------------------------------------------------------
function PaymentsTab() {
  const q = useQuery({ queryKey: ['cr-payments', 'all'], queryFn: () => crPayments() })
  const rows = q.data ?? []
  const total = rows.reduce((a, p) => a + Number(p.amount), 0)
  return (
    <>
      <p className="m-0 text-[14px] text-muted">{rows.length} payment{rows.length === 1 ? '' : 's'} · {inr(total)} in all</p>
      <DataTable loading={q.isLoading} rows={rows} rowKey={(p) => p.id} caption="Payments" empty="No payments yet"
        columns={[
          { key: 'date', header: 'Paid on', cell: (p) => day(p.paid_on) },
          { key: 'gym', header: 'Gym', cell: (p) => p.gym },
          { key: 'amount', header: 'Amount', cell: (p) => <b>{inr(p.amount)}</b> },
          { key: 'method', header: 'Paid by', cell: (p) => METHODS.find((m) => m[0] === p.method)?.[1] ?? p.method },
          { key: 'months', header: 'Adds', cell: (p) => (p.months ? `${p.months} months` : '—') },
          { key: 'ref', header: 'Reference', cell: (p) => p.reference ?? '' },
          { key: 'note', header: 'Note', cell: (p) => p.note ?? '' },
        ]}
        card={(p) => <div className="flex flex-col gap-0.5 text-[14px]"><span className="flex justify-between"><b>{p.gym}</b><b>{inr(p.amount)}</b></span><span className="text-[13px] text-muted">{day(p.paid_on)}{p.months ? ` · ${p.months} months` : ''}{p.reference ? ` · ${p.reference}` : ''}</span></div>} />
    </>
  )
}

function SettingsTab() {
  const qc = useQueryClient()
  const toast = useToast()
  const q = useQuery({ queryKey: ['cr-settings'], queryFn: crSettings })
  if (q.isLoading || !q.data) return <Loading rows={2} />
  return <SettingsForm initial={q.data} onSaved={() => { void qc.invalidateQueries({ queryKey: ['cr-settings'] }); void qc.invalidateQueries({ queryKey: ['my-subscription'] }); toast('Saved') }} />
}
function SettingsForm({ initial, onSaved }: { initial: PlatformSettings; onSaved: () => void }) {
  const [f, setF] = useState({
    provider_name: initial.provider_name ?? '', support_phone: initial.support_phone ?? '', support_email: initial.support_email ?? '',
    upi_id: initial.upi_id ?? '', bank_details: initial.bank_details ?? '', renew_note: initial.renew_note ?? '',
  })
  const set = (k: keyof typeof f) => (v: string) => setF({ ...f, [k]: v })
  const save = useMutation({ mutationFn: () => crSettingsSave(f), onSuccess: onSaved })
  return (
    <form className="card flex max-w-[720px] flex-col gap-4 p-5" onSubmit={(e) => { e.preventDefault(); save.mutate() }} data-cr-settings>
      <p className="m-0 text-[13px] text-muted">Each gym’s owner sees these on My Subscription and on the lock screen, so they know how to renew. Their team sees only the support contact.</p>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Provider name" id="cs-name"><TextInput id="cs-name" value={f.provider_name} onChange={set('provider_name')} /></Field>
        <Field label="UPI ID" id="cs-upi"><TextInput id="cs-upi" plain value={f.upi_id} onChange={set('upi_id')} /></Field>
        <Field label="Support phone" id="cs-phone"><TextInput id="cs-phone" inputMode="tel" value={f.support_phone} onChange={set('support_phone')} /></Field>
        <Field label="Support email" id="cs-email"><TextInput id="cs-email" type="email" plain value={f.support_email} onChange={set('support_email')} /></Field>
      </div>
      <Field label="Bank details" id="cs-bank" hint="Account name, number and IFSC, as the gym owner should see them"><TextArea id="cs-bank" value={f.bank_details} onChange={set('bank_details')} rows={3} /></Field>
      <Field label="Renewal note" id="cs-note" hint="For example: send the payment screenshot on WhatsApp"><TextArea id="cs-note" value={f.renew_note} onChange={set('renew_note')} rows={2} /></Field>
      {save.error && <Notice tone="error">{(save.error as Error).message}</Notice>}
      <button type="submit" className="btn btn-gold self-start" disabled={save.isPending}>Save</button>
    </form>
  )
}

const ACTION: Record<string, string> = {
  gym_created: 'Gym added', subscription_saved: 'Subscription saved', payment_added: 'Payment saved', plan_created: 'Plan added', plan_saved: 'Plan saved', settings_saved: 'Payment details saved',
}
function LogTab() {
  const q = useQuery({ queryKey: ['cr-log'], queryFn: () => crLogList() })
  if (q.isLoading) return <Loading rows={4} />
  const rows = q.data ?? []
  if (!rows.length) return <Empty>Nothing changed yet.</Empty>
  return (
    <ul className="card m-0 flex list-none flex-col p-0" data-cr-log>
      {rows.map((l, i) => {
        const d = (l.details ?? {}) as Record<string, unknown>
        const what = l.action === 'payment_added' ? inr(Number(d.amount ?? 0))
          : l.action === 'subscription_saved' ? `${STATUS_LABEL[(d.status as SubStatus) ?? 'active']}${d.ends_on ? `, ends ${day(String(d.ends_on))}` : ''}`
          : l.action.startsWith('plan') ? String(d.name ?? '') : ''
        return (
          <li key={i} className="flex flex-wrap items-baseline justify-between gap-2 border-b border-line px-5 py-3 text-[14px] last:border-0">
            <span><b>{ACTION[l.action] ?? l.action}</b>{l.gym ? ` · ${l.gym}` : ''}{what ? ` · ${what}` : ''}</span>
            <span className="text-[12px] text-muted">{fmtDate(l.at.slice(0, 10), 'd MMM yyyy')} {l.at.slice(11, 16)}</span>
          </li>
        )
      })}
    </ul>
  )
}

function Stat({ label, value }: { label: string; value: ReactNode }) {
  return <div className="card flex flex-col gap-1 p-4"><span className="text-[12px] text-muted">{label}</span><span className="text-[22px] font-bold">{value}</span></div>
}

export default function ControlRoom() {
  const { admin, ready } = usePlatformAdmin()
  const [tab, setTab] = useState<Tab>('gyms')
  const gyms = useQuery({ queryKey: ['cr-overview'], queryFn: crOverview, enabled: admin })
  const plans = useQuery({ queryKey: ['cr-plans'], queryFn: crPlans, enabled: admin })
  if (!ready) return <><PageHeader title="Control Room" /><Loading /></>
  if (!admin) {
    return (
      <>
        <PageHeader title="Control Room" />
        <div className="px-5 pt-5 lg:px-8"><Notice>The Control Room is for the team that provides this app to gyms.</Notice></div>
      </>
    )
  }
  const g = gyms.data ?? []
  const soon = g.filter((x) => !x.state.locked && x.state.days_left != null && x.state.days_left <= 15 && x.state.days_left >= 0 && x.state.status !== 'lifetime').length
  const locked = g.filter((x) => x.state.locked).length
  const paid = g.reduce((a, x) => a + Number(x.paid_total), 0)
  return (
    <>
      <PageHeader title="Control Room" sub="Every gym on this app: its plan, modules, end date and payments." />
      <Section>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4" data-cr-stats>
          <Stat label="Gyms" value={g.length} />
          <Stat label="Ending in 15 days" value={soon} />
          <Stat label="Locked" value={locked} />
          <Stat label="Paid in all" value={inr(paid)} />
        </div>
      </Section>
      <Section>
        <div role="tablist" aria-label="Control Room" className="flex flex-wrap gap-2">
          {TABS.map(([k, label]) => (
            <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setTab(k)} data-cr-tab={k}
              className={`min-h-10 rounded-full border px-4 text-[13px] font-semibold ${tab === k ? 'border-gold bg-gold text-on-gold' : 'border-line text-ink'}`}>{label}</button>
          ))}
        </div>
      </Section>
      <Section className="pb-8">
        {(gyms.error || plans.error) && <Notice tone="error">{((gyms.error ?? plans.error) as Error).message}</Notice>}
        {tab === 'gyms' && (gyms.isLoading || plans.isLoading ? <Loading /> : <GymsTab gyms={g} plans={plans.data ?? []} />)}
        {tab === 'plans' && (plans.isLoading ? <Loading /> : <PlansTab plans={plans.data ?? []} />)}
        {tab === 'payments' && <PaymentsTab />}
        {tab === 'settings' && <SettingsTab />}
        {tab === 'log' && <LogTab />}
      </Section>
    </>
  )
}
