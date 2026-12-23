import { Fragment, useState, type ReactNode } from 'react'
import { useSwitches } from '../../lib/switches'
import { mealName } from '../../lib/mealName'
import { Link, useLocation } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import { useStudio } from '../../db/studio'
import {
  clock, dietForDay, getDietPlan, getWorkoutPlan, groupMeals, memberPlans, planDayFor, tickExercise, totals, workoutLogs, type DietItem, type WorkoutItem,
} from '../../db/training'
import { fmtDay, studioToday } from '../../lib/dates'
import { isoWeekday } from '../../lib/format'
import { Notice } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading, Sheet } from '../../components/ui'
import { n1, useTrainingLists } from '../staff/training/common'
import { foodLogs, logFood, untickPlanItem } from '../../db/health'
import { FoodList, ProgressBar, useAppFlag } from './Health'
import { LatestValues, MeasurementForm, MeasurementHistory, ProgressPhotos, useMeasurements } from '../staff/training/progress'
import { followPlan, myOwnPlans } from '../../db/ownPlans'
import { MuscleWeek, WorkoutBuilder } from './OwnPlans'
import { DietBuilder } from './DietMaker'
import { findExercise, useLibrary } from '../../lib/library'
import type { LibExercise } from '../../data/exercises'
import { MoveFigure } from '../../components/MoveFigure'
import { ExerciseSheet } from '../../components/ExerciseSheet'
import { ExerciseLine, SetLogger } from '../../components/SetLogger'
import { BeforeAfter, MeasurementTrend, Streaks } from '../../components/ProgressViews'
import { exerciseStats, exKey } from '../../db/sets'
import { myCoachPlans } from '../../db/coaching'
import { CoachCover, CoachEnded } from '../../components/CoachCover'
import { saveFoodPrefs, useHealthCheck } from '../../db/healthCheck'
import type { RecipeExtra } from '../../db/coaching'
import { parse } from '../../lib/assistant'
import { ProgramSlot } from './Home'

// Member app › Plan: today's workout (tick each exercise off), the diet for each day of the week,
// and progress (measurements, weight chart, photos). App Settings › On/Off Permission decide what shows.

type Tab = 'workout' | 'diet' | 'progress'
const WD = ['wd1', 'wd2', 'wd3', 'wd4', 'wd5', 'wd6', 'wd7']

