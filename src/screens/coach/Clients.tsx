import { Print } from '../../components/Print'
import { trainedDays } from '../../db/trained'
import { ClientPrintLine } from './Feed'
import { CoachCare, avoidWords } from '../../components/CareBits'
import { careLimits } from '../../db/careApps'
import { limitsAsInjuries } from '../../lib/care'
import { Fragment, useMemo, useState } from 'react'
import { MessageClientButton } from '../../components/MessageButton'
import { useTranslation } from 'react-i18next'
import { Link, useParams, useSearchParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import { callName } from '../../lib/callName'
import { getClient } from '../../db/clients'
import { clientBrief, coachClients, moveWorkoutDays, saveBrief, savePlanExtras, sendDiet, sendWorkout, type CoachClient, type CoachFood, type CoachItem, type PlanState, type RecipeExtra } from '../../db/coaching'
import { endMemberPlan, getWorkoutPlan, memberPlans } from '../../db/training'
import { pickFoods } from '../../db/health'
import { AREAS, CONDITIONS, MARKERS, allConditions, bmiBand, bmiOf, dietCare, foodOut, foodOutRules, labFlags, unsafe, workoutCare, type Brief, type Injury, type Severity } from '../../lib/coaching'
import { GOAL_NAME, KIT_PRESETS, canDo, goalsName, kitTags, makeWeekGoals, spreadDays, useLibrary, type GoalCode, type KitId, type LevelCode } from '../../lib/library'
import { SCHEMES, type Progression } from '../../lib/progression'
import { checkWorkout, answeredAll, PUSH as PUSH_PARTS } from '../../lib/planCheck'
import { allowed, autoFixDiet, boosters, checkDiet, type Finding } from '../../lib/nutrition'
import { cleared, goalsFromCheck, guardFromBrief, QUESTIONS } from '../../lib/health'
import { savePlanReview } from '../../db/healthCheck'
import { PlanCheckPanel, usePlanReview } from '../../components/PlanCheck'
import { GoalsPicker } from '../../components/GoalsPicker'
import { KitPicker, useGymKit, useSaveGymKit } from '../../components/KitPicker'
import { ageFrom, dietTargets, goalPlan, makeDiet, swapsFor, type Activity, type DietGoal, type DietProfile, type Eats, type Pace } from '../../lib/diet'
import { recipesFor, type Made, type MealTarget } from '../../lib/recipes'
import { SUPPS, suggestion, suppCare, type Supp } from '../../lib/supplements'
import type { LibExercise } from '../../data/exercises'
import { fmtDay, plusDays, studioToday } from '../../lib/dates'
import { MoveFigure } from '../../components/MoveFigure'
import { Notice } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading, PageHeader, Sheet } from '../../components/ui'
import { useMeasurements } from '../staff/training/progress'
import { CoachProgramTab, ProgramUpdates, programChip, useCoachPrograms } from './Program'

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
  const programs = useCoachPrograms()
  const [search, setSearch] = useState('')
  const [show, setShow] = useState<'all' | 'none' | 'ending'>('all')
  const ending = (c: CoachClient) => [c.workout, c.diet].some((p) => p?.coach && p.ends && daysBetween(today, p.ends) <= 7)
  const rows = (q.data ?? []).filter((c) => (!search || c.name.toLowerCase().includes(search.toLowerCase()))
    && (show === 'all' || (show === 'none' ? !c.workout?.coach || !c.diet?.coach : ending(c))))
  return (
    <>
      <PageHeader title="My clients" sub="Briefs, workouts and diets" actions={<Link to="/coach/programs" className="btn btn-sm" data-your-programs>Your programs</Link>} />
      <div className="flex flex-col gap-4 px-5 pt-4 pb-10 lg:px-8" data-coach-clients>
        <ProgramUpdates />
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
              const pc = programChip(programs.data, c.id)
              return (
                <li key={c.id}>
                  <Link to={`/coach/clients/${c.id}`} className="card flex items-center gap-3 p-4 text-ink no-underline hover:border-gold" data-coach-client={c.name}>
                    <span className="me-avatar shrink-0">{initials(c.name)}</span>
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-[15px] font-semibold">{c.name}</span>
                      <span className="block truncate text-[12px] text-muted">{c.plan ?? 'Plan'}{c.flags ? ` · ${c.flags} health note${c.flags === 1 ? '' : 's'}` : c.brief ? '' : ' · No brief yet'}</span>
                      <span className="mt-1.5 flex flex-wrap gap-1.5">
                        {pc && <span className={`chip ${pc.cls}`} data-program-chip>{pc.text}</span>}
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
  const tab = (params.get('tab') ?? 'brief') as 'brief' | 'program' | 'workout' | 'diet' | 'care'
  const client = useQuery({ queryKey: ['client', id], queryFn: () => getClient(id) })
  const brief = useQuery({ queryKey: ['client-brief', id], queryFn: () => clientBrief(id) })
  const limits = useQuery({ queryKey: ['care-limits', id], queryFn: () => careLimits(id) })
  const ms = useMeasurements(id)
  const trained = useQuery({ queryKey: ['trained-days', id], queryFn: () => trainedDays(id) })
  const c = client.data?.member
  if (client.isLoading || brief.isLoading || limits.isLoading) return <Loading />
  if (!c || !brief.data) return <div className="p-6"><Notice tone="error">Client not found.</Notice></div>
  const sex = c.gender === 'female' ? 'female' : c.gender === 'male' ? 'male' : 'other'
  const rows = ms.data ?? []
  const kg = rows.find((m) => m.weight_kg != null)?.weight_kg ?? null
  const cm = rows.find((m) => m.height_cm != null)?.height_cm ?? null
  const bmi = bmiOf(kg ? Number(kg) : null, cm ? Number(cm) : null)
  const age = ageFrom(c.date_of_birth)
  const conds = allConditions(brief.data, sex)
  // What the makers read: the brief, with the doctor's and physiotherapist's limits among the injuries.
  const safe: Brief = { ...brief.data, injuries: [...brief.data.injuries, ...limitsAsInjuries(limits.data ?? [])] }
  return (
    <>
      <PageHeader title={c.full_name} sub={[age ? `${age} years` : null, sex !== 'other' ? sex : null, kg ? `${Number(kg)} kg` : null, cm ? `${Number(cm)} cm` : null,
        bmi ? `BMI ${bmi}, ${bmiBand(bmi).toLowerCase()}` : null].filter(Boolean).join(' · ') || 'Add a measurement for BMI'}
        actions={c.user_id ? <MessageClientButton memberId={id} /> : undefined} />
      <div className="flex flex-col gap-4 px-5 pt-3 pb-10 lg:px-8" data-coach-client-page>
        {trained.data && (
          <div className="card flex items-center gap-4 p-4" data-coach-print={trained.data.length}>
            <div className="w-[76px] flex-none"><Print id={id} days={trained.data} draw={false} label={`${trained.data.length} days trained, one line each`} /></div>
            <div className="min-w-0 flex-1"><ClientPrintLine days={trained.data} /></div>
          </div>
        )}
        {(brief.data.injuries.length > 0 || conds.size > 0) && (
          <div className="flex flex-wrap gap-1.5" data-flags>
            {brief.data.injuries.map((i, k) => <span key={k} className="chip chip-amber">{AREAS.find((a) => a.id === i.area)?.label ?? i.area}{i.side ? ` (${i.side})` : ''} · {i.severity}</span>)}
            {[...conds].map((x) => <span key={x} className="chip chip-red">{CONDITIONS.find((y) => y.id === x)?.label ?? x}</span>)}
          </div>
        )}
        {limits.error && <Notice tone="error">The care team’s limits didn’t load, so don’t send a workout yet. {(limits.error as Error).message}</Notice>}
        {!!limits.data?.length && <button type="button" className="card flex flex-wrap items-center gap-2 p-4 text-left text-ink" onClick={() => setParams({ tab: 'care' }, { replace: true })} data-limits-on={limits.data.length}><b className="text-[14px]">Left out of every workout:</b>{[...new Set(limits.data.flatMap(avoidWords))].map((w) => <span key={w} className="chip chip-amber">{w}</span>)}</button>}
        <div role="tablist" aria-label="Coaching" className="flex gap-1 rounded-2xl border border-line bg-surface p-1" data-coach-tabs>
          {([['brief', 'Brief'], ['program', 'Program'], ['workout', 'Workout'], ['diet', 'Diet'], ['care', 'Care']] as const).map(([k, l]) => (
            <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setParams({ tab: k }, { replace: true })} data-coach-tab={k}
              className={`flex-1 rounded-xl px-1 py-2.5 text-[13.5px] font-semibold sm:px-3 sm:text-[14px] ${tab === k ? 'bg-surface-3 text-gold' : 'text-muted'}`}>{l}</button>
          ))}
        </div>
        {tab === 'brief' && <BriefForm memberId={id} sex={sex} brief={brief.data} />}
        {tab === 'program' && <CoachProgramTab memberId={id} first={callName(c.first_name, c.full_name)} gender={c.gender} injuries={safe.injuries} conditions={conds} />}
        {tab === 'workout' && <WorkoutStudio memberId={id} first={c.first_name} brief={safe} sex={sex} age={age} />}
        {tab === 'care' && <CoachCare memberId={id} first={callName(c.first_name, c.full_name)} />}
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

/** A sent workout's days on other weekdays (part 82): each day keeps its exercises. */
function MoveDays({ memberId, first, planId, weekdays, onDone }: { memberId: string; first: string; planId: string; weekdays: number[]; onDone: () => void }) {
  const toast = useToast()
  const qc = useQueryClient()
  const plan = useQuery({ queryKey: ['workout-plan', planId], queryFn: () => getWorkoutPlan(planId) })
  const sorted = useMemo(() => [...weekdays].sort((a, b) => a - b), [weekdays])
  const [to, setTo] = useState<number[]>(sorted)
  const pick = (i: number, wd: number) => setTo((x) => x.map((w, j) => (j === i ? wd : w === wd ? x[i] : w)))
  const shared = plan.data && (plan.data.plan.for_member_id !== memberId || plan.data.plan.days_per_week !== sorted.length)
  const reordered = to.some((w, i) => i > 0 && w < to[i - 1])
  const save = useMutation({
    mutationFn: () => moveWorkoutDays(memberId, to),
    onSuccess: (wd) => {
      void qc.invalidateQueries({ queryKey: ['member-plans', memberId] }); void qc.invalidateQueries({ queryKey: ['workout-plan', planId] }); void qc.invalidateQueries({ queryKey: ['coach-clients'] })
      toast(`${first} now trains on ${wd.map((d) => WD[d - 1]).join(', ')}`); onDone()
    },
    onError: (e: Error) => toast(e.message),
  })
  const label = (day: number) => {
    const xs = (plan.data?.items ?? []).filter((x) => x.day === day && !/warm|cool/i.test(x.block ?? ''))
    return xs.length ? `${xs.slice(0, 3).map((x) => x.exercise_name).join(', ')}${xs.length > 3 ? ` +${xs.length - 3}` : ''}` : ''
  }
  return (
    <div className="flex flex-col gap-3 text-[14px]" data-move-days-sheet>
      <p className="m-0 text-muted">Pick the weekday for each day. The exercises go with their day, and {first}'s app shows the change straight away.</p>
      {plan.isLoading && <Loading />}
      {sorted.map((_, i) => (
        <div key={i} className="flex items-center justify-between gap-3 rounded-xl border border-line p-3" data-move-day={i + 1}>
          <span className="min-w-0"><b>Day {i + 1}</b><span className="block truncate text-[12px] text-muted">{label(i + 1)}</span></span>
          <select className="input w-auto py-1.5 font-semibold" value={to[i]} onChange={(e) => pick(i, Number(e.target.value))} aria-label={`Weekday for day ${i + 1}`}>
            {WD.map((w, k) => <option key={w} value={k + 1}>{w}</option>)}
          </select>
        </div>
      ))}
      {shared && reordered && <Notice tone="warn">This plan is shared with other clients, so its days keep their order: choose weekdays in the same order, or make {first} a plan of their own.</Notice>}
      <button type="button" className="btn-gold" disabled={save.isPending || to.every((w, i) => w === sorted[i]) || !!(shared && reordered)} onClick={() => save.mutate()} data-save-days>
        {save.isPending ? 'Saving…' : 'Save the days'}</button>
    </div>
  )
}

/** The client's health-check goals ("Lose fat; Build muscle") as training goals, main first. */
function WorkoutStudio({ memberId, first, brief, sex, age }: { memberId: string; first: string; brief: Brief; sex: 'male' | 'female' | 'other'; age: number | null }) {
  const toast = useToast()
  const qc = useQueryClient()
  const lib = useLibrary()
  const today = studioToday()
  const conds = useMemo(() => allConditions(brief, sex), [brief, sex])
  const care = useMemo(() => workoutCare(conds, brief.injuries), [conds, brief.injuries])
  const lvl0 = (['Beginner', 'Intermediate', 'Advanced'].includes(String(brief.assessment.level)) ? brief.assessment.level : 'Beginner') as LevelCode
  // Their goals from their health check, main first (the coach can change them; up to three).
  const [goals, setGoals] = useState<GoalCode[]>(() => goalsFromCheck(brief.assessment.goal))
  const goal = goals[0] ?? 'general'
  const [prog, setProg] = useState<Progression>({ scheme: 'double', deload: 4 })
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
    const week = makeWeekGoals(safe, goals, level, days, kitTags(kitNow))
    const made = week.map((p): CoachItem => {
      const warmUp = p.block === 'Warm-up' || p.block === 'Cool-down'
      const it: CoachItem = { day: p.day, exercise_name: p.exercise_name, library_key: p.library_key ?? null, body_part: p.body_part ?? null, exercise_type: p.exercise_type ?? null,
        sets: p.sets ?? null, reps: p.reps ?? null, time: p.time != null ? Number(p.time) : null, time_unit: (p.time_unit ?? 'secs') as CoachItem['time_unit'],
        weight_kg: null, rest_secs: p.rest_secs ?? null, rpe: null, tempo: null, notes: p.notes ?? null, block: p.block ?? null }
      if (warmUp) return it
      // The client's care: more reps and rest and a lower effort ceiling for their conditions (never shorter rests in a circuit).
      const reps = it.reps != null && care.minReps ? Math.max(it.reps, care.minReps) : it.reps
      const rest = it.rest_secs ? Math.max(it.rest_secs, care.minRest ?? 0) : it.rest_secs
      return { ...it, reps, rest_secs: rest, rpe: care.maxRpe ?? (it.time_unit === 'mins' ? 6 : HEAVY.has(goal) ? 8 : 7) }
    })
    // The plan check's own fixes, made before the coach sees it (part 82): nothing it warns about stays in the plan.
    const done = autoFix(made)
    setItems(done.items); setAutoFixed(done.fixed); check.reset()
    setName(`${goals.map((g) => t(`own.goal.${g}`)).join(' + ')} for ${first}`.slice(0, 80))
  }
  const setItem = (i: number, patch: Partial<CoachItem>) => setItems((x) => x!.map((y, j) => (j === i ? { ...y, ...patch } : y)))
  const move = (i: number, d: -1 | 1) => setItems((x) => { const a = [...x!]; const j = i + d; if (j < 0 || j >= a.length || a[j].day !== a[i].day) return a; [a[i], a[j]] = [a[j], a[i]]; return a })
  // The plan check (part 51): the workout against the client's brief and good programming, before it goes.
  const check = usePlanReview()
  /** The check on a list of moves (the days in the plan only), its rows pointing into the whole list. */
  const checkOf = (xs: CoachItem[]): Finding[] => {
    if (!lib.data) return []
    const at = xs.map((x, i) => ({ x, i })).filter(({ x }) => x.day <= days)
    return checkWorkout(at.map(({ x }) => x), {
      lib: lib.data, injuries: brief.injuries, conditions: conds, level, goal: GOAL_NAME[goal], age, risk: brief.risk ?? null,
      cleared: cleared({ assessment: brief.assessment, checked_at: brief.checked_at ?? null }),
    }).map((f) => ({ ...f, rows: f.rows?.map((r) => at[r]?.i ?? r) }))
  }
  const findings = useMemo(() => (items ? checkOf(items) : []), [items, days, lib.data, brief, conds, level, goal, age])
  /** One point fixed: an unsafe or too-hard move swapped for a safe one of the same muscle (or left out), effort, reps
   *  and rest set to what the client's care allows. The same list back when there's nothing to change. */
  const fixItems = (xs: CoachItem[], f: Finding): CoachItem[] => {
    // Too much in a day, for one muscle in the week, or pushing against pulling (part 84): a set off the exercise with
    // the most sets (never below 2), and when every exercise is at 2, the last accessory of that day or muscle goes.
    const isWarm = (x: CoachItem) => /warm|cool|stretch|mobility/i.test(x.block ?? '')
    const trim = (pick: (x: CoachItem) => boolean) => {
      const at = xs.map((x, j) => ({ x, j })).filter(({ x }) => !isWarm(x) && pick(x))
      const most = [...at].sort((a, b) => (b.x.sets ?? 1) - (a.x.sets ?? 1) || b.j - a.j)[0]
      if (most && (most.x.sets ?? 1) > 2) return xs.map((y, j) => (j === most.j ? { ...y, sets: (y.sets ?? 1) - 1 } : y))
      if (at.length > 2) { const last = at[at.length - 1].j; return xs.filter((_, j) => j !== last) }
      return xs
    }
    const day = /^(daysets|daylong):(\d+)$/.exec(f.id)
    if (day) return trim((x) => x.day === Number(day[2]))
    const vol = /^vol:(.+)$/.exec(f.id)
    if (vol) return trim((x) => x.body_part === vol[1] && x.exercise_type !== 'Cardio')
    if (f.id === 'balance') return trim((x) => PUSH_PARTS.has(x.body_part ?? ''))
    if (f.id.startsWith('sets:')) { const k = f.rows?.[0]; return k == null ? xs : xs.map((y, j) => (j === k ? { ...y, sets: 5 } : y)) }
    const i = f.rows?.[0]
    if (i == null || !xs[i]) return xs
    const it = xs[i]
    if (f.id.startsWith('unsafe:') || f.id.startsWith('level:')) {
      const tags = kitTags(kitNow)
      const used = new Set(xs.filter((x) => x.day === it.day).map((x) => x.library_key))
      const alt = (lib.data ?? []).find((e) => e.part === it.body_part && !unsafe(e, brief.injuries, conds) && canDo(e, tags) && !used.has(e.id) && e.type !== 'stretch'
        && (!f.id.startsWith('level:') || (e.level !== 'advanced' && e.anim.m !== 'olympic')))
      return alt ? xs.map((y, j) => (j === i ? { ...toItem(alt, y.day, { sets: y.sets, rest_secs: y.rest_secs, block: y.block }), notes: y.notes } : y)) : xs.filter((_, j) => j !== i)
    }
    const patch: Partial<CoachItem> | null = f.id.startsWith('rpe:') ? { rpe: care.maxRpe } : f.id.startsWith('rpe9:') ? { rpe: 8 } : f.id.startsWith('reps:') ? { reps: care.minReps }
      : f.id.startsWith('rest:') ? { rest_secs: care.minRest } : f.id.startsWith('heavy60:') ? { reps: 8 } : null
    return patch ? xs.map((y, j) => (j === i ? { ...y, ...patch } : y)) : xs
  }
  const FIXABLE = /^(unsafe|level|rpe|rpe9|reps|rest|heavy60|daysets|daylong|vol|sets):|^balance$/
  /** Every point the check can fix by itself, fixed; what's left is for the coach. */
  const autoFix = (xs0: CoachItem[]) => {
    let xs = xs0
    const fixed: string[] = [], stuck = new Set<string>(), seenIds = new Set<string>()
    for (let pass = 0; pass < 400; pass++) {
      const f = checkOf(xs).find((x) => FIXABLE.test(x.id) && !stuck.has(x.id))
      if (!f) break
      const next = fixItems(xs, f)
      if (next === xs) { stuck.add(f.id); continue }
      xs = next
      if (!seenIds.has(f.id)) { seenIds.add(f.id); fixed.push(f.text) }
    }
    return { items: xs, fixed }
  }
  const [autoFixed, setAutoFixed] = useState<string[]>([])
  const fixCheck = (f: Finding) => setItems((x) => fixItems(x!, f))
  const ready = answeredAll(findings, check.answers)
  const send = useMutation({
    mutationFn: async () => {
      const planId = await sendWorkout(memberId, { name: name.trim() || `Workout for ${first}`, goal: goalsName(goals), level, weekdays, start, ends, note, instructions,
        items: items!.filter((i) => i.day <= days) })
      await savePlanExtras(planId, 'workout', { progression: prog, goals: goals.map((g) => GOAL_NAME[g]) }).catch(() => toast('Sent. The progression couldn’t be saved; the database needs part 52.'))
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
  const [moving, setMoving] = useState(false)
  const toggleDay = (d: number) => setWeekdays((w) => (w.includes(d) ? w.filter((x) => x !== d) : [...w, d].sort()))
  /** Day N on another weekday (part 82): its exercises go with it; a day already on that weekday takes the old one. The
   *  days are then in weekday order again, as the client's app counts them. */
  const moveDay = (day: number, wd: number) => {
    const old = weekdays[day - 1]
    if (!old || old === wd) return
    const slots = weekdays.map((w, i) => ({ from: i + 1, wd: i + 1 === day ? wd : w === wd ? old : w })).sort((a, b) => a.wd - b.wd)
    const to = new Map(slots.map((x, i) => [x.from, i + 1]))
    setWeekdays(slots.map((x) => x.wd))
    setItems((xs) => xs && [...xs.map((it) => ({ ...it, day: to.get(it.day) ?? it.day }))].sort((a, b) => a.day - b.day))
  }
  return (
    <div className="flex flex-col gap-4" data-workout-studio>
      {current && (
        <div className="card flex flex-wrap items-center justify-between gap-2 p-4 text-[14px]">
          <span data-current-workout>{first} is following a workout plan{current.expires_on ? ` until ${fmtDay(current.expires_on, 'd MMM yyyy')}` : ''}, on {[...current.weekdays].sort().map((d) => WD[d - 1]).join(', ')}. Sending a new one replaces it.</span>
          <span className="flex flex-wrap gap-2">
            <button type="button" className="btn btn-sm" onClick={() => setMoving(true)} data-move-days>Change days</button>
            <button type="button" className="btn btn-sm" disabled={end.isPending} onClick={() => { if (window.confirm(`End ${first}'s workout now?`)) end.mutate() }}>End it now</button>
          </span>
        </div>
      )}
      <section className="card flex flex-col gap-3 p-5">
        <h2 className="m-0 text-[17px] font-bold">Make the workout</h2>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">

          <Pick id="ws-level" label="Level" value={level} onChange={(v) => setLevel((v || 'Beginner') as LevelCode)} options={[['Beginner', 'Beginner'], ['Intermediate', 'Intermediate'], ['Advanced', 'Advanced']]} />
          <Pick id="ws-days" label="Days a week" value={days} onChange={(v) => { const n = Number(v) || 3; setDays(n); setWeekdays(spreadDays(n)) }} options={[2, 3, 4, 5, 6].map((n) => [String(n), String(n)])} />
        </div>
        <GoalsPicker value={goals} onChange={setGoals} label="Goals or training styles" />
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
        <fieldset className="m-0 flex flex-col gap-2 border-0 p-0" data-progression><legend className="mb-1 text-[13px] font-semibold">How it moves on, week by week</legend>
          <div className="flex flex-wrap gap-1.5">{SCHEMES.map((x) => (
            <button key={x.id} type="button" aria-pressed={prog.scheme === x.id} onClick={() => setProg((v) => ({ ...v, scheme: x.id }))} data-scheme={x.id}
              className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${prog.scheme === x.id ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{x.name}</button>))}</div>
          <p className="m-0 text-[12px] text-muted">{SCHEMES.find((x) => x.id === prog.scheme)?.how}</p>
          {prog.scheme !== 'wave' && <Pick id="ws-deload" label="Lighter (deload) week" value={prog.deload} onChange={(v) => setProg((x) => ({ ...x, deload: Number(v) || 0 }))}
            options={[['0', 'None'], ['3', 'Every 3rd week'], ['4', 'Every 4th week'], ['5', 'Every 5th week'], ['6', 'Every 6th week']]} />}
        </fieldset>
        {excluded.length > 0 && (
          <details className="rounded-xl border border-line p-3 text-[13px]" data-left-out><summary className="cursor-pointer font-semibold">Kept out of {first}'s plan for their injuries and conditions: {excluded.reduce((s, [, l]) => s + l.length, 0)} exercises</summary>
            <p className="m-0 mt-1 text-muted">None of these goes in the workout the app makes, and the plan check swaps any that you add.</p>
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
                <h3 className="m-0 flex flex-wrap items-center gap-2 text-[16px] font-bold">Day {day}
                  {weekdays.length === days && (
                    <select className="input w-auto py-1 text-[14px] font-semibold" value={weekdays[day - 1]} onChange={(e) => moveDay(day, Number(e.target.value))}
                      aria-label={`Weekday for day ${day}`} data-day-weekday={day}>
                      {WD.map((w, i) => <option key={w} value={i + 1}>{w}</option>)}
                    </select>
                  )}</h3>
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
            {autoFixed.length > 0 && (
              <Notice tone="success"><span data-auto-fixed={autoFixed.length}>The plan check fixed {autoFixed.length} point{autoFixed.length === 1 ? '' : 's'} by itself, for {first}'s health: {autoFixed.slice(0, 4).map((x) => x.replace(/\.$/, '')).join('; ')}{autoFixed.length > 4 ? ` and ${autoFixed.length - 4} more` : ''}.</span></Notice>
            )}
            <PlanCheckPanel findings={findings} answers={check.answers} setAnswers={check.setAnswers} seen={check.seen} onFix={fixCheck} who={first} />
            <button type="button" className="btn-gold self-start px-8" disabled={send.isPending || !weekdays.length || !ready} onClick={() => send.mutate()} data-send-workout>{send.isPending ? 'Sending…' : `Send to ${first}`}</button>
            {!ready && <p className="m-0 text-[12px] text-muted" data-send-blocked>Answer the plan check first: fix each point, or keep it and say why.</p>}
          </section>
        </>
      )}
      <Sheet open={moving && !!current} onClose={() => setMoving(false)} title={`${first}'s training days`}>
        {moving && current && <MoveDays memberId={memberId} first={first} planId={current.plan_id} weekdays={current.weekdays} onDone={() => setMoving(false)} />}
      </Sheet>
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
export function DietStudio({ memberId, first, brief, sex, age, kg, cm }: { memberId: string; first: string; brief: Brief; sex: 'male' | 'female' | 'other'; age: number | null; kg: number | null; cm: number | null }) {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const today = studioToday()
  const foods = useQuery({ queryKey: ['foods-pick', me.studioId], queryFn: () => pickFoods(me.studioId), staleTime: 10 * 60_000 })
  const care = useMemo(() => dietCare(brief, sex, kg ?? 70), [brief, sex, kg])
  const plans = useQuery({ queryKey: ['member-plans', memberId], queryFn: () => memberPlans(memberId) })
  const current = plans.data?.diets.find((w) => w.active)
  const workoutDays = plans.data?.workouts.find((w) => w.active)?.weekdays ?? null
  const female = sex === 'female'
  const [p, setP] = useState<DietProfile>(() => ({
    age: age ?? 30, sex: female ? 'female' : 'male', heightCm: cm ?? 165, weightKg: kg ?? 70, targetKg: null,
    activity: (['sedentary', 'light', 'moderate', 'active', 'athlete'].includes(String(brief.habits.activity)) ? brief.habits.activity : 'light') as Activity,
    goal: /recomposition/i.test(String(brief.assessment.goal ?? '')) ? 'recomp' : /build muscle/i.test(String(brief.assessment.goal ?? '')) ? 'muscle' : /gain weight/i.test(String(brief.assessment.goal ?? '')) ? 'gain' : 'lose',
    pace: 'steady', eats: (EATS_ALL.includes(brief.habits.eats as Eats) ? brief.habits.eats : 'anything') as Eats, style: care.style ?? 'balanced',
    avoid: care.avoid as DietProfile['avoid'], cuisines: ['south', 'north'], meals: Math.min(6, Math.max(3, Number(brief.habits.meals) || 4)), fasting: false,
    special: care.conditions.has('pregnancy') ? 'pregnant' : 'none',
  }))
  const set = <K extends keyof DietProfile>(k: K, v: DietProfile[K]) => setP((x) => ({ ...x, [k]: v }))
  // The food rules from the brief and the client's health check: conditions, blood report, medicines, allergies, likes.
  const guard = useMemo(() => guardFromBrief(brief, sex, { weightKg: p.weightKg, age: p.age, special: p.special }), [brief, sex, p.weightKg, p.age, p.special])
  const t0 = useMemo(() => dietTargets(p), [p])
  // The coach's own numbers: calories, protein by g per kg, fat as a share; carbs are the rest.
  const [kcal, setKcal] = useState<number | null>(null)
  const [gkg, setGkg] = useState<number | null>(null)
  const [fatPct, setFatPct] = useState<number | null>(null)
  const targets = useMemo(() => {
    const cal = kcal ?? t0.calories
    const pr = Math.min(gkg ? Math.round(p.weightKg * gkg) : t0.protein, care.proteinCap ?? 9999)
    const fats = fatPct != null ? Math.round((cal * fatPct) / 100 / 9) : t0.fats
    return { ...t0, calories: cal, protein: pr, fats, carbs: Math.max(0, Math.round((cal - pr * 4 - fats * 9) / 4)) }
  }, [t0, kcal, gkg, fatPct, p.weightKg, care.proteinCap])
  // Training and rest days: more carbs on training days, fewer on rest days.
  const [cycle, setCycle] = useState(false)
  const [trainDays, setTrainDays] = useState<number[]>(() => workoutDays?.length ? workoutDays : spreadDays(4))
  const [up, setUp] = useState(15)
  const [down, setDown] = useState(15)
  const trainT = { calories: Math.round(targets.calories * (1 + up / 100)), protein: targets.protein, fats: targets.fats, carbs: targets.carbs + Math.round((targets.calories * up) / 100 / 4) }
  const restT = { calories: Math.round(targets.calories * (1 - down / 100)), protein: targets.protein, fats: targets.fats, carbs: Math.max(0, targets.carbs - Math.round((targets.calories * down) / 100 / 4)) }
  const dayT = (d: number) => (!cycle || d === 0 ? targets : trainDays.includes(d) ? { ...targets, ...trainT } : { ...targets, ...restT })
  const [workoutAt, setWorkoutAt] = useState('')
  const [supps, setSupps] = useState<{ id: string; name: string; dose: string; when: string }[]>([])
  const [recipes, setRecipes] = useState<Record<string, RecipeExtra>>({})
  const [recipeFor, setRecipeFor] = useState<{ key: string; meal: string; t: MealTarget } | null>(null)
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
  const gp = goalPlan(p)
  const generate = () => {
    const seed = Date.now()
    const days = same ? [0] : [1, 2, 3, 4, 5, 6, 7]
    const made = cycle && !same
      ? days.flatMap((d) => makeDiet(pool, { profile: p, targets: dayT(d), days: [d], seed: seed + d, guard, personal: true }))
      : makeDiet(pool, { profile: p, targets, days, seed, guard, personal: true })
    // The diet check's own fixes, made before the coach sees it (part 82): nothing it warns about for their health stays.
    const done = autoFixDiet(made.map((r): Row => ({ ...r })), { check: (xs) => checkDiet(xs, guard, foods.data ?? [], (d: number) => dayT(d)), swap: swapRow, boost: boostRow })
    setRows(done.rows); setDietFixed(done.fixed); setRecipes({}); check.reset()
  }
  const [dietFixed, setDietFixed] = useState<string[]>([])
  /** A food swapped for a like one that fits their rules (null: none fits). */
  const swapRow = (r: Row): Row | null => {
    const alt = swapsFor(pool, { food_id: r.food_id, calories: r.calories, meal: r.meal }, p, undefined, guard)[0]
    return alt ? { ...alt.row, weekday: r.weekday, meal: r.meal, meal_time: r.meal_time } : null
  }
  /** A good protein for a day (in that meal, or a snack), one the day doesn't have yet. */
  const boostRow = (xs: Row[], at: { weekday: number; meal: string | null }): Row | null => {
    const d = at.weekday
    const have = new Set(xs.filter((r) => r.weekday === d).map((r) => r.food_id))
    const b = boosters(foods.data ?? [], guard, (x) => pool.includes(x)).find((x) => !have.has(x.id))
    if (!b) return null
    const where = (at.meal ? xs.find((r) => r.weekday === d && r.meal === at.meal) : null) ?? xs.find((r) => r.weekday === d && /snack|mid/i.test(r.meal)) ?? xs.find((r) => r.weekday === d)
    return { weekday: d, meal: where?.meal ?? 'Evening Snack', meal_time: where?.meal_time ?? null, food_id: b.id, item_name: b.name, quantity: Number(b.quantity), unit: b.unit,
      calories: Number(b.calories), protein: Number(b.protein), carbs: Number(b.carbs), fats: Number(b.fats), fibre: Number(b.fibre) }
  }
  // The plan check (part 51), each day against its own targets.
  const check = usePlanReview()
  const findings = useMemo(() => (rows ? checkDiet(rows, guard, foods.data ?? [], (d: number) => dayT(d)) : []),
    [rows, guard, foods.data, targets, cycle, trainDays, up, down])
  const fixCheck = (f: Finding) => {
    if (!rows) return
    if (f.fix === 'boost') {
      const b = boostRow(rows, { weekday: same ? 0 : day, meal: null })
      if (!b) { toast('No protein food fits their rules to add; change a meal yourself.'); return }
      setRows((x) => [...x!, b])
      return
    }
    const at = new Set(f.rows ?? [])
    if (f.fix === 'remove') setRows((x) => x!.filter((_, i) => !at.has(i)))
    if (f.fix === 'swap') setRows((x) => x!.flatMap((r, i) => { if (!at.has(i)) return [r]; const alt = swapRow(r); return alt ? [alt] : [] }))
  }
  // Supplements: what their brief points to, and what their health rules out.
  const suppCareFor = (id: string) => suppCare(id, guard)
  const pickSupp = (x: Supp) => setSupps((s) => (s.some((y) => y.id === x.id) ? s.filter((y) => y.id !== x.id) : [...s, { ...x }]))
  const suppFindings: Finding[] = supps.map((x) => ({ x, c: suppCareFor(x.id) })).filter((y) => y.c).map(({ x, c }) => ({ id: `supp:${x.id}`, level: c!.level, text: `${x.name}: ${c!.text}.`, fix: 'remove' as const }))
  const allFindings = [...suppFindings, ...findings]
  const fixAll = (f: Finding) => (f.id.startsWith('supp:') ? setSupps((s) => s.filter((y) => `supp:${y.id}` !== f.id)) : fixCheck(f))
  const ready = answeredAll(allFindings, check.answers)
  const shown = (rows ?? []).map((r, i) => ({ r, i })).filter(({ r }) => same || r.weekday === day)
  const meals = [...new Set(shown.map(({ r }) => r.meal))]
  const sum = shown.reduce((a, { r }) => ({ k: a.k + r.calories, p: a.p + r.protein, c: a.c + r.carbs, f: a.f + r.fats }), { k: 0, p: 0, c: 0, f: 0 })
  const tDay = dayT(same ? 0 : day)
  const qty = (i: number, q: number | null) => setRows((x) => x!.map((r, j) => {
    if (j !== i || !q || !r.quantity) return r
    const k = q / r.quantity
    return { ...r, quantity: q, calories: Math.round(r.calories * k), protein: Math.round(r.protein * k * 10) / 10, carbs: Math.round(r.carbs * k * 10) / 10, fats: Math.round(r.fats * k * 10) / 10, fibre: Math.round(r.fibre * k * 10) / 10 }
  }))
  // The meal just before and just after their training time.
  const timing = useMemo(() => {
    if (!workoutAt || !rows) return null
    const ms = [...new Map(rows.filter((r) => r.meal_time).map((r) => [r.meal, r.meal_time!.slice(0, 5)])).entries()].sort((a, b) => a[1].localeCompare(b[1]))
    const pre = [...ms].reverse().find(([, tm]) => tm <= workoutAt)?.[0] ?? null
    const post = ms.find(([, tm]) => tm > workoutAt)?.[0] ?? null
    return { workout_at: workoutAt, pre, post }
  }, [workoutAt, rows])
  const keyFor = (meal: string) => (same ? meal : `${day}|${meal}`)
  const send = useMutation({
    mutationFn: async () => {
      const planId = await sendDiet(memberId, { name: `${GOAL_TITLE[gp.goal]} diet for ${first}`, goal: DIET_GOAL_NAME[gp.goal], calories: targets.calories,
        macros: { protein: targets.protein, carbs: targets.carbs, fats: targets.fats, fibre: targets.fibre, water_ml: targets.waterMl }, start, ends, note, instructions,
        items: rows!.map(({ role: _r, ...r }) => r) })
      const review = check.review(allFindings)
      if (review.length) await savePlanReview(planId, 'diet', review).catch(() => toast('Sent. The plan check answers couldn’t be saved; the database needs part 51.'))
      await savePlanExtras(planId, 'diet', {
        recipes, supplements: supps, timing, cycling: cycle && !same ? { train_days: trainDays, train: trainT, rest: restT } : null,
        prefs: { goal: p.goal, target_kg: p.targetKg ?? null, eats: p.eats, style: p.style, cuisines: p.cuisines, avoid: p.avoid, meals: p.meals, fasting: p.fasting, protein_per_kg: gkg, fat_pct: fatPct },
      }).catch(() => toast('Sent. Recipes, supplements and timing couldn’t be saved; the database needs part 52.'))
      return planId
    },
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['member-plans', memberId] }); qc.invalidateQueries({ queryKey: ['coach-clients'] }); toast(`Diet sent to ${first}`); setRows(null); check.reset() },
    onError: (e: Error) => toast(e.message),
  })
  const end = useMutation({
    mutationFn: () => endMemberPlan('diet', memberId),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['member-plans', memberId] }); qc.invalidateQueries({ queryKey: ['coach-clients'] }); toast('Diet ended') },
  })
  const kindOf = (meal: string): 'b' | 'l' | 'd' | 's' => (/break/i.test(meal) ? 'b' : /lunch/i.test(meal) ? 'l' : /dinner/i.test(meal) ? 'd' : 's')
  const share = (g: number, kc: number) => (targets.calories ? Math.round(((g * kc) / targets.calories) * 100) : 0)
  return (
    <div className="flex flex-col gap-4" data-diet-studio>
      {current && (
        <div className="card flex flex-wrap items-center justify-between gap-2 p-4 text-[14px]">
          <span data-current-diet>{first} is following a diet{current.expires_on ? ` until ${fmtDay(current.expires_on, 'd MMM yyyy')}` : ''}. Sending a new one replaces it.</span>
          <button type="button" className="btn btn-sm" disabled={end.isPending} onClick={() => { if (window.confirm(`End ${first}'s diet now?`)) end.mutate() }}>End it now</button>
        </div>
      )}
      <section className="card flex flex-col gap-4 p-5" data-diet-body>
        <h2 className="m-0 text-[17px] font-bold">Body and goal</h2>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
          <Num id="ds-age" label="Age" value={p.age} onChange={(v) => v && set('age', v)} />
          <Num id="ds-h" label="Height" unit="cm" value={p.heightCm} onChange={(v) => v && set('heightCm', v)} />
          <Num id="ds-w" label="Weight" unit="kg" value={p.weightKg} onChange={(v) => v && set('weightKg', v)} />
          <Num id="ds-tk" label="Goal weight" unit="kg" value={p.targetKg ?? null} onChange={(v) => set('targetKg', v)} />
        </div>
        <Chips label="Activity" items={ACT_CHIPS} value={[p.activity]} onChange={(v) => set('activity', v[0] as Activity)} />
        <Chips label="Goal" items={GOAL_CHIPS} value={[p.goal]} onChange={(v) => set('goal', v[0] as DietGoal)} data="ds-goal" />
        {p.goal !== 'maintain' && <Chips label="Pace" items={[['slow', 'Slow'], ['steady', 'Steady'], ['fast', 'Fast']]} value={[p.pace]} onChange={(v) => set('pace', v[0] as Pace)} />}
        {gp.note && <p className="m-0 rounded-xl border border-gold/40 bg-gold/10 px-3 py-2 text-[13px] leading-snug" data-goal-plan={gp.note}>{GOAL_PLAN_NOTE[gp.note]}</p>}
        {female && <Chips label="Pregnancy" items={[['none', 'Neither'], ['pregnant', 'Pregnant'], ['breastfeeding', 'Breastfeeding']]} value={[p.special]} onChange={(v) => set('special', v[0] as DietProfile['special'])} />}
      </section>

      <section className="card flex flex-col gap-4 p-5" data-diet-food>
        <h2 className="m-0 text-[17px] font-bold">Food</h2>
        <Chips label="How they eat" items={EATS_ALL.map((e) => [e, EATS_NAME[e]])} value={[p.eats]} onChange={(v) => set('eats', v[0] as Eats)} data="ds-eats" />
        <Chips label="Diet style" items={STYLE_CHIPS.map(([k, n]) => [k, n])} value={[p.style]} onChange={(v) => set('style', v[0] as DietProfile['style'])} data="ds-style" />
        <p className="m-0 -mt-2 text-[12px] text-muted">{STYLE_CHIPS.find(([k]) => k === p.style)?.[2]}{care.style && p.style !== care.style ? ` Their health check points to ${care.style === 'lowgi' ? 'low GI' : care.style}.` : ''}</p>
        <Chips label="Regional food" multi items={[['south', 'South Indian (Andhra, Telangana, Tamil, Kerala)'], ['north', 'North Indian'], ['global', 'Continental and global']]}
          value={p.cuisines} onChange={(v) => set('cuisines', (v.length ? v : ['south']) as DietProfile['cuisines'])} data="ds-cuisine" />
        <Chips label="Leave out" multi items={AVOID_CHIPS} value={p.avoid} onChange={(v) => set('avoid', v as DietProfile['avoid'])} />
        <div className="flex flex-wrap items-end gap-4">
          <Chips label="Meals a day" items={[['3', '3'], ['4', '4'], ['5', '5'], ['6', '6']]} value={[String(p.meals)]} onChange={(v) => set('meals', Number(v[0]) || 4)} />
          <label className="flex items-center gap-2 pb-2 text-[13px] font-semibold"><input type="checkbox" className="check" checked={p.fasting} onChange={(e) => set('fasting', e.target.checked)} />Fasting window (16:8)</label>
        </div>
      </section>

      <section className="card flex flex-col gap-4 p-5" data-diet-macros>
        <h2 className="m-0 text-[17px] font-bold">Calories and macros</h2>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
          <Num id="ds-kcal" label="Calories" unit="kcal" value={targets.calories} onChange={(v) => setKcal(v)} />
          <Num id="ds-gkg" label="Protein" unit="g/kg" value={gkg ?? Math.round((targets.protein / p.weightKg) * 10) / 10} onChange={(v) => setGkg(v)} />
          <Num id="ds-fat" label="Fat" unit="% kcal" value={fatPct ?? share(targets.fats, 9)} onChange={(v) => setFatPct(v)} />
          <div className="flex flex-col justify-end text-[13px]"><span className="text-muted">Maintenance</span><b>{t0.tdee} kcal</b></div>
        </div>
        <div className="grid grid-cols-2 gap-2 text-[13px] md:grid-cols-4" data-diet-split>
          <span>Protein <b>{targets.protein} g</b> ({share(targets.protein, 4)}%)</span>
          <span>Carbs <b>{targets.carbs} g</b> ({share(targets.carbs, 4)}%)</span>
          <span>Fats <b>{targets.fats} g</b> ({share(targets.fats, 9)}%)</span>
          <span>Fibre {targets.fibre} g · water {(targets.waterMl / 1000).toFixed(1)} L</span>
        </div>
        {(kcal != null || gkg != null || fatPct != null) && <button type="button" className="link-btn self-start text-[12px]" onClick={() => { setKcal(null); setGkg(null); setFatPct(null) }}>Back to the worked-out numbers</button>}
        <div className="flex flex-col gap-2 rounded-xl border border-line p-3" data-cycling>
          <label className="flex items-center gap-2 text-[14px] font-semibold"><input type="checkbox" className="check" checked={cycle} onChange={(e) => setCycle(e.target.checked)} data-cycle-on />Training and rest days (carb cycling)</label>
          {cycle && <>
            <div className="flex flex-wrap gap-1.5">{WD.map((w, i) => (
              <button key={w} type="button" aria-pressed={trainDays.includes(i + 1)} onClick={() => setTrainDays((x) => (x.includes(i + 1) ? x.filter((y) => y !== i + 1) : [...x, i + 1].sort()))}
                className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${trainDays.includes(i + 1) ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{w}</button>))}</div>
            <div className="grid grid-cols-2 gap-3">
              <Num id="ds-up" label="Training days: more" unit="%" value={up} onChange={(v) => setUp(Math.min(40, Math.max(0, v ?? 0)))} />
              <Num id="ds-down" label="Rest days: less" unit="%" value={down} onChange={(v) => setDown(Math.min(40, Math.max(0, v ?? 0)))} />
            </div>
            <p className="m-0 text-[12px] text-muted">Training days {trainT.calories} kcal, carbs {trainT.carbs} g · rest days {restT.calories} kcal, carbs {restT.carbs} g. Protein stays {targets.protein} g every day.</p>
          </>}
          <label className="flex flex-wrap items-center gap-2 text-[13px] font-semibold" htmlFor="ds-wat">They train at
            <input id="ds-wat" type="time" className="input h-10 w-32" value={workoutAt} onChange={(e) => setWorkoutAt(e.target.value)} /></label>
          {timing && <p className="m-0 text-[12px]" data-timing>Before training: <b>{timing.pre ?? '—'}</b>, carbs and some protein 60–90 min before. After: <b>{timing.post ?? '—'}</b>, protein and carbs within 2 hours.</p>}
        </div>
        {careLine.length > 0 && <p className="m-0 text-[13px]" data-diet-care>For {first}'s health: {careLine.join('; ')}.</p>}
        {care.notes.length > 0 && <Notice tone="warn"><ul className="m-0 flex list-none flex-col gap-1 p-0">{care.notes.map((n) => <li key={n}>{n}</li>)}</ul></Notice>}
        <label className="flex items-center gap-2 text-[13px] font-semibold"><input type="checkbox" className="check" checked={same} onChange={(e) => setSame(e.target.checked)} />The same menu every day</label>
        <button type="button" className="btn-gold self-start px-6" disabled={!foods.data} onClick={generate} data-generate-diet><Icon name="sparkle" size={16} />{rows ? 'Make it again' : 'Make the diet'}</button>
      </section>

      <section className="card flex flex-col gap-3 p-5" data-supplements>
        <h2 className="m-0 text-[17px] font-bold">Supplements</h2>
        <ul className="m-0 flex list-none flex-col gap-2 p-0">
          {SUPPS.map((x) => {
            const on = supps.find((y) => y.id === x.id)
            const why = suggestion(x.id, guard, p.eats)
            const c = suppCareFor(x.id)
            return (
              <li key={x.id} className={`flex flex-col gap-2 rounded-xl border p-3 ${on ? 'border-gold' : 'border-line'}`} data-supp={x.id}>
                <label className="flex items-center gap-2 text-[14px] font-semibold">
                  <input type="checkbox" className="check" checked={!!on} disabled={c?.level === 'critical' && !on} onChange={() => pickSupp(x)} />{x.name}
                </label>
                {(why || c) && <div className="flex flex-col gap-0.5 ps-7 text-[12px] leading-snug">
                  {why && <span className="text-muted" data-supp-suggested>Suggested: {why}</span>}
                  {c && <span className={c.level === 'critical' ? 'font-semibold text-red' : 'text-amber'} data-supp-care={c.level}>{c.text}</span>}
                </div>}
                {on && <div className="grid grid-cols-1 gap-2 md:grid-cols-2">
                  <input className="input h-10" aria-label={`${x.name} dose`} value={on.dose} maxLength={120} onChange={(e) => setSupps((s) => s.map((y) => (y.id === x.id ? { ...y, dose: e.target.value } : y)))} />
                  <input className="input h-10" aria-label={`${x.name} when`} value={on.when} maxLength={160} onChange={(e) => setSupps((s) => s.map((y) => (y.id === x.id ? { ...y, when: e.target.value } : y)))} />
                </div>}
              </li>
            )
          })}
        </ul>
      </section>

      {rows && (
        <>
          {!same && (
            <div role="tablist" aria-label="Day" className="flex gap-1 overflow-x-auto">
              {WD.map((w, i) => <button key={w} type="button" role="tab" aria-selected={day === i + 1} onClick={() => setDay(i + 1)}
                className={`shrink-0 rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${day === i + 1 ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{w}{cycle ? (trainDays.includes(i + 1) ? ' · T' : ' · R') : ''}</button>)}
            </div>
          )}
          <p className="m-0 text-[13px]" data-diet-sum>{cycle && !same ? <span className="chip me-2">{trainDays.includes(day) ? 'Training day' : 'Rest day'}</span> : null}<b>{Math.round(sum.k)} kcal</b> of {tDay.calories} · protein {Math.round(sum.p)} of {tDay.protein} g · carbs {Math.round(sum.c)} of {tDay.carbs} g · fats {Math.round(sum.f)} of {tDay.fats} g</p>
          {meals.map((meal) => {
            const mr = shown.filter(({ r }) => r.meal === meal)
            const mt = mr.reduce((a, { r }) => ({ kcal: a.kcal + r.calories, protein: a.protein + r.protein, carbs: a.carbs + r.carbs, fats: a.fats + r.fats }), { kcal: 0, protein: 0, carbs: 0, fats: 0 })
            const rec = recipes[keyFor(meal)]
            return (
              <section key={meal} className="card flex flex-col gap-2 p-4" data-meal={meal}>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <h3 className="m-0 text-[15px] font-bold">{meal}{mr[0]?.r.meal_time ? <span className="font-normal text-muted"> · {mr[0].r.meal_time.slice(0, 5)}</span> : null}
                    {timing?.pre === meal && <span className="chip ms-2 text-[10px]">Before training</span>}{timing?.post === meal && <span className="chip ms-2 text-[10px]">After training</span>}</h3>
                  <button type="button" className="btn btn-sm" onClick={() => setRecipeFor({ key: keyFor(meal), meal, t: { kcal: Math.round(mt.kcal), protein: Math.round(mt.protein), carbs: Math.round(mt.carbs), fats: Math.round(mt.fats) } })} data-meal-recipe={meal}>
                    <Icon name="plate" size={15} />{rec ? 'Change recipe' : 'Add a recipe'}</button>
                </div>
                {mr.map(({ r, i }) => (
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
                {rec && (
                  <div className="flex flex-col gap-1 rounded-xl bg-surface-2 p-3 text-[13px]" data-attached-recipe={rec.name}>
                    <div className="flex items-center justify-between gap-2"><b>Recipe: {rec.name}</b>
                      <button type="button" className="link-btn text-[12px]" onClick={() => setRecipes((x) => { const y = { ...x }; delete y[keyFor(meal)]; return y })}>Remove</button></div>
                    <span className="text-muted">{rec.lines.map((l) => `${l.name} ${l.label}`).join(' · ')}</span>
                    <span className="tabular-nums">{rec.kcal} kcal · P {rec.protein} · C {rec.carbs} · F {rec.fats}</span>
                  </div>
                )}
              </section>
            )
          })}
          <section className="card flex flex-col gap-3 p-5">
            <h2 className="m-0 text-[17px] font-bold">Send to {first}</h2>
            <div className="grid grid-cols-2 gap-3">
              <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ds-start">Starts<input id="ds-start" type="date" className="input" value={start} min={today} onChange={(e) => setStart(e.target.value)} /></label>
              <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ds-ends">Ends (leaves their app after this day)<input id="ds-ends" type="date" className="input" value={ends} min={start} onChange={(e) => setEnds(e.target.value)} /></label>
            </div>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ds-note">Your note to {first}<textarea id="ds-note" className="input" rows={2} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} placeholder="Swap any meal for one at the same calories. Send me a photo of your plate once a day." /></label>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="ds-instr">Guidance (shown with the diet)<textarea id="ds-instr" className="input" rows={4} maxLength={3000} value={instructions} onChange={(e) => setInstructions(e.target.value)} /></label>
            {(supps.length > 0 || Object.keys(recipes).length > 0 || timing || cycle) && (
              <p className="m-0 text-[12px] text-muted" data-extras-summary>Also sent: {[supps.length ? `${supps.length} supplement${supps.length === 1 ? '' : 's'}` : null, Object.keys(recipes).length ? `${Object.keys(recipes).length} recipe${Object.keys(recipes).length === 1 ? '' : 's'}` : null,
                timing ? `training at ${timing.workout_at}` : null, cycle && !same ? 'training and rest days' : null].filter(Boolean).join(', ')}.</p>
            )}
            {dietFixed.length > 0 && (
              <Notice tone="success"><span data-diet-auto-fixed={dietFixed.length}>The diet check fixed {dietFixed.length} point{dietFixed.length === 1 ? '' : 's'} by itself, for {first}'s health: {dietFixed.slice(0, 3).map((x) => x.replace(/\.$/, '')).join('; ')}{dietFixed.length > 3 ? ` and ${dietFixed.length - 3} more` : ''}.</span></Notice>
            )}
            <PlanCheckPanel findings={allFindings} answers={check.answers} setAnswers={check.setAnswers} seen={check.seen} onFix={fixAll} who={first} />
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
      <Sheet open={!!recipeFor} onClose={() => setRecipeFor(null)} title={recipeFor ? `Recipe for ${recipeFor.meal}` : ''}>
        {recipeFor && (
          <div className="flex flex-col gap-2" data-recipe-pick>
            <p className="m-0 text-[13px] text-muted">Weighed to the gram for this meal: {recipeFor.t.kcal} kcal, P {recipeFor.t.protein} g, C {recipeFor.t.carbs} g, F {recipeFor.t.fats} g. Only recipes that keep to {first}'s food rules.</p>
            {recipesFor(kindOf(recipeFor.meal), recipeFor.t, { eats: p.eats, guard, premium: true, cuisines: p.cuisines }).slice(0, 10).map((m) => (
              <button key={m.recipe.id} type="button" className="flex flex-col gap-1 rounded-xl border border-line p-3 text-left" data-recipe-option={m.recipe.id}
                onClick={() => { setRecipes((x) => ({ ...x, [recipeFor.key]: toRecipeExtra(m) })); setRecipeFor(null); toast('Recipe added to the meal') }}>
                <span className="flex flex-wrap items-center gap-1.5 font-semibold">{m.recipe.name}{m.recipe.best && <span className="chip text-[10px]">Best</span>}</span>
                <span className="text-[12px] tabular-nums text-muted">{m.kcal} kcal · P {m.protein} · C {m.carbs} · F {m.fats} · {m.lines.map((l) => `${l.name.split(',')[0]} ${l.label}`).join(', ')}</span>
              </button>
            ))}
          </div>
        )}
      </Sheet>
    </div>
  )
}

const EATS_ALL: Eats[] = ['anything', 'nonveg', 'egg', 'veg', 'vegan', 'pescatarian', 'jain', 'halal']
const EATS_NAME: Record<Eats, string> = { anything: 'Everything', nonveg: 'Non-veg', egg: 'Eggetarian', veg: 'Vegetarian', vegan: 'Vegan', pescatarian: 'Fish, no meat', jain: 'Jain', halal: 'Halal' }
const ACT_CHIPS: [string, string][] = [['sedentary', 'Sits most of the day'], ['light', 'Light (trains 1–3 days)'], ['moderate', 'Active (3–5 days)'], ['active', 'Very active (6–7)'], ['athlete', 'Athlete (twice a day)']]
const GOAL_CHIPS: [string, string][] = [['lose', 'Lose fat'], ['recomp', 'Lose fat, build muscle'], ['maintain', 'Stay as they are'], ['muscle', 'Build muscle'], ['gain', 'Gain weight']]
const STYLE_CHIPS: [string, string, string][] = [
  ['balanced', 'Balanced', 'Carbs, protein and fats in the usual shares.'], ['highprotein', 'High protein', 'More protein to keep muscle and stay full.'],
  ['lowcarb', 'Low carb', 'About a fifth of calories from carbs; more protein and fat.'], ['keto', 'Keto', 'Under 30 g carbs a day; mostly fat. Not with diabetes medicines, kidney disease or pregnancy.'],
  ['mediterranean', 'Mediterranean', 'Olive oil, fish, pulses, vegetables and nuts.'], ['lowgi', 'Low GI', 'Slow carbs (millets, brown rice, dal) for steady blood sugar.'],
  ['paleo', 'Paleo', 'Meat, fish, eggs, vegetables, fruit and nuts; no grains, dairy or pulses.'],
]
const AVOID_CHIPS: [string, string][] = [['gluten', 'Gluten'], ['dairy', 'Dairy'], ['nuts', 'Tree nuts'], ['peanut', 'Peanuts'], ['soy', 'Soy'], ['egg', 'Egg'], ['fish', 'Fish'], ['shellfish', 'Shellfish']]
const GOAL_TITLE: Record<DietGoal, string> = { lose: 'Fat loss', recomp: 'Recomposition', maintain: 'Balanced', muscle: 'Muscle', gain: 'Weight gain' }
const DIET_GOAL_NAME: Record<DietGoal, string> = { lose: 'Fat Loss', recomp: 'Body Recomposition', maintain: 'General Fitness', muscle: 'Muscle Gain', gain: 'Weight Gain' }
const GOAL_PLAN_NOTE: Record<string, string> = {
  recomp: 'Recomposition: calories a little under maintenance, protein about 2.2 g per kg, with strength training, so fat comes off while muscle grows.',
  muscleCut: 'The goal weight is below their weight, so this is a lean cut that keeps building muscle: calories under maintenance, protein about 2.2 g per kg, strength training.',
  recompCut: 'The goal weight is well below their weight, so the cut is bigger, with protein kept high to keep and build muscle.',
  loseUp: 'The goal weight is above their weight while losing fat, so this is a recomposition: lose fat and build muscle.',
  gainDown: 'The goal weight is below their weight, so this plans a steady loss instead of a gain.',
  maintainMove: 'The goal weight differs from their weight, so this moves them toward it slowly.',
}
const toRecipeExtra = (m: Made): RecipeExtra => ({
  name: m.recipe.name, kcal: m.kcal, protein: m.protein, carbs: m.carbs, fats: m.fats, steps: m.recipe.steps, why: m.recipe.why ?? null,
  lines: m.lines.map((l) => ({ name: l.name, label: l.label, kcal: l.kcal, protein: l.protein, carbs: l.carbs, fats: l.fats })),
})

/** Chips to pick one (or several) of a few choices. */
function Chips({ label, items, value, onChange, multi, data }: { label: string; items: [string, string][]; value: string[]; onChange: (v: string[]) => void; multi?: boolean; data?: string }) {
  return (
    <fieldset className="m-0 flex flex-col gap-1.5 border-0 p-0" data-chips={data}>
      <legend className="mb-1 text-[13px] font-semibold">{label}</legend>
      <div className="flex flex-wrap gap-1.5">
        {items.map(([k, name]) => {
          const on = value.includes(k)
          return <button key={k} type="button" aria-pressed={on} data-chip={k} onClick={() => onChange(multi ? (on ? value.filter((x) => x !== k) : [...value, k]) : [k])}
            className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${on ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{name}</button>
        })}
      </div>
    </fieldset>
  )
}
