import { useMemo, useState, type ReactNode } from 'react'
import { Link, useParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import type { LibExercise } from '../../data/exercises'
import { kindOf, loadFor, type ChBlock, type ChDay, type ChItem, type Challenge, type Lift, type MaxKey } from '../../data/challenge66'
import { CH_CODE, challengeDay, challengeHabit, challengeMax, challengeStart, habitStreak, isPremiumError, localDay, useChallengeProgram, useMyChallenge, type ChallengeRun } from '../../db/challenge'
import { exerciseStats, exKey } from '../../db/sets'
import { useLibrary } from '../../lib/library'
import { useMakerRules } from '../../components/Tier'
import { MoveFigure } from '../../components/MoveFigure'
import { ExerciseSheet, HowToButton } from '../../components/ExerciseSheet'
import { ExerciseLine, SetLogger } from '../../components/SetLogger'
import { ShareButton } from '../../components/ShareCard'
import { Notice } from '../../components/controls'
import { Icon, Loading, Sheet } from '../../components/ui'
import { useToast } from '../../components/toast'
import { haptic } from '../../lib/haptics'
import { MemberPage } from './Health'
import { FOLDER, PremiumLock } from './Challenges66'

// Member app › Challenges › 66 Days Challenge › the hybrid plan (parts 60–61): the 66 days Sabir supplied, with App Premium. The overview is a board of the
// 66 days in their 7-day cycle, today's three habits and the maxes; each day shows its blocks with the kg for every %,
// the figure and how-to of library moves, an easier option for the hardest ones, and the set logger. Days are ticked off
// in any order; the next one is the first not done.

const BASE = `${FOLDER}/hybrid`
const MAX_KEYS: Lift[] = ['squat', 'snatch', 'clean']

const useChallengeData = () => useChallengeProgram(CH_CODE)
function useSetRun() {
  const qc = useQueryClient()
  return (r: ChallengeRun) => qc.setQueryData(['challenge', CH_CODE], r)
}

export default function Challenge66Page() {
  const { day } = useParams()
  return day ? <DayPage n={Number(day)} /> : <Overview />
}

// The overview ------------------------------------------------------------------------------------------------------------
function Overview() {
  const { t } = useTranslation()
  const prog = useChallengeData()
  const run = useMyChallenge()
  const rules = useMakerRules()
  const toast = useToast()
  const setRun = useSetRun()
  const locked = rules.locked.get('hybrid') === 'coach'
  const start = useMutation({
    mutationFn: (again: boolean) => challengeStart(again),
    onSuccess: (r) => { haptic('success'); setRun(r); toast(t('c66.started')) },
    onError: (e: Error) => toast(isPremiumError(e) ? t('c66.lockedTitle') : e.message),
  })
  if (prog.isLoading || run.isLoading || rules.loading) return <MemberPage title={t('c66.title')} back={FOLDER}><Loading rows={4} /></MemberPage>
  if (!prog.data) return <MemberPage title={t('c66.title')} back={FOLDER}><Notice tone="error">{(prog.error as Error | null)?.message ?? ''}</Notice></MemberPage>
  const p = prog.data
  const r = run.data ?? null
  return (
    <MemberPage title={t('c66.title')} back={FOLDER} wide>
      <ul className="-mt-2 m-0 flex list-none flex-wrap gap-x-5 gap-y-1 p-0 text-[14px] text-ink-soft" data-c66-meta>
        <li className="flex items-center gap-1.5"><Icon name="calendar" size={16} className="text-gold" />{t('c66.metaDays')}</li>
        <li className="flex items-center gap-1.5"><Icon name="bolt" size={16} className="text-gold" />{t('c66.metaStyle')}</li>
        <li className="flex items-center gap-1.5"><Icon name="chart" size={16} className="text-gold" />{t('c66.metaLevel')}</li>
      </ul>
      {r?.finished_at && <Finished run={r} />}
      {!r && (
        <section className="card flex flex-col gap-4 p-5" data-c66-intro>
          <p className="m-0 text-[15px] leading-relaxed text-ink-soft">{t('c66.overview')}</p>
          <Facts />
          <Habits program={p} run={null} />
          {p.locked ? <PremiumLock compact /> : locked ? (
            <>
              <Notice tone="warn">{t('c66.locked')}</Notice>
              <Link to="/app/chat" className="btn no-underline"><Icon name="chat" size={17} />{t('c66.message')}</Link>
            </>
          ) : (
            <button type="button" className="btn-gold" disabled={start.isPending} onClick={() => start.mutate(false)} data-c66-start>
              <Icon name="play" size={17} />{start.isPending ? t('c66.starting') : t('c66.start')}
            </button>
          )}
        </section>
      )}
      {r && !r.finished_at && <NextUp program={p} run={r} />}
      {r && <Habits program={p} run={r} />}
      <Weeks program={p} run={r} />
      <Board program={p} run={r} />
      {r && <Maxes run={r} />}
      {r && (
        <details className="card p-5" data-c66-about>
          <summary className="cursor-pointer text-[15px] font-semibold">{t('c66.title')}</summary>
          <div className="mt-3 flex flex-col gap-3">
            <p className="m-0 text-[14px] leading-relaxed text-ink-soft">{t('c66.overview')}</p>
            <Facts />
          </div>
        </details>
      )}
      {r && (
        <button type="button" className="link-btn self-start text-[13px]" disabled={start.isPending}
          onClick={() => { if (window.confirm(t('c66.againConfirm'))) start.mutate(true) }} data-c66-again>{t('c66.again')}</button>
      )}
    </MemberPage>
  )
}

function Facts() {
  const { t } = useTranslation()
  return (
    <ul className="m-0 flex list-none flex-col gap-2 p-0 text-[14px] leading-normal">
      {(['f1', 'f2', 'f3', 'f4', 'f5', 'f6'] as const).map((k) => (
        <li key={k} className="flex gap-2"><Icon name="check" size={15} className="mt-0.5 flex-none text-gold" />{t(`c66.${k}`)}</li>
      ))}
    </ul>
  )
}

function NextUp({ program, run }: { program: Challenge; run: ChallengeRun }) {
  const { t } = useTranslation()
  const n = run.next ?? program.total
  const pct = Math.round((run.days_done / program.total) * 100)
  return (
    <Link to={`${BASE}/${n}`} className="card flex flex-col gap-3 p-5 text-ink no-underline" data-c66-next={n}>
      <div className="flex items-baseline justify-between gap-3">
        <span className="font-display text-[34px] leading-none">{t('c66.dayOf', { n, total: program.total })}</span>
        <span className="text-[13px] text-muted">{t('c66.doneCount', { count: run.days_done })}</span>
      </div>
      <div className="h-2 overflow-hidden rounded-full bg-line" role="progressbar" aria-valuemin={0} aria-valuemax={program.total} aria-valuenow={run.days_done} aria-label={t('c66.doneCount', { count: run.days_done })}>
        <div className="h-full rounded-full bg-gold" style={{ width: `${pct}%` }} />
      </div>
      <div className="flex items-center gap-3">
        <span className="min-w-0 flex-1">
          <span className="block text-[12px] text-muted">{t('c66.next')}</span>
          <span className="block text-[16px] font-bold">{t(`c66.kind.${kindOf(n)}`)}{program.outline[n - 1]?.t ? ` · ${program.outline[n - 1].t}` : ''}</span>
        </span>
        <span className="btn-gold btn-sm">{t('c66.open', { n })}<Icon name="chevronRight" size={16} /></span>
      </div>
    </Link>
  )
}

/** The schedule a week at a time (Week 1–10), each day a card with the figure of its first main move. */
function Weeks({ program, run }: { program: Challenge; run: ChallengeRun | null }) {
  const { t } = useTranslation()
  const lib = useLibrary()
  const weeks = Math.ceil(program.total / 7)
  const [w, setW] = useState(() => Math.floor(((run?.next ?? 1) - 1) / 7))
  const days = program.outline.slice(w * 7, w * 7 + 7)
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="c66-weeks" data-c66-weeks>
      <h2 id="c66-weeks" className="m-0 text-[16px] font-bold">{t('c66.schedule')}</h2>
      <div role="tablist" aria-label={t('c66.schedule')} className="-mx-1 flex gap-2 overflow-x-auto px-1 pb-1 [scrollbar-width:none]">
        {Array.from({ length: weeks }, (_, i) => (
          <button key={i} type="button" role="tab" aria-selected={w === i} aria-controls="c66-week-panel" data-week={i + 1}
            onClick={() => { haptic('select'); setW(i) }}
            className={`flex-none rounded-full border px-4 py-2 text-[13px] font-semibold ${w === i ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface-2 text-muted'}`}>
            {t('c66.week', { n: i + 1 })}
          </button>
        ))}
      </div>
      <ol id="c66-week-panel" role="tabpanel" className="relative m-0 flex list-none flex-col gap-3 p-0 pl-6 before:absolute before:top-2 before:bottom-2 before:left-[7px] before:w-px before:bg-line">
        {days.map((d) => {
          const done = !!run?.done[String(d.d)]
          const next = run?.next === d.d
          const ex = d.lead ? lib.data?.find((e) => e.id === d.lead) : undefined
          const sub = d.k === 'mobility' ? t('c66.kind.mobility') : d.sub
          return (
            <li key={d.d} className="relative">
              <span aria-hidden="true" className={`absolute top-6 -left-6 h-[15px] w-[15px] rounded-full border-2 ${done ? 'border-gold bg-gold' : next ? 'border-gold bg-ground' : 'border-line-strong bg-ground'}`} />
              <Link to={`${BASE}/${d.d}`} className="flex items-center gap-3 rounded-2xl border border-line bg-surface-2 p-2.5 text-ink no-underline" data-c66-card={d.d}>
                <span className="h-16 w-16 flex-none overflow-hidden rounded-xl bg-surface-3" aria-hidden="true">
                  {ex ? <MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} crop label={ex.name} at={0.4} /> : <span className="flex h-full items-center justify-center text-faint"><Icon name="dumbbell" size={20} /></span>}
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block text-[15px] font-bold">{t('c66.dayTitle', { n: d.d, kind: t(`c66.kind.${d.k}`) })}</span>
                  <span className="block truncate text-[13px] text-muted">{d.t ?? sub}</span>
                </span>
                {done ? <span className="flex h-7 w-7 flex-none items-center justify-center rounded-full bg-gold text-on-gold" aria-label={t('c66.stateDone')}><Icon name="check" size={15} /></span>
                  : next ? <span className="flex-none text-[12px] font-semibold text-gold">{t('c66.next')}</span>
                  : program.locked ? <Icon name="lock" size={16} className="flex-none text-faint" />
                  : <Icon name="chevronRight" size={18} className="flex-none text-faint" />}
              </Link>
            </li>
          )
        })}
      </ol>
    </section>
  )
}