function Chips<T extends string | number>({ items, value, onChange, label, mark, markLabel, fill }: {
  items: { v: T; label: string }[]; value: T; onChange: (v: T) => void; label: string; mark?: T | null; markLabel?: string
  /** Share the row equally (the seven weekdays fit a phone without scrolling). */
  fill?: boolean
}) {
  return (
    <div role="tablist" aria-label={label} className={fill ? 'grid grid-cols-7 gap-1' : 'flex gap-1.5 overflow-x-auto pb-1'}>
      {items.map((it) => (
        <button key={String(it.v)} type="button" role="tab" aria-selected={value === it.v} onClick={() => onChange(it.v)}
          className={`relative shrink-0 rounded-full border py-1.5 text-[13px] font-semibold ${fill ? 'px-0' : 'px-3.5'} ${value === it.v ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>
          {it.label}{mark === it.v && <><span className="absolute top-0.5 right-1.5 text-[10px]" aria-hidden="true">•</span><span className="sr-only"> ({markLabel})</span></>}
        </button>
      ))}
    </div>
  )
}

export default function MemberPlan() {
  const { t } = useTranslation()
  const toastOwn = useToast()
  const me = useMe()
  const { data: studio } = useStudio()
  const app = ((studio?.settings as unknown as { app?: Record<string, unknown> })?.app ?? {}) as Record<string, unknown>
  // App Permission and Fitness Center switches (part 83).
  const sw = useSwitches()
  const workoutOn = sw.workout
  const dietOn = sw.diet
  const canEditMeal = sw.app('can_edit_meal')
  const asked = new URLSearchParams(useLocation().search).get('tab') as Tab | null
  const [tab, setTab] = useState<Tab>(asked && ['workout', 'diet', 'progress'].includes(asked) ? asked : workoutOn ? 'workout' : dietOn ? 'diet' : 'progress')
  const memberId = me.memberId ?? ''
  const plans = useQuery({ queryKey: ['member-plans', memberId], queryFn: () => memberPlans(memberId), enabled: !!memberId })
  const own = useQuery({ queryKey: ['my-own-plans'], queryFn: myOwnPlans, enabled: !!memberId })
  const coach = useQuery({ queryKey: ['my-coach-plans'], queryFn: myCoachPlans, enabled: !!memberId })
  const [build, setBuild] = useState<'workout' | 'diet' | null>(null)
  const qc = useQueryClient()
  // One plan to follow at a time: their own, or back to their coach's.
  const follow = useMutation({
    mutationFn: (v: { kind: 'workout' | 'diet'; plan: string }) => followPlan(v.kind, v.plan),
    onSuccess: async () => { await Promise.all([qc.invalidateQueries({ queryKey: ['member-plans'] }), qc.invalidateQueries({ queryKey: ['my-own-plans'] }), qc.invalidateQueries({ queryKey: ['my-coach-plans'] })]); toastOwn(t('own.switched')) },
    onError: (e: Error) => toastOwn(e.message),
  })
  if (!memberId) return <div className="px-5 pt-6"><Notice>{t('plan.noMember')}</Notice></div>
  const tabs: { v: Tab; label: string }[] = [
    ...(workoutOn ? [{ v: 'workout' as const, label: t('plan.workout') }] : []),
    ...(dietOn ? [{ v: 'diet' as const, label: t('plan.diet') }] : []),
    { v: 'progress', label: t('plan.progress') },
  ]
  const w = plans.data?.workouts.find((x) => x.active)
  const d = plans.data?.diets.find((x) => x.active)
  const o = own.data
  // A plan the coach made for them in the coach studio (an end date or a note) gets the coach's cover.
  const cw = coach.data?.workout && w && coach.data.workout.plan_id === w.plan_id && (coach.data.workout.ends || coach.data.workout.note) ? coach.data.workout : null
  const cd = coach.data?.diet && d && coach.data.diet.plan_id === d.plan_id && (coach.data.diet.ends || coach.data.diet.note) ? coach.data.diet : null
  // The other plan they could follow instead of today's: their own, or their coach's last one.
  const altW = o?.workout && !o.workout.active ? { plan: o.workout.id!, label: t('own.followMine') }
    : o?.coach_workout && !o.coach_workout.active ? { plan: o.coach_workout.plan_id, label: t('own.backToCoach') } : null
  const altD = o?.diet && !o.diet.active ? { plan: o.diet.id!, label: t('own.followMine') }
    : o?.coach_diet && !o.coach_diet.active ? { plan: o.coach_diet.plan_id, label: t('own.backToCoach') } : null
  return (
    <div className="flex flex-col gap-4 px-5 pt-6 pb-6 lg:mx-auto lg:max-w-[720px]">
      <h1 className="title text-[36px]">{t('nav.plan')}</h1>
      <Chips items={tabs} value={tab} onChange={setTab} label={t('nav.plan')} />
      {plans.isLoading ? <Loading /> : plans.error ? <Notice tone="error">{(plans.error as Error).message}</Notice> : (
        <>
          {tab === 'workout' && (
            <>
              <ProgramSlot popups={false} />
              <div className="grid grid-cols-2 gap-2" data-train-links>
                <Link to="/app/train" className="card flex flex-col gap-0.5 border-gold/40 bg-accent-tint p-3.5 no-underline">
                  <span className="flex items-center gap-1.5 text-[15px] font-bold text-ink"><Icon name="bolt" size={16} className="text-gold" />{t('train.title')}</span>
                  <span className="text-[12px] leading-snug text-muted">{t('train.cardSub')}</span>
                </Link>
                <Link to="/app/library" className="card flex flex-col gap-0.5 p-3.5 no-underline">
                  <span className="flex items-center gap-1.5 text-[15px] font-bold text-ink"><Icon name="play" size={15} className="text-gold" />{t('lib.title')}</span>
                  <span className="text-[12px] leading-snug text-muted">{t('lib.cardSub')}</span>
                </Link>
              </div>
              {cw && <CoachCover plan={cw} kind="workout" />}
              {w ? <WorkoutToday key={w.plan_id} memberId={memberId} planId={w.plan_id} weekdays={w.weekdays} pdf={app.show_workout_pdf === true} covered={!!cw} />
                : <><CoachEnded plans={coach.data} kind="workout" /><Empty text={t('plan.noWorkout')} /></>}
              <OwnCta title={o?.workout ? t('own.editWorkout') : t('own.makeWorkout')} sub={o?.workout ? o.workout.name : t('own.workoutSub')} action={o?.workout ? t('own.edit') : t('own.start')}
                onOpen={() => setBuild('workout')} strong={!w} kind="workout"
                alt={altW && <button type="button" className="link-btn text-[13px]" disabled={follow.isPending} onClick={() => follow.mutate({ kind: 'workout', plan: altW.plan })}>{altW.label}</button>} />
            </>
          )}
          {tab === 'diet' && (
            <>
              <Link to="/app/recipe-maker" className="card flex items-center gap-3 p-3.5 no-underline" data-recipes-link>
                <Icon name="plate" size={18} className="text-gold" />
                <span className="min-w-0 flex-1"><span className="block text-[15px] font-bold text-ink">{t('rm.title')}</span><span className="block text-[12px] leading-snug text-muted">{t('rm.cardSub')}</span></span>
                <Icon name="chevronRight" size={16} />
              </Link>
              {cd && <CoachCover plan={cd} kind="diet" />}
              {cd && <CoachFoodNotes coach={cd.coach} />}
              {d ? <DietWeek key={d.plan_id} memberId={memberId} planId={d.plan_id} macros={app.show_calories_breakdown !== false} pdf={app.show_diet_pdf === true} covered={!!cd} recipes={cd?.extras?.recipes ?? null} />
                : <><CoachEnded plans={coach.data} kind="diet" /><Empty text={t('plan.noDiet')} /><TodayOtherFood memberId={memberId} title={t('food.today')} /></>}
              {(!o?.diet || canEditMeal) && <OwnCta title={o?.diet ? t('own.editDiet') : t('own.makeDiet')} sub={o?.diet ? o.diet.name : t('own.dietSub')} action={o?.diet ? t('own.edit') : t('own.start')}
                onOpen={() => setBuild('diet')} strong={!d} kind="diet"
                alt={altD && <button type="button" className="link-btn text-[13px]" disabled={follow.isPending} onClick={() => follow.mutate({ kind: 'diet', plan: altD.plan })}>{altD.label}</button>} />}
              <DietDates diets={plans.data?.diets ?? []} past={sw.app('show_diet_plan_history')} coming={sw.app('show_diet_upcoming_plans', false)} />
            </>
          )}
          {tab === 'progress' && <Progress memberId={memberId} />}
        </>
      )}
      <Sheet wide open={build !== null} onClose={() => setBuild(null)} title={build === 'diet' ? t('own.dietTitle') : t('own.workoutTitle')}>
        {build === 'workout' && <WorkoutBuilder initial={o?.workout ?? null} onDone={() => { setBuild(null); toastOwn(t('own.saved')) }} />}
        {build === 'diet' && <DietBuilder initial={o?.diet ?? null} onDone={() => { setBuild(null); toastOwn(t('own.savedDiet')) }} />}
      </Sheet>
    </div>
  )
}

function OwnCta({ title, sub, action, onOpen, strong, kind, alt }: {
  title: string; sub: string; action: string; onOpen: () => void; strong: boolean; kind: 'workout' | 'diet'; alt?: ReactNode
}) {
  return (
    <div className={`card flex items-center justify-between gap-3 p-4 ${strong ? 'border-gold bg-accent-tint' : ''}`} data-own-cta={kind}>
      <div className="flex min-w-0 flex-col gap-0.5">
        <div className="text-[15px] font-bold">{title}</div>
        <div className="text-[13px] leading-snug text-muted">{sub}</div>
        {alt && <div className="mt-1">{alt}</div>}
      </div>
      <button type="button" className={strong ? 'btn-gold btn-sm shrink-0' : 'btn btn-sm shrink-0'} onClick={onOpen} aria-label={title}>
        <Icon name={kind === 'workout' ? 'dumbbell' : 'plate'} size={16} />{action}
      </button>
    </div>
  )
}

const Empty = ({ text }: { text: string }) => <div className="card px-5 py-8 text-center text-[14px] text-muted">{text}</div>

function WorkoutToday({ memberId, planId, weekdays, pdf, covered }: { memberId: string; planId: string; weekdays: number[]; pdf: boolean; covered?: boolean }) {
  const { t } = useTranslation()
  const toast = useToast()
  const qc = useQueryClient()
  const today = studioToday()
  const q = useQuery({ queryKey: ['workout-plan', planId], queryFn: () => getWorkoutPlan(planId) })
  const logs = useQuery({ queryKey: ['workout-logs', memberId, today, 'today'], queryFn: () => workoutLogs(memberId, today, today) })
  const todayDay = q.data ? planDayFor(today, weekdays, q.data.plan.days_per_week) : null
  const [day, setDay] = useState<number | null>(null)
  const lib = useLibrary()
  const [how, setHow] = useState<LibExercise | null>(null)
  const [logging, setLogging] = useState<WorkoutItem | null>(null)
  const names = q.data ? [...new Set(q.data.items.map((i) => i.exercise_name))] : []
  const stats = useQuery({ queryKey: ['exercise-stats', names.join('|')], queryFn: () => exerciseStats(names), enabled: names.length > 0 })
  // A tick shows at once; it is undone if saving fails.
  const [optimistic, setOptimistic] = useState<Record<string, boolean>>({})
  const settle = (id: string) => setOptimistic((o) => { const n = { ...o }; delete n[id]; return n })
  const tick = useMutation({
    mutationFn: ({ item, done }: { item: WorkoutItem; done: boolean }) => tickExercise(memberId, item.id, today, done, item.sets),
    onMutate: ({ item, done }) => setOptimistic((o) => ({ ...o, [item.id]: done })),
    onSuccess: async (_, { item }) => { await qc.invalidateQueries({ queryKey: ['workout-logs', memberId] }); void qc.invalidateQueries({ queryKey: ['muscle-week'] }); settle(item.id) },
    onError: (e: Error, { item }) => { settle(item.id); toast(e.message) },
  })
  if (q.isLoading) return <Loading />
  if (!q.data) return <Notice tone="error">{(q.error as Error)?.message ?? t('plan.noWorkout')}</Notice>
  const { plan, items } = q.data
  const shown = day ?? todayDay ?? 1
  const list = items.filter((i) => i.day === shown)
  const isToday = shown === todayDay
  const done = (i: WorkoutItem) => optimistic[i.id] ?? !!logs.data?.some((l) => l.item_id === i.id && l.date === today)
  const count = list.filter(done).length
  return (
    <div className="flex flex-col gap-4">
      <div className="card flex flex-col gap-1 p-4">
        {!covered && <h2 className="m-0 text-[18px] font-bold">{plan.name}</h2>}
        <p className={`m-0 text-[13px] ${covered ? 'font-semibold' : 'text-muted'}`}>{t('plan.yourDays', { days: [...weekdays].sort().map((x) => t(`plan.${WD[x - 1]}`)).join(' · ') })}</p>
        {!covered && plan.instructions && <p className="m-0 mt-1 text-[13px]">{plan.instructions}</p>}
        {pdf && <a className="link-btn mt-1 self-start text-[13px]" href={`/print/workout/${plan.id}`} target="_blank" rel="noreferrer">{t('plan.pdf')}</a>}
      </div>
      {!todayDay && <Notice>{t('plan.restDay')}</Notice>}
      <Chips items={Array.from({ length: plan.days_per_week }, (_, i) => ({ v: i + 1, label: i + 1 === todayDay ? `${t('plan.day', { n: i + 1 })} · ${t('plan.today')}` : t('plan.day', { n: i + 1 }) }))}
        value={shown} onChange={setDay} label={t('plan.workout')} />
      {isToday && list.length > 0 && <p className="m-0 text-[14px] font-semibold">{t('plan.ticked', { done: count, total: list.length })}</p>}
      {!isToday && list.length > 0 && <p className="m-0 text-[13px] text-muted">{t('plan.onlyToday')}</p>}
      {list.length === 0 ? <Empty text={t('plan.rest')} /> : (
        <ul className="m-0 flex list-none flex-col gap-2 p-0">
          {list.map((i, k) => {
            const on = done(i)
            const what = [i.sets ? t('plan.sets', { n: i.sets, count: i.sets }) : '', i.reps ? t('plan.reps', { n: i.reps }) : '', i.time ? `${Number(i.time)} ${i.time_unit}` : '', i.weight_kg ? `${Number(i.weight_kg)} kg` : ''].filter(Boolean).join(' × ')
            return (<Fragment key={i.id}>
              {i.block && i.block !== list[k - 1]?.block && <li className="px-1 pt-2 text-[14px] font-bold text-gold" data-plan-block>{i.block}</li>}
              <li className={`card flex items-center gap-3 p-3 ${on ? 'opacity-70' : ''}`}>
                <input type="checkbox" className="check shrink-0" aria-label={`${t('plan.markDone')}: ${i.exercise_name}`} checked={on} disabled={!isToday || i.id in optimistic}
                  onChange={(e) => tick.mutate({ item: i, done: e.target.checked })} />
                {(() => { const ex = findExercise(lib.data, i.library_key, i.exercise_name); return ex ? (
                  <button type="button" className="w-14 shrink-0 rounded-xl bg-surface-2" onClick={() => setHow(ex)} aria-label={t('lib.howFor', { name: ex.name })}>
                    <MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} crop label={ex.name} />
                  </button>) : null })()}
                <div className="min-w-0 flex-1">
                  <div className={`font-semibold ${on ? 'line-through' : ''}`}>{i.exercise_name}</div>
                  <div className="text-[13px] text-muted">{what}{i.body_part ? ` · ${t(`part.${i.body_part}`, { defaultValue: i.body_part })}` : ''}</div>
                  {(i.rpe || i.tempo) && <div className="text-[12px] font-semibold text-gold" data-coach-dose>{[i.rpe ? t('plan.effort', { n: i.rpe }) : '', i.tempo ? t('plan.tempo', { v: i.tempo }) : '', i.rest_secs ? t('plan.restSecs', { n: i.rest_secs }) : ''].filter(Boolean).join(' · ')}</div>}
                  {i.notes && <div className="text-[12px] text-muted">{i.notes}</div>}
                  <ExerciseLine stats={stats.data?.[exKey(i.exercise_name)]} />
                </div>
                {isToday && (
                  <button type="button" className="btn btn-sm shrink-0" onClick={() => setLogging(i)} data-log-sets={i.exercise_name}>
                    {stats.data?.[exKey(i.exercise_name)]?.today.length ? t('log.edit') : t('log.logSets')}
                  </button>
                )}
              </li>
            </Fragment>)
          })}
        </ul>
      )}
      <MuscleWeek items={items} />
      <ExerciseSheet ex={how} onClose={() => setHow(null)} />
      <SetLogger open={!!logging} onClose={() => setLogging(null)} name={logging?.exercise_name ?? ''} part={logging?.body_part} itemId={logging?.id}
        timed={!!logging?.time && !logging?.reps} stats={logging ? stats.data?.[exKey(logging.exercise_name)] : undefined}
        planned={{ sets: logging?.sets, reps: logging?.reps, kg: logging?.weight_kg ? Number(logging.weight_kg) : null,
          secs: logging?.time ? Number(logging.time) * (logging.time_unit === 'mins' ? 60 : logging.time_unit === 'hours' ? 3600 : 1) : null }} />
    </div>
  )
}

/** Food I ate today outside my diet plan (or with no plan). */
function TodayOtherFood({ memberId, title }: { memberId: string; title: string }) {
  const today = studioToday()
  const canAdd = useAppFlag('can_add_food', true)
  const logs = useQuery({ queryKey: ['food-logs', memberId, today, today], queryFn: () => foodLogs(memberId, today, today) })
  return <section className="card p-4"><FoodList memberId={memberId} date={today} rows={(logs.data ?? []).filter((l) => !l.plan_item_id)} canAdd={canAdd} title={title} /></section>
}

/** Past diets and diets that start later (App Permission switches, part 83). */
function DietDates({ diets, past, coming }: { diets: { id: string; start_date: string; end_date: string | null; expires_on?: string | null; active: boolean }[]; past: boolean; coming: boolean }) {
  const { t } = useTranslation()
  const today = studioToday()
  const span = (x: { start_date: string; end_date: string | null; expires_on?: string | null }) =>
    `${fmtDay(x.start_date, 'd MMM yyyy')}${(x.expires_on ?? x.end_date) ? ` – ${fmtDay((x.expires_on ?? x.end_date)!, 'd MMM yyyy')}` : ''}`
  const later = coming ? diets.filter((x) => x.start_date > today) : []
  const before = past ? diets.filter((x) => !x.active && x.start_date <= today) : []
  if (!later.length && !before.length) return null
  return (
    <section className="card flex flex-col gap-2 p-4 text-[14px]" data-diet-dates>
      {later.length > 0 && <><h2 className="m-0 text-[15px] font-bold">{t('sw.dietsComing')}</h2>{later.map((x) => <p key={x.id} className="m-0">{span(x)}</p>)}</>}
      {before.length > 0 && <><h2 className="m-0 text-[15px] font-bold">{t('sw.dietsPast')}</h2>{before.slice(0, 6).map((x) => <p key={x.id} className="m-0 text-muted">{span(x)}</p>)}</>}
    </section>
  )
}

function DietWeek({ memberId, planId, macros, pdf, covered, recipes }: { memberId: string; planId: string; macros: boolean; pdf: boolean; covered?: boolean; recipes?: Record<string, RecipeExtra> | null }) {
  const { t } = useTranslation()
  const toast = useToast()
  const qc = useQueryClient()
  const lists = useTrainingLists()
  const today = studioToday()
  const todayW = isoWeekday(today)
  const [w, setW] = useState(todayW)
  const q = useQuery({ queryKey: ['diet-plan', planId], queryFn: () => getDietPlan(planId) })
  const logs = useQuery({ queryKey: ['food-logs', memberId, today, today], queryFn: () => foodLogs(memberId, today, today) })
  // "I ate this" shows at once; it is undone if saving fails.
  const [optimistic, setOptimistic] = useState<Record<string, boolean>>({})
  const settle = (id: string) => setOptimistic((o) => { const n = { ...o }; delete n[id]; return n })
  const tick = useMutation({
    mutationFn: ({ item, done }: { item: DietItem; done: boolean }) =>
      done ? logFood({ memberId, date: today, meal: item.meal, planItemId: item.id, name: item.item_name }).then(() => undefined) : untickPlanItem(memberId, today, item.id),
    onMutate: ({ item, done }) => setOptimistic((o) => ({ ...o, [item.id]: done })),
    onSuccess: async (_, { item }) => { await qc.invalidateQueries({ queryKey: ['food-logs', memberId] }); settle(item.id) },
    onError: (e: Error, { item }) => { settle(item.id); toast(e.message) },
  })
  if (q.isLoading) return <Loading />
  if (!q.data) return <Notice tone="error">{(q.error as Error)?.message ?? t('plan.noDiet')}</Notice>
  const { plan, items } = q.data
  const list = dietForDay(items, w)
  const tot = totals(list)
  const isToday = w === todayW
  const ate = (i: DietItem) => optimistic[i.id] ?? !!logs.data?.some((l) => l.plan_item_id === i.id)
  const eaten = totals((logs.data ?? []).filter((l) => !l.plan_item_id)).calories + list.filter(ate).reduce((a, i) => a + Number(i.calories), 0)
  const line = (x: { calories: number; protein: number; carbs: number; fats: number }) =>
    t('plan.macros', { kcal: Math.round(Number(x.calories)), p: n1(x.protein), c: n1(x.carbs), f: n1(x.fats) })
  return (
    <div className="flex flex-col gap-4">
      {(!covered || pdf) && (
        <div className="card flex flex-col gap-1 p-4">
          {!covered && <h2 className="m-0 text-[18px] font-bold">{plan.name}</h2>}
          {!covered && macros && plan.calories_target && <p className="m-0 text-[13px] text-muted">{t('plan.target', { kcal: plan.calories_target })}</p>}
          {!covered && plan.instructions && <p className="m-0 mt-1 text-[13px]">{plan.instructions}</p>}
          {pdf && <a className="link-btn mt-1 self-start text-[13px]" href={`/print/diet/${plan.id}`} target="_blank" rel="noreferrer">{t('plan.pdf')}</a>}
        </div>
      )}
      <Chips items={WD.map((k, i) => ({ v: i + 1, label: t(`plan.${k}`) }))} value={w} onChange={setW} label={t('plan.diet')} mark={todayW} markLabel={t('plan.today')} fill />
      {macros && list.length > 0 && <p className="m-0 text-[14px] font-semibold">{line(tot)}</p>}
      {isToday && (
        <div className="flex flex-col gap-1.5" aria-live="polite">
          <p className="m-0 text-[14px] font-semibold">{t('food.eatenOf', { eaten: Math.round(eaten), plan: Math.round(plan.calories_target ?? tot.calories) })}</p>
          <ProgressBar value={eaten} max={plan.calories_target ?? tot.calories} label={t('track.food')} />
        </div>
      )}
      {!isToday && list.length > 0 && <p className="m-0 text-[13px] text-muted">{t('food.onlyToday')}</p>}
      {list.length === 0 ? <Empty text={t('plan.noMeals')} /> : groupMeals(list, lists.meals).map((m) => (
        <section key={m.meal} className="card overflow-hidden" aria-label={mealName(m.meal)}>
          <div className="flex items-baseline justify-between gap-2 border-b border-line px-4 py-3">
            <h3 className="m-0 text-[15px] font-bold">{mealName(m.meal)}</h3>
            {m.time && <span className="text-[13px] text-muted">{clock(m.time)}</span>}
          </div>
          <ul className="m-0 flex list-none flex-col p-0">
            {m.items.map((i) => (
              <li key={i.id} className="flex items-start justify-between gap-3 border-b border-line-soft px-4 py-2.5 last:border-b-0">
                {isToday && <input type="checkbox" className="check mt-0.5" aria-label={`${t('food.ate')}: ${i.item_name}`} checked={ate(i)} disabled={i.id in optimistic}
                  onChange={(e) => tick.mutate({ item: i, done: e.target.checked })} />}
                <div className="min-w-0 flex-1">
                  <div className={`font-semibold ${isToday && ate(i) ? 'line-through opacity-70' : ''}`}>{i.item_name}</div>
                  {i.notes && <div className="text-[12px] text-muted">{i.notes}</div>}
                  {macros && <div className="text-[12px] text-muted">{line(i)}</div>}
                </div>
                <span className="shrink-0 text-[13px] text-muted">{i.quantity ? `${Number(i.quantity)} ${i.unit ?? ''}` : ''}</span>
              </li>
            ))}
          </ul>
          {(() => {
            // The coach's recipe for this meal (part 52), and a recipe weighed for the meal's numbers.
            const rec = recipes?.[`${w}|${m.meal}`] ?? recipes?.[m.meal]
            const mt = totals(m.items)
            return (
              <div className="flex flex-col gap-2 border-t border-line px-4 py-3">
                {rec && (
                  <details className="rounded-xl bg-surface-2 px-3 py-2" data-coach-recipe={rec.name}>
                    <summary className="cursor-pointer text-[14px] font-semibold">{t('plan.coachRecipe', { name: rec.name })}</summary>
                    <ul className="m-0 mt-2 flex list-none flex-col gap-1 p-0 text-[13px]">
                      {rec.lines.map((l) => <li key={l.name} className="flex justify-between gap-2"><span>{l.name}</span><b className="tabular-nums">{l.label}</b></li>)}
                    </ul>
                    <p className="m-0 mt-1 text-[12px] tabular-nums text-muted">{rec.kcal} kcal · P {rec.protein} · C {rec.carbs} · F {rec.fats}</p>
                    <ol className="m-0 mt-2 flex list-decimal flex-col gap-1 pl-5 text-[13px]">{rec.steps.map((x) => <li key={x}>{x}</li>)}</ol>
                    {rec.why && <p className="m-0 mt-2 text-[12px] text-muted">{rec.why}</p>}
                  </details>
                )}
                <Link className="text-[13px] font-semibold text-gold no-underline" data-meal-recipe-link={m.meal}
                  to={`/app/recipe-maker?meal=${encodeURIComponent(m.meal)}&kcal=${Math.round(mt.calories)}&p=${Math.round(mt.protein)}&c=${Math.round(mt.carbs)}&f=${Math.round(mt.fats)}&foods=${encodeURIComponent(m.items.map((i) => i.item_name).join('|').slice(0, 300))}`}>
                  {t('rm.forMeal')}</Link>
              </div>
            )
          })()}
        </section>
      ))}
      {isToday && <TodayOtherFood memberId={memberId} title={t('food.other')} />}
    </div>
  )
}

function Progress({ memberId }: { memberId: string }) {
  const { t } = useTranslation()
  const m = useMeasurements(memberId)
  const [adding, setAdding] = useState(false)
  const rows = m.data ?? []
  return (
    <div className="flex flex-col gap-4">
      <button type="button" className="btn-gold self-start px-4" onClick={() => setAdding(true)}><Icon name="plus" size={18} />{t('plan.addMeasurement')}</button>
      {m.isLoading ? <Loading /> : (
        <>
          <Streaks />
          <LatestValues rows={rows} />
          <section className="card flex flex-col gap-2 p-4"><h2 className="m-0 text-[16px] font-bold">{t('progress.trends')}</h2><MeasurementTrend rows={rows} /></section>
          <section className="card flex flex-col gap-2 p-4"><h2 className="m-0 text-[16px] font-bold">{t('progress.beforeAfter')}</h2><BeforeAfter memberId={memberId} rows={rows} /></section>
          <section className="card flex flex-col gap-2 p-4"><h2 className="m-0 text-[16px] font-bold">{t('plan.history')}</h2>
            <MeasurementHistory memberId={memberId} rows={rows} canDelete={(x) => !x.recorded_by} /></section>
          <section className="card flex flex-col gap-2 p-4"><h2 className="m-0 text-[16px] font-bold">{t('plan.photosTitle')}</h2><ProgressPhotos memberId={memberId} /></section>
        </>
      )}
      <Sheet wide open={adding} onClose={() => setAdding(false)} title={t('plan.addMeasurement')}>
        {adding && <MeasurementForm memberId={memberId} onDone={() => setAdding(false)} />}
      </Sheet>
    </div>
  )
}

/** Under a coach's diet: the client tells their coach about food (allergies, foods they don't eat or love, anything else).
 *  Allergies and dislikes go into their health check, so every plan keeps to them; the coach reads it all in the brief. */
function CoachFoodNotes({ coach }: { coach: string | null }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const hc = useHealthCheck()
  const [text, setText] = useState('')
  const [done, setDone] = useState<string | null>(null)
  const save = useMutation({
    mutationFn: async (said: string) => {
      const h = hc.data
      const p: Parameters<typeof saveFoodPrefs>[0] = {}
      for (const a of parse(said)) {
        if (a.kind === 'allergy') p.allergies = [...new Set([...(p.allergies ?? h?.allergies ?? []), ...a.words])]
        else if (a.kind === 'dislike') p.dislikes = [...new Set([...(p.dislikes ?? h?.dislikes ?? []), ...a.words])]
        else if (a.kind === 'like') p.likes = [...new Set([...(p.likes ?? h?.likes ?? []), ...a.words])]
      }
      p.food_notes = [h?.food_notes, said].filter(Boolean).join('\n').slice(0, 1000)
      await saveFoodPrefs(p)
    },
    onSuccess: async () => { setText(''); setDone(t('plan.foodNoteSaved', { coach: coach ?? t('coach.yourCoach') })); await qc.invalidateQueries({ queryKey: ['health-check'] }) },
    onError: (e: Error) => setDone(e.message),
  })
  if (!hc.data) return null
  return (
    <form className="card flex flex-col gap-2 p-4" data-coach-food-notes onSubmit={(e) => { e.preventDefault(); if (text.trim()) save.mutate(text.trim()) }}>
      <label htmlFor="cfn" className="text-[14px] font-bold">{t('plan.foodNoteQ', { coach: coach ?? t('coach.yourCoach') })}</label>
      <p className="m-0 text-[12px] text-muted">{t('plan.foodNoteHint')}</p>
      <div className="flex gap-2">
        <input id="cfn" className="input h-11 min-w-0 flex-1" maxLength={300} value={text} onChange={(e) => { setText(e.target.value); setDone(null) }} placeholder={t('plan.foodNotePh')} />
        <button type="submit" className="btn btn-sm shrink-0" disabled={save.isPending || !text.trim()} data-food-note-send>{t('ai.send')}</button>
      </div>
      {done && <p className="m-0 text-[13px] text-green" role="status">{done}</p>}
    </form>
  )
}
