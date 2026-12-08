import { useMemo, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import type { Food } from '../../db/training'
import type { LibExercise } from '../../data/exercises'
import { pickFoods, myGoals } from '../../db/health'
import {
  GOAL_NAME, MEAL_TIME, goalCode, myMuscleWeek, r1, saveMyDiet, saveMyWorkout,
  type GoalCode, type LevelCode, type OwnDiet, type OwnDietItem, type OwnWorkout, type OwnWorkoutItem,
} from '../../db/ownPlans'
import { DOSE, canDo, findExercise, kitTags, makeWeek, planItem, plannedSets, saveKit, savedKit, spreadDays, useLibrary, type KitId } from '../../lib/library'
import { MoveFigure } from '../../components/MoveFigure'
import { ExerciseSheet } from '../../components/ExerciseSheet'
import { KitPicker } from '../../components/KitPicker'
import { BarcodeAdd } from '../../components/BarcodeFood'
import { Notice, TextInput } from '../../components/controls'
import { Icon, Loading } from '../../components/ui'
import { haptic } from '../../lib/haptics'
import { useTrainingLists } from '../staff/training/common'

// Member app › Plan: the client's own workout plan (goal, level, days → a week made for them, then theirs to change) and
// own diet plan (meals from the food list, against a calorie target), and the week's sets by muscle.

const GOALS: GoalCode[] = ['fat', 'muscle', 'strength', 'endurance', 'general']
const LEVELS: LevelCode[] = ['Beginner', 'Intermediate', 'Advanced']
const WD = ['wd1', 'wd2', 'wd3', 'wd4', 'wd5', 'wd6', 'wd7']
const num = (v: string) => (v.trim() === '' || Number.isNaN(Number(v)) ? null : Number(v))

function Pills<T extends string | number>({ items, value, onChange, label }: { items: { v: T; label: string }[]; value: T | T[]; onChange: (v: T) => void; label: string }) {
  const on = (v: T) => (Array.isArray(value) ? value.includes(v) : value === v)
  return (
    <div role="group" aria-label={label} className="flex flex-wrap gap-1.5">
      {items.map((it) => (
        <button key={String(it.v)} type="button" aria-pressed={on(it.v)} onClick={() => { haptic('select'); onChange(it.v) }}
          className={`rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${on(it.v) ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{it.label}</button>
      ))}
    </div>
  )
}

// Sets this week by muscle ---------------------------------------------------------------------------------------------------
/** Sets done this week for each muscle, against the sets the plan has for it (a guide of 10–20 a week for growth). */
export function MuscleWeek({ items }: { items: { body_part: string | null; sets: number | null; exercise_type?: string | null }[] }) {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['muscle-week'], queryFn: myMuscleWeek })
  const planned = useMemo(() => plannedSets(items), [items])
  const done = new Map((q.data ?? []).map((x) => [x.part, x.sets]))
  const parts = [...new Set([...planned.keys(), ...done.keys()])].filter((p) => p !== 'Cardio')
    .sort((a, b) => (planned.get(b) ?? 0) - (planned.get(a) ?? 0) || a.localeCompare(b))
  if (q.isLoading || parts.length === 0) return null
  return (
    <section className="card flex flex-col gap-3 p-4" aria-labelledby="mw-h" data-muscle-week>
      <div className="flex items-baseline justify-between gap-2">
        <h2 id="mw-h" className="m-0 text-[16px] font-bold">{t('own.muscles')}</h2>
        <span className="text-[12px] text-muted">{t('own.musclesSub')}</span>
      </div>
      <ul className="m-0 grid list-none grid-cols-2 gap-x-5 gap-y-3 p-0">
        {parts.map((p) => {
          const d = done.get(p) ?? 0
          const goal = planned.get(p) ?? 0
          const max = Math.max(goal, d, 1)
          return (
            <li key={p} className="flex flex-col gap-1" data-muscle={p}>
              <div className="flex items-baseline justify-between gap-2 text-[13px]">
                <span className="min-w-0 truncate font-semibold">{p}</span>
                <span className="shrink-0 tabular-nums text-muted">{goal ? `${d}/${goal}` : t('own.setsDone', { count: d })}</span>
              </div>
              <div className="relative h-2 overflow-hidden rounded-full bg-surface-3" aria-hidden="true">
                <div className={`h-full rounded-full ${goal && d >= goal ? 'bg-green' : 'bg-gold'}`} style={{ width: `${Math.min(1, d / max) * 100}%`, transition: 'width .5s cubic-bezier(.2,.8,.2,1)' }} />
              </div>
            </li>
          )
        })}
      </ul>
    </section>
  )
}

// Workout --------------------------------------------------------------------------------------------------------------------
function ExercisePicker({ library, kit, onPick, onClose }: { library: LibExercise[]; kit: KitId[]; onPick: (e: LibExercise) => void; onClose: () => void }) {
  const { t } = useTranslation()
  const parts = useMemo(() => [...new Set(library.map((e) => e.part))].sort(), [library])
  const [part, setPart] = useState<string>('')
  const [q, setQ] = useState('')
  const [mine, setMine] = useState(true)
  const tags = useMemo(() => kitTags(kit), [kit])
  const list = library.filter((e) => (!part || e.part === part) && (!mine || canDo(e, tags)) && (!q || e.name.toLowerCase().includes(q.toLowerCase()))).slice(0, 80)
  return (
    <div className="flex flex-col gap-3 rounded-2xl border border-line bg-surface-2 p-3" data-exercise-picker>
      <div className="flex items-center gap-2">
        <TextInput small value={q} onChange={setQ} placeholder={t('own.searchExercise')} ariaLabel={t('own.searchExercise')} />
        <button type="button" className="btn btn-sm" onClick={onClose}>{t('own.done')}</button>
      </div>
      <label className="flex items-center gap-2 text-[13px] font-semibold"><input type="checkbox" className="check" checked={mine} onChange={(e) => setMine(e.target.checked)} />{t('lib.onlyMine')}</label>
      <div className="flex gap-1.5 overflow-x-auto pb-1">
        {['', ...parts].map((p) => (
          <button key={p || 'all'} type="button" aria-pressed={part === p} onClick={() => setPart(p)}
            className={`shrink-0 rounded-full border px-3 py-1 text-[12px] font-semibold ${part === p ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{p ? t(`part.${p}`, { defaultValue: p }) : t('own.allMuscles')}</button>
        ))}
      </div>
      <ul className="m-0 flex max-h-80 list-none flex-col overflow-y-auto p-0">
        {list.map((e) => (
          <li key={e.id}>
            <button type="button" className="flex w-full items-center gap-3 border-b border-line-soft px-1 py-2 text-left" onClick={() => { haptic('tap'); onPick(e) }}>
              <span className="w-12 shrink-0"><MoveFigure anim={e.anim} primary={e.primary} secondary={e.secondary} at={0.5} crop label={e.name} /></span>
              <span className="min-w-0 flex-1"><span className="block text-[14px] font-semibold">{e.name}</span><span className="text-[12px] text-muted">{t(`part.${e.part}`, { defaultValue: e.part })} · {e.equip.length ? e.equip.map((x) => t(`equip.${x}`)).join(', ') : t('equip.none')}</span></span>
              <Icon name="plus" size={18} />
            </button>
          </li>
        ))}
      </ul>
    </div>
  )
}

export function WorkoutBuilder({ initial, onDone }: { initial: OwnWorkout | null; onDone: () => void }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const lib = useLibrary()
  const library = lib.data ?? []
  const [kit, setKit] = useState<KitId[]>(savedKit)
  const [how, setHow] = useState<LibExercise | null>(null)
  const [goal, setGoal] = useState<GoalCode>(goalCode(initial?.goal))
  const [level, setLevel] = useState<LevelCode>((initial?.level as LevelCode) || 'Intermediate')
  const [days, setDays] = useState<number[]>(initial?.weekdays?.length ? initial.weekdays : [1, 3, 5])
  const [name, setName] = useState(initial?.name ?? '')
  const [items, setItems] = useState<OwnWorkoutItem[]>(initial?.items ?? [])
  const [day, setDay] = useState(1)
  const [picking, setPicking] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const n = days.length
  const save = useMutation({
    mutationFn: () => saveMyWorkout({ id: initial?.id, name: name.trim() || t('own.myWorkoutName', { goal: t(`own.goalShort.${goal}`) }), goal: GOAL_NAME[goal], level, weekdays: [...days].sort(), items: items.filter((i) => i.day <= n) }),
    onSuccess: async () => {
      haptic('success')
      await Promise.all([qc.invalidateQueries({ queryKey: ['member-plans'] }), qc.invalidateQueries({ queryKey: ['my-own-plans'] }), qc.invalidateQueries({ queryKey: ['workout-plan'] })])
      onDone()
    },
    onError: (e: Error) => { haptic('error'); setErr(e.message) },
  })
  const make = () => {
    const made = makeWeek(library, goal, level, n, kitTags(kit))
    setItems(made); setDay(1); haptic('success')
  }
  const toggleDay = (d: number) => setDays((x) => (x.includes(d) ? (x.length > 1 ? x.filter((y) => y !== d) : x) : x.length >= 6 ? x : [...x, d].sort()))
  const setCount = (c: number) => setDays(spreadDays(c))
  const list = items.map((it, idx) => ({ it, idx })).filter(({ it }) => it.day === day)
  const edit = (idx: number, patch: Partial<OwnWorkoutItem>) => setItems((xs) => xs.map((x, i) => (i === idx ? { ...x, ...patch } : x)))
  const move = (idx: number, by: -1 | 1) => setItems((xs) => {
    const same = xs.map((x, i) => ({ x, i })).filter(({ x }) => x.day === xs[idx].day).map(({ i }) => i)
    const k = same.indexOf(idx); const j = same[k + by]
    if (j === undefined) return xs
    const out = [...xs]; [out[idx], out[j]] = [out[j], out[idx]]; return out
  })
  if (lib.isLoading) return <Loading />
  const dose = DOSE[goal]
  return (
    <div className="flex flex-col gap-5" data-workout-builder>
      <section className="flex flex-col gap-2">
        <h3 className="m-0 text-[14px] font-bold">{t('own.goalQ')}</h3>
        <Pills items={GOALS.map((g) => ({ v: g, label: t(`own.goal.${g}`) }))} value={goal} onChange={setGoal} label={t('own.goalQ')} />
        <p className="m-0 text-[12px] text-muted">{t(`own.goalHow.${goal}`, { sets: dose.sets, reps: dose.reps, rest: dose.rest, cardio: dose.cardio })}</p>
      </section>
      <section className="flex flex-col gap-2">
        <h3 className="m-0 text-[14px] font-bold">{t('own.levelQ')}</h3>
        <Pills items={LEVELS.map((l) => ({ v: l, label: t(`own.level.${l}`) }))} value={level} onChange={setLevel} label={t('own.levelQ')} />
      </section>
      <section className="flex flex-col gap-2">
        <h3 className="m-0 text-[14px] font-bold">{t('own.daysQ')}</h3>
        <Pills items={[2, 3, 4, 5, 6].map((c) => ({ v: c, label: t('own.perWeek', { count: c }) }))} value={n} onChange={setCount} label={t('own.daysQ')} />
        <Pills items={WD.map((k, i) => ({ v: i + 1, label: t(`plan.${k}`) }))} value={days} onChange={toggleDay} label={t('own.whichDays')} />
      </section>
      <section className="flex flex-col gap-2">
        <h3 className="m-0 text-[14px] font-bold">{t('kit.title')}</h3>
        <KitPicker value={kit} onChange={(v) => { setKit(v); saveKit(v) }} />
      </section>
      <button type="button" className="btn-gold" onClick={make} disabled={library.length === 0} data-make-plan>
        <Icon name="sparkle" size={18} />{items.length ? t('own.remake') : t('own.make')}
      </button>
      {items.length > 0 && (
        <section className="flex flex-col gap-3" aria-label={t('own.yourWeek')}>
          <div className="flex gap-1.5 overflow-x-auto pb-1" role="tablist" aria-label={t('own.yourWeek')}>
            {Array.from({ length: n }, (_, i) => i + 1).map((d) => {
              const parts = [...new Set(items.filter((x) => x.day === d && x.body_part !== 'Cardio').map((x) => x.body_part))].slice(0, 3).join(', ')
              return (
                <button key={d} type="button" role="tab" aria-selected={day === d} onClick={() => setDay(d)}
                  className={`shrink-0 rounded-2xl border px-3 py-2 text-left ${day === d ? 'border-gold bg-accent-tint' : 'border-line bg-surface'}`}>
                  <span className="block text-[13px] font-bold">{t('plan.day', { n: d })} · {t(`plan.${WD[[...days].sort()[d - 1] - 1]}`)}</span>
                  <span className="block max-w-40 truncate text-[11px] text-muted">{parts || t('own.empty')}</span>
                </button>
              )
            })}
          </div>
          <ul className="m-0 flex list-none flex-col gap-2 p-0">
            {list.map(({ it, idx }, k) => (
              <li key={idx} className="card flex flex-col gap-2.5 p-3.5" data-own-item>
                <div className="flex items-start justify-between gap-2">
                  {(() => { const ex = findExercise(library, it.library_key, it.exercise_name); return ex ? <button type="button" className="w-14 shrink-0" onClick={() => setHow(ex)} aria-label={t('lib.howFor', { name: ex.name })}><MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} at={0.5} crop label={ex.name} /></button> : null })()}
                  <div className="min-w-0 flex-1">
                    <div className="text-[15px] font-semibold">{it.exercise_name}</div>
                    <div className="text-[12px] text-muted">{it.body_part ? t(`part.${it.body_part}`, { defaultValue: it.body_part }) : ''}</div>
                  </div>
                  <div className="flex shrink-0 gap-1">
                    <button type="button" className="icon-btn" aria-label={t('own.up')} disabled={k === 0} onClick={() => move(idx, -1)}><Icon name="chevronLeft" size={16} className="rotate-90" /></button>
                    <button type="button" className="icon-btn" aria-label={t('own.down')} disabled={k === list.length - 1} onClick={() => move(idx, 1)}><Icon name="chevronLeft" size={16} className="-rotate-90" /></button>
                    <button type="button" className="icon-btn" aria-label={t('own.remove', { name: it.exercise_name })} onClick={() => setItems((xs) => xs.filter((_, i) => i !== idx))}><Icon name="trash" size={16} /></button>
                  </div>
                </div>
                {it.time != null && !it.reps ? (
                  <label className="flex items-center gap-2 text-[13px] text-muted">{t('own.minutes')}
                    <TextInput small inputMode="numeric" className="w-20" value={String(it.time ?? '')} onChange={(v) => edit(idx, { time: num(v), time_unit: 'mins' })} ariaLabel={t('own.minutes')} /></label>
                ) : (
                  <div className="grid grid-cols-3 gap-2">
                    {([['sets', t('own.sets')], ['reps', t('own.reps')], ['weight_kg', t('own.kg')]] as const).map(([k2, label]) => (
                      <label key={k2} className="flex flex-col gap-1 text-[11px] font-semibold text-muted">{label}
                        <TextInput small inputMode={k2 === 'weight_kg' ? 'decimal' : 'numeric'} value={it[k2] == null ? '' : String(it[k2])} onChange={(v) => edit(idx, { [k2]: num(v) })} ariaLabel={`${it.exercise_name} ${label}`} />
                      </label>
                    ))}
                  </div>
                )}
              </li>
            ))}
          </ul>
          {picking ? <ExercisePicker library={library} kit={kit} onClose={() => setPicking(false)} onPick={(e) => setItems((xs) => [...xs, planItem(e, day, goal, level)])} />
            : <button type="button" className="btn self-start" onClick={() => setPicking(true)}><Icon name="plus" size={18} />{t('own.addExercise')}</button>}
        </section>
      )}
      {items.length > 0 && (
        <section className="flex flex-col gap-2 border-t border-line pt-4">
          <label className="flex flex-col gap-1 text-[13px] font-semibold">{t('own.name')}
            <TextInput value={name} onChange={setName} placeholder={t('own.myWorkoutName', { goal: t(`own.goalShort.${goal}`) })} maxLength={80} /></label>
          {err && <Notice tone="error">{err}</Notice>}
          <button type="button" className="btn-gold" disabled={save.isPending} onClick={() => { setErr(null); save.mutate() }} data-save-plan>
            {save.isPending ? t('own.saving') : t('own.save')}
          </button>
          <p className="m-0 text-[12px] text-muted">{t('own.saveNote')}</p>
        </section>
      )}
      <ExerciseSheet ex={how} onClose={() => setHow(null)} />
    </div>
  )
}

// Diet -----------------------------------------------------------------------------------------------------------------------
type Row = OwnDietItem & { base: Pick<Food, 'quantity' | 'calories' | 'protein' | 'fats' | 'carbs' | 'fibre'> | null }
const scaled = (f: Pick<Food, 'quantity' | 'calories' | 'protein' | 'fats' | 'carbs' | 'fibre'>, qty: number) => {
  const k = f.quantity > 0 ? qty / Number(f.quantity) : 1
  return { calories: r1(Number(f.calories) * k), protein: r1(Number(f.protein) * k), fats: r1(Number(f.fats) * k), carbs: r1(Number(f.carbs) * k), fibre: r1(Number(f.fibre) * k) }
}
const sum = (rows: OwnDietItem[]) => rows.reduce((a, r) => ({
  calories: a.calories + Number(r.calories), protein: a.protein + Number(r.protein), carbs: a.carbs + Number(r.carbs), fats: a.fats + Number(r.fats),
}), { calories: 0, protein: 0, carbs: 0, fats: 0 })

export function DietBuilder({ initial, onDone }: { initial: OwnDiet | null; onDone: () => void }) {
  const { t } = useTranslation()
  const me = useMe()
  const qc = useQueryClient()
  const lists = useTrainingLists()
  const foods = useQuery({ queryKey: ['foods-pick', me.studioId], queryFn: () => pickFoods(me.studioId), staleTime: 10 * 60_000 })
  const goals = useQuery({ queryKey: ['goals', me.memberId], queryFn: () => myGoals(me.memberId!), enabled: !!me.memberId })
  const [goal, setGoal] = useState<GoalCode>(goalCode(initial?.goal))
  const [target, setTarget] = useState<string>(initial?.calories_target ? String(initial.calories_target) : '')
  const [name, setName] = useState(initial?.name ?? '')
  const [rows, setRows] = useState<Row[]>(() => (initial?.items ?? []).map((i) => ({ ...i, quantity: i.quantity == null ? null : Number(i.quantity), base: null })))
  const [meal, setMeal] = useState('Breakfast')
  const [q, setQ] = useState('')
  const [veg, setVeg] = useState(false)
  const [scanning, setScanning] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const kcal = num(target) ?? goals.data?.calories ?? 2000
  const meals = lists.meals
  const save = useMutation({
    mutationFn: () => saveMyDiet({
      id: initial?.id, name: name.trim() || t('own.myDietName', { goal: t(`own.goalShort.${goal}`) }), goal: GOAL_NAME[goal], calories_target: Math.round(kcal),
      items: rows.map(({ base: _b, ...r }) => r),
    }),
    onSuccess: async () => {
      haptic('success')
      await Promise.all([qc.invalidateQueries({ queryKey: ['member-plans'] }), qc.invalidateQueries({ queryKey: ['my-own-plans'] }), qc.invalidateQueries({ queryKey: ['diet-plan'] }), qc.invalidateQueries({ queryKey: ['goals'] })])
      onDone()
    },
    onError: (e: Error) => { haptic('error'); setErr(e.message) },
  })
  const add = (f: Food) => {
    haptic('tap')
    const q0 = Number(f.serving_qty ?? f.quantity)   // a packaged food starts at one serving
    setRows((xs) => [...xs, { meal, meal_time: MEAL_TIME[meal] ?? null, food_id: f.id, item_name: f.name, quantity: q0, unit: f.unit, ...scaled(f, q0), base: f }])
  }
  const setQty = (idx: number, v: string) => setRows((xs) => xs.map((r, i) => {
    if (i !== idx) return r
    const qty = num(v)
    const base = r.base ?? (foods.data ?? []).find((f) => f.id === r.food_id) ?? null
    return base && qty ? { ...r, quantity: qty, base, ...scaled(base, qty) } : { ...r, quantity: qty }
  }))
  const tot = sum(rows)
  const found = q.trim().length < 2 ? [] : (foods.data ?? []).filter((f) => (!veg || f.is_veg) && f.name.toLowerCase().includes(q.trim().toLowerCase())).slice(0, 20)
  const protein = goal === 'muscle' || goal === 'strength' ? 0.3 : goal === 'fat' ? 0.3 : 0.2
  const bars = [
    { k: 'calories', label: t('own.kcal'), v: tot.calories, max: kcal },
    { k: 'protein', label: t('own.protein'), v: tot.protein, max: (kcal * protein) / 4 },
    { k: 'carbs', label: t('own.carbs'), v: tot.carbs, max: (kcal * (goal === 'fat' ? 0.4 : 0.5)) / 4 },
    { k: 'fats', label: t('own.fats'), v: tot.fats, max: (kcal * (goal === 'fat' ? 0.3 : 0.25)) / 9 },
  ]
  if (foods.isLoading) return <Loading />
  return (
    <div className="flex flex-col gap-5" data-diet-builder>
      <section className="flex flex-col gap-2">
        <h3 className="m-0 text-[14px] font-bold">{t('own.goalQ')}</h3>
        <Pills items={GOALS.map((g) => ({ v: g, label: t(`own.goal.${g}`) }))} value={goal} onChange={setGoal} label={t('own.goalQ')} />
        <label className="flex items-center gap-2 text-[13px] font-semibold">{t('own.target')}
          <TextInput small inputMode="numeric" className="w-28" value={target} onChange={setTarget} placeholder={String(goals.data?.calories ?? 2000)} ariaLabel={t('own.target')} />
          <span className="text-muted">kcal</span></label>
      </section>
      <section className="card sticky top-0 z-10 flex flex-col gap-2 p-3.5" aria-label={t('own.totals')} data-diet-totals>
        {bars.map((b) => (
          <div key={b.k} className="flex flex-col gap-1">
            <div className="flex items-baseline justify-between text-[12px]"><span className="font-semibold">{b.label}</span>
              <span className="tabular-nums text-muted">{Math.round(b.v)} / {Math.round(b.max)}{b.k === 'calories' ? '' : ' g'}</span></div>
            <div className="h-1.5 overflow-hidden rounded-full bg-surface-3" aria-hidden="true">
              <div className={`h-full rounded-full ${b.v > b.max * 1.1 ? 'bg-red' : 'bg-gold'}`} style={{ width: `${Math.min(1, b.v / Math.max(b.max, 1)) * 100}%`, transition: 'width .4s ease' }} />
            </div>
          </div>
        ))}
      </section>
      <section className="flex flex-col gap-2">
        <h3 className="m-0 text-[14px] font-bold">{t('own.addTo')}</h3>
        <Pills items={meals.map((m) => ({ v: m, label: m }))} value={meal} onChange={setMeal} label={t('own.addTo')} />
        <div className="flex items-center gap-2">
          <TextInput value={q} onChange={setQ} placeholder={t('own.searchFood')} ariaLabel={t('own.searchFood')} />
          <button type="button" aria-pressed={veg} onClick={() => setVeg((v) => !v)} className={`shrink-0 rounded-full border px-3 py-2 text-[12px] font-semibold ${veg ? 'border-green bg-green text-white' : 'border-line bg-surface'}`}>{t('own.veg')}</button>
          <button type="button" className="icon-btn shrink-0" aria-label={t('scan.title')} onClick={() => setScanning((v) => !v)} data-scan-food><Icon name="barcode" size={18} /></button>
        </div>
        {scanning && <div className="rounded-2xl border border-line bg-surface-2 p-3"><BarcodeAdd onFood={(food) => { setScanning(false); add(food) }} /></div>}
        {found.length > 0 && (
          <ul className="m-0 flex max-h-64 list-none flex-col overflow-y-auto rounded-2xl border border-line bg-surface-2 p-0" data-food-results>
            {found.map((f) => (
              <li key={f.id}>
                <button type="button" className="flex w-full items-center justify-between gap-3 border-b border-line-soft px-3 py-2.5 text-left" onClick={() => add(f)}>
                  <span className="min-w-0"><span className="block text-[14px] font-semibold">{f.name}</span>
                    <span className="text-[12px] text-muted">{Number(f.quantity)} {f.unit} · {Math.round(Number(f.calories))} kcal · {r1(Number(f.protein))} g {t('own.proteinShort')}</span></span>
                  <Icon name="plus" size={18} />
                </button>
              </li>
            ))}
          </ul>
        )}
        {q.trim().length >= 2 && found.length === 0 && <p className="m-0 text-[13px] text-muted">{t('own.noFood')}</p>}
      </section>
      {meals.filter((m) => rows.some((r) => r.meal === m)).map((m) => {
        const mine = rows.map((r, idx) => ({ r, idx })).filter(({ r }) => r.meal === m)
        const s = sum(mine.map((x) => x.r))
        return (
          <section key={m} className="card overflow-hidden" aria-label={m} data-own-meal={m}>
            <div className="flex items-baseline justify-between gap-2 border-b border-line px-4 py-3">
              <h3 className="m-0 text-[15px] font-bold">{m}</h3>
              <span className="text-[12px] tabular-nums text-muted">{Math.round(s.calories)} kcal · {r1(s.protein)} g {t('own.proteinShort')}</span>
            </div>
            <ul className="m-0 flex list-none flex-col p-0">
              {mine.map(({ r, idx }) => (
                <li key={idx} className="flex items-center justify-between gap-3 border-b border-line-soft px-4 py-2.5 last:border-b-0">
                  <div className="min-w-0 flex-1">
                    <div className="text-[14px] font-semibold">{r.item_name}</div>
                    <div className="text-[12px] text-muted">{Math.round(r.calories)} kcal · P {r1(r.protein)} · C {r1(r.carbs)} · F {r1(r.fats)}</div>
                  </div>
                  <TextInput small inputMode="decimal" className="w-20" value={r.quantity == null ? '' : String(r.quantity)} onChange={(v) => setQty(idx, v)} ariaLabel={`${r.item_name} ${r.unit ?? ''}`} />
                  <span className="w-10 text-[12px] text-muted">{r.unit}</span>
                  <button type="button" className="icon-btn" aria-label={t('own.remove', { name: r.item_name })} onClick={() => setRows((xs) => xs.filter((_, i) => i !== idx))}><Icon name="trash" size={16} /></button>
                </li>
              ))}
            </ul>
          </section>
        )
      })}
      {rows.length > 0 && (
        <section className="flex flex-col gap-2 border-t border-line pt-4">
          <label className="flex flex-col gap-1 text-[13px] font-semibold">{t('own.name')}
            <TextInput value={name} onChange={setName} placeholder={t('own.myDietName', { goal: t(`own.goalShort.${goal}`) })} maxLength={80} /></label>
          {err && <Notice tone="error">{err}</Notice>}
          <button type="button" className="btn-gold" disabled={save.isPending} onClick={() => { setErr(null); save.mutate() }} data-save-diet>
            {save.isPending ? t('own.saving') : t('own.saveDiet')}
          </button>
          <p className="m-0 text-[12px] text-muted">{t('own.saveDietNote')}</p>
        </section>
      )}
    </div>
  )
}