/** The 66 days in their 7-day cycle: done days filled gold, the next one ringed. */
function Board({ program, run }: { program: Challenge; run: ChallengeRun | null }) {
  const { t } = useTranslation()
  const head = program.outline.slice(0, 7).map((d) => d.k)
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="c66-board">
      <h2 id="c66-board" className="m-0 text-[16px] font-bold">{t('c66.board')}</h2>
      <div className="grid grid-cols-7 gap-1.5" aria-hidden="true">
        {head.map((k, i) => <span key={i} className="truncate text-center text-[11px] font-semibold text-muted">{t(`c66.kindShort.${k}`)}</span>)}
      </div>
      <ol className="m-0 grid list-none grid-cols-7 gap-1.5 p-0" data-c66-board>
        {program.outline.map((d) => {
          const done = !!run?.done[String(d.d)]
          const next = run?.next === d.d
          const light = d.k === 'mobility'
          const state = done ? t('c66.stateDone') : next ? t('c66.stateNext') : ''
          return (
            <li key={d.d}>
              <Link to={`${BASE}/${d.d}`} aria-label={`${t('c66.dayN', { n: d.d })}, ${t(`c66.kind.${d.k}`)}${state}`} data-c66-day={d.d} data-done={done || undefined}
                className={`flex aspect-square items-center justify-center rounded-lg border text-[13px] font-semibold no-underline tabular-nums ${
                  done ? 'border-gold bg-gold text-on-gold' : next ? 'border-gold text-gold ring-2 ring-gold/40' : light ? 'border-dashed border-line text-faint' : 'border-line bg-surface-2 text-ink'}`}>
                {d.d}
              </Link>
            </li>
          )
        })}
      </ol>
    </section>
  )
}

