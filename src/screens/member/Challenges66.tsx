import { useEffect, useMemo, useRef, useState, type CSSProperties } from 'react'
import { useSwitches } from '../../lib/switches'
import { Link } from 'react-router-dom'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { AREAS, areaColor, habitByCode, habitName, HABITS66, type HabitArea } from '../../data/habits66'
import { habitRuns, habits66Join, habits66Remind, habits66Tick, isPremiumError, runDate, ticksOn, useChallengeFolder, useMyHabits66, type Habits66 } from '../../db/challenge'
import { useAppTier } from '../../db/healthCheck'
import { useLibrary } from '../../lib/library'
import { moneyIn } from '../../lib/format'
import { haptic } from '../../lib/haptics'
import { MoveFigure } from '../../components/MoveFigure'
import { ShareButton } from '../../components/ShareCard'
import { Notice } from '../../components/controls'
import { Icon, Loading, Sheet } from '../../components/ui'
import { useToast } from '../../components/toast'
import { MemberPage } from './Health'

// Member app › Challenges › 66 Days Challenge (part 61): a folder with 66 days of habits (three a day, one each for
// training, health and mindset, ticked off daily, with a reminder) and the 66-day workout plans (the hybrid plan). Both
// are part of App Premium; without it, members see what's inside and are offered App Premium.

export const FOLDER = '/app/challenges/66-days'
const PLAN_PATH: Record<string, string> = { hybrid66: `${FOLDER}/hybrid` }

/** "Part of App Premium" with the price where they live and the way to buy it. */
export function PremiumLock({ compact = false }: { compact?: boolean }) {
  const { t } = useTranslation()
  const tier = useAppTier()
  const p = tier.data?.premium
  const month = p?.terms.find((x) => x.code === '1m') ?? p?.terms[0]
  return (
    <section className={`card flex flex-col gap-3 border-accent-line ${compact ? 'p-4' : 'p-5'}`} data-c66-lock>
      <div className="flex items-center gap-3">
        <span className="flex h-10 w-10 flex-none items-center justify-center rounded-2xl bg-accent-tint text-gold" aria-hidden="true"><Icon name="lock" size={19} /></span>
        <span className="min-w-0">
          <span className="block text-[16px] font-bold">{t('c66.lockedTitle')}</span>
          <span className="block text-[13px] text-muted">{t('c66.lockedSub')}</span>
        </span>
      </div>
      <Link to="/app/upgrade" className="btn-gold no-underline" data-c66-get-premium>
        <Icon name="sparkle" size={17} />{month ? t('c66.getPremiumFrom', { price: moneyIn(month.price, p?.currency) }) : t('c66.getPremium')}
      </Link>
    </section>
  )
}

