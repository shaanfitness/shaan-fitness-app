import './care.css'
import { lazy, Suspense, useState } from 'react'
import { Link, Navigate, useParams, useSearchParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import { careRecord, liftLimit, saveLimit, saveTask, saveVisit, stopTask, useCareDay, type CareClient, type CareDay, type CareRecord } from '../../db/careApps'
import { clientBrief } from '../../db/coaching'
import { getClient } from '../../db/clients'
import { clock, dietForDay, getDietPlan, groupMeals, memberPlans } from '../../db/training'
import { AVOID, type Avoid } from '../../lib/coaching'
import { CARE, CHECKS, condNames, isCareKind, reason, story, type CareKind } from '../../lib/care'
import { ageFrom } from '../../lib/diet'
import { fmtDay, plusDays, studioToday } from '../../lib/dates'
import { waLink } from '../../lib/format'
import { LimitCard, PainPanel } from '../../components/CareBits'
import { ContactButtons } from '../../components/client'
import { Field, Notice, TextArea, TextInput } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading } from '../../components/ui'
import { useMeasurements } from '../staff/training/progress'
import { Decide, Plate } from './Home'

const DietStudio = lazy(() => import('../coach/Clients').then((m) => ({ default: m.DietStudio })))

// One client, as their doctor, physiotherapist or dietitian works with them: their short story, pain, what they mustn't do for
// now, what to do at home, and notes (private, or written for the client).

type Tab = 'now' | 'plan' | 'notes' | 'diet'

export default function CarePerson() {
  const { kind, id = '' } = useParams()
  const me = useMe()
  if (me.care && me.care !== kind) return <Navigate to={`/care/${me.care}/${id}`} replace />
  if (!isCareKind(kind)) return <Navigate to="/" replace />
  return <Person kind={kind} id={id} />
}

function Person({ kind, id }: { kind: CareKind; id: string }) {
  const day = useCareDay(kind)
  const rec = useQuery({ queryKey: ['care-record', id], queryFn: () => careRecord(id) })
  const [params, setParams] = useSearchParams()
  const tab = (params.get('tab') ?? 'now') as Tab
  const c = day.data?.clients.find((x) => x.id === id)
  if (day.error || rec.error) return <div className="p-6"><Notice tone="error">{((day.error ?? rec.error) as Error).message}</Notice></div>
  if (!day.data || !rec.data) return <Loading />
  if (!c) return <div className="p-6"><Notice>This client isn’t on your list. <Link to={`/care/${kind}`}>Back to your clients</Link></Notice></div>
  const d = day.data, r = rec.data, why = reason(c, d.today, kind)
  const tabs: [Tab, string][] = [['now', 'Now'], ['plan', kind === 'dietitian' ? 'Habits' : 'Plan'], ...(kind === 'dietitian' ? [['diet', 'Diet'] as [Tab, string]] : []), ['notes', 'Notes']]
  return (
    <div className="flex flex-col gap-5 px-4 pt-5 pb-10 lg:px-8" data-care-client={kind}>
      <Link to={`/care/${kind}`} className="flex items-center gap-1 self-start text-[13px] font-semibold no-underline"><Icon name="chevronLeft" size={16} />{CARE[kind].title}</Link>
      <header className="flex flex-wrap items-start justify-between gap-4">
        <div className="min-w-0 flex-1"><h1 className="m-0 font-display text-[clamp(30px,4.5vw,48px)] leading-[1.05] font-semibold">{c.name}</h1>{why && <p className="m-0 mt-1.5 text-[15px] font-semibold text-gold">{why}</p>}</div>
        <ContactButtons countryCode={c.country_code} phone={c.phone} />
      </header>
      <div role="tablist" aria-label="Record" className="flex max-w-[640px] gap-1 rounded-2xl border border-line bg-surface p-1">
        {tabs.map(([k, l]) => <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setParams({ tab: k }, { replace: true })} data-care-tab={k} className={`min-h-11 flex-1 rounded-xl px-2 text-[14px] font-semibold ${tab === k ? 'bg-surface-3 text-gold' : 'text-muted'}`}>{l}</button>)}
      </div>
      {tab === 'now' && <Now c={c} d={d} r={r} kind={kind} />}
      {tab === 'plan' && <Plan c={c} r={r} kind={kind} />}
      {tab === 'notes' && <Notes c={c} r={r} kind={kind} />}
      {tab === 'diet' && kind === 'dietitian' && <Diet c={c} />}
    </div>
  )
}

