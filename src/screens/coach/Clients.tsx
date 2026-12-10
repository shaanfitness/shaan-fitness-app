import { Fragment, useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Link, useParams, useSearchParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import { getClient } from '../../db/clients'
import { clientBrief, coachClients, saveBrief, sendDiet, sendWorkout, type CoachClient, type CoachFood, type CoachItem, type PlanState } from '../../db/coaching'
import { endMemberPlan, memberPlans } from '../../db/training'
import { pickFoods } from '../../db/health'
import { AREAS, CONDITIONS, MARKERS, allConditions, bmiBand, bmiOf, dietCare, foodOut, foodOutRules, labFlags, unsafe, workoutCare, type Brief, type Injury, type Severity } from '../../lib/coaching'
import { GOAL_NAME, KIT_PRESETS, canDo, kitTags, makeWeek, spreadDays, useLibrary, type GoalCode, type KitId, type LevelCode } from '../../lib/library'
import { checkWorkout, answeredAll } from '../../lib/planCheck'
import { allowed, boosters, checkDiet, type Finding } from '../../lib/nutrition'
import { cleared, guardFromBrief, QUESTIONS } from '../../lib/health'
import { savePlanReview } from '../../db/healthCheck'
import { PlanCheckPanel, usePlanReview } from '../../components/PlanCheck'
import { GoalPicker } from '../../components/GoalPicker'
import { KitPicker, useGymKit, useSaveGymKit } from '../../components/KitPicker'
import { ageFrom, dietTargets, makeDiet, swapsFor, type Activity, type DietGoal, type DietProfile, type Eats, type Pace } from '../../lib/diet'
import type { LibExercise } from '../../data/exercises'
import { fmtDay, plusDays, studioToday } from '../../lib/dates'
import { MoveFigure } from '../../components/MoveFigure'
import { Notice } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading, PageHeader, Sheet } from '../../components/ui'
import { useMeasurements } from '../staff/training/progress'

// The coach studio (part 48), phone and computer: my clients with their plans and end dates; for each client a brief
// (assessment, injuries, conditions, blood report, habits) and studios that make a workout or a diet from it, which the
// coach changes freely and sends with an end date. On that date the plan leaves the client's app by itself.

const WD = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
const daysBetween = (a: string, b: string) => Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000)
function planChip(p: PlanState | null, today: string): [string, string] {
  if (!p) return ['No plan', 'chip-muted']
  if (!p.coach) return ['Their own plan', 'chip-info']
  if (!p.ends) return ['No end date', 'chip-green']
  const d = daysBetween(today, p.ends)
  if (d < 0) return ['Ended', 'chip-red']
  if (d <= 3) return [d === 0 ? 'Ends today' : `Ends in ${d} day${d === 1 ? '' : 's'}`, 'chip-amber']
  return [`Until ${fmtDay(p.ends, 'd MMM')}`, 'chip-green']
}
const initials = (n: string) => n.split(/\s+/).map((x) => x[0]).filter(Boolean).slice(0, 2).join('').toUpperCase()