// The folder ------------------------------------------------------------------------------------------------------------
export default function Challenge66Folder() {
  // App Permission › Habit Tracker (part 83).
  const habitsOn = useSwitches().app('is_habit_tracker_on')
  const { t, i18n } = useTranslation()
  const folder = useChallengeFolder()
  const habits = useMyHabits66()
  const lib = useLibrary()
  if (folder.isLoading || habits.isLoading) return <MemberPage title={t('c66.folderTitle')} back="/app/challenges"><Loading rows={3} /></MemberPage>
  const f = folder.data
  const h = habits.data
  const locked = f?.locked ?? true
  const todayDone = h ? ticksOn(h, h.today) : 0
  return (
    <MemberPage title={t('c66.folderTitle')} back="/app/challenges" wide>
      <p className="-mt-2 m-0 text-[15px] text-ink-soft">{t('c66.folderSub')}</p>
      {locked && <PremiumLock />}
      {habitsOn && <Link to={`${FOLDER}/habits`} className="card flex items-center gap-4 p-5 text-ink no-underline" data-c66-habits-card>
        <span className="flex h-14 w-14 flex-none flex-col justify-center gap-1.5 rounded-2xl bg-surface-2 px-2.5" aria-hidden="true">
          {AREAS.map((a, i) => {
            const on = !!h && !!h.picks[i] && (h.ticks[h.today] ?? []).includes(h.picks[i])
            return <span key={a} className="h-2 rounded-full" style={{ background: areaColor[a], opacity: !h || on ? 1 : 0.3 }} />
          })}
        </span>
        <span className="min-w-0 flex-1">
          <span className="block text-[17px] font-bold">{t('c66.habitsCard')}</span>
          <span className="block text-[13px] text-muted">{h && !h.over ? t('c66.habitsCardDay', { n: h.day, done: todayDone }) : t('c66.habitsCardSub')}</span>
        </span>
        {locked ? <Icon name="lock" size={17} className="text-faint" /> : <Icon name="chevronRight" size={18} className="text-faint" />}
      </Link>}
      <section className="flex flex-col gap-3" aria-labelledby="c66-plans">
        <h2 id="c66-plans" className="m-0 text-[18px] font-bold">{t('c66.plansTitle')}</h2>
        <ul className="m-0 grid list-none gap-3 p-0 sm:grid-cols-2">
          {(f?.plans ?? []).map((p) => {
            const ex = lib.data?.find((e) => e.id === p.lead)
            return (
              <li key={p.code}>
                <Link to={PLAN_PATH[p.code] ?? FOLDER} className="card flex h-full flex-col overflow-hidden text-ink no-underline" data-c66-plan={p.code}>
                  <span className="relative block h-40 bg-surface-2" aria-hidden="true">
                    {ex && <span className="absolute inset-0 flex items-center justify-center p-3"><MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} label={ex.name} className="h-full" /></span>}
                    {locked && <span className="absolute top-3 right-3 flex items-center gap-1 rounded-full bg-ground/80 px-2.5 py-1 text-[11px] font-bold text-gold"><Icon name="lock" size={11} />{t('c66.premiumBadge')}</span>}
                  </span>
                  <span className="flex flex-col gap-0.5 p-4">
                    <span className="text-[17px] font-bold">{i18n.language === 'te' ? t('c66.title') : p.name}</span>
                    <span className="text-[13px] text-muted">{t('c66.planDays')} · {t('c66.hybridSub')}</span>
                    {p.started && <span className="text-[13px] font-semibold text-gold">{p.finished ? t('c66.planFinished') : t('c66.planStarted', { n: Math.min((p.days_done ?? 0) + 1, p.total) })}</span>}
                  </span>
                </Link>
              </li>
            )
          })}
        </ul>
      </section>
    </MemberPage>
  )
}

// 66 days of habits -------------------------------------------------------------------------------------------------------
type Step = 'intro' | 'choose' | 'commit' | 'card' | 'remind'

export function Habits66Page() {
  const { t } = useTranslation()
  const habits = useMyHabits66()
  const folder = useChallengeFolder()
  const [flow, setFlow] = useState<Step | null>(null)
  const [again, setAgain] = useState(false)
  const [view, setView] = useState<'today' | 'progress'>('today')
  if (habits.isLoading || folder.isLoading) return <MemberPage title={t('h66.title')} back={FOLDER}><Loading rows={4} /></MemberPage>
  const h = habits.data ?? null
  const locked = folder.data?.locked ?? true
  const start = (isAgain: boolean) => { setAgain(isAgain); setFlow(isAgain ? 'choose' : 'intro') }
  if (flow || !h) {
    return <Join step={flow ?? 'intro'} setStep={setFlow} locked={locked} again={again || !!h?.over} onDone={() => { setFlow(null); setView('today') }} current={h} />
  }
  if (h.over) {
    return (
      <MemberPage title={t('h66.title')} back={FOLDER} wide>
        <section className="card flex flex-col gap-3 p-5" data-h66-over>
          <p className="m-0 text-[16px] font-semibold">{t('h66.over', { n: h.days_done })}</p>
          <Progress h={h} />
          {locked ? <PremiumLock compact /> : <button type="button" className="btn-gold" onClick={() => start(true)} data-h66-again>{t('h66.again')}</button>}
        </section>
      </MemberPage>
    )
  }
  return view === 'progress'
    ? <MemberPage title={t('h66.progressTitle')} back={FOLDER} wide>
        <Progress h={h} />
        <button type="button" className="btn" onClick={() => setView('today')} data-h66-back>{t('h66.back')}</button>
      </MemberPage>
    : <Today h={h} locked={locked} onProgress={() => setView('progress')} onChange={() => { if (window.confirm(t('h66.againConfirm'))) start(true) }} />
}

