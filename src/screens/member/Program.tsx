import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import type { CoachProgram, HiitLevel, PDay, PItem } from '../../data/coachPrograms'
import type { LibExercise } from '../../data/exercises'
import {
  daysBetween, nextSetHint, planSession, replay, weekDays, weekOn, weekRule, dayOn, loaded, type Check, type ItemLog, type PlanBlock, type PlanItem, type SessionLog,
} from '../../lib/coachEngine'
import { clientDecide, markSeen, myProgram, saveSession, useRunView, viewOf, type ProgramRun, type RunView, type SaveSession } from '../../db/programs'
import { exerciseStats, exKey, setsText, type ExStats } from '../../db/sets'
import { useLibrary } from '../../lib/library'
import { fmtDay } from '../../lib/dates'
import { haptic } from '../../lib/haptics'
import { deviceBeep } from '../../lib/beep'
import { MoveFigure } from '../../components/MoveFigure'
import { ExerciseSheet } from '../../components/ExerciseSheet'
import { DeckChoices, DeckDone, DeckNumber, StepDeck, type DeckStep } from '../../components/StepDeck'
import { Notice } from '../../components/controls'
import { Icon, Loading, Sheet } from '../../components/ui'
import { useToast } from '../../components/toast'
import { MemberPage, ProgressBar } from './Health'

// Member app › Plan › Program (part 74): the program the coach sent, week by week. Today's session runs one card at a
// time: a check-in (sleep, soreness, energy, symptoms), then each exercise or superset with its moving figure, the
// target for every set (reps, kg, reps-in-reserve) worked out by the rules engine, a rest timer, intervals with a
// timer, then how it felt. After saving, the moments pop up one at a time: a load going up, reps gained, a week
// complete, recovery mode; and notes and reviews from the coach.

type T = (k: string, o?: Record<string, unknown>) => string
const BASE = '/app/program'
export const useMyProgram = () => useQuery({ queryKey: ['my-program'], queryFn: myProgram, staleTime: 30_000 })
const useLib = () => {
  const q = useLibrary()
  return useMemo(() => new Map((q.data ?? []).map((e) => [e.id, e])), [q.data])
}
const num = (n: number) => (Number.isInteger(n) ? String(n) : String(Math.round(n * 100) / 100))
const amountText = (t: T, it: PItem, n: number) =>
  it.measure === 'secs' ? t('cp.secs', { n }) : it.measure === 'metres' ? t('cp.metres', { n }) : it.measure === 'mins' ? t('cp.mins', { n })
    : it.each ? t('cp.each', { n, side: t(`cp.side.${it.each}`) }) : t('cp.reps', { n })
const rangeText = (t: T, it: PItem) => {
  const r = it.lo === it.hi ? String(it.lo) : `${it.lo}–${it.hi}`
  return it.measure === 'secs' ? `${r} s` : it.measure === 'metres' ? `${r} m` : it.measure === 'mins' ? `${r} min` : it.each ? `${r} / ${t(`cp.side.${it.each}`)}` : r
}
const rirText = (t: T, r: [number, number]) => (r[0] === r[1] ? t('cp.rirOne', { n: r[0] }) : t('cp.rirTarget', { lo: r[0], hi: r[1] }))
/** The name shown: the coach's pain-free stand-in when there is one. */
const shownName = (pi: PlanItem, lib: Map<string, LibExercise>) => {
  const standIn = pi.lib && pi.lib !== pi.item.lib && !pi.item.alts?.includes(pi.lib)
  return standIn ? lib.get(pi.lib!)?.name ?? pi.item.name : pi.item.name
}
const wantsRir = (it: PItem) => it.measure === 'reps' && it.role !== 'mobility' && it.role !== 'cardio'

export default function ProgramPage() {
  const { week, day } = useParams()
  return week && day ? <SessionPage week={Number(week)} day={Number(day)} /> : <Overview />
}

// The overview ---------------------------------------------------------------------------------------------------------------
function Overview() {
  const { t } = useTranslation()
  const q = useMyProgram()
  const v = useRunView(q.data)
  if (q.isLoading) return <MemberPage title={t('cp.title')} back="/app/plan"><Loading rows={4} /></MemberPage>
  if (q.error) return <MemberPage title={t('cp.title')} back="/app/plan"><Notice tone="error">{(q.error as Error).message}</Notice></MemberPage>
  if (!v) return (
    <MemberPage title={t('cp.title')} back="/app/plan">
      <div className="card flex flex-col gap-3 p-5"><p className="m-0 text-[15px] text-ink-soft">{t('cp.none')}</p>
        <Link to="/app/chat" className="btn self-start no-underline"><Icon name="chat" size={17} />{t('cp.message')}</Link></div>
    </MemberPage>
  )
  const { run, program, state } = v
  const today = run.today
  const wk = weekOn(program, run.start, today)
  const shown = Math.min(Math.max(wk, 1), program.weeks.length)
  const rule = weekRule(program, shown)
  const days = weekDays(program, v.input, shown)
  const planned = program.days.filter((d) => d.kind !== 'rest' && !d.optional).length
  const plannedSoFar = Math.min(program.weeks.length, Math.max(0, wk - 1)) * planned
    + (wk >= 1 && wk <= program.weeks.length ? days.filter((d) => d.date <= today && d.day.kind !== 'rest' && !d.day.optional).length : 0)
  const todayDay = wk >= 1 && wk <= program.weeks.length ? days.find((d) => d.date === today) ?? null : null
  const wins = state.moments.filter((m) => m.client && m.tone === 'win').slice(-5).reverse()
  return (
    <MemberPage title={v.title} back="/app/plan" wide>
      <ProgramPopups view={v} />
      <section className="card flex flex-col gap-3 p-5" data-program-cover>
        <div className="flex items-center gap-3">
          <span className="me-avatar shrink-0">{(run.coach?.name ?? 'C').split(/\s+/).map((x) => x[0]).slice(0, 2).join('')}</span>
          <div className="min-w-0">
            <p className="m-0 text-[13px] text-muted">{t('cp.fromCoach', { name: run.coach?.name ?? '' })}</p>
            <p className="m-0 text-[17px] font-bold">{wk === 0 ? t('cp.startsOn', { date: fmtDay(run.start, 'EEE d MMM') }) : wk > program.weeks.length ? t('cp.ended') : t('cp.weekOf', { week: wk, weeks: program.weeks.length }) + ` · ${rule.title}`}</p>
          </div>
        </div>
        <p className="m-0 text-[14px] leading-relaxed text-ink-soft">{program.intro}</p>
        {run.note && <p className="m-0 rounded-xl bg-surface-2 px-3 py-2 text-[14px]" data-coach-note><b>{t('cp.coachNote')}:</b> {run.note}</p>}
        {wk >= 1 && <><ProgressBar value={state.done} max={Math.max(1, plannedSoFar)} label={t('cp.sessions', { done: state.done, planned: plannedSoFar })} />
          <p className="m-0 text-[12px] text-muted">{t('cp.sessions', { done: state.done, planned: plannedSoFar })}</p></>}
        {run.status === 'paused' && <Notice tone="warn">{t('cp.paused')}</Notice>}
      </section>

      {todayDay && run.status === 'active' && <TodayCard view={v} week={shown} day={todayDay.day} done={todayDay.session} />}

      <section className="flex flex-col gap-2" aria-labelledby="cp-week">
        <h2 id="cp-week" className="m-0 text-[16px] font-bold">{t('cp.week', { n: shown })} · {rule.title}</h2>
        <ul className="m-0 grid list-none grid-cols-1 gap-2 p-0 sm:grid-cols-2" data-program-week>
          {days.map(({ day, date, session }) => {
            const status = session?.status === 'done' ? 'done' : session ? 'skipped' : day.kind === 'rest' ? 'rest' : date === today ? 'today' : date < today ? (day.optional ? 'rest' : 'missed') : 'upcoming'
            const chip = { done: ['chip-green', t('cp.done')], skipped: ['chip-muted', t('cp.skipped')], rest: ['chip-muted', t('cp.kind.rest')], today: ['chip-amber', t('cp.today')],
              missed: ['chip-red', t('cp.missed')], upcoming: ['chip-muted', t('cp.upcoming')] }[status] as [string, string]
            return (
              <li key={day.n}>
                <Link to={`${BASE}/${shown}/${day.n}`} className={`card flex items-center gap-3 p-3.5 text-ink no-underline hover:border-gold ${date === today ? 'border-gold/60' : ''}`} data-program-day={day.n} data-status={status}>
                  <span className="flex w-11 shrink-0 flex-col items-center text-[11px] text-muted"><span>{fmtDay(date, 'EEE')}</span><span className="text-[17px] font-bold text-ink">{fmtDay(date, 'd')}</span></span>
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[15px] font-semibold">{day.title}</span>
                    <span className="block text-[12px] text-muted">{t(`cp.kind.${day.kind}`)}{day.minutes[1] ? ` · ${t('cp.minutes', { lo: day.minutes[0], hi: day.minutes[1] })}` : ''}</span>
                  </span>
                  <span className={`chip ${chip[0]}`}>{chip[1]}</span>
                </Link>
              </li>
            )
          })}
        </ul>
      </section>

      <details className="card p-5" data-week-rules>
        <summary className="cursor-pointer text-[15px] font-bold">{t('cp.weekRules')}</summary>
        <dl className="m-0 mt-3 flex flex-col gap-2 text-[14px]">
          <dt className="font-semibold">{t('cp.strength')}</dt><dd className="m-0 text-ink-soft">{rule.strength}</dd>
          <dt className="font-semibold">{t('cp.supersets')}</dt><dd className="m-0 text-ink-soft">{rule.superset}</dd>
          <dt className="font-semibold">{t('cp.check')}</dt><dd className="m-0 text-ink-soft">{rule.check}</dd>
        </dl>
      </details>

      {wins.length > 0 && (
        <section className="card flex flex-col gap-2 p-5" data-wins>
          <h2 className="m-0 text-[16px] font-bold">{t('cp.wins')}</h2>
          <ul className="m-0 flex list-none flex-col gap-1.5 p-0 text-[14px]">
            {wins.map((m) => <li key={m.key} className="flex items-start gap-2"><Icon name="trophy" size={16} className="mt-0.5 shrink-0 text-gold" />
              <span><b>{t(`cp.m.${m.kind}.t`, m.vars)}</b> {t(`cp.m.${m.kind}.b`, m.vars)}</span></li>)}
          </ul>
        </section>
      )}

      {run.notes.length > 0 && (
        <section className="card flex flex-col gap-3 p-5" data-coach-notes>
          <h2 className="m-0 text-[16px] font-bold">{t('cp.notes')}</h2>
          {[...run.notes].reverse().map((n) => (
            <div key={n.id} className="rounded-xl bg-surface-2 px-3 py-2.5">
              <p className="m-0 text-[12px] text-muted">{n.kind === 'review' ? t('cp.review', { week: n.week }) : n.by} · {fmtDay(n.at, 'd MMM')}</p>
              <p className="m-0 whitespace-pre-line text-[14px]">{n.body}</p>
            </div>
          ))}
        </section>
      )}

      <details className="card p-5">
        <summary className="cursor-pointer text-[15px] font-bold">{t('cp.howItWorks')}</summary>
        <ul className="m-0 mt-3 flex list-disc flex-col gap-1.5 ps-5 text-[14px] text-ink-soft">{program.forClient.map((x) => <li key={x}>{x}</li>)}</ul>
      </details>
      <details className="card p-5">
        <summary className="cursor-pointer text-[15px] font-bold">{t('cp.safety')}</summary>
        <ul className="m-0 mt-3 flex list-disc flex-col gap-1.5 ps-5 text-[14px] text-ink-soft">{program.safety.map((x) => <li key={x}>{x}</li>)}</ul>
      </details>
    </MemberPage>
  )
}