// My clients ---------------------------------------------------------------------------------------------------------------
export function CoachClients() {
  const today = studioToday()
  const q = useQuery({ queryKey: ['coach-clients'], queryFn: coachClients })
  const [search, setSearch] = useState('')
  const [show, setShow] = useState<'all' | 'none' | 'ending'>('all')
  const ending = (c: CoachClient) => [c.workout, c.diet].some((p) => p?.coach && p.ends && daysBetween(today, p.ends) <= 7)
  const rows = (q.data ?? []).filter((c) => (!search || c.name.toLowerCase().includes(search.toLowerCase()))
    && (show === 'all' || (show === 'none' ? !c.workout?.coach || !c.diet?.coach : ending(c))))
  return (
    <>
      <PageHeader title="My clients" sub="Briefs, workouts and diets" />
      <div className="flex flex-col gap-4 px-5 pt-4 pb-10 lg:px-8" data-coach-clients>
        <input className="input" type="search" placeholder="Search clients" value={search} onChange={(e) => setSearch(e.target.value)} aria-label="Search clients" />
        <div className="flex flex-wrap gap-1.5" role="radiogroup" aria-label="Show">
          {([['all', 'All'], ['none', 'Needs a plan'], ['ending', 'Ending this week']] as const).map(([k, l]) => (
            <button key={k} type="button" role="radio" aria-checked={show === k} onClick={() => setShow(k)}
              className={`rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${show === k ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{l}</button>
          ))}
        </div>
        {q.isLoading ? <Loading /> : q.error ? <Notice tone="error">{(q.error as Error).message}</Notice> : !rows.length ? (
          <div className="card px-5 py-8 text-center text-[14px] text-muted">{search || show !== 'all' ? 'No client matches.' : 'Clients you train show here once they have a running plan.'}</div>
        ) : (
          <ul className="m-0 grid list-none gap-3 p-0 md:grid-cols-2 xl:grid-cols-3">
            {rows.map((c) => {
              const [w, wt] = planChip(c.workout, today); const [d, dt] = planChip(c.diet, today)
              return (
                <li key={c.id}>
                  <Link to={`/coach/clients/${c.id}`} className="card flex items-center gap-3 p-4 text-ink no-underline hover:border-gold" data-coach-client={c.name}>
                    <span className="me-avatar shrink-0">{initials(c.name)}</span>
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-[15px] font-semibold">{c.name}</span>
                      <span className="block truncate text-[12px] text-muted">{c.plan ?? 'Plan'}{c.flags ? ` · ${c.flags} health note${c.flags === 1 ? '' : 's'}` : c.brief ? '' : ' · No brief yet'}</span>
                      <span className="mt-1.5 flex flex-wrap gap-1.5">
                        <span className={`chip ${wt}`}>Workout: {w}</span><span className={`chip ${dt}`}>Diet: {d}</span>
                        {c.checked === false && <span className="chip chip-muted" data-no-check>No health check yet</span>}
                        {c.risk === 'high' && <span className="chip chip-red" data-risk="high">Needs a doctor’s OK</span>}
                        {c.risk === 'moderate' && <span className="chip chip-amber" data-risk="moderate">Needs some care</span>}
                      </span>
                    </span>
                    <Icon name="chevronRight" size={18} />
                  </Link>
                </li>
              )
            })}
          </ul>
        )}
      </div>
    </>
  )
}

// One client ----------------------------------------------------------------------------------------------------------------
export function CoachClient() {
  const { id = '' } = useParams()
  const [params, setParams] = useSearchParams()
  const tab = (params.get('tab') ?? 'brief') as 'brief' | 'workout' | 'diet'
  const client = useQuery({ queryKey: ['client', id], queryFn: () => getClient(id) })
  const brief = useQuery({ queryKey: ['client-brief', id], queryFn: () => clientBrief(id) })
  const ms = useMeasurements(id)
  const c = client.data?.member
  if (client.isLoading || brief.isLoading) return <Loading />
  if (!c || !brief.data) return <div className="p-6"><Notice tone="error">Client not found.</Notice></div>
  const sex = c.gender === 'female' ? 'female' : c.gender === 'male' ? 'male' : 'other'
  const rows = ms.data ?? []
  const kg = rows.find((m) => m.weight_kg != null)?.weight_kg ?? null
  const cm = rows.find((m) => m.height_cm != null)?.height_cm ?? null
  const bmi = bmiOf(kg ? Number(kg) : null, cm ? Number(cm) : null)
  const age = ageFrom(c.date_of_birth)
  const conds = allConditions(brief.data, sex)
  return (
    <>
      <PageHeader title={c.full_name} sub={[age ? `${age} years` : null, sex !== 'other' ? sex : null, kg ? `${Number(kg)} kg` : null, cm ? `${Number(cm)} cm` : null,
        bmi ? `BMI ${bmi}, ${bmiBand(bmi).toLowerCase()}` : null].filter(Boolean).join(' · ') || 'Add a measurement for BMI'} />
      <div className="flex flex-col gap-4 px-5 pt-3 pb-10 lg:px-8" data-coach-client-page>
        {(brief.data.injuries.length > 0 || conds.size > 0) && (
          <div className="flex flex-wrap gap-1.5" data-flags>
            {brief.data.injuries.map((i, k) => <span key={k} className="chip chip-amber">{AREAS.find((a) => a.id === i.area)?.label ?? i.area}{i.side ? ` (${i.side})` : ''} · {i.severity}</span>)}
            {[...conds].map((x) => <span key={x} className="chip chip-red">{CONDITIONS.find((y) => y.id === x)?.label ?? x}</span>)}
          </div>
        )}
        <div role="tablist" aria-label="Coaching" className="flex gap-1 rounded-2xl border border-line bg-surface p-1">
          {([['brief', 'Brief'], ['workout', 'Workout'], ['diet', 'Diet']] as const).map(([k, l]) => (
            <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setParams({ tab: k }, { replace: true })} data-coach-tab={k}
              className={`flex-1 rounded-xl px-3 py-2.5 text-[14px] font-semibold ${tab === k ? 'bg-surface-3 text-gold' : 'text-muted'}`}>{l}</button>
          ))}
        </div>
        {tab === 'brief' && <BriefForm memberId={id} sex={sex} brief={brief.data} />}
        {tab === 'workout' && <WorkoutStudio memberId={id} first={c.first_name} brief={brief.data} sex={sex} age={age} />}
        {tab === 'diet' && <DietStudio memberId={id} first={c.first_name} brief={brief.data} sex={sex} age={age} kg={kg ? Number(kg) : null} cm={cm ? Number(cm) : null} />}
      </div>
    </>
  )
}

// The brief -------------------------------------------------------------------------------------------------------------------
function Num({ label, value, onChange, unit, id }: { label: string; value: unknown; onChange: (v: number | null) => void; unit?: string; id: string }) {
  return (
    <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor={id}>{label}
      <span className="flex items-center gap-1.5">
        <input id={id} className="input" inputMode="decimal" value={value == null ? '' : String(value)}
          onChange={(e) => { const v = e.target.value.trim().replace(',', '.'); onChange(v === '' || Number.isNaN(Number(v)) ? null : Number(v)) }} />
        {unit && <span className="shrink-0 text-[12px] font-normal text-muted">{unit}</span>}
      </span>
    </label>
  )
}
function Pick({ label, value, options, onChange, id }: { label: string; value: unknown; options: [string, string][]; onChange: (v: string) => void; id: string }) {
  return (
    <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor={id}>{label}
      <select id={id} className="input" value={value == null ? '' : String(value)} onChange={(e) => onChange(e.target.value)}>
        <option value="">—</option>{options.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
      </select>
    </label>
  )
}

function BriefForm({ memberId, sex, brief }: { memberId: string; sex: 'male' | 'female' | 'other'; brief: Brief }) {
  const toast = useToast()
  const qc = useQueryClient()
  const [b, setB] = useState<Brief>(brief)
  const [reportOn, setReportOn] = useState(() => Object.values(brief.labs).find((l) => l.on)?.on ?? '')
  const a = (k: string, v: string | number | null) => setB((x) => ({ ...x, assessment: { ...x.assessment, [k]: v } }))
  const h = (k: string, v: string | number | null) => setB((x) => ({ ...x, habits: { ...x.habits, [k]: v } }))
  const setInjury = (i: number, patch: Partial<Injury>) => setB((x) => ({ ...x, injuries: x.injuries.map((y, j) => (j === i ? { ...y, ...patch } : y)) }))
  const save = useMutation({
    mutationFn: () => saveBrief(memberId, { ...b, labs: Object.fromEntries(Object.entries(b.labs).filter(([, l]) => l.value != null).map(([k, l]) => [k, { value: l.value, on: reportOn || undefined }])) }),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['client-brief', memberId] }); qc.invalidateQueries({ queryKey: ['coach-clients'] }); toast('Brief saved') },
    onError: (e: Error) => toast(e.message),
  })
  const flags = labFlags(b.labs, sex)
  const { t } = useTranslation()
  const today = studioToday()
  const yes = QUESTIONS.filter((q) => b.answers?.[q.id] === true)
  const isCleared = cleared({ assessment: b.assessment, checked_at: b.checked_at ?? null })
  return (
    <div className="flex flex-col gap-4" data-brief>
      <section className="card flex flex-col gap-2 p-5" data-client-check={b.checked_at ? (b.risk ?? 'low') : 'none'}>
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <h2 className="m-0 text-[17px] font-bold">Their health check</h2>
          {b.checked_at && <span className={`chip ${b.risk === 'high' ? 'chip-red' : b.risk === 'moderate' ? 'chip-amber' : ''}`}>{t(`hc.done.risk.${b.risk ?? 'low'}`)} · {fmtDay(b.checked_at.slice(0, 10), 'd MMM yyyy')}</span>}
        </div>
        {!b.checked_at ? <p className="m-0 text-[13px] text-muted">Not filled yet. The app asks them when they next open it.</p> : <>
          {yes.length > 0 && <p className="m-0 text-[13px]"><b>Said yes to:</b> {yes.map((q) => t(`hc.q.${q.id}`)).join(' · ')}{b.answers?.diabetes_type ? ` (${t(`hc.dt.${b.answers.diabetes_type}`)})` : ''}</p>}
          {(b.medicines ?? []).length > 0 && <p className="m-0 text-[13px]"><b>Medicines:</b> {(b.medicines ?? []).map((m) => t(`hc.med.${m}`)).join(', ')}</p>}
          <p className="m-0 text-[13px]"><b>Allergies:</b> {(b.allergies ?? []).length ? (b.allergies ?? []).join(', ') : 'none'}{(b.dislikes ?? []).length ? <> · <b>Doesn’t eat:</b> {(b.dislikes ?? []).join(', ')}</> : null}{(b.likes ?? []).length ? <> · <b>Loves:</b> {(b.likes ?? []).join(', ')}</> : null}</p>
          {b.food_notes && <p className="m-0 whitespace-pre-line text-[13px]" data-food-notes><b>Food notes:</b> {b.food_notes}</p>}
          {b.risk === 'high' && (
            <label className="flex items-center gap-2 text-[14px] font-semibold" data-cleared>
              <input type="checkbox" className="check" checked={isCleared} onChange={(e) => a('cleared_on', e.target.checked ? today : null)} />
              I’ve seen their doctor’s OK for normal training
            </label>
          )}
          {b.risk === 'high' && !isCleared && <p className="m-0 text-[12px] text-muted">Until then their own plans stay light and your plan check flags anything hard.</p>}
        </>}
      </section>
      <section className="card flex flex-col gap-3 p-5">
        <h2 className="m-0 text-[17px] font-bold">Assessment</h2>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
          <Pick id="br-level" label="Level" value={b.assessment.level} onChange={(v) => a('level', v || null)} options={[['Beginner', 'Beginner'], ['Intermediate', 'Intermediate'], ['Advanced', 'Advanced']]} />
          <Num id="br-exp" label="Training before" unit="months" value={b.assessment.experience} onChange={(v) => a('experience', v)} />
          <Num id="br-push" label="Push-ups" unit="reps" value={b.assessment.pushups} onChange={(v) => a('pushups', v)} />
          <Num id="br-plank" label="Plank" unit="sec" value={b.assessment.plank_secs} onChange={(v) => a('plank_secs', v)} />
          <Pick id="br-squat" label="Squat" value={b.assessment.squat} onChange={(v) => a('squat', v || null)} options={[['good', 'Good'], ['needs_work', 'Needs work'], ['painful', 'Painful']]} />
          <Pick id="br-flex" label="Flexibility" value={b.assessment.flexibility} onChange={(v) => a('flexibility', v || null)} options={[['good', 'Good'], ['average', 'Average'], ['tight', 'Tight']]} />
          <Num id="br-hr" label="Resting heart rate" unit="bpm" value={b.assessment.resting_hr} onChange={(v) => a('resting_hr', v)} />
          <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="br-bp">Blood pressure
            <input id="br-bp" className="input" value={String(b.assessment.bp ?? '')} placeholder="120/80" onChange={(e) => a('bp', e.target.value || null)} /></label>
        </div>
        <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="br-goal">Their goal, in their words
          <input id="br-goal" className="input" value={String(b.assessment.goal ?? '')} onChange={(e) => a('goal', e.target.value || null)} placeholder="Lose 8 kg before March, run 5 km" /></label>
      </section>

      <section className="card flex flex-col gap-3 p-5" data-injuries>
        <div className="flex items-center justify-between gap-2"><h2 className="m-0 text-[17px] font-bold">Injuries</h2>
          <button type="button" className="btn btn-sm" onClick={() => setB((x) => ({ ...x, injuries: [...x.injuries, { area: 'knee', severity: 'mild' as Severity }] }))} data-add-injury><Icon name="plus" size={15} />Add injury</button></div>
        {!b.injuries.length && <p className="m-0 text-[13px] text-muted">No injuries. Add any pain or injury; the workout studio leaves out what could aggravate it.</p>}
        {b.injuries.map((i, k) => (
          <div key={k} className="grid grid-cols-2 items-end gap-2 rounded-xl border border-line p-3 md:grid-cols-[1fr_1fr_1fr_2fr_auto]" data-injury={k}>
            <Pick id={`inj-a${k}`} label="Where" value={i.area} onChange={(v) => setInjury(k, { area: v || 'knee' })} options={AREAS.map((x) => [x.id, x.label])} />
            <Pick id={`inj-s${k}`} label="Side" value={i.side} onChange={(v) => setInjury(k, { side: v || undefined })} options={[['left', 'Left'], ['right', 'Right'], ['both', 'Both']]} />
            <Pick id={`inj-v${k}`} label="How bad" value={i.severity} onChange={(v) => setInjury(k, { severity: (v || 'mild') as Severity })} options={[['mild', 'Mild'], ['moderate', 'Moderate'], ['severe', 'Severe']]} />
            <label className="col-span-2 flex flex-col gap-1 text-[13px] font-semibold md:col-span-1" htmlFor={`inj-n${k}`}>Notes
              <input id={`inj-n${k}`} className="input" value={i.notes ?? ''} onChange={(e) => setInjury(k, { notes: e.target.value })} placeholder="ACL repair 2024, pain on stairs" /></label>
            <button type="button" className="icon-btn" aria-label="Remove injury" onClick={() => setB((x) => ({ ...x, injuries: x.injuries.filter((_, j) => j !== k) }))}><Icon name="trash" size={16} /></button>
          </div>
        ))}
      </section>

      <section className="card flex flex-col gap-3 p-5" data-conditions>
        <h2 className="m-0 text-[17px] font-bold">Health conditions</h2>
        <div className="flex flex-wrap gap-1.5">
          {CONDITIONS.map((x) => {
            const on = b.conditions.includes(x.id)
            return <button key={x.id} type="button" aria-pressed={on} onClick={() => setB((y) => ({ ...y, conditions: on ? y.conditions.filter((z) => z !== x.id) : [...y.conditions, x.id] }))}
              className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${on ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`} data-condition={x.id}>{x.label}</button>
          })}
        </div>
      </section>

      <section className="card flex flex-col gap-3 p-5" data-labs>
        <div className="flex flex-wrap items-end justify-between gap-2"><h2 className="m-0 text-[17px] font-bold">Blood report</h2>
          <label className="flex items-center gap-2 text-[13px] font-semibold" htmlFor="br-on">Report date<input id="br-on" type="date" className="input h-10 w-auto" value={reportOn} onChange={(e) => setReportOn(e.target.value)} /></label></div>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
          {MARKERS.map((m) => <Num key={m.id} id={`lab-${m.id}`} label={m.label} unit={m.unit} value={b.labs[m.id]?.value} onChange={(v) => setB((x) => ({ ...x, labs: { ...x.labs, [m.id]: { value: v } } }))} />)}
        </div>
        {flags.length > 0 && (
          <ul className="m-0 flex list-none flex-wrap gap-1.5 p-0" data-lab-flags>
            {flags.map((f) => <li key={f.id} className={`chip ${f.state === 'low' ? 'chip-amber' : 'chip-red'}`}>{f.label} {f.value} {f.unit}: {f.text}</li>)}
          </ul>
        )}
        <p className="m-0 text-[12px] text-muted">Ranges are the usual adult ones, to guide the plan; the doctor reads the report.</p>
      </section>

      <section className="card flex flex-col gap-3 p-5">
        <h2 className="m-0 text-[17px] font-bold">Habits</h2>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
          <Num id="hb-sleep" label="Sleep" unit="hours" value={b.habits.sleep} onChange={(v) => h('sleep', v)} />
          <Num id="hb-water" label="Water" unit="litres" value={b.habits.water} onChange={(v) => h('water', v)} />
          <Pick id="hb-eats" label="Eats" value={b.habits.eats} onChange={(v) => h('eats', v || null)} options={[['anything', 'Everything'], ['nonveg', 'Non-veg'], ['egg', 'Eggetarian'], ['veg', 'Vegetarian'], ['vegan', 'Vegan'], ['jain', 'Jain']]} />
          <Num id="hb-meals" label="Meals a day" value={b.habits.meals} onChange={(v) => h('meals', v)} />
          <Pick id="hb-act" label="Activity at work" value={b.habits.activity} onChange={(v) => h('activity', v || null)} options={[['sedentary', 'Sits most of the day'], ['light', 'Light'], ['moderate', 'On their feet'], ['active', 'Physical work']]} />
          <Pick id="hb-alc" label="Alcohol" value={b.habits.alcohol} onChange={(v) => h('alcohol', v || null)} options={[['none', 'None'], ['occasional', 'Occasionally'], ['weekly', 'Weekly'], ['daily', 'Daily']]} />
          <Pick id="hb-smoke" label="Smoking" value={b.habits.smoking} onChange={(v) => h('smoking', v || null)} options={[['no', 'No'], ['yes', 'Yes']]} />
          <Pick id="hb-out" label="Eats out" value={b.habits.eating_out} onChange={(v) => h('eating_out', v || null)} options={[['rarely', 'Rarely'], ['weekly', 'Weekly'], ['often', 'Most days']]} />
        </div>
        <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="br-notes">Coach's notes
          <textarea id="br-notes" className="input" rows={3} value={b.notes ?? ''} onChange={(e) => setB((x) => ({ ...x, notes: e.target.value }))} placeholder="Works night shifts; trains best at 11 AM" /></label>
      </section>
      <button type="button" className="btn-gold self-start px-8" disabled={save.isPending} onClick={() => save.mutate()} data-save-brief>{save.isPending ? 'Saving…' : 'Save brief'}</button>
    </div>
  )
}