function useSetHabits() {
  const qc = useQueryClient()
  return (h: Habits66) => { qc.setQueryData(['habits66'], h); void qc.invalidateQueries({ queryKey: ['challenge-folder'] }) }
}

function Join({ step, setStep, locked, again, onDone, current }: { step: Step; setStep: (s: Step) => void; locked: boolean; again: boolean; onDone: () => void; current: Habits66 | null }) {
  const { t, i18n } = useTranslation()
  const toast = useToast()
  const setHabits = useSetHabits()
  const [picks, setPicks] = useState<Partial<Record<HabitArea, string>>>({})
  const [slide, setSlide] = useState(0)
  const join = useMutation({
    mutationFn: () => habits66Join(AREAS.map((a) => picks[a]!), again || !!current),
    onSuccess: (h) => { haptic('success'); setHabits(h); setStep('card') },
    onError: (e: Error) => toast(isPremiumError(e) ? t('c66.lockedTitle') : e.message),
  })
  const pick = (code: string) => {
    const hb = habitByCode.get(code)!
    haptic('select')
    if (picks[hb.area] === code) { const n = { ...picks }; delete n[hb.area]; setPicks(n); return }
    if (picks[hb.area]) toast(t('h66.swapped', { area: t(`h66.area.${hb.area}`), name: habitName(code, i18n.language) }))
    setPicks({ ...picks, [hb.area]: code })
  }
  const count = AREAS.filter((a) => picks[a]).length
  const chosen = AREAS.map((a) => picks[a]).filter(Boolean) as string[]

  if (step === 'intro') {
    const slides = ['intro1', 'intro2', 'intro3'] as const
    return (
      <MemberPage title={t('h66.title')} back={FOLDER} wide>
        <section className="card flex flex-col items-center gap-5 p-6 text-center" data-h66-intro={slide + 1}>
          <IntroArt n={slide} />
          <p className="m-0 max-w-[34ch] text-[16px] leading-relaxed">{t(`h66.${slides[slide]}`)}</p>
          <div className="flex gap-2" aria-label={t('h66.step', { n: slide + 1 })}>
            {slides.map((s, i) => <span key={s} className={`h-2 rounded-full ${i === slide ? 'w-6 bg-gold' : 'w-2 bg-line-strong'}`} />)}
          </div>
        </section>
        {locked ? <PremiumLock /> : slide < 2
          ? <button type="button" className="btn-gold" onClick={() => setSlide((s) => s + 1)} data-h66-next>{t('h66.next')}</button>
          : <button type="button" className="btn-gold" onClick={() => setStep('choose')} data-h66-choose>{t('h66.getStarted')}</button>}
      </MemberPage>
    )
  }

  if (step === 'choose') {
    return (
      <MemberPage title={t('h66.chooseTitle')} back={FOLDER} wide>
        <p className="-mt-2 m-0 text-[14px] text-muted">{t('h66.chooseSub')}</p>
        <ul className="m-0 flex list-none flex-wrap gap-x-4 gap-y-1 p-0 text-[13px]" data-h66-legend>
          {AREAS.map((a) => (
            <li key={a} className="flex items-center gap-1.5">
              <span className="h-2.5 w-2.5 rounded-full" style={{ background: areaColor[a] }} aria-hidden="true" />
              <span className="font-semibold">{t(`h66.area.${a}`)}</span>
              <span className="text-muted">{picks[a] ? habitName(picks[a]!, i18n.language) : '—'}</span>
            </li>
          ))}
        </ul>
        <HabitRows picks={chosen} onPick={pick} />
        <div className="sticky bottom-20 z-10 flex flex-col gap-2 rounded-2xl bg-ground/90 pt-2 backdrop-blur lg:bottom-4">
          <span className="text-center text-[13px] text-muted" aria-live="polite">{t('h66.chosen', { n: count })}</span>
          <button type="button" className="btn-gold" disabled={count < 3} onClick={() => setStep('commit')} data-h66-review>{t('h66.review')}</button>
        </div>
      </MemberPage>
    )
  }

  if (step === 'commit') {
    return (
      <MemberPage title={t('h66.commitTitle')} back={FOLDER} wide>
        <ChosenPills picks={chosen} />
        <p className="m-0 text-center text-[15px] text-ink-soft">{t('h66.commitText')}</p>
        <button type="button" className="btn-gold" disabled={join.isPending || count < 3} onClick={() => join.mutate()} data-h66-commit>
          {join.isPending ? t('h66.committing') : t('h66.commit')}
        </button>
        <button type="button" className="link-btn self-center text-[13px]" onClick={() => setStep('choose')}>{t('h66.change')}</button>
      </MemberPage>
    )
  }

  if (step === 'card') {
    const mine = current?.picks.length === 3 ? current.picks : chosen
    return (
      <MemberPage title={t('h66.title')} back={FOLDER} wide>
        <CommitCard picks={mine} />
        <div className="flex flex-wrap gap-2">
          <ShareButton className="btn" card={{ kind: 'workout', title: t('c66.folderTitle'), stats: mine.map((c) => [t(`h66.area.${habitByCode.get(c)?.area ?? 'training'}`), habitName(c, i18n.language)] as [string, string]), lines: [t('h66.commitText')] }} />
          <button type="button" className="btn-gold flex-1" onClick={() => setStep('remind')} data-h66-continue>{t('h66.continue')}</button>
        </div>
      </MemberPage>
    )
  }

  return (
    <MemberPage title={t('h66.remindTitle')} back={FOLDER} wide>
      <Reminder onDone={onDone} skip />
    </MemberPage>
  )
}