function TodayCard({ view, week, day, done }: { view: RunView; week: number; day: PDay; done: SessionLog | null }) {
  const { t } = useTranslation()
  if (day.kind === 'rest') return (
    <section className="card flex items-start gap-3 p-5" data-today="rest"><Icon name="moon" size={22} className="mt-0.5 text-gold" />
      <div><p className="m-0 text-[16px] font-bold">{t('cp.rest')}</p><p className="m-0 text-[14px] text-ink-soft">{t('cp.restBody')}</p></div></section>
  )
  return (
    <section className="card flex flex-col gap-3 border-gold/50 p-5" data-today={day.n}>
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="m-0 text-[12px] font-semibold text-gold">{t('cp.today')} · {t(`cp.kind.${day.kind}`)} · {t('cp.minutes', { lo: day.minutes[0], hi: day.minutes[1] })}</p>
          <p className="m-0 text-[20px] font-bold">{day.title}</p>
        </div>
        {done?.status === 'done' && <span className="chip chip-green">{t('cp.doneOn', { minutes: done.minutes ?? 0 })}</span>}
      </div>
      <p className="m-0 text-[14px] text-ink-soft">{day.goal}</p>
      <Link to={`${BASE}/${week}/${day.n}`} className={`${done ? 'btn' : 'btn-gold'} no-underline`} data-start-today><Icon name="play" size={17} />{done ? t('cp.view') : t('cp.start')}</Link>
      {view.state.deload > 0 && <Notice tone="warn">{t('cp.deloadTitle')}: {t('cp.deloadBody')}</Notice>}
    </section>
  )
}

// A session ---------------------------------------------------------------------------------------------------------------------
interface Row { kg: string; amt: string; rir: number | null; done: boolean }
interface ItemRun { rows: Row[]; pain?: boolean; skipped?: boolean; split?: boolean }
type Phase = 'intro' | 'check' | 'stop' | 'notice' | 'warm' | 'work' | 'hiit' | 'cool' | 'after' | 'saved'
interface Saved { phase: Phase; check: Check; logs: Record<string, ItemRun>; startedAt: number | null; block: number; hiitRounds: number; at: number }
const storeKey = (run: string, w: number, d: number) => `sf.prog.${run}.${w}.${d}`
const load = (k: string): Saved | null => {
  try { const s = JSON.parse(localStorage.getItem(k) ?? 'null') as Saved | null; return s && Date.now() - s.at < 12 * 3_600_000 ? s : null } catch { return null }
}
const store = (k: string, s: Saved | null) => { try { if (s) localStorage.setItem(k, JSON.stringify(s)); else localStorage.removeItem(k) } catch { /* private mode */ } }

function SessionPage({ week, day: dayN }: { week: number; day: number }) {
  const { t } = useTranslation()
  const q = useMyProgram()
  const v = useRunView(q.data)
  if (q.isLoading) return <MemberPage title={t('cp.title')} back={BASE}><Loading rows={4} /></MemberPage>
  if (!v) return <MemberPage title={t('cp.title')} back={BASE}><Notice tone="error">{(q.error as Error | null)?.message ?? t('cp.none')}</Notice></MemberPage>
  const day = v.program.days.find((d) => d.n === dayN)
  if (!day || week < 1 || week > v.program.weeks.length) return <MemberPage title={t('cp.title')} back={BASE}><Notice tone="error">{t('cp.none')}</Notice></MemberPage>
  return <Session key={`${v.run.id}-${week}-${dayN}`} view={v} week={week} day={day} />
}