// Workout studio ----------------------------------------------------------------------------------------------------------------
const HEAVY = new Set<GoalCode>(['strength', 'powerlifting', 'olympic', 'gain'])
function ExercisePick({ lib, part, brief, conds, onPick, onClose }: { lib: LibExercise[]; part: string | null; brief: Brief; conds: Set<string>; onPick: (e: LibExercise) => void; onClose: () => void }) {
  const [q, setQ] = useState(''); const [p, setP] = useState(part ?? ''); const [all, setAll] = useState(false)
  const parts = useMemo(() => [...new Set(lib.map((e) => e.part))].sort(), [lib])
  const list = lib.filter((e) => (!p || e.part === p) && (!q || e.name.toLowerCase().includes(q.toLowerCase())) && (all || !unsafe(e, brief.injuries, conds))).slice(0, 80)
  return (
    <div className="flex flex-col gap-3" data-coach-picker>
      <input className="input" type="search" placeholder="Search exercises" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search exercises" />
      <div className="flex gap-1.5 overflow-x-auto pb-1">{['', ...parts].map((x) => (
        <button key={x || 'all'} type="button" aria-pressed={p === x} onClick={() => setP(x)} className={`shrink-0 rounded-full border px-3 py-1 text-[12px] font-semibold ${p === x ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{x || 'All'}</button>))}</div>
      <label className="flex items-center gap-2 text-[13px]"><input type="checkbox" className="check" checked={all} onChange={(e) => setAll(e.target.checked)} />Show exercises left out for their injuries or conditions</label>
      <ul className="m-0 flex max-h-[55vh] list-none flex-col overflow-y-auto p-0">
        {list.map((e) => {
          const why = unsafe(e, brief.injuries, conds)
          return (
            <li key={e.id}><button type="button" className="flex w-full items-center gap-3 border-b border-line-soft px-1 py-2 text-left" onClick={() => onPick(e)}>
              <span className="w-12 shrink-0"><MoveFigure anim={e.anim} primary={e.primary} secondary={e.secondary} at={0.5} crop label={e.name} /></span>
              <span className="min-w-0 flex-1"><span className="block text-[14px] font-semibold">{e.name}</span>
                <span className="text-[12px] text-muted">{e.part} · {e.equip.length ? e.equip.join(', ') : 'no equipment'}{why ? ` · careful: ${why}` : ''}</span></span>
              <Icon name="plus" size={18} />
            </button></li>
          )
        })}
      </ul>
      <button type="button" className="btn self-start" onClick={onClose}>Close</button>
    </div>
  )
}

function WorkoutStudio({ memberId, first, brief, sex, age }: { memberId: string; first: string; brief: Brief; sex: 'male' | 'female' | 'other'; age: number | null }) {
  const toast = useToast()
  const qc = useQueryClient()
  const lib = useLibrary()
  const today = studioToday()
  const conds = useMemo(() => allConditions(brief, sex), [brief, sex])
  const care = useMemo(() => workoutCare(conds, brief.injuries), [conds, brief.injuries])
  const lvl0 = (['Beginner', 'Intermediate', 'Advanced'].includes(String(brief.assessment.level)) ? brief.assessment.level : 'Beginner') as LevelCode
  const [goal, setGoal] = useState<GoalCode>('fat')
  const [level, setLevel] = useState<LevelCode>(lvl0)
  const [days, setDays] = useState(3)
  const [weekdays, setWeekdays] = useState<number[]>(spreadDays(3))
  const me = useMe()
  const { t } = useTranslation()
  const gymKit = useGymKit()
  const [kit, setKit] = useState<KitId[] | null>(null)
  const kitNow = kit ?? gymKit ?? KIT_PRESETS.gym
  const saveGym = useSaveGymKit(me.studioId, () => toast('Saved. Every workout maker now uses the gym’s equipment.'))
  const [start, setStart] = useState(today)
  const [weeks, setWeeks] = useState(4)
  const [ends, setEnds] = useState(plusDays(today, 27))
  const [items, setItems] = useState<CoachItem[] | null>(null)
  const [name, setName] = useState('')
  const [note, setNote] = useState('')
  const [instructions, setInstructions] = useState(care.notes.join('\n'))
  const [picking, setPicking] = useState<{ day: number; swap: number | null; part: string | null } | null>(null)
  const plans = useQuery({ queryKey: ['member-plans', memberId], queryFn: () => memberPlans(memberId) })
  const current = plans.data?.workouts.find((w) => w.active)
  const excluded = useMemo(() => {
    const m = new Map<string, string[]>()
    for (const e of lib.data ?? []) { const why = unsafe(e, brief.injuries, conds); if (why) m.set(why, [...(m.get(why) ?? []), e.name]) }
    return [...m.entries()]
  }, [lib.data, brief.injuries, conds])
  const toItem = (e: LibExercise, day: number, base?: Partial<CoachItem>): CoachItem => {
    const reps = base?.reps ?? e.dose.reps ?? null
    return {
      day, exercise_name: e.name, library_key: e.id, body_part: e.part, exercise_type: base?.exercise_type ?? null,
      sets: base?.sets ?? 3, reps: reps != null && care.minReps ? Math.max(reps, care.minReps) : reps, time: base?.time ?? (reps == null ? e.dose.secs ?? 30 : null),
      time_unit: base?.time_unit ?? 'secs', weight_kg: null, rest_secs: Math.max(base?.rest_secs ?? 60, care.minRest ?? 0),
      rpe: care.maxRpe ?? (HEAVY.has(goal) ? 8 : 7), tempo: null, notes: null, block: base?.block ?? null,
    }
  }
  const generate = () => {
    if (!lib.data) return
    const safe = lib.data.filter((e) => !unsafe(e, brief.injuries, conds))
    const week = makeWeek(safe, goal, level, days, kitTags(kitNow))
    setItems(week.map((p) => {
      const warmUp = p.block === 'Warm-up' || p.block === 'Cool-down'
      const it: CoachItem = { day: p.day, exercise_name: p.exercise_name, library_key: p.library_key ?? null, body_part: p.body_part ?? null, exercise_type: p.exercise_type ?? null,
        sets: p.sets ?? null, reps: p.reps ?? null, time: p.time != null ? Number(p.time) : null, time_unit: (p.time_unit ?? 'secs') as CoachItem['time_unit'],
        weight_kg: null, rest_secs: p.rest_secs ?? null, rpe: null, tempo: null, notes: p.notes ?? null, block: p.block ?? null }
      if (warmUp) return it
      // The client's care: more reps and rest and a lower effort ceiling for their conditions (never shorter rests in a circuit).
      const reps = it.reps != null && care.minReps ? Math.max(it.reps, care.minReps) : it.reps
      const rest = it.rest_secs ? Math.max(it.rest_secs, care.minRest ?? 0) : it.rest_secs
      return { ...it, reps, rest_secs: rest, rpe: care.maxRpe ?? (it.time_unit === 'mins' ? 6 : HEAVY.has(goal) ? 8 : 7) }
    }))
    setName(`${t(`own.goal.${goal}`)} for ${first}`)
  }
  const setItem = (i: number, patch: Partial<CoachItem>) => setItems((x) => x!.map((y, j) => (j === i ? { ...y, ...patch } : y)))
  const move = (i: number, d: -1 | 1) => setItems((x) => { const a = [...x!]; const j = i + d; if (j < 0 || j >= a.length || a[j].day !== a[i].day) return a; [a[i], a[j]] = [a[j], a[i]]; return a })
  // The plan check (part 51): the workout against the client's brief and good programming, before it goes.
  const check = usePlanReview()
  const findings = useMemo(() => (items && lib.data ? checkWorkout(items.filter((i) => i.day <= days), {
    lib: lib.data, injuries: brief.injuries, conditions: conds, level, goal: GOAL_NAME[goal], age, risk: brief.risk ?? null,
    cleared: cleared({ assessment: brief.assessment, checked_at: brief.checked_at ?? null }),
  }) : []), [items, days, lib.data, brief, conds, level, goal, age])
  const fixCheck = (f: Finding) => {
    const i = f.rows?.[0]
    if (i == null || !items?.[i]) return
    const it = items[i]
    if (f.id.startsWith('unsafe:') || f.id.startsWith('level:')) {
      const tags = kitTags(kitNow)
      const used = new Set(items.filter((x) => x.day === it.day).map((x) => x.library_key))
      const alt = (lib.data ?? []).find((e) => e.part === it.body_part && !unsafe(e, brief.injuries, conds) && canDo(e, tags) && !used.has(e.id) && e.type !== 'stretch'
        && (!f.id.startsWith('level:') || (e.level !== 'advanced' && e.anim.m !== 'olympic')))
      setItems((x) => (alt ? x!.map((y, j) => (j === i ? { ...toItem(alt, y.day, { sets: y.sets, rest_secs: y.rest_secs, block: y.block }), notes: y.notes } : y)) : x!.filter((_, j) => j !== i)))
    } else if (f.id.startsWith('rpe:')) setItem(i, { rpe: care.maxRpe })
    else if (f.id.startsWith('rpe9:')) setItem(i, { rpe: 8 })
    else if (f.id.startsWith('reps:')) setItem(i, { reps: care.minReps })
    else if (f.id.startsWith('rest:')) setItem(i, { rest_secs: care.minRest })
    else if (f.id.startsWith('heavy60:')) setItem(i, { reps: 8 })
  }
  const ready = answeredAll(findings, check.answers)
  const send = useMutation({
    mutationFn: async () => {
      const planId = await sendWorkout(memberId, { name: name.trim() || `Workout for ${first}`, goal: GOAL_NAME[goal], level, weekdays, start, ends, note, instructions,
        items: items!.filter((i) => i.day <= days) })
      const review = check.review(findings)
      if (review.length) await savePlanReview(planId, 'workout', review).catch(() => toast('Sent. The plan check answers couldn’t be saved; the database needs part 51.'))
      return planId
    },
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['member-plans', memberId] }); qc.invalidateQueries({ queryKey: ['coach-clients'] }); toast(`Workout sent to ${first}`); setItems(null); check.reset() },
    onError: (e: Error) => toast(e.message),
  })
  const end = useMutation({
    mutationFn: () => endMemberPlan('workout', memberId),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['member-plans', memberId] }); qc.invalidateQueries({ queryKey: ['coach-clients'] }); toast('Workout ended') },
  })
  const toggleDay = (d: number) => setWeekdays((w) => (w.includes(d) ? w.filter((x) => x !== d) : [...w, d].sort()))
  return (
    <div className="flex flex-col gap-4" data-workout-studio>
      {current && (
        <div className="card flex flex-wrap items-center justify-between gap-2 p-4 text-[14px]">
          <span data-current-workout>{first} is following a workout plan{current.expires_on ? ` until ${fmtDay(current.expires_on, 'd MMM yyyy')}` : ''}. Sending a new one replaces it.</span>
          <button type="button" className="btn btn-sm" disabled={end.isPending} onClick={() => { if (window.confirm(`End ${first}'s workout now?`)) end.mutate() }}>End it now</button>
        </div>
      )}
      <section className="card flex flex-col gap-3 p-5">
        <h2 className="m-0 text-[17px] font-bold">Make the workout</h2>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">

          <Pick id="ws-level" label="Level" value={level} onChange={(v) => setLevel((v || 'Beginner') as LevelCode)} options={[['Beginner', 'Beginner'], ['Intermediate', 'Intermediate'], ['Advanced', 'Advanced']]} />
          <Pick id="ws-days" label="Days a week" value={days} onChange={(v) => { const n = Number(v) || 3; setDays(n); setWeekdays(spreadDays(n)) }} options={[2, 3, 4, 5, 6].map((n) => [String(n), String(n)])} />
        </div>
        <GoalPicker value={goal} onChange={setGoal} label="Goal or training style" />
        <div className="flex flex-col gap-1.5"><span className="text-[13px] font-semibold">Equipment {first} will have</span>
          <KitPicker value={kitNow} gymKit={gymKit} onChange={setKit} onSaveGym={(k) => saveGym.mutate(k)} /></div>
        <fieldset className="m-0 border-0 p-0"><legend className="mb-1.5 text-[13px] font-semibold">Training days</legend>
          <div className="flex flex-wrap gap-1.5">{WD.map((w, i) => (
            <button key={w} type="button" aria-pressed={weekdays.includes(i + 1)} onClick={() => toggleDay(i + 1)}
              className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${weekdays.includes(i + 1) ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{w}</button>))}</div></fieldset>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-3">
          <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ws-start">Starts<input id="ws-start" type="date" className="input" value={start} min={today} onChange={(e) => { setStart(e.target.value); setEnds(plusDays(e.target.value, weeks * 7 - 1)) }} /></label>
          <Pick id="ws-weeks" label="Runs for" value={weeks} onChange={(v) => { const n = Number(v) || 4; setWeeks(n); setEnds(plusDays(start, n * 7 - 1)) }} options={[1, 2, 3, 4, 6, 8, 12].map((n) => [String(n), `${n} week${n === 1 ? '' : 's'}`])} />
          <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ws-ends">Ends (leaves their app after this day)<input id="ws-ends" type="date" className="input" value={ends} min={start} onChange={(e) => setEnds(e.target.value)} data-ends /></label>
        </div>
        {excluded.length > 0 && (
          <details className="rounded-xl border border-line p-3 text-[13px]" data-left-out><summary className="cursor-pointer font-semibold">Left out for {first}'s injuries and conditions ({excluded.reduce((s, [, l]) => s + l.length, 0)} exercises)</summary>
            <ul className="m-0 mt-2 flex list-none flex-col gap-1 p-0">{excluded.map(([why, l]) => <li key={why}><b>{why}:</b> <span className="text-muted">{l.slice(0, 8).join(', ')}{l.length > 8 ? ` and ${l.length - 8} more` : ''}</span></li>)}</ul></details>
        )}
        {care.notes.length > 0 && <Notice tone="warn"><ul className="m-0 flex list-none flex-col gap-1 p-0">{care.notes.map((n) => <li key={n}>{n}</li>)}</ul></Notice>}
        <button type="button" className="btn-gold self-start px-6" disabled={!lib.data} onClick={generate} data-generate-workout><Icon name="sparkle" size={16} />{items ? 'Make it again' : 'Make the workout'}</button>
      </section>

      {items && (
        <>
          {Array.from({ length: days }, (_, d) => d + 1).map((day) => (
            <section key={day} className="card flex flex-col gap-2 p-4" data-day={day}>
              <div className="flex items-center justify-between gap-2">
                <h3 className="m-0 text-[16px] font-bold">Day {day}{weekdays[day - 1] ? ` · ${WD[weekdays[day - 1] - 1]}` : ''}</h3>
                <button type="button" className="btn btn-sm" onClick={() => setPicking({ day, swap: null, part: null })}><Icon name="plus" size={15} />Add</button>
              </div>
              {items.map((it, i) => it.day !== day ? null : (<Fragment key={i}>
                {it.block && (items.slice(0, i).filter((x) => x.day === day).pop()?.block ?? null) !== it.block && <h4 className="m-0 pt-1 text-[14px] font-bold text-gold" data-block>{it.block}</h4>}
                <div className="flex flex-col gap-2 rounded-xl border border-line p-3" data-item={it.exercise_name}>
                  <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
                    {(() => { const e = lib.data?.find((x) => x.id === it.library_key); return e ? <span className="w-12 shrink-0"><MoveFigure anim={e.anim} primary={e.primary} secondary={e.secondary} crop label={e.name} /></span> : null })()}
                    <span className="min-w-[50%] flex-1"><span className="block font-semibold">{it.exercise_name}</span><span className="text-[12px] text-muted">{it.body_part}</span></span>
                    <span className="ms-auto flex gap-1">
                    <button type="button" className="icon-btn" aria-label={`Move ${it.exercise_name} up`} onClick={() => move(i, -1)}>↑</button>
                    <button type="button" className="icon-btn" aria-label={`Move ${it.exercise_name} down`} onClick={() => move(i, 1)}>↓</button>
                    <button type="button" className="icon-btn" aria-label={`Swap ${it.exercise_name}`} onClick={() => setPicking({ day, swap: i, part: it.body_part })}><Icon name="shuffle" size={15} /></button>
                    <button type="button" className="icon-btn" aria-label={`Remove ${it.exercise_name}`} onClick={() => setItems((x) => x!.filter((_, j) => j !== i))}><Icon name="trash" size={15} /></button>
                    </span>
                  </div>
                  <div className="grid grid-cols-3 gap-2 sm:grid-cols-6">
                    <Num id={`s${i}`} label="Sets" value={it.sets} onChange={(v) => setItem(i, { sets: v })} />
                    {it.time != null && it.reps == null
                      ? <Num id={`t${i}`} label={it.time_unit === 'mins' ? 'Minutes' : 'Seconds'} value={it.time} onChange={(v) => setItem(i, { time: v })} />
                      : <Num id={`r${i}`} label="Reps" value={it.reps} onChange={(v) => setItem(i, { reps: v })} />}
                    <Num id={`k${i}`} label="kg" value={it.weight_kg} onChange={(v) => setItem(i, { weight_kg: v })} />
                    <Num id={`rs${i}`} label="Rest (s)" value={it.rest_secs} onChange={(v) => setItem(i, { rest_secs: v })} />
                    <Num id={`e${i}`} label="Effort /10" value={it.rpe} onChange={(v) => setItem(i, { rpe: v == null ? null : Math.min(10, Math.max(1, Math.round(v))) })} />
                    <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor={`tp${i}`}>Tempo<input id={`tp${i}`} className="input" value={it.tempo ?? ''} maxLength={12} placeholder="3-1-1-0" onChange={(e) => setItem(i, { tempo: e.target.value || null })} /></label>
                  </div>
                  <div className="grid gap-2 sm:grid-cols-[1fr_2fr]">
                    <input className="input" value={it.block ?? ''} maxLength={80} placeholder="Part (e.g. Strength)" aria-label={`Part of the session for ${it.exercise_name}`} onChange={(e) => setItem(i, { block: e.target.value || null })} />
                    <input className="input" value={it.notes ?? ''} maxLength={300} placeholder="Your cue for this exercise (optional)" aria-label={`Cue for ${it.exercise_name}`} onChange={(e) => setItem(i, { notes: e.target.value || null })} />
                  </div>
                </div>
              </Fragment>
              ))}
            </section>
          ))}
          <section className="card flex flex-col gap-3 p-5">
            <h2 className="m-0 text-[17px] font-bold">Send to {first}</h2>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ws-name">Plan name<input id="ws-name" className="input" value={name} maxLength={80} onChange={(e) => setName(e.target.value)} /></label>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ws-note">Your note to {first}<textarea id="ws-note" className="input" rows={2} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} placeholder="Four weeks to build your base. Keep the knee pain-free, and tell me if anything hurts." /></label>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ws-instr">Instructions (shown with the plan)<textarea id="ws-instr" className="input" rows={3} maxLength={2000} value={instructions} onChange={(e) => setInstructions(e.target.value)} /></label>
            <p className="m-0 text-[13px] text-muted">{first} follows it from {fmtDay(start, 'EEE d MMM')} to {fmtDay(ends, 'EEE d MMM yyyy')}, on {weekdays.map((d) => WD[d - 1]).join(', ')}. After that it leaves their app by itself.</p>
            <PlanCheckPanel findings={findings} answers={check.answers} setAnswers={check.setAnswers} seen={check.seen} onFix={fixCheck} who={first} />
            <button type="button" className="btn-gold self-start px-8" disabled={send.isPending || !weekdays.length || !ready} onClick={() => send.mutate()} data-send-workout>{send.isPending ? 'Sending…' : `Send to ${first}`}</button>
            {!ready && <p className="m-0 text-[12px] text-muted" data-send-blocked>Answer the plan check first: fix each point, or keep it and say why.</p>}
          </section>
        </>
      )}
      <Sheet wide open={!!picking} onClose={() => setPicking(null)} title={picking?.swap != null ? 'Swap exercise' : 'Add an exercise'}>
        {picking && lib.data && <ExercisePick lib={lib.data} part={picking.part} brief={brief} conds={conds} onClose={() => setPicking(null)} onPick={(e) => {
          setItems((x) => {
            const a = [...(x ?? [])]
            if (picking.swap != null) a[picking.swap] = { ...toItem(e, picking.day, { sets: a[picking.swap].sets, rest_secs: a[picking.swap].rest_secs, block: a[picking.swap].block }), notes: a[picking.swap].notes }
            else { const last = a.map((y) => y.day).lastIndexOf(picking.day); a.splice(last + 1 || a.length, 0, toItem(e, picking.day, { block: last >= 0 ? a[last].block : null })) }
            return a
          })
          setPicking(null)
        }} />}
      </Sheet>
    </div>
  )
}

// Diet studio -----------------------------------------------------------------------------------------------------------------
type Row = CoachFood & { role?: string }
function DietStudio({ memberId, first, brief, sex, age, kg, cm }: { memberId: string; first: string; brief: Brief; sex: 'male' | 'female' | 'other'; age: number | null; kg: number | null; cm: number | null }) {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const today = studioToday()
  const foods = useQuery({ queryKey: ['foods-pick', me.studioId], queryFn: () => pickFoods(me.studioId), staleTime: 10 * 60_000 })
  const care = useMemo(() => dietCare(brief, sex, kg ?? 70), [brief, sex, kg])
  // The food rules from the brief and the client's health check: conditions, blood report, medicines, allergies, likes.
  const guard = useMemo(() => guardFromBrief(brief, sex, { weightKg: kg, age, special: care.conditions.has('pregnancy') ? 'pregnant' : 'none' }), [brief, sex, kg, age, care.conditions])
  const [p, setP] = useState<DietProfile>(() => ({
    age: age ?? 30, sex: sex === 'female' ? 'female' : 'male', heightCm: cm ?? 165, weightKg: kg ?? 70, activity: (['sedentary', 'light', 'moderate', 'active'].includes(String(brief.habits.activity)) ? brief.habits.activity : 'light') as Activity,
    goal: 'lose', pace: 'steady', eats: (brief.habits.eats as Eats) || 'anything', style: care.style ?? 'balanced', avoid: care.avoid as DietProfile['avoid'], cuisines: ['south', 'north'],
    meals: Math.min(6, Math.max(3, Number(brief.habits.meals) || 4)), fasting: false, special: care.conditions.has('pregnancy') ? 'pregnant' : 'none',
  }))
  const t0 = useMemo(() => dietTargets(p), [p])
  const [kcal, setKcal] = useState<number | null>(null)
  const [protein, setProtein] = useState<number | null>(null)
  const targets = useMemo(() => {
    const cal = kcal ?? t0.calories
    const pr = Math.min(protein ?? t0.protein, care.proteinCap ?? 9999)
    const fats = Math.round((cal * 0.28) / 9)
    return { ...t0, calories: cal, protein: pr, fats, carbs: Math.max(0, Math.round((cal - pr * 4 - fats * 9) / 4)) }
  }, [t0, kcal, protein, care.proteinCap])
  const [same, setSame] = useState(false)
  const [rows, setRows] = useState<Row[] | null>(null)
  const [day, setDay] = useState(1)
  const [start, setStart] = useState(today)
  const [ends, setEnds] = useState(plusDays(today, 27))
  const [note, setNote] = useState('')
  const [instructions, setInstructions] = useState(care.notes.join('\n'))
  const [swap, setSwap] = useState<number | null>(null)
  const pool = useMemo(() => (foods.data ?? []).filter((f) => !foodOut(f, care.conditions) && allowed(f, guard)), [foods.data, care.conditions, guard])
  const careLine = [care.style ? 'low glycaemic foods only' : null, care.avoid.length ? `no ${care.avoid.join(' or ')}` : null,
    brief.allergies?.length ? `never ${brief.allergies.join(', ')} (allergy)` : null, brief.dislikes?.length ? `not ${brief.dislikes.join(', ')} (doesn’t eat)` : null,
    care.proteinCap ? `protein kept to ${care.proteinCap} g a day` : null, ...foodOutRules(care.conditions)].filter(Boolean) as string[]
  const generate = () => { setRows(makeDiet(pool, { profile: p, targets, days: same ? [0] : [1, 2, 3, 4, 5, 6, 7], seed: Date.now(), guard, personal: true }).map((r) => ({ ...r }))); check.reset() }
  // The plan check (part 51).
  const check = usePlanReview()
  const findings = useMemo(() => (rows ? checkDiet(rows, guard, foods.data ?? [], targets) : []), [rows, guard, foods.data, targets])
  const fixCheck = (f: Finding) => {
    if (!rows) return
    if (f.fix === 'boost') {
      const d = same ? 0 : day
      const have = new Set(rows.filter((r) => r.weekday === d).map((r) => r.food_id))
      const b = boosters(foods.data ?? [], guard, (x) => pool.includes(x)).find((x) => !have.has(x.id))
      if (!b) { toast('No protein food fits their rules to add; change a meal yourself.'); return }
      const snack = rows.find((r) => r.weekday === d && /snack|mid/i.test(r.meal)) ?? rows.find((r) => r.weekday === d)
      const k = 1
      setRows((x) => [...x!, { weekday: d, meal: snack?.meal ?? 'Evening Snack', meal_time: snack?.meal_time ?? null, food_id: b.id, item_name: b.name, quantity: Number(b.quantity) * k, unit: b.unit,
        calories: Number(b.calories) * k, protein: Number(b.protein) * k, carbs: Number(b.carbs) * k, fats: Number(b.fats) * k, fibre: Number(b.fibre) * k }])
      return
    }
    const at = new Set(f.rows ?? [])
    if (f.fix === 'remove') setRows((x) => x!.filter((_, i) => !at.has(i)))
    if (f.fix === 'swap') setRows((x) => x!.flatMap((r, i) => {
      if (!at.has(i)) return [r]
      const alt = swapsFor(pool, { food_id: r.food_id, calories: r.calories, meal: r.meal }, p, undefined, guard)[0]
      return alt ? [{ ...alt.row, weekday: r.weekday, meal: r.meal, meal_time: r.meal_time }] : []
    }))
  }
  const ready = answeredAll(findings, check.answers)
  const shown = (rows ?? []).map((r, i) => ({ r, i })).filter(({ r }) => same || r.weekday === day)
  const meals = [...new Set(shown.map(({ r }) => r.meal))]
  const sum = shown.reduce((a, { r }) => ({ k: a.k + r.calories, p: a.p + r.protein, c: a.c + r.carbs, f: a.f + r.fats }), { k: 0, p: 0, c: 0, f: 0 })
  const qty = (i: number, q: number | null) => setRows((x) => x!.map((r, j) => {
    if (j !== i || !q || !r.quantity) return r
    const k = q / r.quantity
    return { ...r, quantity: q, calories: Math.round(r.calories * k), protein: Math.round(r.protein * k * 10) / 10, carbs: Math.round(r.carbs * k * 10) / 10, fats: Math.round(r.fats * k * 10) / 10, fibre: Math.round(r.fibre * k * 10) / 10 }
  }))
  const send = useMutation({
    mutationFn: async () => {
      const planId = await sendDiet(memberId, { name: `${p.goal === 'lose' ? 'Fat loss' : p.goal === 'muscle' ? 'Muscle' : p.goal === 'gain' ? 'Weight gain' : 'Balanced'} diet for ${first}`,
        goal: p.goal === 'lose' ? 'Fat Loss' : p.goal === 'muscle' || p.goal === 'gain' ? 'Muscle Gain' : 'General Fitness', calories: targets.calories,
        macros: { protein: targets.protein, carbs: targets.carbs, fats: targets.fats, fibre: targets.fibre, water_ml: targets.waterMl }, start, ends, note, instructions,
        items: rows!.map(({ role: _r, ...r }) => r) })
      const review = check.review(findings)
      if (review.length) await savePlanReview(planId, 'diet', review).catch(() => toast('Sent. The plan check answers couldn’t be saved; the database needs part 51.'))
      return planId
    },
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['member-plans', memberId] }); qc.invalidateQueries({ queryKey: ['coach-clients'] }); toast(`Diet sent to ${first}`); setRows(null); check.reset() },
    onError: (e: Error) => toast(e.message),
  })
  const set = <K extends keyof DietProfile>(k: K, v: DietProfile[K]) => setP((x) => ({ ...x, [k]: v }))
  const plans = useQuery({ queryKey: ['member-plans', memberId], queryFn: () => memberPlans(memberId) })
  const current = plans.data?.diets.find((w) => w.active)
  const end = useMutation({
    mutationFn: () => endMemberPlan('diet', memberId),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['member-plans', memberId] }); qc.invalidateQueries({ queryKey: ['coach-clients'] }); toast('Diet ended') },
  })
  return (
    <div className="flex flex-col gap-4" data-diet-studio>
      {current && (
        <div className="card flex flex-wrap items-center justify-between gap-2 p-4 text-[14px]">
          <span data-current-diet>{first} is following a diet{current.expires_on ? ` until ${fmtDay(current.expires_on, 'd MMM yyyy')}` : ''}. Sending a new one replaces it.</span>
          <button type="button" className="btn btn-sm" disabled={end.isPending} onClick={() => { if (window.confirm(`End ${first}'s diet now?`)) end.mutate() }}>End it now</button>
        </div>
      )}
      <section className="card flex flex-col gap-3 p-5">
        <h2 className="m-0 text-[17px] font-bold">Targets</h2>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
          <Num id="ds-age" label="Age" value={p.age} onChange={(v) => v && set('age', v)} />
          <Num id="ds-h" label="Height" unit="cm" value={p.heightCm} onChange={(v) => v && set('heightCm', v)} />
          <Num id="ds-w" label="Weight" unit="kg" value={p.weightKg} onChange={(v) => v && set('weightKg', v)} />
          <Pick id="ds-act" label="Activity" value={p.activity} onChange={(v) => set('activity', (v || 'light') as Activity)} options={[['sedentary', 'Sits most of the day'], ['light', 'Light (trains 2–3 days)'], ['moderate', 'Moderate (4–5 days)'], ['active', 'Very active']]} />
          <Pick id="ds-goal" label="Goal" value={p.goal} onChange={(v) => set('goal', (v || 'lose') as DietGoal)} options={[['lose', 'Lose fat'], ['maintain', 'Stay as they are'], ['muscle', 'Build muscle'], ['gain', 'Gain weight']]} />
          <Pick id="ds-pace" label="Pace" value={p.pace} onChange={(v) => set('pace', (v || 'steady') as Pace)} options={[['slow', 'Slow'], ['steady', 'Steady'], ['fast', 'Fast']]} />
          <Pick id="ds-eats" label="Eats" value={p.eats} onChange={(v) => set('eats', (v || 'anything') as Eats)} options={[['anything', 'Everything'], ['nonveg', 'Non-veg'], ['egg', 'Eggetarian'], ['veg', 'Vegetarian'], ['vegan', 'Vegan'], ['jain', 'Jain']]} />
          <Pick id="ds-meals" label="Meals a day" value={p.meals} onChange={(v) => set('meals', Number(v) || 4)} options={[3, 4, 5, 6].map((n) => [String(n), String(n)])} />
        </div>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
          <Num id="ds-kcal" label="Calories" unit="kcal" value={targets.calories} onChange={(v) => setKcal(v)} />
          <Num id="ds-p" label="Protein" unit="g" value={targets.protein} onChange={(v) => setProtein(v)} />
          <div className="flex flex-col justify-end text-[13px]"><span className="text-muted">Carbs / fats</span><b>{targets.carbs} g / {targets.fats} g</b></div>
          <div className="flex flex-col justify-end text-[13px]"><span className="text-muted">Fibre / water</span><b>{targets.fibre} g / {(targets.waterMl / 1000).toFixed(1)} L</b></div>
        </div>
        {careLine.length > 0 && <p className="m-0 text-[13px]" data-diet-care>For {first}'s health: {careLine.join('; ')}.</p>}
        {care.notes.length > 0 && <Notice tone="warn"><ul className="m-0 flex list-none flex-col gap-1 p-0">{care.notes.map((n) => <li key={n}>{n}</li>)}</ul></Notice>}
        <label className="flex items-center gap-2 text-[13px] font-semibold"><input type="checkbox" className="check" checked={same} onChange={(e) => setSame(e.target.checked)} />The same menu every day</label>
        <button type="button" className="btn-gold self-start px-6" disabled={!foods.data} onClick={generate} data-generate-diet><Icon name="sparkle" size={16} />{rows ? 'Make it again' : 'Make the diet'}</button>
      </section>
      {rows && (
        <>
          {!same && (
            <div role="tablist" aria-label="Day" className="flex gap-1 overflow-x-auto">
              {WD.map((w, i) => <button key={w} type="button" role="tab" aria-selected={day === i + 1} onClick={() => setDay(i + 1)}
                className={`shrink-0 rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${day === i + 1 ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{w}</button>)}
            </div>
          )}
          <p className="m-0 text-[13px]" data-diet-sum><b>{Math.round(sum.k)} kcal</b> of {targets.calories} · protein {Math.round(sum.p)} of {targets.protein} g · carbs {Math.round(sum.c)} g · fats {Math.round(sum.f)} g</p>
          {meals.map((meal) => (
            <section key={meal} className="card flex flex-col gap-2 p-4" data-meal={meal}>
              <h3 className="m-0 text-[15px] font-bold">{meal}{shown.find(({ r }) => r.meal === meal)?.r.meal_time ? <span className="font-normal text-muted"> · {shown.find(({ r }) => r.meal === meal)!.r.meal_time!.slice(0, 5)}</span> : null}</h3>
              {shown.filter(({ r }) => r.meal === meal).map(({ r, i }) => (
                <div key={i} className="flex flex-wrap items-center gap-x-3 gap-y-1.5 border-b border-line-soft pb-2 last:border-0">
                  <span className="min-w-[60%] flex-1"><span className="block text-[14px] font-semibold">{r.item_name}</span><span className="text-[12px] text-muted">{Math.round(r.calories)} kcal · protein {r.protein} g · carbs {r.carbs} g · fats {r.fats} g</span></span>
                  <span className="ms-auto flex items-center gap-2">
                    <input className="input h-10 w-20 text-center" inputMode="decimal" value={r.quantity ?? ''} aria-label={`Amount of ${r.item_name}`} onChange={(e) => qty(i, Number(e.target.value) || null)} />
                    <span className="w-12 text-[12px] text-muted">{r.unit}</span>
                    <button type="button" className="icon-btn" aria-label={`Swap ${r.item_name}`} onClick={() => setSwap(i)}><Icon name="shuffle" size={15} /></button>
                    <button type="button" className="icon-btn" aria-label={`Remove ${r.item_name}`} onClick={() => setRows((x) => x!.filter((_, j) => j !== i))}><Icon name="trash" size={15} /></button>
                  </span>
                </div>
              ))}
            </section>
          ))}
          <section className="card flex flex-col gap-3 p-5">
            <h2 className="m-0 text-[17px] font-bold">Send to {first}</h2>
            <div className="grid grid-cols-2 gap-3">
              <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ds-start">Starts<input id="ds-start" type="date" className="input" value={start} min={today} onChange={(e) => setStart(e.target.value)} /></label>
              <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ds-ends">Ends (leaves their app after this day)<input id="ds-ends" type="date" className="input" value={ends} min={start} onChange={(e) => setEnds(e.target.value)} /></label>
            </div>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ds-note">Your note to {first}<textarea id="ds-note" className="input" rows={2} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} placeholder="Swap any meal for one at the same calories. Send me a photo of your plate once a day." /></label>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ds-instr">Guidance and supplements (shown with the diet)<textarea id="ds-instr" className="input" rows={4} maxLength={3000} value={instructions} onChange={(e) => setInstructions(e.target.value)} /></label>
            <PlanCheckPanel findings={findings} answers={check.answers} setAnswers={check.setAnswers} seen={check.seen} onFix={fixCheck} who={first} />
            <button type="button" className="btn-gold self-start px-8" disabled={send.isPending || !ready} onClick={() => send.mutate()} data-send-diet>{send.isPending ? 'Sending…' : `Send to ${first}`}</button>
            {!ready && <p className="m-0 text-[12px] text-muted" data-send-blocked>Answer the plan check first: fix each point, or keep it and say why.</p>}
          </section>
        </>
      )}
      <Sheet open={swap != null} onClose={() => setSwap(null)} title="Swap food">
        {swap != null && rows?.[swap] && (
          <ul className="m-0 flex list-none flex-col p-0">
            {swapsFor(pool, { food_id: rows[swap].food_id, calories: rows[swap].calories, meal: rows[swap].meal }, p, undefined, guard).slice(0, 12).map((s) => (
              <li key={s.f.id}><button type="button" className="flex w-full items-center justify-between gap-3 border-b border-line-soft px-1 py-2.5 text-left"
                onClick={() => { setRows((x) => x!.map((r, j) => (j === swap ? { ...s.row, weekday: r.weekday, meal: r.meal, meal_time: r.meal_time } : r))); setSwap(null) }}>
                <span><b>{s.f.name}</b><span className="block text-[12px] text-muted">{s.qty} {s.f.unit} · {Math.round(s.row.calories)} kcal · P {s.row.protein}</span></span><Icon name="shuffle" size={15} /></button></li>
            ))}
          </ul>
        )}
      </Sheet>
    </div>
  )
}