/** The three slides' pictures: three habits in their colours; a ticked habit; the dots filling in. */
function IntroArt({ n }: { n: number }) {
  const { i18n } = useTranslation()
  if (n === 0) {
    return (
      <div className="flex w-full max-w-[280px] flex-col gap-2" aria-hidden="true">
        {(['walk_work', 'protein_goal', 'meditate10'] as const).map((c, i) => (
          <span key={c} className="rounded-full px-4 py-2 text-left text-[13px] font-semibold" style={{ background: areaColor[AREAS[i]], color: 'var(--color-ground)', marginLeft: `${[0, 28, 12][i]}px` }}>
            {habitName(c, i18n.language)}
          </span>
        ))}
      </div>
    )
  }
  if (n === 1) {
    return (
      <div className="flex w-full max-w-[280px] items-center gap-3 rounded-2xl px-4 py-3" style={{ background: areaColor.training, color: 'var(--color-ground)' }} aria-hidden="true">
        <span className="flex h-8 w-8 items-center justify-center rounded-full bg-ground/20"><Icon name="check" size={18} /></span>
        <span className="text-[14px] font-semibold">{habitName('strength', i18n.language)}</span>
      </div>
    )
  }
  return (
    <div className="grid grid-cols-11 gap-1.5" aria-hidden="true">
      {Array.from({ length: 33 }, (_, i) => <span key={i} className={`h-3 w-3 rounded-full ${i < 9 ? 'bg-gold' : i === 9 ? 'border-2 border-gold' : 'bg-line'}`} />)}
    </div>
  )
}

/** Every habit in rows that scroll sideways, training first, then health, then mindset. */
function HabitRows({ picks, onPick }: { picks: string[]; onPick: (code: string) => void }) {
  const { i18n } = useTranslation()
  const rows = useMemo(() => {
    const out: typeof HABITS66[] = []
    for (const a of AREAS) {
      const list = HABITS66.filter((h) => h.area === a)
      const n = Math.ceil(list.length / 6)
      for (let i = 0; i < n; i++) out.push(list.slice(Math.round((i * list.length) / n), Math.round(((i + 1) * list.length) / n)))
    }
    return out
  }, [])
  return (
    <div className="-mx-5 flex flex-col gap-2.5 lg:mx-0" data-h66-rows>
      {rows.map((row, r) => (
        <div key={r} className="flex gap-2 overflow-x-auto px-5 pb-0.5 [scrollbar-width:none] lg:px-0" style={{ paddingInlineStart: `calc(1.25rem + ${[0, 24, 48, 12, 36][r % 5]}px)` }}>
          {row.map((h) => {
            const on = picks.includes(h.code)
            const style: CSSProperties = on ? { background: areaColor[h.area], borderColor: areaColor[h.area], color: 'var(--color-ground)' } : {}
            return (
              <button key={h.code} type="button" aria-pressed={on} onClick={() => onPick(h.code)} data-habit={h.code} style={style}
                className="flex flex-none items-center gap-2 rounded-full border border-line bg-surface px-4 py-2.5 text-[14px] font-medium whitespace-nowrap">
                <span className="h-2 w-2 flex-none rounded-full" style={{ background: on ? 'var(--color-ground)' : areaColor[h.area] }} aria-hidden="true" />
                {i18n.language === 'te' ? h.te : h.en}
              </button>
            )
          })}
        </div>
      ))}
    </div>
  )
}

