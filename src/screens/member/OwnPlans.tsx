import { Fragment, useEffect, useMemo, useRef, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import type { LibExercise } from '../../data/exercises'
import {
  myMuscleWeek, saveMyWorkout,
  type GoalCode, type LevelCode, type OwnWorkout, type OwnWorkoutItem,
} from '../../db/ownPlans'
import { canDo, findExercise, goalCodes, goalsName, kitTags, makeWeekGoals, planItem, plannedSets, saveKit, savedKit, spreadDays, useLibrary, type KitId } from '../../lib/library'
import { MoveFigure } from '../../components/MoveFigure'
import { ExerciseSheet } from '../../components/ExerciseSheet'
import { KitPicker, useGymKit } from '../../components/KitPicker'
import { Notice, TextInput } from '../../components/controls'
import { Icon, Loading } from '../../components/ui'
import { haptic } from '../../lib/haptics'
import { safeLibrary, withCare } from '../../lib/coaching'
import { fallbackGoal, goalsFromCheck } from '../../lib/health'
import { TierBadge, useMakerRules } from '../../components/Tier'
import { GoalsPicker } from '../../components/GoalsPicker'
import { DeckChoices, DeckPicks, StepDeck, type DeckStep } from '../../components/StepDeck'

// Member app › Plan: the client's own workout plan (goals, level, days, equipment, one card at a time → a week made for
// them, then theirs to change) and the week's sets by muscle. The diet maker is in DietMaker.tsx.

const LEVELS: LevelCode[] = ['Beginner', 'Intermediate', 'Advanced']
const WD = ['wd1', 'wd2', 'wd3', 'wd4', 'wd5', 'wd6', 'wd7']
const num = (v: string) => (v.trim() === '' || Number.isNaN(Number(v)) ? null : Number(v))

export function Pills<T extends string | number>({ items, value, onChange, label }: { items: { v: T; label: string }[]; value: T | T[]; onChange: (v: T) => void; label: string }) {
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
  const rules = useMakerRules()
  // Their health check leaves out moves that aren't safe for them, on every level (part 51).
  const library = useMemo(() => safeLibrary(lib.data ?? [], rules.injuries, rules.conds), [lib.data, rules.injuries, rules.conds])
  const leftOut = (lib.data?.length ?? 0) - library.length
  const gymKit = useGymKit()
  const [kit, setKit] = useState<KitId[]>(() => savedKit(gymKit ?? undefined))
  const [how, setHow] = useState<LibExercise | null>(null)
  // Up to three goals; the first is the main one (part 52). Locked ones fall back to the nearest open goal.
  // A first workout starts from the goals in their health check.
  const [goals0, setGoals] = useState<GoalCode[]>(() => (initial?.goal ? goalCodes(initial.goal) : goalsFromCheck(rules.h?.assessment?.goal, 'general')))
  // The health check can arrive after the first draw; until they pick goals themselves, follow it.
  const picked = useRef(false)
  const checkGoal = rules.h?.assessment?.goal
  useEffect(() => { if (!initial?.goal && !picked.current && checkGoal) setGoals(goalsFromCheck(checkGoal, 'general')) }, [checkGoal, initial?.goal])
  const goals = [...new Set(goals0.map((g) => fallbackGoal(g, rules.locked.get(g))))]
  const goal = goals[0] ?? 'general'
  const [level, setLevel] = useState<LevelCode>((initial?.level as LevelCode) || 'Intermediate')
  const [days, setDays] = useState<number[]>(initial?.weekdays?.length ? initial.weekdays : [1, 3, 5])
  const [name, setName] = useState(initial?.name ?? '')
  const [items, setItems] = useState<OwnWorkoutItem[]>(initial?.items ?? [])
  const [day, setDay] = useState(1)
  const [picking, setPicking] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const [asking, setAsking] = useState(() => !(initial?.items?.length))
  const [deckKey, setDeckKey] = useState(0)
  const n = days.length
  const save = useMutation({
    mutationFn: () => saveMyWorkout({ id: initial?.id, name: name.trim() || t('own.myWorkoutName', { goal: t(`own.goalShort.${goal}`) }), goal: goalsName(goals), level, weekdays: [...days].sort(), items: items.filter((i) => i.day <= n) }),
    onSuccess: async () => {
      haptic('success')
      await Promise.all([qc.invalidateQueries({ queryKey: ['member-plans'] }), qc.invalidateQueries({ queryKey: ['my-own-plans'] }), qc.invalidateQueries({ queryKey: ['workout-plan'] })])
      onDone()
    },
    onError: (e: Error) => { haptic('error'); setErr(e.message) },
  })
  const make = () => {
    const made = makeWeekGoals(library, goals, level, n, kitTags(kit)).map((it) => withCare(it, rules.care))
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
  if (lib.isLoading || rules.loading) return <Loading />
  // A new plan asks one card at a time; then the week is theirs to change (and the answers to change again).
  const ask = asking || items.length === 0
  const steps: DeckStep[] = [
    {
      key: 'goals', icon: 'target', title: t('own.d.goalsQ'), hint: t('own.goalsHint', { n: 3 }),
      body: <GoalsPicker bare value={goals} onChange={(g) => { picked.current = true; setGoals(g) }} locked={rules.locked} />,
      check: () => null,
    },
    {
      key: 'level', icon: 'chart', title: t('own.d.levelQ'),
      body: <DeckChoices name="own-level" columns={1} keep auto value={level} onChange={(v) => setLevel(v as LevelCode)} options={LEVELS.map((l) => ({ value: l, label: t(`own.level.${l}`) }))} />,
      check: () => null,
    },
    {
      key: 'days', icon: 'calendar', title: t('own.d.daysQ'), hint: t('own.d.daysH'),
      body: (
        <>
          <DeckChoices name="own-count" chips keep value={String(n)} onChange={(v) => setCount(Number(v))} options={[2, 3, 4, 5, 6].map((c) => ({ value: String(c), label: t('own.perWeek', { count: c }) }))} />
          <DeckPicks name="own-day" label={t('own.whichDays')} values={days.map(String)} options={WD.map((k, i) => ({ value: String(i + 1), label: t(`plan.${k}`) }))} onToggle={(v) => toggleDay(Number(v))} />
        </>
      ),
      check: () => null,
    },
    {
      key: 'kit', icon: 'dumbbell', title: t('own.d.kitQ'), next: items.length ? t('own.remake') : t('own.make'),
      body: <KitPicker value={kit} gymKit={gymKit} onChange={(v) => { setKit(v); saveKit(v) }} />,
      check: () => (library.length === 0 ? t('own.empty') : null),
    },
  ]
  return (
    <div className="flex flex-col gap-5" data-workout-builder data-tier={rules.tier} data-asking={ask || undefined}>
      {!rules.premium && <p className="m-0 flex items-center gap-2 text-[12px] text-muted" data-general-plan><TierBadge tier={rules.tier} />{t('up.generalNote')}</p>}
      {leftOut > 0 && <Notice>{t('up.safeNote', { count: leftOut })}{rules.care.notes.length > 0 && <span className="mt-1 block text-[12px]">{rules.care.notes[0]}</span>}</Notice>}
      {ask ? (
        <StepDeck key={deckKey} name="workout" steps={steps} onFinish={() => { make(); setAsking(false); window.scrollTo({ top: 0, behavior: 'smooth' }) }} />
      ) : (
        <section className="card flex flex-col gap-2.5 p-4" data-own-answers>
          <span className="text-[15px] font-bold">{goals.map((g) => t(`own.goal.${g}`)).join(', ')}</span>
          <span className="text-[13px] text-muted">{t(`own.level.${level}`)} · {[...days].sort().map((d) => t(`plan.${WD[d - 1]}`)).join(', ')}</span>
          <div className="flex flex-wrap gap-2">
            <button type="button" className="btn btn-sm" onClick={() => { haptic('tap'); setAsking(true); setDeckKey((k) => k + 1) }} data-own-change><Icon name="edit" size={15} />{t('own.d.change')}</button>
            <button type="button" className="btn btn-sm" onClick={make} disabled={library.length === 0} data-make-plan><Icon name="shuffle" size={15} />{t('own.remake')}</button>
          </div>
        </section>
      )}
      {!ask && items.length > 0 && (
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
            {list.map(({ it, idx }, k) => (<Fragment key={idx}>
              {it.block && it.block !== list[k - 1]?.it.block && <li className="px-1 pt-1 text-[13px] font-bold text-gold" data-own-block>{it.block}</li>}
              <li className="card flex flex-col gap-2.5 p-3.5" data-own-item>
                <div className="flex items-start justify-between gap-2">
                  {(() => { const ex = findExercise(library, it.library_key, it.exercise_name); return ex ? <button type="button" className="w-14 shrink-0" onClick={() => setHow(ex)} aria-label={t('lib.howFor', { name: ex.name })}><MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} at={0.5} crop label={ex.name} /></button> : null })()}
                  <div className="min-w-0 flex-1">
                    <div className="text-[15px] font-semibold">{it.exercise_name}</div>
                    <div className="text-[12px] text-muted">{it.body_part ? t(`part.${it.body_part}`, { defaultValue: it.body_part }) : ''}</div>
                    {it.notes && <div className="text-[12px] text-ink-soft">{it.notes}</div>}
                  </div>
                  <div className="flex shrink-0 gap-1">
                    <button type="button" className="icon-btn" aria-label={t('own.up')} disabled={k === 0} onClick={() => move(idx, -1)}><Icon name="chevronLeft" size={16} className="rotate-90" /></button>
                    <button type="button" className="icon-btn" aria-label={t('own.down')} disabled={k === list.length - 1} onClick={() => move(idx, 1)}><Icon name="chevronLeft" size={16} className="-rotate-90" /></button>
                    <button type="button" className="icon-btn" aria-label={t('own.remove', { name: it.exercise_name })} onClick={() => setItems((xs) => xs.filter((_, i) => i !== idx))}><Icon name="trash" size={16} /></button>
                  </div>
                </div>
                {it.time != null && !it.reps ? (
                  <div className="grid grid-cols-3 gap-2">
                    <label className="flex flex-col gap-1 text-[11px] font-semibold text-muted">{t('own.sets')}
                      <TextInput small inputMode="numeric" value={it.sets == null ? '' : String(it.sets)} onChange={(v) => edit(idx, { sets: num(v) })} ariaLabel={`${it.exercise_name} ${t('own.sets')}`} /></label>
                    <label className="flex flex-col gap-1 text-[11px] font-semibold text-muted">{it.time_unit === 'mins' ? t('own.minutes') : t('own.seconds')}
                      <TextInput small inputMode="numeric" value={String(it.time ?? '')} onChange={(v) => edit(idx, { time: num(v) })} ariaLabel={`${it.exercise_name} ${it.time_unit === 'mins' ? t('own.minutes') : t('own.seconds')}`} /></label>
                  </div>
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
            </Fragment>))}
          </ul>
          {picking ? <ExercisePicker library={library} kit={kit} onClose={() => setPicking(false)} onPick={(e) => setItems((xs) => [...xs, withCare(planItem(e, day, goal, level), rules.care)])} />
            : <button type="button" className="btn self-start" onClick={() => setPicking(true)}><Icon name="plus" size={18} />{t('own.addExercise')}</button>}
        </section>
      )}
      {!ask && items.length > 0 && (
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