function Session({ view, week, day }: { view: RunView; week: number; day: PDay }) {
  const { t } = useTranslation()
  const { run, program, input, state } = view
  const lib = useLib()
  const qc = useQueryClient()
  const nav = useNavigate()
  const key = storeKey(run.id, week, day.n)
  const restored = useMemo(() => load(key), [key])
  const date = useMemo(() => {
    const d = new Date(Date.parse(`${run.start}T00:00:00Z`) + ((week - 1) * 7 + day.n - 1) * 86_400_000).toISOString().slice(0, 10)
    return d
  }, [run.start, week, day.n])
  const existing = run.sessions.find((s) => s.week === week && s.day === day.n) ?? null
  const future = date > run.today
  const [phase, setPhase] = useState<Phase>(restored?.phase && restored.phase !== 'saved' ? restored.phase : 'intro')
  const [check, setCheck] = useState<Check>(restored?.check ?? {})
  const [logs, setLogs] = useState<Record<string, ItemRun>>(restored?.logs ?? {})
  const [startedAt, setStartedAt] = useState<number | null>(restored?.startedAt ?? null)
  const [block, setBlock] = useState(restored?.block ?? 0)
  const [hiitRounds, setHiitRounds] = useState(restored?.hiitRounds ?? 0)
  const [stopAsk, setStopAsk] = useState(false)
  const [savedRun, setSavedRun] = useState<ProgramRun | null>(null)
  const [savedSessionId, setSavedSessionId] = useState<string | null>(null)
  const [savedStatus, setSavedStatus] = useState<SessionLog['status']>('done')
  // The engine's state without this day (when it's logged again), and the plan with today's check-in.
  const base = useMemo(() => {
    const others = { ...input, sessions: input.sessions.filter((s) => !(s.week === week && s.day === day.n)) }
    return { input: others, state: existing ? replay(program, others) : state }
  }, [input, state, existing, program, week, day.n])
  const names = useMemo(() => [...new Set(day.items.map((i) => lib.get(i.lib ?? '')?.name ?? i.name))], [day.items, lib])
  const stats = useQuery({ queryKey: ['exercise-stats', 'program', names], queryFn: () => exerciseStats(names), enabled: lib.size > 0 && names.length > 0, staleTime: 60_000 })
  const known = useMemo(() => {
    const k: Record<string, number> = {}
    for (const [n, s] of Object.entries(stats.data ?? {})) if (s.best?.e1rm) k[n] = Number(s.best.e1rm)
    return k
  }, [stats.data])
  const plan = useMemo(() => planSession(program, base.input, base.state, week, day.n, { check, known, today: run.today }), [program, base, week, day.n, check, known, run.today])
  const blocks = plan.blocks.filter((b) => b.items.length)
  useEffect(() => { if (phase !== 'saved' && phase !== 'intro') store(key, { phase, check, logs, startedAt, block, hiitRounds, at: Date.now() }) }, [key, phase, check, logs, startedAt, block, hiitRounds])

  // Rows for each exercise: the targets and kg from the plan (the last kg when the plan has none).
  const rowsFor = (pi: PlanItem): Row[] => {
    const st = stats.data?.[exKey(lib.get(pi.lib ?? '')?.name ?? pi.item.name)]
    const lastKg = st?.last?.sets.at(-1)?.kg
    return pi.sets.map((s) => ({ kg: s.kg != null ? num(s.kg) : pi.first && lastKg && loaded(pi.item) ? num(Number(lastKg)) : '', amt: String(s.target), rir: null, done: false }))
  }
  const ensure = () => setLogs((l) => {
    const next = { ...l }
    for (const b of blocks) for (const pi of b.items) if (!next[pi.item.key] && !pi.skip) next[pi.item.key] = { rows: rowsFor(pi) }
    return next
  })
  const begin = () => {
    ensure()
    if (!startedAt) setStartedAt(Date.now())
    if (plan.lighter || plan.deload) setPhase('notice')
    else if (day.warmup) setPhase('warm')
    else setPhase(day.hiit ? 'hiit' : 'work')
  }
  const afterWarm = () => setPhase(day.hiit ? 'hiit' : blocks.length ? 'work' : 'cool')

  const save = useMutation({
    mutationFn: (status: SessionLog['status']) => {
      const items: Record<string, ItemLog> = {}
      const logsOut: SaveSession['logs'] = []
      const pain: { key: string; label: string }[] = []
      for (const b of blocks) for (const pi of b.items) {
        const r = logs[pi.item.key]
        if (!r) continue
        const done = r.rows.filter((x) => x.done)
        const m = pi.item.measure
        const out = done.map((x) => {
          const a = Number(x.amt) || 0, kg = x.kg.trim() === '' ? null : Number(x.kg)
          return { kg, reps: m === 'reps' ? a : null, secs: m === 'secs' ? a : null, m: m === 'metres' ? a : null, mins: m === 'mins' ? a : null, rir: x.rir }
        })
        items[pi.item.key] = { sets: out, v: pi.lib ?? null, pain: r.pain || undefined, skipped: r.skipped || undefined, split: r.split || undefined,
          partial: pi.sets.some((s) => s.partial) && done.length === pi.sets.length ? true : undefined }
        if (r.pain) pain.push({ key: pi.item.key, label: pi.item.name })
        const ex = lib.get(pi.lib ?? '')
        if (out.length && m !== 'metres') logsOut.push({ name: ex?.name ?? pi.item.name, part: ex?.part ?? null, sets: out.map((o) => ({ kg: o.kg, reps: o.reps, secs: o.secs ?? (o.mins ? o.mins * 60 : null) })) })
      }
      const minutes = startedAt ? Math.max(1, Math.round((Date.now() - startedAt) / 60_000)) : null
      const hiit = plan.hiit ? { level: plan.hiit.index, rounds: hiitRounds, reason: plan.hiit.reason && plan.hiit.reason !== 'week' ? plan.hiit.reason : null } : null
      const draft: SessionLog = { id: 'draft', week, day: day.n, date: date > run.today ? run.today : date, status, minutes, check, items, hiit, at: new Date().toISOString() }
      const after = replay(program, { ...base.input, sessions: [...base.input.sessions, draft] })
      const dl = after.moments.find((m) => m.session === 'draft' && m.kind === 'deload')
      return saveSession(run.id, { week, day: day.n, date: draft.date, status, minutes, check, items, hiit, logs: logsOut, pain, deload: !!dl, deload_why: dl ? String(dl.vars.why === 'performance' ? 'falling performance' : dl.vars.why === 'effort' ? 'the RIR target missed' : 'poor recovery') : undefined })
    },
    onSuccess: async (r, status) => {
      haptic('success')
      setSavedStatus(status)
      store(key, null)
      setSavedRun(r)
      setSavedSessionId(r.sessions.find((s) => s.week === week && s.day === day.n)?.id ?? null)
      qc.setQueryData(['my-program'], r)
      await Promise.all(['exercise-stats', 'workout-logs', 'muscle-week', 'today-rings', 'workout-analysis', 'my-bests', 'ex-history'].map((k) => qc.invalidateQueries({ queryKey: [k] })))
      setPhase('saved')
    },
    onError: () => haptic('warning'),
  })

  const header = (
    <div className="flex items-center justify-between gap-3">
      <p className="m-0 text-[13px] text-muted">{t('cp.week', { n: week })} · {fmtDay(date, 'EEE d MMM')} · {t(`cp.kind.${day.kind}`)}</p>
      {phase !== 'intro' && phase !== 'saved' && phase !== 'stop' && (
        <button type="button" className="btn btn-sm border-red/50 text-red" onClick={() => setStopAsk(true)} data-stop><Icon name="alert" size={15} />{t('cp.stop')}</button>
      )}
    </div>
  )
  const stopSheet = (
    <Sheet open={stopAsk} onClose={() => setStopAsk(false)} title={t('cp.stopAsk')}>
      <div className="flex flex-col gap-4">
        <p className="m-0 text-[15px] leading-relaxed">{t('cp.stopAskBody')}</p>
        <a href="tel:112" className="btn no-underline"><Icon name="phone" size={17} />112</a>
        <button type="button" className="btn-gold border-red bg-red" disabled={save.isPending} onClick={() => { setStopAsk(false); save.mutate('stopped') }} data-stop-yes>{t('cp.stopYes')}</button>
        <button type="button" className="btn" onClick={() => setStopAsk(false)}>{t('cp.stopNo')}</button>
      </div>
    </Sheet>
  )

  if (day.kind === 'rest') return (
    <MemberPage title={day.title} back={BASE}>
      {header}
      <section className="card flex flex-col gap-3 p-5"><Icon name="moon" size={26} className="text-gold" /><p className="m-0 text-[15px]">{day.goal}</p>
        <ul className="m-0 flex list-disc flex-col gap-1 ps-5 text-[14px] text-ink-soft">{day.notes.map((n) => <li key={n}>{n}</li>)}</ul></section>
    </MemberPage>
  )

  return (
    <MemberPage title={day.title} back={BASE} wide>
      {header}
      {stopSheet}
      {save.error && <Notice tone="error">{(save.error as Error).message}</Notice>}
      {phase === 'intro' && (
        <section className="card flex flex-col gap-4 p-5" data-session-intro>
          <p className="m-0 text-[15px] leading-relaxed text-ink-soft">{day.goal}</p>
          <p className="m-0 text-[13px] text-muted">{t('cp.minutes', { lo: day.minutes[0], hi: day.minutes[1] })}{existing?.status === 'done' ? ` · ${t('cp.lastDone', { date: fmtDay(existing.date, 'd MMM') })}` : ''}</p>
          {day.items.length > 0 && (
            <div className="flex flex-col gap-2">
              <h2 className="m-0 text-[14px] font-bold">{t('cp.whatsComing')}</h2>
              <ul className="m-0 grid list-none grid-cols-2 gap-2 p-0 sm:grid-cols-3">
                {plan.blocks.flatMap((b) => b.items).map((pi) => {
                  const ex = lib.get(pi.lib ?? '')
                  return (
                    <li key={pi.item.key} className={`rounded-2xl border border-line bg-surface-2 p-2 ${pi.skip ? 'opacity-50' : ''}`}>
                      {ex && <MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} crop className="mx-auto max-w-[120px]" label={ex.name} />}
                      <p className="m-0 text-[12px] font-semibold leading-tight">{pi.item.pair ? `${pi.item.pair}${plan.blocks.find((b) => b.pair === pi.item.pair)?.items.indexOf(pi) === 0 ? 1 : 2} ` : ''}{shownName(pi, lib)}</p>
                      <p className="m-0 text-[11px] text-muted">{pi.sets.length} × {rangeText(t, pi.item)}</p>
                    </li>
                  )
                })}
              </ul>
            </div>
          )}
          {day.hiit && plan.hiit && <p className="m-0 text-[14px]"><b>{t('cp.hiit.level', { name: plan.hiit.level.name })}</b></p>}
          <ul className="m-0 flex list-disc flex-col gap-1 ps-5 text-[13px] text-ink-soft">{day.notes.map((n) => <li key={n}>{n}</li>)}</ul>
          {future ? <Notice tone="info">{t('cp.preview', { date: fmtDay(date, 'EEE d MMM') })}</Notice> : run.status !== 'active' ? <Notice tone="warn">{t('cp.paused')}</Notice> : (
            <button type="button" className="btn-gold" onClick={() => setPhase('check')} data-session-start><Icon name="play" size={17} />{existing ? t('cp.again') : t('cp.startDay', { day: day.title })}</button>
          )}
        </section>
      )}
      {phase === 'check' && <CheckIn program={program} day={day} week={week} run={run} value={check} onChange={setCheck}
        onDone={(c) => { if (c.symptoms) setPhase('stop'); else begin() }} />}
      {phase === 'stop' && (
        <section className="card flex flex-col gap-4 p-5" data-session-stop>
          <h2 className="m-0 text-[20px] font-bold">{t('cp.stopTitle')}</h2>
          <p className="m-0 text-[15px] leading-relaxed">{t('cp.stopBody')}</p>
          <a href="tel:112" className="btn no-underline"><Icon name="phone" size={17} />112</a>
          <button type="button" className="btn-gold" disabled={save.isPending} onClick={() => save.mutate('skipped')} data-tell-coach>{save.isPending ? t('cp.saving') : t('cp.tellCoach')}</button>
        </section>
      )}
      {phase === 'notice' && (
        <section className="card flex flex-col gap-3 p-5" data-session-notice>
          <Icon name="heart" size={26} className="text-gold" />
          <h2 className="m-0 text-[20px] font-bold">{plan.deload ? t('cp.deloadTitle') : t('cp.lighterTitle')}</h2>
          <p className="m-0 text-[15px] leading-relaxed text-ink-soft">{plan.deload ? t('cp.deloadBody') : t('cp.lighterBody')}</p>
          <button type="button" className="btn-gold" onClick={() => (day.warmup ? setPhase('warm') : afterWarm())}>{t('cp.letsGo')}</button>
        </section>
      )}
      {phase === 'warm' && <TextCard icon="flame" title={t('cp.warmup')} body={day.warmup ?? ''} onNext={afterWarm} t={t} />}
      {phase === 'work' && blocks[block] && (
        <BlockCard key={block} block={blocks[block]} index={block} total={blocks.length} lib={lib} stats={stats.data} logs={logs} setLogs={setLogs}
          onBack={block > 0 ? () => setBlock(block - 1) : undefined}
          onNext={() => { haptic('tap'); if (block + 1 < blocks.length) setBlock(block + 1); else setPhase(day.cooldown ? 'cool' : 'after') }} />
      )}
      {phase === 'hiit' && plan.hiit && <Intervals day={day} level={plan.hiit.level} reason={plan.hiit.reason} lib={lib} onRounds={setHiitRounds}
        onDone={() => setPhase(day.cooldown ? 'cool' : 'after')} />}
      {phase === 'cool' && <TextCard icon="wave" title={t('cp.cooldown')} body={day.cooldown ?? ''} onNext={() => setPhase('after')} t={t} />}
      {phase === 'after' && <After hiit={!!plan.hiit && plan.hiit.index > 0 && !plan.hiit.level.easy} value={check} onChange={setCheck} busy={save.isPending}
        error={save.error ? (save.error as Error).message : null} onSave={() => save.mutate('done')} />}
      {phase === 'saved' && savedRun && (
        <section className="card relative flex flex-col items-center gap-3 p-5" data-session-saved>
          <DeckDone title={t('cp.saved')} text={savedStatus === 'skipped' ? t('cp.told') : t('cp.savedBody', { n: Object.values(logs).reduce((a, r) => a + r.rows.filter((x) => x.done).length, 0), minutes: savedRun.sessions.find((s) => s.id === savedSessionId)?.minutes ?? 0 })} />
          <button type="button" className="btn-gold w-full" onClick={() => nav(BASE)} data-back-to-plan>{t('cp.backToPlan')}</button>
          <ProgramPopups view={viewOf(savedRun)!} session={savedSessionId} />
        </section>
      )}
    </MemberPage>
  )
}