function ChosenPills({ picks }: { picks: string[] }) {
  const { t, i18n } = useTranslation()
  return (
    <ul className="m-0 flex list-none flex-col gap-2.5 p-0" data-h66-chosen>
      {picks.map((c) => {
        const area = habitByCode.get(c)?.area ?? 'training'
        return (
          <li key={c} className="flex items-center justify-between gap-3 rounded-full px-5 py-3.5" style={{ background: areaColor[area], color: 'var(--color-ground)' }}>
            <span className="text-[15px] font-semibold">{habitName(c, i18n.language)}</span>
            <span className="text-[12px] font-semibold opacity-75">{t(`h66.area.${area}`)}</span>
          </li>
        )
      })}
    </ul>
  )
}

/** The commitment, as a card to keep or share. */
function CommitCard({ picks }: { picks: string[] }) {
  const { t, i18n } = useTranslation()
  return (
    <section className="card relative flex flex-col gap-5 overflow-hidden p-6" data-h66-card>
      <span className="font-display text-[96px] leading-[0.85] text-gold">66</span>
      <span className="text-[20px] font-bold">{t('h66.cardDay')}</span>
      <ul className="m-0 flex list-none flex-col gap-3 p-0">
        {picks.map((c) => {
          const area = habitByCode.get(c)?.area ?? 'training'
          return (
            <li key={c} className="flex items-center gap-3">
              <span className="h-8 w-1.5 flex-none rounded-full" style={{ background: areaColor[area] }} aria-hidden="true" />
              <span className="min-w-0 flex-1 text-[15px] font-semibold">{habitName(c, i18n.language)}</span>
              <span className="text-[12px] text-muted">{t(`h66.area.${area}`)}</span>
            </li>
          )
        })}
      </ul>
      <span className="text-[12px] text-faint">{t('h66.cardBrand')}</span>
    </section>
  )
}

function Reminder({ onDone, skip = false, current }: { onDone: () => void; skip?: boolean; current?: string | null }) {
  const { t } = useTranslation()
  const toast = useToast()
  const setHabits = useSetHabits()
  const [time, setTime] = useState(current ?? '21:00')
  const save = useMutation({
    mutationFn: (v: string | null) => habits66Remind(v),
    onSuccess: (h, v) => { haptic('success'); setHabits(h); toast(v ? t('h66.remindSaved', { time: v }) : t('h66.remindOff')); onDone() },
    onError: (e: Error) => toast(e.message),
  })
  return (
    <div className="flex flex-col gap-4" data-h66-remind>
      <p className="m-0 text-[14px] text-ink-soft">{t('h66.remindSub')}</p>
      <label className="flex flex-col gap-1.5 text-[13px] font-semibold">{t('h66.remindTime')}
        <input type="time" className="input" value={time} onChange={(e) => setTime(e.target.value)} data-h66-time />
      </label>
      <button type="button" className="btn-gold" disabled={save.isPending || !/^\d\d:\d\d$/.test(time)} onClick={() => save.mutate(time)} data-h66-remind-save>{t('h66.remindSave')}</button>
      {skip ? <button type="button" className="link-btn self-center text-[13px]" onClick={onDone} data-h66-remind-skip>{t('h66.remindSkip')}</button>
        : current ? <button type="button" className="link-btn self-center text-[13px]" onClick={() => save.mutate(null)}>{t('h66.remindTurnOff')}</button> : null}
      <p className="m-0 text-[12px] text-muted">{t('h66.remindNote')}</p>
    </div>
  )
}