const H = ({ children, id }: { children: React.ReactNode; id: string }) => <h2 id={id} className="m-0 text-[18px] font-bold">{children}</h2>

function Now({ c, d, r, kind }: { c: CareClient; d: CareDay; r: CareRecord; kind: CareKind }) {
  const conds = condNames(c)
  return (
    <div className="flex flex-col gap-7">
      <div className="flex flex-wrap items-center gap-6">
        {kind === 'dietitian' && <Plate food={c.food} size={132}>{c.food?.kcal ? <><b className="block text-[18px] tabular-nums">{c.food.kcal.toLocaleString('en-IN')}</b><span className="text-[12px] text-muted">kcal a day</span></> : <span className="text-[13px] text-muted">empty</span>}</Plate>}
        <p className="m-0 max-w-[60ch] flex-[1_1_320px] text-[17px] leading-relaxed" data-story>{story(c, d.today, kind)}</p>
      </div>
      {conds.length > 0 && <div className="flex flex-wrap gap-1.5">{conds.map((x) => <span key={x} className="chip chip-red">{x}</span>)}</div>}
      {kind === 'doctor' && <section aria-labelledby="dec-h" className="flex max-w-[760px] flex-col gap-2.5"><H id="dec-h">Your decision</H><Decide key={c.decision} c={c} d={d} /></section>}
      {kind === 'physio' && <Passport r={r} c={c} />}
      <section aria-labelledby="pain-h" className="flex flex-col gap-2.5"><H id="pain-h">Pain</H><PainPanel pain={r.pain} memberId={c.id} first={c.first} /></section>
    </div>
  )
}

// Movement passport (physiotherapist): how each movement looked when last checked, and when to check again. ------------------
const MOVES: [string, string][] = [['squat', 'Squat'], ['hinge', 'Bend and lift'], ['push', 'Push'], ['pull', 'Pull'], ['overhead', 'Reach overhead'], ['balance', 'One-leg balance'], ['carry', 'Carry']]
const MARK: Record<string, [string, string]> = { free: ['Moves freely', 'chip-green'], help: ['With help', 'chip-amber'], no: ['Not yet', 'chip-red'] }
function Passport({ r, c }: { r: CareRecord; c: CareClient }) {
  const mine = r.visits.filter((v) => v.kind === 'physio')
  const last = (k: string) => mine.find((v) => v.findings?.[k])
  const first = mine.length ? mine[mine.length - 1].visited_on : null
  return (
    <section aria-labelledby="pass-h" className="flex flex-col gap-2.5" data-passport>
      <div className="flex flex-wrap items-end justify-between gap-3"><H id="pass-h">Movement passport</H><Link to="?tab=notes" className="btn btn-sm no-underline">Check a movement</Link></div>
      <ul className="m-0 grid list-none grid-cols-2 gap-2.5 p-0 sm:grid-cols-4 lg:grid-cols-7">
        {MOVES.map(([k, l]) => { const v = last(k), m = v ? MARK[String(v.findings[k])] : null; return (
          <li key={k} className="card flex flex-col gap-2 p-3.5" data-stamp={m ? String(v!.findings[k]) : 'none'}><b className="text-[15px]">{l}</b>{m ? <><span className={`chip care-stamp self-start ${m[1]}`}>{m[0]}</span><span className="text-[12px] text-muted">{fmtDay(v!.visited_on, 'd MMM yyyy')}</span></> : <span className="text-[13px] text-muted">Not checked</span>}</li>) })}
      </ul>
      <p className="m-0 text-[13px] text-muted">{first ? `Check ${c.first} again on ${CHECKS.map((n) => fmtDay(plusDays(first, n), 'd MMM')).join(', ')}: ${CHECKS.join(', ')} days after the first visit.` : `Your first visit note starts ${c.first}’s ${CHECKS.join(', ')} day checks.`}</p>
    </section>
  )
}