function TextCard({ icon, title, body, onNext, t }: { icon: string; title: string; body: string; onNext: () => void; t: T }) {
  return (
    <section className="card flex flex-col gap-3 p-5" data-text-card={title}>
      <Icon name={icon} size={26} className="text-gold" />
      <h2 className="m-0 text-[20px] font-bold">{title}</h2>
      <p className="m-0 text-[15px] leading-relaxed text-ink-soft">{body}</p>
      <button type="button" className="btn-gold" onClick={onNext} data-next>{t('cp.next')}<Icon name="chevronRight" size={18} /></button>
    </section>
  )
}

// The check-in, one question a card ------------------------------------------------------------------------------------------------
function CheckIn({ program, day, week, run, value, onChange, onDone }: {
  program: CoachProgram; day: PDay; week: number; run: ProgramRun; value: Check; onChange: (c: Check) => void; onDone: (c: Check) => void
}) {
  const { t } = useTranslation()
  const [weight, setWeight] = useState(value.weight ? String(value.weight) : '')
  const [waist, setWaist] = useState(value.waist ? String(value.waist) : '')
  const [spo2, setSpo2] = useState(value.spo2 ? String(value.spo2) : '')
  const set = (k: keyof Check, v: unknown) => onChange({ ...value, [k]: v })
  const pick = (k: keyof Check, opts: [string, string][], icon?: string): ReactNode => (
    <DeckChoices name={String(k)} columns={opts.length > 3 ? 2 : 3} auto keep value={value[k] == null ? '' : String(value[k])}
      onChange={(x) => set(k, x === '' ? null : k === 'symptoms' || k === 'legs' ? x === 'yes' : Number(x))}
      options={opts.map(([v, l]) => ({ value: v, label: l, icon }))} />
  )
  const rule = weekRule(program, week)
  const legDayAfter = program.code === 'aes6' && (day.n === 2 || day.n === 6)
  const steps: DeckStep[] = [
    { key: 'sleep', icon: 'moon', title: t('cp.ci.sleep'), hint: t('cp.ci.hint'), body: pick('sleep', [['1', t('cp.ci.sleep1')], ['2', t('cp.ci.sleep2')], ['3', t('cp.ci.sleep3')]]), check: () => (value.sleep ? null : t('cp.ci.sleep')) },
    { key: 'sore', icon: 'bolt', title: t('cp.ci.sore'), body: pick('sore', [['0', t('cp.ci.sore0')], ['1', t('cp.ci.sore1')], ['2', t('cp.ci.sore2')], ['3', t('cp.ci.sore3')]]), check: () => (value.sore == null ? t('cp.ci.sore') : null) },
    { key: 'energy', icon: 'flame', title: t('cp.ci.energy'), body: pick('energy', [['1', t('cp.ci.energy1')], ['2', t('cp.ci.energy2')], ['3', t('cp.ci.energy3')]]), check: () => (value.energy ? null : t('cp.ci.energy')) },
    ...(legDayAfter ? [{ key: 'legs', icon: 'person', title: t('cp.ci.legs'), body: pick('legs', [['no', t('cp.no')], ['yes', t('cp.yes')]]), check: () => (value.legs == null ? t('cp.ci.legs') : null) }] : []),
    ...(program.trackWeight && day.n === 1 ? [{ key: 'weight', icon: 'scale', title: t('cp.ci.weight'), hint: t('cp.ci.optional'), optional: true,
      body: <DeckNumber id="cp-weight" value={weight} onChange={(x) => { setWeight(x); set('weight', x ? Number(x) : null) }} label={t('cp.ci.weight')} unit="kg" start={70} step={0.1} decimal min={30} max={250} />, check: () => null }] : []),
    ...(rule.measure?.includes('waist') && day.kind === 'strength' && day.n === program.days.find((d) => d.kind === 'strength')?.n ? [{ key: 'waist', icon: 'ruler', title: t('cp.ci.waist'), hint: t('cp.ci.optional'), optional: true,
      body: <DeckNumber id="cp-waist" value={waist} onChange={(x) => { setWaist(x); set('waist', x ? Number(x) : null) }} label={t('cp.ci.waist')} unit="cm" start={80} step={0.5} decimal min={40} max={200} />, check: () => null }] : []),
    ...(run.flags.spo2 ? [{ key: 'spo2', icon: 'heart', title: t('cp.ci.spo2'), hint: t('cp.ci.optional'), optional: true,
      body: <DeckNumber id="cp-spo2" value={spo2} onChange={(x) => { setSpo2(x); set('spo2', x ? Number(x) : null) }} label={t('cp.ci.spo2')} unit="%" start={97} min={70} max={100} />, check: () => null }] : []),
    { key: 'symptoms', icon: 'alert', title: t('cp.ci.symptoms'), hint: t('cp.ci.symptomsHint'), body: pick('symptoms', [['no', t('cp.no')], ['yes', t('cp.yes')]]), next: t('cp.ci.go'),
      check: () => (value.symptoms == null ? t('cp.ci.symptoms') : null) },
  ]
  return <StepDeck name="program-check" steps={steps} onFinish={() => onDone(value)} />
}

// One exercise or superset -------------------------------------------------------------------------------------------------------------
function sequence(b: PlanBlock, logs: Record<string, ItemRun>) {
  const seq: [number, number][] = []
  if (b.mode === 'superset') {
    for (let r = 0; r < b.rounds; r++) b.items.forEach((pi, i) => { if (r < (logs[pi.item.key]?.rows.length ?? pi.sets.length)) seq.push([i, r]) })
  } else b.items.forEach((pi, i) => { for (let r = 0; r < (logs[pi.item.key]?.rows.length ?? pi.sets.length); r++) seq.push([i, r]) })
  return seq
}