/** Today's three habits (read-only before the start), with the streak. */
function Habits({ program, run }: { program: Challenge; run: ChallengeRun | null }) {
  const { t } = useTranslation()
  const setRun = useSetRun()
  const toast = useToast()
  const today = run?.habits[localDay()] ?? []
  const tick = useMutation({
    mutationFn: ({ code, on }: { code: string; on: boolean }) => challengeHabit(code, on),
    onSuccess: (r) => setRun(r),
    onError: (e: Error) => toast(e.message),
  })
  const streak = habitStreak(run, program.habits.length)
  return (
    <section className={run ? 'card flex flex-col gap-3 p-5' : 'flex flex-col gap-2'} aria-labelledby="c66-habits">
      <h2 id="c66-habits" className="m-0 text-[16px] font-bold">{run ? t('c66.today') : t('c66.habitsTitle')}</h2>
      <div className="flex flex-wrap gap-2" data-c66-habits>
        {program.habits.map((h) => {
          const on = today.includes(h.code)
          if (!run) return <span key={h.code} className="rounded-full border border-line px-3.5 py-2 text-[13px] font-semibold">{t(`c66.habit.${h.code}`, { defaultValue: h.name })}</span>
          return (
            <button key={h.code} type="button" aria-pressed={on} disabled={tick.isPending} data-habit={h.code}
              onClick={() => { haptic(on ? 'tap' : 'success'); tick.mutate({ code: h.code, on: !on }) }}
              className={`flex items-center gap-1.5 rounded-full border px-3.5 py-2 text-[13px] font-semibold ${on ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>
              {on && <Icon name="check" size={14} />}{t(`c66.habit.${h.code}`, { defaultValue: h.name })}
            </button>
          )
        })}
      </div>
      {run && streak > 0 && <p className="m-0 text-[13px] text-gold" data-c66-streak>{t('c66.streak', { count: streak })}</p>}
    </section>
  )
}

function MaxInput({ run, lift, onSaved }: { run: ChallengeRun; lift: MaxKey; onSaved?: () => void }) {
  const { t } = useTranslation()
  const setRun = useSetRun()
  const toast = useToast()
  const cur = run.maxes[lift]
  const [v, setV] = useState(cur ? String(cur) : '')
  const save = useMutation({
    mutationFn: () => {
      const n = Number(v.replace(',', '.'))
      return challengeMax(lift, v.trim() === '' ? null : n)
    },
    onSuccess: (r) => { haptic('success'); setRun(r); toast(t('c66.saved')); onSaved?.() },
    onError: (e: Error) => toast(e.message),
  })
  const changed = v.trim() !== (cur ? String(cur) : '')
  return (
    <form className="flex items-end gap-2" onSubmit={(e) => { e.preventDefault(); if (changed) save.mutate() }} data-max={lift}>
      <label className="flex min-w-0 flex-1 flex-col gap-1 text-[13px] font-semibold">
        {t(`c66.lift.${lift}`)}
        <span className="flex items-center gap-2">
          <input className="input w-full" inputMode="decimal" value={v} onChange={(e) => setV(e.target.value)} placeholder="0" aria-describedby="c66-kg" />
          <span id="c66-kg" className="text-[13px] text-muted">{t('c66.kg')}</span>
        </span>
      </label>
      <button type="submit" className="btn btn-sm" disabled={!changed || save.isPending}>{t('c66.save')}</button>
    </form>
  )
}

function Maxes({ run }: { run: ChallengeRun }) {
  const { t } = useTranslation()
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="c66-maxes" data-c66-maxes>
      <h2 id="c66-maxes" className="m-0 text-[16px] font-bold">{t('c66.maxes')}</h2>
      <p className="m-0 text-[13px] text-muted">{t('c66.maxesSub')}</p>
      <div className="grid gap-3 sm:grid-cols-3">{MAX_KEYS.map((k) => <MaxInput key={k} run={run} lift={k} />)}</div>
    </section>
  )
}

function Finished({ run }: { run: ChallengeRun }) {
  const { t } = useTranslation()
  const a = run.maxes.squat; const b = run.maxes.squat_retest
  return (
    <section className="card flex flex-col gap-3 border-accent-line p-5" data-c66-finished>
      <span className="flex h-12 w-12 items-center justify-center rounded-2xl bg-accent-tint text-gold" aria-hidden="true"><Icon name="trophy" size={24} /></span>
      <h2 className="m-0 text-[20px] font-bold">{t('c66.finished')}</h2>
      <p className="m-0 text-[14px] text-ink-soft">{t('c66.finishedSub')}</p>
      {a && b ? <p className="m-0 text-[15px] font-semibold text-gold">{t('c66.squatChange', { a, b })}</p> : null}
      <ShareButton card={{ kind: 'workout', title: t('c66.title'), stats: [[t('c66.board'), '66'], ...(a && b ? [[t('c66.lift.squat'), `${a} → ${b} kg`] as [string, string]] : [])], lines: [t('c66.finishedSub')] }} />
    </section>
  )
}

// A day ---------------------------------------------------------------------------------------------------------------
function DayPage({ n }: { n: number }) {
  const { t } = useTranslation()
  const prog = useChallengeData()
  const run = useMyChallenge()
  const lib = useLibrary()
  const toast = useToast()
  const setRun = useSetRun()
  const [how, setHow] = useState<LibExercise | null>(null)
  const [logging, setLogging] = useState<ChItem | null>(null)
  const [askMax, setAskMax] = useState<Lift | null>(null)
  const day = prog.data?.days.find((d) => d.d === n)
  // Each loggable move gets its Log button once, where it first appears in the day.
  const { logNames, firstLog } = useMemo(() => {
    const names: string[] = []; const first = new Set<ChItem>()
    for (const b of day?.b ?? []) for (const it of b.x) if (it.log && !names.includes(it.n)) { names.push(it.n); first.add(it) }
    return { logNames: names, firstLog: first }
  }, [day])
  const stats = useQuery({ queryKey: ['exercise-stats', logNames.join('|')], queryFn: () => exerciseStats(logNames), enabled: logNames.length > 0 && !!run.data })
  const mark = useMutation({
    mutationFn: (done: boolean) => challengeDay(n, done),
    onSuccess: (r, done) => { haptic(done ? 'success' : 'tap'); setRun(r); toast(done ? t('c66.doneDay', { n }) : t('c66.undo')) },
    onError: (e: Error) => toast(e.message),
  })
  const out = prog.data?.outline.find((d) => d.d === n)
  const title = out ? t('c66.dayTitle', { n, kind: t(`c66.kind.${out.k}`) }) : t('c66.title')
  if (prog.isLoading || run.isLoading) return <MemberPage title={title} back={BASE}><Loading rows={5} /></MemberPage>
  if (prog.data?.locked && out) {
    return (
      <MemberPage title={title} back={BASE} wide>
        <DayNav n={n} total={prog.data.total} />
        <section className="card flex flex-col gap-1 p-5" data-c66-day-outline>
          {out.t && <span className="text-[15px] font-semibold">{out.t}</span>}
          <span className="text-[14px] text-muted">{out.k === 'mobility' ? t('c66.kind.mobility') : out.sub}</span>
        </section>
        <PremiumLock />
      </MemberPage>
    )
  }
  if (!day || !prog.data) return <MemberPage title={t('c66.title')} back={BASE}><Notice>{t('c66.notFound', { n })}</Notice><Link to={BASE} className="btn no-underline">{t('c66.back')}</Link></MemberPage>
  const r = run.data ?? null
  const done = !!r?.done[String(n)]
  const maxes = r?.maxes ?? {}
  const findLib = (id?: string) => (id ? lib.data?.find((e) => e.id === id) : undefined)
  return (
    <MemberPage title={title} back={BASE} wide>
      <DayNav n={n} total={prog.data.total} />
      {day.t && <p className="-mt-2 m-0 text-[15px] text-muted">{day.t}</p>}
      {done && <Notice tone="success">{t('c66.doneDay', { n })}</Notice>}
      {day.b.map((b, i) => (
        <BlockCard key={i} block={b}>
          {b.c === 'test' && r && b.x[0]?.test && <TestInput run={r} test={b.x[0].test} />}
          <ItemList block={b} render={(it, key) => {
            const showLog = !!r && firstLog.has(it)
            const ex = findLib(it.id)
            return (
              <Item key={key} it={it} ex={ex} load={loadFor(it.pct, it.lift, maxes)} stats={showLog ? stats.data?.[exKey(it.n)] : undefined}
                onHow={ex ? (e: LibExercise) => setHow(e) : undefined} onLog={showLog ? () => setLogging(it) : undefined}
                onAddMax={it.lift && r ? () => setAskMax(it.lift!) : undefined} />
            )
          }} />
        </BlockCard>
      ))}
      <div className="flex flex-col gap-2 pt-1">
        {!r ? (
          <Notice>{t('c66.startToTick')} <Link to={BASE} className="font-semibold">{t('c66.start')}</Link></Notice>
        ) : done ? (
          <div className="flex flex-wrap items-center gap-2">
            {n < prog.data.total && <Link to={`${BASE}/${r.next ?? n + 1}`} className="btn-gold no-underline">{t('c66.open', { n: r.next ?? n + 1 })}<Icon name="chevronRight" size={16} /></Link>}
            <ShareButton card={dayCard(day, prog.data.total, t)} />
            <button type="button" className="link-btn text-[13px]" disabled={mark.isPending} onClick={() => mark.mutate(false)} data-c66-undo>{t('c66.undo')}</button>
          </div>
        ) : (
          <button type="button" className="btn-gold" disabled={mark.isPending} onClick={() => mark.mutate(true)} data-c66-done>
            <Icon name="check" size={17} />{t('c66.markDone', { n })}
          </button>
        )}
      </div>
      <ExerciseSheet ex={how} onClose={() => setHow(null)} />
      <SetLogger open={!!logging} onClose={() => setLogging(null)} name={logging?.n ?? ''} timed={false}
        stats={logging ? stats.data?.[exKey(logging.n)] : undefined} planned={planned(logging)} onSaved={() => void stats.refetch()} />
      <Sheet open={!!askMax} onClose={() => setAskMax(null)} title={t('c66.maxes')}>
        {askMax && r && <div className="flex flex-col gap-3"><p className="m-0 text-[13px] text-muted">{t('c66.maxesSub')}</p><MaxInput run={r} lift={askMax} onSaved={() => setAskMax(null)} /></div>}
      </Sheet>
    </MemberPage>
  )
}

function dayCard(day: ChDay, total: number, t: (k: string, o?: Record<string, unknown>) => string) {
  const lines = day.b.flatMap((b) => b.x).filter((x) => x.p || x.q).slice(0, 5).map((x) => `${x.q ? `${x.q} ` : ''}${x.n}${x.p ? ` · ${x.p}` : ''}`)
  return { kind: 'workout' as const, title: `${t('c66.title')}`, stats: [[t('c66.dayN', { n: day.d }), `${day.d} / ${total}`], [t(`c66.kind.${day.k}`), '✓']] as [string, string][], lines }
}

/** "3 × 8–10" → 3 sets of 8 for the logger to start from. */
function planned(it: ChItem | null) {
  const m = /^(\d+)\s*×\s*(\d+)/.exec(it?.p ?? '')
  return m ? { sets: Number(m[1]), reps: Number(m[2]) } : { sets: null, reps: null }
}

function BlockCard({ block, children }: { block: ChBlock; children: ReactNode }) {
  const { t } = useTranslation()
  return (
    <section className="card flex flex-col gap-3 p-4 sm:p-5" data-c66-block={block.c}>
      <header className="flex flex-col gap-1">
        <div className="flex flex-wrap items-center gap-2">
          <h2 className="m-0 text-[16px] font-bold">{block.t ?? t(`c66.block.${block.c}`)}</h2>
          {block.f && <span className="rounded-full bg-accent-tint px-2.5 py-0.5 text-[12px] font-semibold text-gold-light">{block.f}</span>}
        </div>
        {block.note && <p className="m-0 text-[13px] text-ink-soft">{block.note}</p>}
        {block.r && <p className="m-0 flex items-center gap-1 text-[12px] text-muted"><Icon name="clock" size={13} />{block.r}</p>}
      </header>
      {children}
    </section>
  )
}

function ItemList({ block, render }: { block: ChBlock; render: (it: ChItem, key: number) => ReactNode }) {
  const groups: { g: string | undefined; items: ChItem[] }[] = []
  for (const it of block.x) {
    const last = groups[groups.length - 1]
    if (last && last.g === it.g) last.items.push(it)
    else groups.push({ g: it.g, items: [it] })
  }
  return (
    <div className="flex flex-col gap-2">
      {groups.map((grp, i) => (
        <div key={i} className="flex flex-col gap-2">
          {grp.g && <span className="text-[12px] font-bold text-gold">{grp.g}</span>}
          <ul className="m-0 flex list-none flex-col divide-y divide-line-soft p-0">{grp.items.map((it, j) => render(it, i * 100 + j))}</ul>
        </div>
      ))}
    </div>
  )
}

function Item({ it, ex, load, stats, onHow, onLog, onAddMax }: {
  it: ChItem; ex: LibExercise | undefined; load: string | null; stats: Parameters<typeof ExerciseLine>[0]['stats']
  onHow?: (ex: LibExercise) => void; onLog?: () => void; onAddMax?: () => void
}) {
  const { t } = useTranslation()
  const pct = it.pct ? (it.pct.length > 1 ? `${it.pct[0]}–${it.pct[it.pct.length - 1]}%` : `${it.pct[0]}%`) : null
  return (
    <li className="flex gap-3 py-2.5 first:pt-0 last:pb-0" data-c66-item={it.n}>
      <span className="h-12 w-12 flex-none overflow-hidden rounded-xl border border-line-soft bg-surface-2" aria-hidden="true">
        {ex ? <MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} crop label={ex.name} at={0.4} /> : <span className="flex h-full items-center justify-center text-faint"><Icon name="dumbbell" size={18} /></span>}
      </span>
      <div className="flex min-w-0 flex-1 flex-col gap-0.5">
        <span className="text-[15px] leading-snug font-semibold">{it.q && <span className="text-gold">{it.q} </span>}{it.n}</span>
        {(it.p || pct || it.rest) && (
          <span className="text-[13px] text-ink-soft">
            {[it.p, pct && (load ? `${pct} ≈ ${load}` : pct), it.rest].filter(Boolean).join(' · ')}
          </span>
        )}
        {pct && !load && onAddMax && (
          <button type="button" className="link-btn self-start text-[12px]" onClick={onAddMax} data-add-max={it.lift}>{t('c66.addMax', { lift: t(`c66.lift.${it.lift}`).toLowerCase() })}</button>
        )}
        {it.note && <span className="text-[12px] text-muted">{it.note}</span>}
        {it.easy && <span className="text-[12px] text-muted" data-easy>{it.easy}</span>}
        <ExerciseLine stats={stats} />
        {(onHow || onLog) && (
          <span className="mt-1 flex flex-wrap gap-2">
            {ex && onHow && <HowToButton ex={ex} onOpen={onHow} />}
            {onLog && <button type="button" className="btn btn-sm" onClick={onLog} data-log={it.n}><Icon name="edit" size={14} />{t('c66.log')}</button>}
          </span>
        )}
      </div>
    </li>
  )
}

/** Day 2's max test and Day 65's retest: the 1RM saved straight from the day. */
function TestInput({ run, test }: { run: ChallengeRun; test: MaxKey }) {
  const { t } = useTranslation()
  const before = run.maxes.squat
  const now = run.maxes.squat_retest
  return (
    <div className="flex flex-col gap-2 rounded-xl border border-accent-line bg-accent-tint p-3" data-c66-test={test}>
      <span className="text-[13px] font-semibold">{t('c66.yourMax')}</span>
      <MaxInput run={run} lift={test} />
      {test === 'squat_retest' && before && now ? (
        <span className="text-[13px] font-semibold text-gold">{t('c66.squatChange', { a: before, b: now })} · {t('c66.gain', { diff: `${now - before >= 0 ? '+' : ''}${Math.round((now - before) * 10) / 10}` })}</span>
      ) : null}
    </div>
  )
}

function DayNav({ n, total }: { n: number; total: number }) {
  const { t } = useTranslation()
  return (
    <nav aria-label={t('c66.dayNav')} className="-mt-2 flex items-center justify-between gap-2 text-[13px] font-semibold">
      {n > 1 ? <Link to={`${BASE}/${n - 1}`} className="flex items-center gap-1 no-underline"><Icon name="chevronLeft" size={16} />{t('c66.dayN', { n: n - 1 })}</Link> : <span />}
      <Link to={BASE} className="no-underline">{t('c66.back')}</Link>
      {n < total ? <Link to={`${BASE}/${n + 1}`} className="flex items-center gap-1 no-underline">{t('c66.dayN', { n: n + 1 })}<Icon name="chevronRight" size={16} /></Link> : <span />}
    </nav>
  )
}