// Limits, and what to do at home -------------------------------------------------------------------------------------------------
const useSaved = (id: string, done: string) => {
  const qc = useQueryClient(), toast = useToast()
  return { onSuccess: () => { void qc.invalidateQueries({ queryKey: ['care-record', id] }); void qc.invalidateQueries({ queryKey: ['care-day'] }); void qc.invalidateQueries({ queryKey: ['care-limits', id] }); toast(done) }, onError: (e: Error) => toast(e.message) }
}
function Plan({ c, r, kind }: { c: CareClient; r: CareRecord; kind: CareKind }) {
  const lift = useMutation({ mutationFn: liftLimit, ...useSaved(c.id, 'Limit lifted. The coach has been told.') })
  const stop = useMutation({ mutationFn: stopTask, ...useSaved(c.id, 'Stopped') })
  const mine = r.tasks.filter((t) => t.kind === kind), others = r.tasks.filter((t) => t.kind !== kind)
  return (
    <div className="grid items-start gap-x-8 gap-y-8 lg:grid-cols-2">
      <section aria-labelledby="lim-h" className="flex flex-col gap-3"><H id="lim-h">What {c.first} mustn’t do for now</H>
        {r.limits.length > 0 && <ul className="m-0 flex list-none flex-col gap-2.5 p-0">{r.limits.map((l) => <LimitCard key={l.id} l={l}>{l.kind === kind && <button type="button" className="btn btn-sm self-start" disabled={lift.isPending} onClick={() => lift.mutate(l.id)} data-lift>Lift it</button>}</LimitCard>)}</ul>}
        {kind !== 'dietitian' ? <LimitForm c={c} kind={kind} /> : !r.limits.length && <p className="card m-0 p-5 text-[14px] text-muted">No limits on training.</p>}
      </section>
      <section aria-labelledby="task-h" className="flex flex-col gap-3"><H id="task-h">{CARE[kind].tasks}</H>
        {[...mine, ...others].map((t) => (
          <div key={t.id} className="card flex flex-col gap-2 p-4" data-task>
            <div className="flex items-start justify-between gap-3"><div><b className="block text-[16px]">{t.title}</b>{t.dose && <span className="text-[14px] text-muted">{t.dose}</span>}</div>{t.kind === kind ? <button type="button" className="btn btn-sm" disabled={stop.isPending} onClick={() => stop.mutate(t.id)}>Stop</button> : <span className="text-[13px] text-muted">{CARE[t.kind].who}</span>}</div>
            {t.how && <p className="m-0 text-[14px]">{t.how}</p>}<TwoWeeks done={t.done} />
          </div>
        ))}
        <TaskForm c={c} kind={kind} />
      </section>
    </div>
  )
}
/** The last 14 days: filled where it was done. No colour for a missed day. */
function TwoWeeks({ done }: { done: string[] }) {
  const today = studioToday(), days = Array.from({ length: 14 }, (_, i) => plusDays(today, i - 13)), n = days.filter((x) => done.includes(x)).length
  return <span className="flex items-center gap-1.5" role="img" aria-label={`Done on ${n} of the last 14 days`}>{days.map((x) => <span key={x} className={`h-3 w-3 rounded-full border ${done.includes(x) ? 'border-gold bg-gold' : 'border-line-strong'}`} />)}<span aria-hidden className="ml-1 text-[13px] text-muted">{n} of 14 days</span></span>
}
function LimitForm({ c, kind }: { c: CareClient; kind: CareKind }) {
  const [avoid, setAvoid] = useState<Avoid[]>([]), [note, setNote] = useState(''), [until, setUntil] = useState('')
  const saved = useSaved(c.id, 'Limit set. The coach’s makers leave those moves out from now.')
  const m = useMutation({ mutationFn: () => saveLimit(c.id, { kind, avoid, note, until }), ...saved, onSuccess: () => { saved.onSuccess(); setAvoid([]); setNote(''); setUntil('') } })
  return (
    <form className="card flex flex-col gap-3.5 p-4" onSubmit={(e) => { e.preventDefault(); if (avoid.length) m.mutate() }} data-limit-form>
      <div role="group" aria-label="What to avoid" className="flex flex-wrap gap-2">{(Object.keys(AVOID) as Avoid[]).map((a) => <button key={a} type="button" aria-pressed={avoid.includes(a)} data-avoid={a} onClick={() => setAvoid(avoid.includes(a) ? avoid.filter((x) => x !== a) : [...avoid, a])} className={`min-h-11 rounded-full border px-4 text-[14px] font-semibold ${avoid.includes(a) ? 'border-gold bg-gold text-on-gold' : 'border-line-strong bg-transparent text-ink'}`}>{AVOID[a][0]}</button>)}</div>
      <Field label="Note for the coach and client" id="lim-note"><TextInput id="lim-note" value={note} maxLength={500} onChange={setNote} placeholder="Keep the knee above a chair’s height" /></Field>
      <Field label="Until" id="lim-until" hint="Leave empty to keep it on until you lift it"><TextInput id="lim-until" type="date" value={until} onChange={setUntil} /></Field>
      <button type="submit" className="btn-gold self-start" disabled={!avoid.length || m.isPending}>Set this limit</button>
    </form>
  )
}
const IDEAS: Record<CareKind, [string, string][]> = {
  doctor: [['Check blood pressure', 'Once a day, sitting'], ['Walk after dinner', '15 minutes'], ['Repeat the blood test', 'Once, before the follow-up']],
  physio: [['Wall sit', '3 × 30 seconds'], ['Glute bridge', '3 × 12'], ['Calf raise, both legs', '3 × 15'], ['Chin tuck', '2 × 10, hold 5 seconds'], ['Cat and cow', '2 minutes'], ['Ankle circles', '1 minute each side']],
  dietitian: [['Curd or buttermilk with lunch', '1 katori'], ['Vegetables first', 'Half the plate'], ['Walk 10 minutes after rice', 'After lunch'], ['Protein at breakfast', '2 eggs, or 1 katori of sprouts'], ['Water before tea', '1 glass']],
}
function TaskForm({ c, kind }: { c: CareClient; kind: CareKind }) {
  const [f, setF] = useState({ title: '', dose: '', how: '', until: '' })
  const saved = useSaved(c.id, `Added. ${c.first} ticks it off in the app.`)
  const m = useMutation({ mutationFn: () => saveTask(c.id, { kind, ...f }), ...saved, onSuccess: () => { saved.onSuccess(); setF({ title: '', dose: '', how: '', until: '' }) } })
  return (
    <form className="card flex flex-col gap-3.5 p-4" onSubmit={(e) => { e.preventDefault(); if (f.title.trim()) m.mutate() }} data-task-form>
      <div className="flex flex-wrap gap-2">{IDEAS[kind].map(([t, d]) => <button key={t} type="button" className="btn btn-sm" onClick={() => setF({ ...f, title: t, dose: d })}>{t}</button>)}</div>
      <div className="grid gap-3 sm:grid-cols-2"><Field label={CARE[kind].task} id="tk-title"><TextInput id="tk-title" value={f.title} maxLength={120} onChange={(v) => setF({ ...f, title: v })} /></Field><Field label="How much" id="tk-dose"><TextInput id="tk-dose" value={f.dose} maxLength={120} onChange={(v) => setF({ ...f, dose: v })} /></Field></div>
      <Field label="How to do it" id="tk-how"><TextArea id="tk-how" rows={2} value={f.how} onChange={(v) => setF({ ...f, how: v })} /></Field>
      <button type="submit" className="btn-gold self-start" disabled={!f.title.trim() || m.isPending}>Add it</button>
    </form>
  )
}