function BlockCard({ block, index, total, lib, stats, logs, setLogs, onNext, onBack }: {
  block: PlanBlock; index: number; total: number; lib: Map<string, LibExercise>; stats: Record<string, ExStats> | undefined
  logs: Record<string, ItemRun>; setLogs: (f: (l: Record<string, ItemRun>) => Record<string, ItemRun>) => void; onNext: () => void; onBack?: () => void
}) {
  const { t } = useTranslation()
  const toast = useToast()
  const [how, setHow] = useState<LibExercise | null>(null)
  const [painAsk, setPainAsk] = useState<PlanItem | null>(null)
  const [rest, setRest] = useState<{ until: number; label: string } | null>(null)
  const split = block.pair != null && block.items.some((pi) => logs[pi.item.key]?.split)
  const mode = split ? 'straight' : block.mode
  const b = { ...block, mode } as PlanBlock
  const live = (pi: PlanItem) => !pi.skip && !logs[pi.item.key]?.pain && !logs[pi.item.key]?.skipped
  const seq = sequence(b, logs).filter(([i]) => live(b.items[i]))
  const cur = seq.find(([i, r]) => !logs[b.items[i].item.key]?.rows[r]?.done) ?? null
  const update = (key: string, r: number, patch: Partial<Row>) => setLogs((l) => {
    const it = l[key]
    if (!it) return l
    return { ...l, [key]: { ...it, rows: it.rows.map((x, j) => (j === r ? { ...x, ...patch } : x)) } }
  })
  const done = (i: number, r: number) => {
    const pi = b.items[i]
    const row = logs[pi.item.key]?.rows[r]
    if (!row) return
    haptic('success')
    update(pi.item.key, r, { done: true })
    // A hint for the next set of the same exercise (finding the load, or a set that went wrong).
    const h = nextSetHint(pi, { kg: row.kg ? Number(row.kg) : null, reps: Number(row.amt) || 0, rir: row.rir })
    const nextRow = logs[pi.item.key]?.rows[r + 1]
    if (h && nextRow && !nextRow.done) { update(pi.item.key, r + 1, { kg: num(h.kg) }); toast(h.dir === 'up' ? t('cp.hintUp', { kg: num(h.kg) }) : t('cp.hintDown', { kg: num(h.kg) })) }
    // The weight carries on to the sets still empty.
    else if (row.kg.trim() !== '') setLogs((l) => {
      const x = l[pi.item.key]
      return x ? { ...l, [pi.item.key]: { ...x, rows: x.rows.map((y, j) => (j > r && !y.done && y.kg.trim() === '' ? { ...y, kg: row.kg } : y)) } } : l
    })
    // Rest: a quick change to the second move of a superset, else the rest after the set (or after the pair).
    const pos = seq.findIndex(([a, c]) => a === i && c === r)
    const nx = seq.slice(pos + 1).find(([a, c]) => !logs[b.items[a].item.key]?.rows[c]?.done)
    if (!nx) return
    const nextPi = b.items[nx[0]]
    if (mode === 'superset' && nx[0] !== i && nx[1] === r) { setRest({ until: Date.now() + block.transition * 1000, label: t('cp.changeTo', { name: nextPi.item.name }) }); return }
    const restS = (pi.rest ?? (mode === 'superset' ? b.items[b.items.length - 1].rest : null) ?? b.items.find((x) => x.rest)?.rest ?? [60, 60])[0]
    if (pi.item.measure === 'mins') return
    setRest({ until: Date.now() + restS * 1000, label: t('cp.restNext', { what: `${nextPi.item.name} · ${t('cp.set', { n: nx[1] + 1 })}` }) })
  }
  const allDone = seq.every(([i, r]) => logs[b.items[i].item.key]?.rows[r]?.done)
  return (
    <section className="card flex flex-col gap-4 p-4 sm:p-5" data-block={index + 1} data-mode={mode}>
      <div className="flex items-center justify-between gap-2">
        <span className="text-[12px] font-semibold text-muted">{t('cp.of', { n: index + 1, total })}</span>
        {block.pair && <span className="chip">{mode === 'superset' ? t('cp.superset', { rounds: block.rounds }) : t('cp.straight')}</span>}
      </div>
      <div className="h-1.5 overflow-hidden rounded-full bg-surface-3" aria-hidden="true"><div className="h-full rounded-full bg-gold" style={{ width: `${((index + (allDone ? 1 : 0.5)) / total) * 100}%` }} /></div>
      {mode === 'superset' && <p className="m-0 text-[13px] text-ink-soft">{t('cp.pairNote')}</p>}
      {b.items.map((pi, i) => {
        const ex = lib.get(pi.lib ?? '')
        const st = stats?.[exKey(ex?.name ?? pi.item.name)]
        const it = logs[pi.item.key]
        const label = block.pair ? `${block.pair}${i + 1}` : null
        const why = pi.why !== 'start' && t(`cp.why.${pi.why}`, { from: pi.from != null ? num(pi.from) : '', to: pi.load != null ? num(pi.load) : '', lo: pi.item.lo, n: pi.item.hi + pi.build })
        return (
          <div key={pi.item.key} className="flex flex-col gap-3 border-t border-line pt-4 first-of-type:border-0 first-of-type:pt-0" data-item={pi.item.key}>
            <div className="flex gap-3">
              {ex && <button type="button" className="w-[108px] shrink-0 rounded-2xl border border-line bg-surface-2 p-1" onClick={() => setHow(ex)} aria-label={t('lib.howFor', { name: ex.name })}>
                <MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} crop label={ex.name} />
              </button>}
              {!ex && pi.item.key.endsWith('breathe') && <BreathDot />}
              <div className="min-w-0 flex-1">
                <p className="m-0 text-[17px] font-bold leading-tight">{label && <span className="me-1 text-gold">{label}</span>}{shownName(pi, lib)}</p>
                {shownName(pi, lib) !== pi.item.name && <p className="m-0 text-[12px] text-muted" data-instead>{t('cp.insteadOf', { name: pi.item.name })}</p>}
                <p className="m-0 mt-0.5 text-[13px] text-ink-soft">{pi.sets.length} × {rangeText(t, pi.item)}{wantsRir(pi.item) ? ` · ${rirText(t, pi.sets[0]?.rir ?? [2, 3])}` : ''}{pi.item.rest ? ` · ${t('cp.restFor', { s: pi.item.rest[0] === pi.item.rest[1] ? pi.item.rest[0] : `${pi.item.rest[0]}–${pi.item.rest[1]}` })}` : ''}</p>
                {pi.item.intensity && <p className="m-0 text-[12px] text-muted">{pi.item.intensity}</p>}
                <p className="m-0 mt-1 text-[13px] leading-snug">{pi.item.cue}</p>
                {pi.item.note && <p className="m-0 mt-1 text-[12px] text-muted">{pi.item.note}</p>}
                {why && <p className="m-0 mt-1 text-[12px] font-semibold text-gold" data-why={pi.why}>{why}</p>}
                {pi.first && loaded(pi.item) && pi.item.measure === 'reps' && <p className="m-0 mt-1 text-[12px] text-gold" data-find-load>{t('cp.findLoad', { n: (pi.sets[0]?.target ?? pi.item.lo) + (pi.sets[0]?.rir[1] ?? 3) })}</p>}
                {st?.last && <p className="m-0 mt-1 text-[12px] text-muted">{t('cp.lastTime', { sets: setsText(st.last.sets) })}</p>}
                {pi.mayOmit && <p className="m-0 mt-1 text-[12px] text-amber">{t('cp.mayOmit', { why: pi.mayOmit })}</p>}
              </div>
            </div>
            {pi.skip ? <Notice tone="info">{t(`cp.skip.${pi.skip}`)}</Notice> : it?.pain ? <Notice tone="warn">{t('cp.painStopped')}</Notice> : it?.skipped ? <p className="m-0 text-[13px] text-muted">{t('cp.skippedEx')}</p> : it && (
              <ol className="m-0 flex list-none flex-col gap-2 p-0">
                {it.rows.map((row, r) => (
                  <SetRow key={r} pi={pi} n={r} row={row} current={!!cur && cur[0] === i && cur[1] === r} onChange={(p) => update(pi.item.key, r, p)} onDone={() => done(i, r)}
                    onUndo={() => update(pi.item.key, r, { done: false })} extra={!!pi.sets[r]?.extra} partial={!!pi.sets[r]?.partial} />
                ))}
              </ol>
            )}
            {!pi.skip && it && !it.pain && !it.skipped && (
              <div className="flex flex-wrap gap-2">
                <button type="button" className="btn btn-sm" onClick={() => setPainAsk(pi)} data-pain={pi.item.key}><Icon name="alert" size={14} />{t('cp.pain')}</button>
                {pi.mayOmit && <button type="button" className="btn btn-sm" onClick={() => setLogs((l) => ({ ...l, [pi.item.key]: { ...l[pi.item.key], skipped: true } }))}>{t('cp.skipEx')}</button>}
                {ex && <button type="button" className="btn btn-sm" onClick={() => setHow(ex)}><Icon name="play" size={14} />{t('lib.howShort')}</button>}
              </div>
            )}
          </div>
        )
      })}
      {block.pair && mode === 'superset' && (
        <button type="button" className="btn btn-sm self-start" data-split
          onClick={() => { haptic('select'); setLogs((l) => { const n = { ...l }; for (const pi of block.items) if (n[pi.item.key]) n[pi.item.key] = { ...n[pi.item.key], split: true }; return n }); toast(t('cp.splitDone')) }}>
          <Icon name="shuffle" size={14} />{t('cp.split')}
        </button>
      )}
      {rest && <RestBar until={rest.until} label={rest.label} onEnd={() => setRest(null)} onAdd={() => setRest({ ...rest, until: rest.until + 15_000 })} />}
      <div className="flex gap-2">
        {onBack && <button type="button" className="btn" onClick={onBack}><Icon name="chevronLeft" size={18} />{t('cp.back')}</button>}
        <button type="button" className={`${allDone ? 'btn-gold' : 'btn'} flex-1`} onClick={onNext} data-next-block>{index + 1 < total ? t('cp.nextEx') : t('cp.finish')}<Icon name="chevronRight" size={18} /></button>
      </div>
      <ExerciseSheet ex={how} onClose={() => setHow(null)} />
      <Sheet open={!!painAsk} onClose={() => setPainAsk(null)} title={t('cp.painTitle')}>
        <div className="flex flex-col gap-4">
          <p className="m-0 text-[15px]">{t('cp.painBody')}</p>
          <button type="button" className="btn-gold" data-pain-stop onClick={() => { if (painAsk) setLogs((l) => ({ ...l, [painAsk.item.key]: { ...(l[painAsk.item.key] ?? { rows: [] }), pain: true } })); haptic('warning'); setPainAsk(null) }}>{t('cp.painStop')}</button>
          <button type="button" className="btn" onClick={() => setPainAsk(null)}>{t('cp.stopNo')}</button>
        </div>
      </Sheet>
    </section>
  )
}