function Today({ h, locked, onProgress, onChange }: { h: Habits66; locked: boolean; onProgress: () => void; onChange: () => void }) {
  const { t, i18n } = useTranslation()
  const toast = useToast()
  const setHabits = useSetHabits()
  const [date, setDate] = useState(h.today)
  const [remind, setRemind] = useState(false)
  const strip = useRef<HTMLOListElement>(null)
  const yesterday = h.day > 1 ? runDate(h.started_on, h.day - 1) : null
  useEffect(() => { strip.current?.querySelector('[data-today]')?.scrollIntoView({ inline: 'center', block: 'nearest' }) }, [])
  const tick = useMutation({
    mutationFn: ({ code, on }: { code: string; on: boolean }) => habits66Tick(date, code, on),
    onSuccess: (n, v) => {
      setHabits(n)
      haptic(v.on && ticksOn(n, date) >= n.picks.length ? 'success' : 'tap')
    },
    onError: (e: Error) => toast(isPremiumError(e) ? t('c66.lockedTitle') : e.message),
  })
  const done = h.ticks[date] ?? []
  const allToday = ticksOn(h, date) >= h.picks.length
  return (
    <MemberPage title={t('h66.title')} back={FOLDER} wide>
      <div className="-mt-2 flex items-baseline justify-between gap-3">
        <span className="font-display text-[40px] leading-none" data-h66-day={h.day}>{t('h66.dayOf', { n: h.day })}</span>
        <span className="text-[13px] text-muted">{t('h66.daysDone', { count: h.days_done })}</span>
      </div>
      <ol ref={strip} className="-mx-5 m-0 flex list-none gap-2 overflow-x-auto px-5 pb-1 [scrollbar-width:none] lg:mx-0 lg:px-0" data-h66-strip>
        {Array.from({ length: 66 }, (_, i) => {
          const n = i + 1
          const d = runDate(h.started_on, n)
          const k = ticksOn(h, d)
          const isToday = d === h.today
          const pickable = d === h.today || d === yesterday
          const state = n > h.day ? 'ahead' : k >= h.picks.length ? 'full' : k > 0 ? 'part' : isToday ? 'today' : 'missed'
          return (
            <li key={n}>
              <button type="button" disabled={!pickable} aria-pressed={pickable ? d === date : undefined} onClick={() => setDate(d)} data-today={isToday || undefined} data-strip-day={n}
                aria-label={t('h66.dot', { n, state: t(`h66.${state === 'today' ? 'today' : state}`) })}
                className={`flex h-14 w-11 flex-none flex-col items-center justify-center gap-1 rounded-2xl border text-[13px] font-semibold tabular-nums ${
                  d === date ? 'border-gold bg-gold text-on-gold' : isToday ? 'border-gold text-gold' : 'border-line text-muted'} ${n > h.day ? 'opacity-40' : ''}`}>
                {n}
                <span className={`h-1.5 w-1.5 rounded-full ${state === 'full' ? (d === date ? 'bg-on-gold' : 'bg-gold') : state === 'part' ? 'border border-gold' : 'bg-transparent'}`} aria-hidden="true" />
              </button>
            </li>
          )
        })}
      </ol>
      <section className="flex flex-col gap-2.5" aria-labelledby="h66-today">
        <h2 id="h66-today" className="m-0 text-[16px] font-bold">{date === h.today ? t('h66.habits') : t('h66.habitsYesterday')}</h2>
        {locked && <PremiumLock compact />}
        <ul className="m-0 flex list-none flex-col gap-2.5 p-0" data-h66-habits>
          {h.picks.map((c) => {
            const area = habitByCode.get(c)?.area ?? 'training'
            const on = done.includes(c)
            return (
              <li key={c}>
                <button type="button" aria-pressed={on} disabled={locked || tick.isPending} onClick={() => tick.mutate({ code: c, on: !on })} data-h66-habit={c}
                  className="flex w-full items-center gap-3 rounded-2xl border p-4 text-left"
                  style={on ? { background: areaColor[area], borderColor: areaColor[area], color: 'var(--color-ground)' } : { borderColor: 'var(--color-line)', background: 'var(--color-surface)' }}>
                  <span className={`flex h-8 w-8 flex-none items-center justify-center rounded-full border-2 ${on ? 'border-transparent bg-ground/20' : 'border-line-strong'}`} aria-hidden="true">
                    {on && <Icon name="check" size={17} />}
                  </span>
                  <span className="min-w-0 flex-1">
                    <span className="block text-[15px] font-semibold">{habitName(c, i18n.language)}</span>
                    <span className={`block text-[12px] ${on ? 'opacity-75' : 'text-muted'}`}>{t(`h66.area.${area}`)}</span>
                  </span>
                </button>
              </li>
            )
          })}
        </ul>
        {allToday && <Notice tone="success">{t('h66.dayDone', { n: date === h.today ? h.day : h.day - 1 })}</Notice>}
      </section>
      <button type="button" className="btn-gold" onClick={onProgress} data-h66-progress>{t('h66.progress')}</button>
      <div className="flex flex-wrap items-center justify-between gap-2 text-[13px]">
        <button type="button" className="link-btn" onClick={() => setRemind(true)} data-h66-remind-open>
          <Icon name="bell" size={14} className="mr-1 inline align-[-2px]" />{h.remind_at ? t('h66.remindNow', { time: h.remind_at }) : t('h66.remindNone')}
        </button>
        {!locked && <button type="button" className="link-btn" onClick={onChange} data-h66-change>{t('h66.change')}</button>}
      </div>
      <Sheet open={remind} onClose={() => setRemind(false)} title={t('h66.remindTitle')}>
        {remind && <Reminder current={h.remind_at} onDone={() => setRemind(false)} />}
      </Sheet>
    </MemberPage>
  )
}

