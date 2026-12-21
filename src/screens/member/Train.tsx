import { Fragment, useEffect, useMemo, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import type { LibExercise } from '../../data/exercises'
import { MoveFigure } from '../../components/MoveFigure'
import { ExerciseSheet, HowToButton } from '../../components/ExerciseSheet'
import { KitPicker, useGymKit } from '../../components/KitPicker'
import { DeckChoices, StepDeck, type DeckStep } from '../../components/StepDeck'
import { LockNote } from '../../components/Tier'
import { Notice } from '../../components/controls'
import { Icon, Loading } from '../../components/ui'
import { useToast } from '../../components/toast'
import { DOSE, GOAL_GROUPS, canDo, hasProgram, kitTags, makeSession, poolFor, saveKit, savedKit, sessionMinutes, useLibrary, type Focus, type GoalCode, type KitId, type LevelCode, type SessionItem } from '../../lib/library'
import { saveMySession } from '../../db/ownPlans'
import { haptic } from '../../lib/haptics'
import { safeLibrary } from '../../lib/coaching'
import { fallbackGoal } from '../../lib/health'
import { useMakerRules } from '../../components/Tier'
import { bestsText, exerciseStats, exKey, sessionBests, setsText, type LoggedSet } from '../../db/sets'
import { ShareButton } from '../../components/ShareCard'
import { MemberPage } from './Health'

// Member app › Train now: a workout made on the spot from the goal, the focus, the time, the level and what they have
// (nothing at all works), asked one card at a time, then played set by set with a rest timer, and saved so it counts in
// their week.

const FOCI: Focus[] = ['full', 'upper', 'lower', 'core', 'hiit', 'mobility']
const MINUTES = [10, 20, 30, 45, 60]
const LEVELS: LevelCode[] = ['Beginner', 'Intermediate', 'Advanced']
const KEY = 'sf.train'
type Setup = { focus: Focus; minutes: number; goal: GoalCode; level: LevelCode }
const loadSetup = (): Setup => {
  try { const v = JSON.parse(localStorage.getItem(KEY) ?? 'null'); if (v?.focus) return v } catch { /* private mode */ }
  return { focus: 'full', minutes: 30, goal: 'general', level: 'Beginner' }
}

export default function TrainNow() {
  const { t } = useTranslation()
  const lib0 = useLibrary()
  const rules = useMakerRules()
  // Moves their health check rules out are left out of every session (part 51).
  const safe = useMemo(() => (lib0.data ? safeLibrary(lib0.data, rules.injuries, rules.conds) : undefined), [lib0.data, rules.injuries, rules.conds])
  const lib = { data: safe, isLoading: lib0.isLoading || rules.loading }
  const [setup0, setSetup] = useState<Setup>(loadSetup)
  const setup = { ...setup0, goal: fallbackGoal(setup0.goal, rules.locked.get(setup0.goal)) }
  const gymKit = useGymKit()
  const [kit, setKit] = useState<KitId[]>(() => savedKit(gymKit ?? undefined))
  const [items, setItems] = useState<SessionItem[] | null>(null)
  const styled = hasProgram(setup.goal)
  const [playing, setPlaying] = useState(false)
  const [how, setHow] = useState<LibExercise | null>(null)
  const set = <K extends keyof Setup>(k: K, v: Setup[K]) => setSetup((s) => { const n = { ...s, [k]: v }; try { localStorage.setItem(KEY, JSON.stringify(n)) } catch { /* private mode */ } return n })
  const make = () => {
    if (!lib.data) return
    haptic('success')
    setItems(makeSession(lib.data, { ...setup, tags: kitTags(kit), seed: Date.now() }).map((x) => (x.warm ? x : {
      ...x, reps: x.reps != null && rules.care.minReps != null ? Math.max(x.reps, rules.care.minReps) : x.reps,
      rest: rules.care.minRest != null ? Math.max(x.rest, rules.care.minRest) : x.rest,
    })))
  }
  const swap = (idx: number) => setItems((xs) => {
    if (!xs || !lib.data) return xs
    const cur = xs[idx]
    const tags = kitTags(kit)
    const used = new Set(xs.map((x) => x.ex.id))
    const pool = cur.warm || setup.focus === 'hiit' || setup.focus === 'mobility'
      ? lib.data.filter((e) => e.type === cur.ex.type && canDo(e, tags) && !used.has(e.id))
      : poolFor(lib.data, cur.ex.part, tags, setup.level, used, Math.random)
    if (!pool.length) return xs
    const ex = pool[Math.floor(Math.random() * Math.min(pool.length, 4))]
    haptic('select')
    return xs.map((x, i) => (i === idx ? { ...x, ex, reps: ex.dose.secs ? null : x.reps ?? 12, secs: ex.dose.secs ? (x.secs ?? Math.min(ex.dose.secs, 60)) : null } : x))
  })
  if (lib.isLoading) return <MemberPage title={t('train.title')}><Loading /></MemberPage>
  const d = DOSE[setup.goal]
  const anyLocked = rules.locked.size > 0
  const setupSteps: DeckStep[] = [
    {
      key: 'style', icon: 'target', title: t('train.d.styleQ'),
      body: (
        <>
          {GOAL_GROUPS.map((g) => (
            <div key={g.id} className="deck-group">
              <p className="deck-group-name">{t(`own.goalGroup.${g.id}`)}</p>
              <DeckChoices name="train-goal" chips keep auto value={setup.goal} onChange={(v) => set('goal', v as GoalCode)}
                options={g.goals.map((x) => {
                  const why = rules.locked.get(x)
                  return { value: x, label: why ? `${t(`own.goal.${x}`)} · ${t(why === 'coach' ? 'up.needsCoach' : 'up.withPremium')}` : t(`own.goal.${x}`), disabled: !!why }
                })} />
            </div>
          ))}
          <p className="deck-note" data-goal-how>{styled ? t('train.styleNote') : t(`own.goalHow.${setup.goal}`, { sets: d.sets, reps: d.reps, rest: d.rest, cardio: d.cardio })}</p>
          {anyLocked && <LockNote why={[...rules.locked.values()].includes('coach') ? 'coach' : 'premium'} />}
        </>
      ),
      check: () => null,
    },
    ...(styled ? [] : [{
      key: 'focus', icon: 'dumbbell', title: t('train.focusQ'),
      body: <DeckChoices name="train-focus" columns={2} keep auto value={setup.focus} onChange={(v) => set('focus', v as Focus)}
        options={FOCI.map((f) => ({ value: f, label: t(`train.focus.${f}`), note: t(`train.focusSub.${f}`) }))} />,
      check: () => null,
    } satisfies DeckStep]),
    {
      key: 'time', icon: 'clock', title: t('train.d.timeQ'),
      body: <DeckChoices name="train-time" chips keep auto value={String(setup.minutes)} onChange={(v) => set('minutes', Number(v))}
        options={MINUTES.map((m) => ({ value: String(m), label: t('train.min', { n: m }) }))} />,
      check: () => null,
    },
    {
      key: 'level', icon: 'chart', title: t('train.d.levelQ'),
      body: <DeckChoices name="train-level" columns={1} keep auto value={setup.level} onChange={(v) => set('level', v as LevelCode)}
        options={LEVELS.map((l) => ({ value: l, label: t(`own.level.${l}`) }))} />,
      check: () => null,
    },
    {
      key: 'kit', icon: 'dumbbell', title: t('train.d.kitQ'), next: t('train.make'),
      body: <KitPicker value={kit} gymKit={gymKit} onChange={(v) => { setKit(v); saveKit(v) }} />,
      check: () => null,
    },
  ]
  if (playing && items) return <Player items={items} setup={setup} kit={kit} onExit={() => setPlaying(false)} />
  return (
    <MemberPage title={t('train.title')} back="/app/plan">
      <p className="-mt-2 m-0 text-[14px] text-muted">{t('train.sub')}</p>
      {!items ? (
        // One card at a time: style, what to train (when the style has no sessions of its own), time, level, equipment.
        <div className="flex flex-col gap-4" data-train-setup>
          <StepDeck name="train" steps={setupSteps} onFinish={() => { make(); window.scrollTo({ top: 0, behavior: 'smooth' }) }} />
          <Link to="/app/library" className="link-btn self-start text-[13px]">{t('lib.browse')}</Link>
        </div>
      ) : (
        <div className="flex flex-col gap-4" data-train-plan>
          <div className="card flex items-center justify-between gap-3 p-4">
            <div className="min-w-0">
              <div className="text-[17px] font-bold">{styled ? t(`own.goal.${setup.goal}`) : t(`train.focus.${setup.focus}`)} · {t('train.min', { n: sessionMinutes(items) })}</div>
              <div className="text-[13px] text-muted">{t('train.exercises', { count: items.length })} · {kit.length ? t('train.withKit') : t('kit.preset.none')}</div>
            </div>
            <button type="button" className="btn btn-sm shrink-0" onClick={make} aria-label={t('train.again')}><Icon name="shuffle" size={15} />{t('train.again')}</button>
          </div>
          <ol className="m-0 flex list-none flex-col gap-2 p-0">
            {items.map((it, i) => (<Fragment key={`${it.ex.id}-${i}`}>
              {it.block && !it.warm && it.block !== items[i - 1]?.block && <li className="px-1 pt-1 text-[13px] font-bold text-gold" data-session-block>{it.block}</li>}
              <li className="card flex items-center gap-3 p-2.5 pr-3" data-session-item={it.ex.id}>
                <div className="w-[86px] shrink-0 rounded-xl bg-surface-2"><MoveFigure anim={it.ex.anim} primary={it.ex.primary} secondary={it.ex.secondary} crop label={it.ex.name} /></div>
                <div className="min-w-0 flex-1">
                  {it.warm && <div className="text-[11px] font-semibold text-gold">{t('train.warm')}</div>}
                  <div className="text-[15px] leading-snug font-semibold">{it.ex.name}</div>
                  <div className="text-[12px] text-muted">{doseText(it, t)}</div>
                  {it.note && <div className="text-[12px] text-ink-soft">{it.note}</div>}
                </div>
                <div className="flex shrink-0 flex-col gap-1">
                  <HowToButton ex={it.ex} onOpen={setHow} compact />
                  <button type="button" className="icon-btn" aria-label={t('train.swap', { name: it.ex.name })} onClick={() => swap(i)}><Icon name="shuffle" size={16} /></button>
                </div>
              </li>
            </Fragment>))}
          </ol>
          <button type="button" className="btn-gold min-h-[54px] text-[15px]" onClick={() => { haptic('success'); setPlaying(true) }} data-start><Icon name="play" size={18} />{t('train.start')}</button>
          <button type="button" className="link-btn self-start text-[13px]" onClick={() => setItems(null)}>{t('train.change')}</button>
        </div>
      )}
      <ExerciseSheet ex={how} onClose={() => setHow(null)} />
    </MemberPage>
  )
}

const doseText = (it: SessionItem, t: (k: string, o?: Record<string, unknown>) => string) =>
  `${it.sets > 1 ? `${it.sets} × ` : ''}${it.secs ? (it.secs >= 120 && it.secs % 60 === 0 ? t('train.min', { n: it.secs / 60 }) : t('train.secs', { n: it.secs })) : t('train.reps', { n: it.reps ?? 10 })}${it.rest ? ` · ${t('train.rest', { n: it.rest })}` : ''}`

// The player ------------------------------------------------------------------------------------------------------------------
type Step = { i: number; set: number }
// Equipment that carries a weight to log.
const LOADED = new Set(['dumbbell', 'barbell', 'kettlebell', 'cable', 'machine', 'ez_bar', 'medicine_ball', 'sled'])

function Player({ items, setup, kit, onExit }: { items: SessionItem[]; setup: Setup; kit: KitId[]; onExit: () => void }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const toast = useToast()
  const steps = useMemo<Step[]>(() => items.flatMap((it, i) => Array.from({ length: it.sets }, (_, s) => ({ i, set: s + 1 }))), [items])
  const [k, setK] = useState(0)
  const [phase, setPhase] = useState<'work' | 'rest' | 'done'>('work')
  const [left, setLeft] = useState<number | null>(null)
  const [paused, setPaused] = useState(false)
  const [doneSets, setDoneSets] = useState<number[]>(() => items.map(() => 0))
  const [logs, setLogs] = useState<LoggedSet[][]>(() => items.map(() => []))
  const [how, setHow] = useState<LibExercise | null>(null)
  const started = useRef(Date.now())
  const step = steps[Math.min(k, steps.length - 1)]
  const it = items[step.i]
  const next = steps[k + 1] ? items[steps[k + 1].i] : null
  // What they did last time, and the weight and reps of this set (weight only for exercises with something to lift).
  const names = useMemo(() => [...new Set(items.filter((x) => !x.warm).map((x) => x.ex.name))], [items])
  const stats = useQuery({ queryKey: ['exercise-stats', names.join('|')], queryFn: () => exerciseStats(names), enabled: names.length > 0 })
  const st = stats.data?.[exKey(it.ex.name)]
  const weighted = !it.warm && it.ex.equip.some((e) => LOADED.has(e))
  const [kg, setKg] = useState('')
  const [reps, setReps] = useState('')
  useEffect(() => {
    const prev = logs[step.i][step.set - 2] ?? st?.last?.sets[step.set - 1] ?? st?.last?.sets[(st?.last?.sets.length ?? 1) - 1]
    setKg(weighted && prev?.kg ? String(Number(prev.kg)) : '')
    setReps(it.reps ? String(it.reps) : '')
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [k, st?.last?.date])
  // Timers: a timed exercise counts down while it is worked; every rest counts down.
  useEffect(() => {
    if (phase === 'work') setLeft(it.secs ?? null)
    if (phase === 'rest') setLeft(it.rest)
    setPaused(false)
  }, [phase, k, it.secs, it.rest])
  useEffect(() => {
    if (left === null || paused || phase === 'done') return
    if (left <= 0) {
      haptic(phase === 'rest' ? 'success' : 'warning')
      if (phase === 'work') finishSet()
      else advance()
      return
    }
    if (left <= 3) haptic('tap')
    const id = setTimeout(() => setLeft((x) => (x === null ? x : x - 1)), 1000)
    return () => clearTimeout(id)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [left, paused, phase])
  const advance = () => {
    if (k + 1 >= steps.length) { setPhase('done'); haptic('success'); return }
    setK(k + 1); setPhase('work')
  }
  const finishSet = () => {
    const n = (v: string) => { const x = Number(v.replace(',', '.')); return v.trim() && Number.isFinite(x) && x >= 0 ? x : null }
    const set: LoggedSet = it.secs
      ? { kg: weighted ? n(kg) : null, reps: null, secs: Math.max(1, it.secs - Math.max(0, left ?? 0)) }
      : { kg: weighted ? n(kg) : null, reps: n(reps) ?? it.reps, secs: null }
    setLogs((l) => l.map((x, i) => (i === step.i ? [...x.slice(0, step.set - 1), set] : x)))
    setDoneSets((d) => d.map((n, i) => (i === step.i ? Math.max(n, step.set) : n)))
    if (k + 1 >= steps.length) { setPhase('done'); haptic('success'); return }
    setPhase('rest')
  }
  const minutes = Math.max(1, Math.round((Date.now() - started.current) / 60000))
  const save = useMutation({
    mutationFn: () => saveMySession({
      title: hasProgram(setup.goal) ? t(`own.goal.${setup.goal}`) : t(`train.focus.${setup.focus}`), focus: hasProgram(setup.goal) ? setup.goal : setup.focus, goal: setup.goal, equipment: kit, minutes,
      items: items.map((x, i) => ({ key: x.ex.id, name: x.ex.name, part: x.ex.part, sets: doneSets[i], reps: x.reps, secs: x.secs, warm: !!x.warm, log: logs[i] }))
        .filter((x) => x.sets > 0),
    }),
    onSuccess: async (id) => {
      const nb = await sessionBests(id)
      haptic('success')
      toast(nb.length ? t('log.newBest', { what: nb.map((b) => `${b.name}: ${bestsText(b, t)}`).join('; ') }) : t('train.saved'))
      await Promise.all(['muscle-week', 'today-rings', 'exercise-stats', 'workout-analysis', 'my-bests', 'ex-history'].map((q) => qc.invalidateQueries({ queryKey: [q] })))
      onExit()
    },
    onError: (e: Error) => toast(e.message),
  })
  const total = steps.length
  if (phase === 'done') {
    const worked = items.filter((_, i) => doneSets[i] > 0)
    const parts = [...new Set(worked.filter((x) => !x.warm).map((x) => x.ex.part))]
    return (
      <div className="flex flex-col gap-5 px-5 pt-8 pb-8 lg:mx-auto lg:max-w-[640px]" data-train-done>
        <h1 className="title text-[38px]">{t('train.doneTitle')}</h1>
        <div className="grid grid-cols-3 gap-2">
          {[[minutes, t('train.minutes')], [worked.length, t('train.moves')], [doneSets.reduce((a, b) => a + b, 0), t('train.sets')]].map(([v, l]) => (
            <div key={String(l)} className="card flex flex-col items-start gap-0.5 p-4"><span className="text-[28px] leading-none font-bold tabular-nums">{v}</span><span className="text-[12px] text-muted">{l}</span></div>
          ))}
        </div>
        {parts.length > 0 && <p className="m-0 text-[14px]">{t('train.worked')} <span className="font-semibold">{parts.map((p) => t(`part.${p}`, { defaultValue: p })).join(', ')}</span></p>}
        {worked.length === 0 && <Notice>{t('train.nothing')}</Notice>}
        <button type="button" className="btn-gold min-h-[54px]" disabled={save.isPending || worked.length === 0} onClick={() => save.mutate()} data-save-session>{save.isPending ? t('own.saving') : t('train.save')}</button>
        {worked.length > 0 && <ShareButton className="btn" label={t('share.workout')} card={{
          kind: 'workout', title: hasProgram(setup.goal) ? t(`own.goal.${setup.goal}`) : t(`train.focus.${setup.focus}`),
          stats: [[String(minutes), t('train.minutes')], [String(worked.length), t('train.moves')], [String(doneSets.reduce((a, b) => a + b, 0)), t('train.sets')]],
          lines: items.map((x, i) => (logs[i].length && !x.warm ? `${x.ex.name} · ${setsText(logs[i])}` : '')).filter(Boolean),
        }} />}
        <button type="button" className="link-btn self-start text-[13px]" onClick={onExit}>{t('train.notSave')}</button>
      </div>
    )
  }
  return (
    <div className="flex min-h-[calc(100dvh-80px)] flex-col gap-4 px-5 pt-5 pb-8 lg:mx-auto lg:max-w-[640px]" data-player>
      <div className="flex items-center gap-3">
        <button type="button" className="icon-btn" aria-label={t('train.end')} onClick={() => setPhase('done')}><Icon name="close" size={18} /></button>
        <div className="h-1.5 flex-1 overflow-hidden rounded-full bg-surface-3" role="progressbar" aria-valuemin={0} aria-valuemax={total} aria-valuenow={k} aria-label={t('train.progress')}>
          <div className="h-full rounded-full bg-gold" style={{ width: `${(k / total) * 100}%`, transition: 'width .4s ease' }} />
        </div>
        <span className="text-[12px] tabular-nums text-muted">{k + 1}/{total}</span>
      </div>
      {phase === 'rest' ? (
        <div className="flex flex-1 flex-col items-center justify-center gap-4 text-center" data-rest>
          <span className="text-[14px] font-semibold text-muted">{t('train.restNow')}</span>
          <span className="text-[88px] leading-none font-bold tabular-nums">{left ?? 0}</span>
          <div className="flex gap-2">
            <button type="button" className="btn btn-sm" onClick={() => setLeft((x) => (x ?? 0) + 15)}>+15 s</button>
            <button type="button" className="btn-gold btn-sm" onClick={advance} data-skip-rest>{t('train.skip')}</button>
          </div>
          {next && (
            <div className="card mt-4 flex w-full items-center gap-3 p-3 text-left">
              <div className="w-[72px] shrink-0"><MoveFigure anim={next.ex.anim} primary={next.ex.primary} secondary={next.ex.secondary} crop label={next.ex.name} /></div>
              <div className="min-w-0"><div className="text-[12px] text-muted">{t('train.next')}</div><div className="font-semibold">{next.ex.name}</div><div className="text-[12px] text-muted">{doseText(next, t)}</div></div>
            </div>
          )}
        </div>
      ) : (
        <div className="flex flex-1 flex-col gap-3" data-work>
          <div className="rounded-[22px] border border-line bg-surface-2 px-3 pt-2"><MoveFigure anim={it.ex.anim} primary={it.ex.primary} secondary={it.ex.secondary} label={it.ex.name} /></div>
          <div className="flex items-start justify-between gap-3">
            <div className="min-w-0">
              <h1 className="m-0 text-[24px] leading-tight font-bold">{it.ex.name}</h1>
              <p className="m-0 text-[14px] text-muted">{it.sets > 1 ? t('train.setOf', { n: step.set, of: it.sets }) : it.warm ? t('train.warm') : ''}</p>
              {st?.last && !it.warm && <p className="m-0 text-[12px] text-gold" data-train-last>{t('log.lastShort', { sets: setsText(st.last.sets) })}</p>}
            </div>
            <HowToButton ex={it.ex} onOpen={setHow} />
          </div>
          <div className="flex flex-1 flex-col items-center justify-center gap-2 py-2">
            {it.secs ? (
              <>
                <span className="text-[80px] leading-none font-bold tabular-nums" aria-live="polite">{left ?? it.secs}</span>
                <span className="text-[13px] text-muted">{t('train.seconds')}</span>
              </>
            ) : (
              <>
                <span className="text-[80px] leading-none font-bold tabular-nums">{it.reps ?? 10}</span>
                <span className="text-[13px] text-muted">{t('train.repsLabel')}</span>
              </>
            )}
          </div>
          {!it.warm && (weighted || !it.secs) && (
            <div className="flex items-center justify-center gap-2" data-set-inputs>
              <span className="text-[13px] font-semibold text-muted">{t('log.did')}</span>
              {weighted && (
                <label className="flex items-center gap-1.5">
                  <span className="sr-only">{t('log.kgFor', { n: step.set })}</span>
                  <input className="input w-[88px] text-center" inputMode="decimal" value={kg} placeholder="—" onChange={(e) => setKg(e.target.value)} data-train-kg />
                  <span className="text-[12px] text-muted">kg</span>
                </label>
              )}
              {weighted && !it.secs && <span className="text-muted">×</span>}
              {!it.secs && (
                <label className="flex items-center gap-1.5">
                  <span className="sr-only">{t('log.repsFor', { n: step.set })}</span>
                  <input className="input w-[72px] text-center" inputMode="numeric" value={reps} onChange={(e) => setReps(e.target.value)} data-train-reps />
                  <span className="text-[12px] text-muted">{t('log.reps')}</span>
                </label>
              )}
            </div>
          )}
          <div className="flex gap-2">
            {it.secs ? <button type="button" className="btn flex-1" onClick={() => setPaused((p) => !p)}><Icon name={paused ? 'play' : 'pause'} size={16} />{paused ? t('train.resume') : t('train.pause')}</button> : null}
            <button type="button" className="btn-gold min-h-[54px] flex-[2] text-[15px]" onClick={finishSet} data-done-set><Icon name="check" size={18} />{t('train.doneSet')}</button>
          </div>
        </div>
      )}
      <ExerciseSheet ex={how} onClose={() => setHow(null)} />
    </div>
  )
}