function BreathDot() {
  return <span aria-hidden="true" className="grid w-[108px] shrink-0 place-items-center rounded-2xl border border-line bg-surface-2 p-3"><span className="cp-breathe block h-14 w-14 rounded-full bg-gold/40" /></span>
}

function SetRow({ pi, n, row, current, onChange, onDone, onUndo, extra, partial }: {
  pi: PlanItem; n: number; row: Row; current: boolean; onChange: (p: Partial<Row>) => void; onDone: () => void; onUndo: () => void; extra: boolean; partial: boolean
}) {
  const { t } = useTranslation()
  const it = pi.item
  const kgOn = loaded(it)
  const step = it.measure === 'reps' ? 1 : it.measure === 'secs' ? 5 : it.measure === 'metres' ? 5 : 1
  const kgStep = pi.step || 2.5
  const target = pi.sets[n]?.target ?? it.lo
  const bump = (k: 'kg' | 'amt', by: number) => {
    haptic('tap')
    const v = Math.max(0, (Number(row[k]) || 0) + by)
    onChange({ [k]: num(v) })
  }
  const aim = `${amountText(t, it, target)}${kgOn && row.kg ? ` · ${row.kg} kg` : ''}`
  if (row.done) return (
    <li className="flex items-center justify-between gap-2 rounded-xl bg-surface-2 px-3 py-2 text-[13px]" data-set={n + 1} data-done>
      <span><Icon name="check" size={14} className="me-1 inline text-gold" />{t('cp.set', { n: n + 1 })} · {kgOn && row.kg ? `${row.kg} kg × ` : ''}{amountText(t, it, Number(row.amt) || 0)}{row.rir != null ? ` · ${t('cp.rirOne', { n: row.rir })}` : ''}</span>
      <button type="button" className="text-[12px] font-semibold text-muted underline" onClick={onUndo}>{t('cp.undo')}</button>
    </li>
  )
  if (!current) return (
    <li className="flex items-center justify-between gap-2 rounded-xl border border-line px-3 py-2 text-[13px] text-muted" data-set={n + 1}>
      <span>{t('cp.set', { n: n + 1 })}{extra ? ` · ${t('cp.extraSet')}` : ''}</span><span>{aim}</span>
    </li>
  )
  return (
    <li className="flex flex-col gap-3 rounded-2xl border border-gold/60 bg-surface-2 p-3" data-set={n + 1} data-current>
      <div className="flex items-center justify-between gap-2">
        <span className="text-[14px] font-bold">{t('cp.set', { n: n + 1 })}{extra ? ` · ${t('cp.extraSet')}` : ''}</span>
        <span className="text-[13px] text-gold">{aim}</span>
      </div>
      {partial && <p className="m-0 text-[12px] text-gold">{t('cp.partial')}</p>}
      <div className={`grid gap-2 ${kgOn ? 'grid-cols-2' : 'grid-cols-1'}`}>
        {kgOn && <Stepper label={t('cp.kg')} value={row.kg} placeholder={t('cp.kg')} onMinus={() => bump('kg', -kgStep)} onPlus={() => bump('kg', kgStep)} onType={(v) => onChange({ kg: v })} data="kg" />}
        {it.measure === 'mins' || it.measure === 'secs' ? <Countdown secs={(Number(row.amt) || target) * (it.measure === 'mins' ? 60 : 1)} unit={it.measure} value={row.amt}
          onType={(v) => onChange({ amt: v })} onMinus={() => bump('amt', -step)} onPlus={() => bump('amt', step)} onFinish={onDone} />
          : <Stepper label={amountText(t, it, Number(row.amt) || 0)} value={row.amt} onMinus={() => bump('amt', -step)} onPlus={() => bump('amt', step)} onType={(v) => onChange({ amt: v })} data="amt" />}
      </div>
      {wantsRir(it) && (
        <div className="flex flex-col gap-1.5">
          <span className="text-[12px] text-muted">{t('cp.rir')} · {t('cp.rirHint')}</span>
          <div className="flex gap-1.5" role="radiogroup" aria-label={t('cp.rir')}>
            {[0, 1, 2, 3, 4].map((x) => (
              <button key={x} type="button" role="radio" aria-checked={row.rir === x} data-rir={x} onClick={() => { haptic('select'); onChange({ rir: x }) }}
                className={`h-10 flex-1 rounded-xl border text-[15px] font-bold ${row.rir === x ? 'border-gold bg-gold text-on-gold' : (pi.sets[n]?.rir ?? [2, 3])[0] <= x && x <= (pi.sets[n]?.rir ?? [2, 3])[1] ? 'border-gold/60' : 'border-line'}`}>{x === 4 ? '4+' : x}</button>
            ))}
          </div>
        </div>
      )}
      <button type="button" className="btn-gold" onClick={onDone} data-set-done><Icon name="check" size={17} />{t('cp.doneSet')}</button>
    </li>
  )
}

function Stepper({ label, value, onMinus, onPlus, onType, placeholder, data }: { label: string; value: string; onMinus: () => void; onPlus: () => void; onType: (v: string) => void; placeholder?: string; data: string }) {
  const { t } = useTranslation()
  return (
    <div className="flex items-center gap-1.5 rounded-xl border border-line bg-surface px-1.5 py-1" data-stepper={data}>
      <button type="button" className="icon-btn h-10 w-10 shrink-0" onClick={onMinus} aria-label={t('deck.less', { label })}><Icon name="minus" size={18} /></button>
      <input className="w-full min-w-0 bg-transparent text-center text-[20px] font-bold outline-none" inputMode="decimal" value={value} placeholder={placeholder ?? '–'} aria-label={label}
        onChange={(e) => onType(e.target.value.replace(/[^\d.]/g, '').slice(0, 6))} />
      <button type="button" className="icon-btn h-10 w-10 shrink-0" onClick={onPlus} aria-label={t('deck.more', { label })}><Icon name="plus" size={18} /></button>
    </div>
  )
}

const clockText = (s: number) => `${Math.floor(s / 60)}:${String(Math.max(0, Math.floor(s % 60))).padStart(2, '0')}`
function useTick(on: boolean) {
  const [, set] = useState(0)
  useEffect(() => { if (!on) return; const id = window.setInterval(() => set((x) => x + 1), 250); return () => window.clearInterval(id) }, [on])
}

function Countdown({ secs, unit, value, onType, onMinus, onPlus, onFinish }: {
  secs: number; unit: 'mins' | 'secs'; value: string; onType: (v: string) => void; onMinus: () => void; onPlus: () => void; onFinish: () => void
}) {
  const { t } = useTranslation()
  const [end, setEnd] = useState<number | null>(null)
  const [left, setLeft] = useState<number | null>(null)
  useTick(end != null)
  const remaining = end != null ? Math.max(0, (end - Date.now()) / 1000) : left ?? secs
  const fired = useRef(false)
  useEffect(() => {
    if (end != null && remaining <= 0 && !fired.current) { fired.current = true; deviceBeep('accept'); haptic('success'); setEnd(null); onFinish() }
  })
  return (
    <div className="flex flex-col gap-2" data-countdown>
      <Stepper label={unit === 'mins' ? t('cp.mins', { n: value }) : t('cp.secs', { n: value })} value={value} onMinus={onMinus} onPlus={onPlus} onType={onType} data="amt" />
      <div className="flex items-center gap-2">
        <span className="min-w-[64px] text-[22px] font-bold tabular-nums" aria-live="polite">{clockText(remaining)}</span>
        {end == null ? (
          <button type="button" className="btn btn-sm flex-1" onClick={() => { haptic('tap'); fired.current = false; setEnd(Date.now() + (left ?? secs) * 1000) }} data-timer-start>
            <Icon name="play" size={14} />{left != null && left < secs ? t('cp.resume') : t('cp.timerStart', { t: clockText(secs) })}
          </button>
        ) : (
          <button type="button" className="btn btn-sm flex-1" onClick={() => { setLeft(remaining); setEnd(null) }}><Icon name="pause" size={14} />{t('cp.pause')}</button>
        )}
      </div>
    </div>
  )
}