/** The 66 dots: all three (filled), some (ring), missed (faint), to come (outline). */
function Progress({ h }: { h: Habits66 }) {
  const { t, i18n } = useTranslation()
  const runs = habitRuns(h)
  const dots = Array.from({ length: 66 }, (_, i) => {
    const n = i + 1
    const k = ticksOn(h, runDate(h.started_on, n))
    return { n, state: n > h.day ? 'ahead' : k >= h.picks.length ? 'full' : k > 0 ? 'part' : n === h.day ? 'ahead' : 'missed' }
  })
  return (
    <div className="flex flex-col gap-4" data-h66-progress-view>
      <div className="grid grid-cols-3 gap-2.5">
        {[[String(h.days_done), t('h66.full')], [String(runs.current), t('h66.current')], [String(runs.best), t('h66.best')]].map(([v, l]) => (
          <div key={l} className="card flex flex-col gap-0.5 p-3.5">
            <span className="font-display text-[30px] leading-none">{v}</span>
            <span className="text-[12px] text-muted">{l}</span>
          </div>
        ))}
      </div>
      <section className="card flex flex-col gap-3 p-5">
        <ol className="m-0 grid list-none grid-cols-11 gap-2 p-0" data-h66-dots>
          {dots.map((d) => (
            <li key={d.n} aria-label={t('h66.dot', { n: d.n, state: t(`h66.${d.state}`) })} data-dot={d.state}
              className={`aspect-square rounded-full ${d.state === 'full' ? 'bg-gold' : d.state === 'part' ? 'border-2 border-gold' : d.state === 'missed' ? 'bg-line' : 'border border-dashed border-line-strong'} ${d.n === h.day ? 'ring-2 ring-gold/50 ring-offset-2 ring-offset-surface' : ''}`} />
          ))}
        </ol>
        <ul className="m-0 flex list-none flex-wrap gap-x-4 gap-y-1 p-0 text-[12px] text-muted">
          <li className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-full bg-gold" />{t('h66.full')}</li>
          <li className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-full border-2 border-gold" />{t('h66.part')}</li>
          <li className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-full bg-line" />{t('h66.missed')}</li>
          <li className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-full border border-dashed border-line-strong" />{t('h66.ahead')}</li>
        </ul>
      </section>
      <ChosenPills picks={h.picks} />
      <ShareButton className="btn" card={{ kind: 'workout', title: t('c66.folderTitle'), stats: [[t('h66.dayOf', { n: h.day }).split('/')[0].trim(), `${h.day} / 66`], [t('h66.full'), String(h.days_done)], [t('h66.best'), String(runs.best)]],
        lines: h.picks.map((c) => habitName(c, i18n.language)) }} />
    </div>
  )
}