// Notes ---------------------------------------------------------------------------------------------------------------------------
const FINDINGS: Record<'doctor' | 'dietitian', [string, string][]> = { doctor: [['bp', 'Blood pressure'], ['pulse', 'Pulse'], ['spo2', 'Oxygen (SpO₂)'], ['sugar', 'Blood sugar']], dietitian: [['weight', 'Weight, kg'], ['waist', 'Waist, cm'], ['hunger', 'Hunger'], ['sleep', 'Sleep, hours']] }
function Notes({ c, r, kind }: { c: CareClient; r: CareRecord; kind: CareKind }) {
  const [f, setF] = useState({ private_note: '', shared_note: '', follow_up: '' }), [found, setFound] = useState<Record<string, string>>({})
  const saved = useSaved(c.id, 'Visit saved')
  const m = useMutation({ mutationFn: () => saveVisit(c.id, { kind, ...f, findings: Object.fromEntries(Object.entries(found).filter(([, v]) => v.trim())) }), ...saved, onSuccess: () => { saved.onSuccess(); setF({ private_note: '', shared_note: '', follow_up: '' }); setFound({}) } })
  const empty = !f.private_note.trim() && !f.shared_note.trim() && !Object.values(found).some((v) => v.trim())
  const label = (k: string) => [...MOVES, ...FINDINGS.doctor, ...FINDINGS.dietitian].find(([x]) => x === k)?.[1] ?? k
  return (
    <div className="grid items-start gap-x-8 gap-y-8 lg:grid-cols-2">
      <form className="card flex flex-col gap-4 p-5" onSubmit={(e) => { e.preventDefault(); if (!empty) m.mutate() }} data-visit-form>
        <H id="visit-h">Today’s visit</H>
        {kind === 'physio' ? (
          <fieldset className="m-0 flex flex-col gap-2 border-0 p-0"><legend className="mb-1 p-0 text-[14px] font-semibold">Movement today</legend>
            {MOVES.map(([k, l]) => <div key={k} className="flex flex-wrap items-center justify-between gap-2"><span className="text-[15px]">{l}</span><span role="group" aria-label={l} className="flex gap-1.5">{Object.entries(MARK).map(([v, [w]]) => <button key={v} type="button" aria-pressed={found[k] === v} data-move={`${k}-${v}`} onClick={() => setFound({ ...found, [k]: found[k] === v ? '' : v })} className={`min-h-11 rounded-xl border px-3 text-[13px] font-semibold ${found[k] === v ? 'border-gold bg-gold text-on-gold' : 'border-line-strong bg-transparent text-ink'}`}>{w}</button>)}</span></div>)}
          </fieldset>
        ) : <div className="grid grid-cols-2 gap-3">{FINDINGS[kind].map(([k, l]) => <Field key={k} label={l} id={`fd-${k}`}><TextInput id={`fd-${k}`} value={found[k] ?? ''} maxLength={40} onChange={(v) => setFound({ ...found, [k]: v })} /></Field>)}</div>}
        <Field label="Private note" id="vn-private" hint="Only the client’s doctor, physiotherapist and dietitian can read this. Not the coach, front desk, owner or client."><TextArea id="vn-private" rows={4} value={f.private_note} onChange={(v) => setF({ ...f, private_note: v })} /></Field>
        <Field label={`Note for ${c.first}`} id="vn-shared" hint="Shows in their app"><TextArea id="vn-shared" rows={2} value={f.shared_note} onChange={(v) => setF({ ...f, shared_note: v })} /></Field>
        <Field label="See them again on" id="vn-next"><TextInput id="vn-next" type="date" value={f.follow_up} onChange={(v) => setF({ ...f, follow_up: v })} /></Field>
        <button type="submit" className="btn-gold self-start" disabled={empty || m.isPending}>Save visit</button>
      </form>
      <section aria-labelledby="past-h" className="flex flex-col gap-3"><H id="past-h">Earlier visits</H>
        {!r.visits.length && <p className="card m-0 p-5 text-[14px] text-muted">None yet.</p>}
        {r.visits.map((v) => (
          <article key={v.id} className="card flex flex-col gap-2 p-4" data-visit={v.kind}>
            <p className="m-0 text-[14px]"><b>{fmtDay(v.visited_on, 'd MMM yyyy')}</b> <span className="text-muted">{v.by ? `${v.by}, ` : ''}{CARE[v.kind].who.toLowerCase()}</span></p>
            {Object.keys(v.findings ?? {}).length > 0 && <p className="m-0 flex flex-wrap gap-1.5">{Object.entries(v.findings).map(([k, x]) => <span key={k} className="chip">{label(k)}: {MARK[String(x)]?.[0].toLowerCase() ?? x}</span>)}</p>}
            {v.private_note && <p className="m-0 whitespace-pre-line text-[15px]">{v.private_note}</p>}
            {v.shared_note && <p className="m-0 border-l-2 border-gold pl-3 text-[14px]"><span className="text-muted">For {c.first}: </span>{v.shared_note}</p>}
          </article>
        ))}
      </section>
    </div>
  )
}