function RestBar({ until, label, onEnd, onAdd }: { until: number; label: string; onEnd: () => void; onAdd: () => void }) {
  const { t } = useTranslation()
  useTick(true)
  const left = Math.max(0, Math.ceil((until - Date.now()) / 1000))
  const fired = useRef(false)
  useEffect(() => { if (left <= 0 && !fired.current) { fired.current = true; deviceBeep('accept'); haptic('success'); window.setTimeout(onEnd, 900) } })
  return (
    <div className="sticky bottom-24 z-10 flex items-center gap-3 rounded-2xl border border-gold/60 bg-surface-3 px-4 py-3 shadow-lg lg:bottom-4" role="timer" aria-live="polite" data-rest>
      <span className="text-[26px] font-bold tabular-nums text-gold">{left > 0 ? clockText(left) : t('cp.restDone')}</span>
      <span className="min-w-0 flex-1 truncate text-[13px]">{label}</span>
      <button type="button" className="btn btn-sm" onClick={onAdd}>{t('cp.addRest')}</button>
      <button type="button" className="btn btn-sm" onClick={onEnd} data-skip-rest>{t('cp.skipRest')}</button>
    </div>
  )
}

// Intervals --------------------------------------------------------------------------------------------------------------------------------
function Intervals({ day, level, reason, lib, onRounds, onDone }: {
  day: PDay; level: HiitLevel; reason: string | null; lib: Map<string, LibExercise>; onRounds: (n: number) => void; onDone: () => void
}) {
  const { t } = useTranslation()
  const spec = day.hiit!
  const steps = useMemo(() => {
    const out: { label: string; name: string; lib?: string; secs: number; work: boolean; round: number }[] = []
    for (let r = 1; r <= level.rounds; r++) {
      for (const s of level.stations) {
        out.push({ label: t('cp.hiit.work'), name: s.name, lib: s.lib, secs: s.secs, work: true, round: r })
        if (level.recovery.after === 'each') out.push({ label: t('cp.hiit.recover'), name: level.recovery.name, lib: level.recovery.lib, secs: level.recovery.secs, work: false, round: r })
      }
      if (level.recovery.after === 'round') out.push({ label: t('cp.hiit.recover'), name: level.recovery.name, lib: level.recovery.lib, secs: level.recovery.secs, work: false, round: r })
    }
    return out
  }, [level, t])
  const [at, setAt] = useState(-1)
  const [end, setEnd] = useState<number | null>(null)
  const [paused, setPaused] = useState<number | null>(null)
  useTick(end != null)
  const step = steps[at]
  const left = end != null ? Math.max(0, (end - Date.now()) / 1000) : paused ?? step?.secs ?? 0
  const advance = (from: number) => {
    const cur = steps[from], nx = from + 1
    if (cur && (!steps[nx] || steps[nx].round !== cur.round)) onRounds(cur.round)
    setPaused(null)
    if (nx >= steps.length) { setAt(steps.length); setEnd(null); return }
    setAt(nx); setEnd(Date.now() + steps[nx].secs * 1000)
  }
  useEffect(() => {
    if (end == null || left > 0) return
    deviceBeep('accept'); haptic('success')
    advance(at)
  })
  const reasonText = reason ? t(`cp.hiit.reason.${reason}`) : ''
  if (level.easy) return (
    <section className="card flex flex-col gap-3 p-5" data-hiit="easy">
      <h2 className="m-0 text-[20px] font-bold">{t('cp.hiit.level', { name: level.name })}</h2>
      {reasonText && <Notice tone="info">{reasonText}</Notice>}
      {level.easy.lib && lib.get(level.easy.lib) && <MoveFigure anim={lib.get(level.easy.lib)!.anim} className="mx-auto max-w-[260px]" label={level.easy.name} />}
      <p className="m-0 text-[15px]"><b>{level.easy.name}</b> · {t('cp.hiit.easy', { lo: level.easy.lo, hi: level.easy.hi })}</p>
      <p className="m-0 text-[14px] text-ink-soft">{level.easy.cue}</p>
      <EasyTimer mins={level.easy.lo} />
      <button type="button" className="btn-gold" onClick={onDone} data-next>{t('cp.timerDone')}</button>
    </section>
  )
  const ex = step?.lib ? lib.get(step.lib) : undefined
  return (
    <section className="card flex flex-col gap-3 p-5" data-hiit="intervals">
      <h2 className="m-0 text-[20px] font-bold">{t('cp.hiit.level', { name: level.name })}</h2>
      <p className="m-0 text-[13px] text-ink-soft">{spec.warmup} {spec.rule}</p>
      {at < 0 ? (
        <>
          <ol className="m-0 flex list-decimal flex-col gap-1 ps-5 text-[14px]">{level.stations.map((s) => <li key={s.name}><b>{s.name}</b> · {s.secs} s · <span className="text-ink-soft">{s.cue}</span></li>)}</ol>
          <p className="m-0 text-[13px] text-muted">{level.recovery.name} · {level.recovery.secs} s</p>
          <button type="button" className="btn-gold" onClick={() => { haptic('tap'); setAt(0); setEnd(Date.now() + steps[0].secs * 1000) }} data-hiit-start><Icon name="play" size={17} />{t('cp.hiit.start')}</button>
        </>
      ) : step ? (
        <div className={`flex flex-col items-center gap-2 rounded-2xl p-4 ${step.work ? 'bg-gold/15' : 'bg-surface-2'}`} data-hiit-step={at}>
          <span className="text-[12px] font-semibold text-muted">{t('cp.hiit.round', { n: step.round, of: level.rounds })}</span>
          <span className={`text-[14px] font-bold ${step.work ? 'text-gold' : 'text-ink-soft'}`}>{step.label}</span>
          <span className="text-[56px] font-bold tabular-nums leading-none" aria-live="polite">{Math.ceil(left)}</span>
          <span className="text-[16px] font-semibold">{step.name}</span>
          {ex && <MoveFigure anim={ex.anim} primary={ex.primary} className="max-w-[200px]" label={ex.name} />}
          <div className="flex gap-2">
            {end != null ? <button type="button" className="btn btn-sm" onClick={() => { setPaused(left); setEnd(null) }}><Icon name="pause" size={14} />{t('cp.pause')}</button>
              : <button type="button" className="btn btn-sm" onClick={() => { setEnd(Date.now() + (paused ?? step.secs) * 1000); setPaused(null) }}><Icon name="play" size={14} />{t('cp.resume')}</button>}
            <button type="button" className="btn btn-sm" onClick={() => advance(at)}>{t('cp.skipRest')}</button>
          </div>
        </div>
      ) : <p className="m-0 flex items-center gap-2 text-[16px] font-bold" data-hiit-finished><Icon name="check" size={18} className="text-gold" />{t('cp.done')}</p>}
      <p className="m-0 text-[13px] text-muted">{spec.finish}</p>
      {at >= 0 && <button type="button" className={at >= steps.length ? 'btn-gold' : 'btn'} onClick={() => { setEnd(null); onDone() }} data-hiit-end>{at >= steps.length ? t('cp.next') : t('cp.hiit.end')}</button>}
    </section>
  )
}

function EasyTimer({ mins }: { mins: number }) {
  const { t } = useTranslation()
  const [end, setEnd] = useState<number | null>(null)
  useTick(end != null)
  const left = end != null ? Math.max(0, (end - Date.now()) / 1000) : mins * 60
  return (
    <div className="flex items-center gap-3">
      <span className="text-[26px] font-bold tabular-nums">{clockText(left)}</span>
      {end == null && <button type="button" className="btn btn-sm" onClick={() => setEnd(Date.now() + mins * 60_000)}><Icon name="play" size={14} />{t('cp.timerStart', { t: clockText(mins * 60) })}</button>}
    </div>
  )
}

// How it felt --------------------------------------------------------------------------------------------------------------------------------
function After({ hiit, value, onChange, busy, error, onSave }: { hiit: boolean; value: Check; onChange: (c: Check) => void; busy: boolean; error: string | null; onSave: () => void }) {
  const { t } = useTranslation()
  const yn = (k: 'recovered' | 'form') => (
    <DeckChoices name={k} columns={2} auto keep value={value[k] == null ? '' : value[k] ? 'yes' : 'no'} onChange={(x) => onChange({ ...value, [k]: x === '' ? null : x === 'yes' })}
      options={[{ value: 'yes', label: t('cp.yes') }, { value: 'no', label: t('cp.no') }]} />
  )
  const steps: DeckStep[] = [
    ...(hiit ? [{ key: 'recovered', icon: 'wave', title: t('cp.hiit.recovered'), body: yn('recovered'), check: () => (value.recovered == null ? t('cp.hiit.recovered') : null) },
      { key: 'form', icon: 'check', title: t('cp.hiit.form'), body: yn('form'), check: () => (value.form == null ? t('cp.hiit.form') : null) }] : []),
    { key: 'felt', icon: 'heart', title: t('cp.felt'), next: busy ? t('cp.saving') : t('cp.save'),
      body: <DeckChoices name="felt" columns={3} keep value={value.felt ? String(value.felt) : ''} onChange={(x) => onChange({ ...value, felt: x ? Number(x) : null })}
        options={[{ value: '1', label: t('cp.felt1') }, { value: '2', label: t('cp.felt2') }, { value: '3', label: t('cp.felt3') }]} />, check: () => (value.felt ? null : t('cp.felt')) },
  ]
  return <StepDeck name="program-after" steps={steps} onFinish={onSave} busy={busy} error={error} />
}

// The pop-ups ---------------------------------------------------------------------------------------------------------------------------------
interface Pop { key: string; kind: string; tone: 'win' | 'info' | 'care' | 'alert'; title: string; body: string; options?: { value: string; label: string }[]; offer?: 'extra' | 'partials' }
function popsFor(v: RunView, t: T, session?: string | null): Pop[] {
  const { run, program, state } = v
  const seen = new Set(run.seen)
  const out: Pop[] = []
  const coach = run.coach?.name?.split(' ')[0] ?? ''
  const label = (key: string) => {
    const d = program.days.find((x) => x.items.some((i) => i.key === key))
    const it = d?.items.find((i) => i.key === key)
    return it ? `${it.name} · ${d!.title}` : key
  }
  if (!session) {
    for (const c of v.calendar) {
      if (!c.client || seen.has(c.key)) continue
      const vars: Record<string, unknown> = c.kind === 'start' ? { intro: program.intro, title: v.title } : c.kind === 'week' ? { week: c.week, title: c.vars.title, rule: weekRule(program, c.week).strength }
        : c.kind === 'finished' ? { name: v.title } : c.vars
      const offer = c.kind === 'extra_offer' ? 'extra' : c.kind === 'partials_offer' ? 'partials' : undefined
      out.push({ key: c.key, kind: c.kind, tone: c.kind === 'finished' ? 'win' : 'info', title: t(`cp.m.${c.kind}.t`, vars), body: t(`cp.m.${c.kind}.b`, vars), offer,
        options: offer ? String(c.vars.options).split(',').filter(Boolean).map((k) => ({ value: k, label: label(k) })) : undefined })
    }
    for (const n of run.notes) {
      const k = `note:${n.id}`
      if (seen.has(k)) continue
      out.push({ key: k, kind: n.kind, tone: 'info', title: n.kind === 'review' ? t('cp.m.review.t', { week: n.week, name: n.by ?? coach }) : t('cp.m.note.t', { name: n.by ?? coach }), body: n.body })
    }
  }
  const recent = state.moments.filter((m) => m.client && !seen.has(m.key) && (session ? m.session === session : daysBetween(m.date, run.today) <= 14))
  // A best on a move that also levelled up says the same thing twice: keep the level-up.
  const raised = new Set(recent.filter((m) => m.kind === 'raise').map((m) => m.item))
  for (const m of recent) {
    if (m.kind === 'best' && raised.has(m.item)) continue
    const vars = { ...m.vars, drop: m.vars.drop || '—' }
    out.push({ key: m.key, kind: m.kind, tone: m.tone === 'alert' ? 'care' : m.tone, title: t(`cp.m.${m.kind}.t`, vars), body: t(`cp.m.${m.kind}.b`, vars) })
  }
  const order = (p: Pop) => ['start', 'note', 'review', 'week', 'extra_offer', 'partials_offer'].indexOf(p.kind) + 1 || 9
  return out.sort((a, b) => order(a) - order(b)).slice(0, 8)
}

/** The moments the client hasn't seen, one card at a time (the session's own after saving). */
export function ProgramPopups({ view, session }: { view: RunView; session?: string | null }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const [gone, setGone] = useState<string[]>([])
  const pops = useMemo(() => popsFor(view, t as T, session).filter((p) => !gone.includes(p.key)), [view, t, session, gone])
  const ref = useRef<HTMLDialogElement>(null)
  const pop = pops[0]
  const decide = useMutation({
    mutationFn: (p: { kind: 'extra' | 'partials'; value: string | null }) => clientDecide(view.run.id, { kind: p.kind, value: p.value }),
    onSuccess: (r) => qc.setQueryData(['my-program'], r),
  })
  useEffect(() => {
    const d = ref.current
    if (!d) return
    if (pop && !d.open) { try { d.showModal() } catch { /* not attached yet */ } haptic(pop.tone === 'win' ? 'success' : 'tap') }
    if (!pop && d.open) d.close()
  }, [pop])
  if (!pop) return null
  const close = (value?: string | null) => {
    if (pop.offer && value !== undefined) decide.mutate({ kind: pop.offer, value })
    setGone((g) => [...g, pop.key])
    qc.setQueryData(['my-program'], (r: ProgramRun | null | undefined) => (r && r.id === view.run.id ? { ...r, seen: [...r.seen, pop.key] } : r))
    void markSeen(view.run.id, [pop.key]).catch(() => undefined)
  }
  const icon = pop.tone === 'win' ? 'trophy' : pop.tone === 'care' ? 'heart' : pop.tone === 'alert' ? 'alert' : pop.kind === 'note' || pop.kind === 'review' ? 'chat' : 'sparkle'
  return (
    <dialog ref={ref} onCancel={(e) => { e.preventDefault(); close(pop.offer ? null : undefined) }} aria-label={pop.title} data-program-pop={pop.kind}
      className="m-auto w-[min(92vw,420px)] overflow-hidden rounded-[24px] border border-gold/50 bg-surface p-0 text-ink backdrop:bg-black/70">
      <div className="relative flex flex-col items-center gap-3 px-6 pt-8 pb-6 text-center">
        {pop.tone === 'win' && <span aria-hidden="true" className="deck-burst">{Array.from({ length: 12 }, (_, k) => <i key={k} style={{ ['--k' as string]: k }} />)}</span>}
        <span aria-hidden="true" className={pop.tone === 'win' ? 'deck-done-tick' : 'grid h-16 w-16 place-items-center rounded-full bg-gold/15 text-gold'}><Icon name={icon} size={30} /></span>
        <h2 className="m-0 text-[22px] font-bold leading-tight">{pop.title}</h2>
        <p className="m-0 whitespace-pre-line text-[15px] leading-relaxed text-ink-soft">{pop.body}</p>
        {pop.options ? (
          <div className="flex w-full flex-col gap-2 pt-1">
            {pop.options.map((o) => <button key={o.value} type="button" className="btn w-full justify-start text-left" onClick={() => close(o.value)} data-pop-option={o.value}>{o.label}</button>)}
            <button type="button" className="btn-gold w-full" onClick={() => close(null)} data-pop-close>{t('cp.notNow')}</button>
          </div>
        ) : (
          <button type="button" className="btn-gold mt-1 w-full" onClick={() => close()} data-pop-close>{pops.length > 1 ? t('cp.nextPop') : pop.kind === 'start' || pop.kind === 'week' ? t('cp.letsGo') : t('cp.gotIt')}</button>
        )}
        {pops.length > 1 && <span className="text-[12px] text-muted">{t('cp.of', { n: 1, total: pops.length })}</span>}
      </div>
    </dialog>
  )
}

/** On the home screen and in Plan: this week's program and today's session. */
export function ProgramHomeCard({ popups = true }: { popups?: boolean }) {
  const { t } = useTranslation()
  const q = useMyProgram()
  const v = useRunView(q.data)
  if (!v || v.run.status === 'ended') return null
  const { run, program } = v
  const wk = weekOn(program, run.start, run.today)
  if (wk > program.weeks.length) return null
  const dn = dayOn(run.start, run.today)
  const day = program.days.find((d) => d.n === dn)
  const done = run.sessions.find((s) => s.week === wk && s.day === dn && s.status === 'done')
  const to = wk >= 1 && day && day.kind !== 'rest' ? `${BASE}/${wk}/${dn}` : BASE
  return (
    <>
      {popups && <ProgramPopups view={v} />}
      <Link to={to} className="card flex items-center gap-4 border-gold/40 p-4 text-ink no-underline hover:border-gold" data-program-card>
        <span className="grid h-12 w-12 shrink-0 place-items-center rounded-2xl bg-gold/15 text-gold"><Icon name="dumbbell" size={24} /></span>
        <span className="min-w-0 flex-1">
          <span className="block text-[12px] font-semibold text-gold">{t('cp.card.title')} · {wk === 0 ? t('cp.startsOn', { date: fmtDay(run.start, 'd MMM') }) : t('cp.weekOf', { week: wk, weeks: program.weeks.length })}</span>
          <span className="block truncate text-[16px] font-bold">{wk === 0 ? v.title : day?.kind === 'rest' ? t('cp.card.rest') : done ? t('cp.card.done') : t('cp.card.today', { day: day?.title ?? '' })}</span>
          {wk >= 1 && day && day.kind !== 'rest' && !done && <span className="block text-[12px] text-muted">{t(`cp.kind.${day.kind}`)} · {t('cp.minutes', { lo: day.minutes[0], hi: day.minutes[1] })}</span>}
        </span>
        <Icon name="chevronRight" size={18} />
      </Link>
    </>
  )
}