// Diet (dietitian): the maker the coach has, and a note for whoever cooks -------------------------------------------------------
function Diet({ c }: { c: CareClient }) {
  const client = useQuery({ queryKey: ['client', c.id], queryFn: () => getClient(c.id) })
  const brief = useQuery({ queryKey: ['client-brief', c.id], queryFn: () => clientBrief(c.id) })
  const ms = useMeasurements(c.id)
  const m = client.data?.member
  if (client.isLoading || brief.isLoading) return <Loading />
  if (!m || !brief.data) return <Notice tone="error">{((client.error ?? brief.error) as Error | null)?.message ?? 'Their details didn’t load.'}</Notice>
  const num = (k: 'weight_kg' | 'height_cm') => { const v = (ms.data ?? []).find((x) => x[k] != null)?.[k]; return v == null ? null : Number(v) }
  return (
    <div className="flex flex-col gap-6">
      <CookNote c={c} />
      <Suspense fallback={<Loading />}><DietStudio memberId={c.id} first={c.first} brief={brief.data} sex={m.gender === 'female' ? 'female' : m.gender === 'male' ? 'male' : 'other'} age={ageFrom(m.date_of_birth)} kg={num('weight_kg')} cm={num('height_cm')} /></Suspense>
    </div>
  )
}
const MEAL_TE: [RegExp, string][] = [[/early|wake|morning drink/i, 'పొద్దున్నే'], [/break|tiffin/i, 'టిఫిన్'], [/mid|brunch/i, 'మధ్యలో'], [/lunch/i, 'మధ్యాహ్నం భోజనం'], [/pre/i, 'వ్యాయామానికి ముందు'], [/post/i, 'వ్యాయామం తర్వాత'], [/snack|evening|tea/i, 'సాయంత్రం'], [/dinner|supper/i, 'రాత్రి భోజనం'], [/bed/i, 'పడుకునే ముందు']]
function CookNote({ c }: { c: CareClient }) {
  const toast = useToast()
  const [te, setTe] = useState(true)
  const plan = useQuery({ queryKey: ['cook-note', c.id], queryFn: async () => { const cur = (await memberPlans(c.id)).diets.find((x) => x.active); return cur ? getDietPlan(cur.plan_id) : null } })
  const wd = ((new Date(`${studioToday()}T00:00:00Z`).getUTCDay() + 6) % 7) + 1
  const items = (plan.data as { items?: Parameters<typeof dietForDay>[0] } | null)?.items ?? []
  const meals = groupMeals(dietForDay(items, wd), ['Early Morning', 'Breakfast', 'Mid Morning', 'Lunch', 'Evening Snack', 'Dinner', 'Bedtime'])
  if (!meals.length) return null
  const text = [te ? `నమస్తే. ఈరోజు ${c.first} కోసం వంట:` : `Hello. Today’s food for ${c.first}:`, ...meals.map((m) => `\n${(te && MEAL_TE.find(([k]) => k.test(m.meal))?.[1]) || m.meal}${m.time ? ` (${clock(m.time)})` : ''}\n${m.items.map((i) => `• ${i.item_name}${i.quantity ? `, ${Number(i.quantity)} ${i.unit ?? ''}`.trimEnd() : ''}`).join('\n')}`), te ? '\nనూనె, ఉప్పు తక్కువగా వాడండి. ధన్యవాదాలు.' : '\nPlease go easy on oil and salt. Thank you.'].join('\n')
  return (
    <details className="card max-w-[760px] p-4" data-cook-note>
      <summary className="cursor-pointer text-[16px] font-bold">A note for whoever cooks</summary>
      <div className="mt-3 flex flex-col gap-3">
        <div role="group" aria-label="Language" className="flex gap-2">{([[true, 'తెలుగు'], [false, 'English']] as const).map(([v, l]) => <button key={l} type="button" aria-pressed={te === v} onClick={() => setTe(v)} className={`min-h-11 rounded-full border px-4 text-[14px] font-semibold ${te === v ? 'border-gold bg-gold text-on-gold' : 'border-line-strong bg-transparent text-ink'}`}>{l}</button>)}</div>
        <pre className="m-0 font-[inherit] text-[14px] leading-relaxed whitespace-pre-wrap" lang={te ? 'te' : 'en'}>{text}</pre>
        <div className="flex flex-wrap gap-2"><a className="btn-gold no-underline" href={c.phone ? waLink(`${c.country_code ?? '+91'}${c.phone}`, text) : waLink('', text)} target="_blank" rel="noreferrer">Send to {c.first} on WhatsApp</a><button type="button" className="btn" onClick={() => { void navigator.clipboard?.writeText(text); toast('Copied') }}>Copy</button></div>
      </div>
    </details>
  )
}
