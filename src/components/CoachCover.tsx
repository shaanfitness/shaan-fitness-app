import { useTranslation } from 'react-i18next'
import { Pic } from './ui'
import type { CoachPlan, MyCoachPlans } from '../db/coaching'
import { fmtDay, studioToday } from '../lib/dates'
import { isoWeekday } from '../lib/format'
import { thisWeek, weekOf, type Progression } from '../lib/progression'

// The cover a client sees on a plan their coach made for them (part 48): who made it, how far through it they are, the
// coach's own note and how to follow it. The plan leaves the app by itself after its last day; the notice below says so.

const dayNo = (a: string, b: string) => Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000)
const initials = (n: string) => n.split(/\s+/).map((x) => x[0]).filter(Boolean).slice(0, 2).join('').toUpperCase()

export function CoachCover({ plan, kind }: { plan: CoachPlan; kind: 'workout' | 'diet' }) {
  const { t } = useTranslation()
  const today = studioToday()
  const total = plan.ends ? dayNo(plan.start, plan.ends) + 1 : null
  const day = dayNo(plan.start, today) + 1
  const left = plan.ends ? dayNo(today, plan.ends) : null
  const started = day >= 1
  const pct = total ? Math.min(100, Math.max(0, (Math.min(day, total) / total) * 100)) : null
  const m = plan.macros ?? null
  return (
    <section className="card relative overflow-hidden border-gold/50 p-0" data-coach-cover={kind} aria-label={t('coach.from')}>
      <div className="h-[3px] w-full bg-gold" aria-hidden="true" />
      <div className="flex flex-col gap-4 p-5">
        <div className="flex items-center gap-3">
          {plan.coach_photo
            ? <Pic src={plan.coach_photo} alt="" className="h-12 w-12 shrink-0 rounded-full border border-gold/60 object-cover" />
            : <span className="flex h-12 w-12 shrink-0 items-center justify-center rounded-full border border-gold/60 bg-accent-tint font-display text-[17px] text-gold" aria-hidden="true">{initials(plan.coach ?? 'C')}</span>}
          <div className="min-w-0">
            <div className="text-[13px] text-muted">{t('coach.from')}</div>
            <div className="truncate text-[15px] font-semibold">{plan.coach ?? t('coach.yourCoach')}{plan.title ? <span className="font-normal text-muted">, {plan.title}</span> : null}</div>
          </div>
        </div>
        <h2 className="m-0 font-display text-[28px] leading-[1.1] text-ink">{plan.name}</h2>

        {total && plan.ends ? (
          <div className="flex flex-col gap-1.5" data-coach-progress>
            <div className="flex items-baseline justify-between gap-2 text-[13px]">
              <span className="font-semibold">{started ? t('coach.dayOf', { n: Math.min(day, total), total }) : t('coach.starts', { date: fmtDay(plan.start, 'EEE d MMM') })}</span>
              <span className="text-muted">{left === 0 ? t('coach.lastDay') : t('coach.until', { date: fmtDay(plan.ends, 'EEE d MMM') })}</span>
            </div>
            <div className="relative h-1.5 rounded-full bg-surface-3" role="progressbar" aria-valuemin={0} aria-valuemax={total} aria-valuenow={started ? Math.min(day, total) : 0} aria-label={t('coach.progress')}>
              <div className="absolute inset-y-0 left-0 rounded-full bg-gold" style={{ width: `${pct}%` }} />
            </div>
            {started && left != null && left > 0 && <span className="text-[12px] text-muted">{left === 1 ? t('coach.leftOne') : t('coach.left', { n: left })}</span>}
          </div>
        ) : null}

        {kind === 'diet' && (plan.calories || m) && (
          <dl className="m-0 grid grid-cols-4 gap-2 rounded-xl bg-surface-2 p-3 text-center" data-coach-macros>
            {([['kcal', plan.calories ?? m?.calories, ''], ['protein', m?.protein, 'g'], ['carbs', m?.carbs, 'g'], ['fats', m?.fats, 'g']] as const).map(([k, v, u]) => v ? (
              <div key={k}><dt className="text-[11px] text-muted">{t(`coach.m_${k}`)}</dt><dd className="m-0 font-display text-[20px] leading-tight">{Math.round(Number(v))}{u && <span className="text-[12px] text-muted"> {u}</span>}</dd></div>
            ) : null)}
          </dl>
        )}

        {kind === 'workout' && <WeekLine plan={plan} />}
        {kind === 'diet' && <DietExtras plan={plan} />}

        {plan.note && (
          <blockquote className="m-0 border-l-2 border-gold pl-4" data-coach-note>
            <p className="m-0 whitespace-pre-line font-display text-[17px] italic leading-snug">{plan.note}</p>
            <footer className="mt-1.5 text-[12px] text-muted">{plan.coach ?? t('coach.yourCoach')}</footer>
          </blockquote>
        )}
        {plan.instructions && (
          <details className="rounded-xl border border-line px-4 py-3" open={!plan.note}>
            <summary className="cursor-pointer text-[14px] font-semibold">{t('coach.how')}</summary>
            <p className="m-0 mt-2 whitespace-pre-line text-[14px] leading-relaxed">{plan.instructions}</p>
          </details>
        )}
      </div>
    </section>
  )
}

/** A plan from the coach that ended in the last week. */
export function CoachEnded({ plans, kind }: { plans: MyCoachPlans | null | undefined; kind: 'workout' | 'diet' }) {
  const { t } = useTranslation()
  const e = plans?.ended.find((x) => x.kind === kind)
  if (!e) return null
  return (
    <div className="card flex flex-col gap-1 border-line p-4" data-coach-ended={kind}>
      <div className="text-[15px] font-semibold">{t('coach.endedTitle', { name: e.name })}</div>
      <div className="text-[13px] text-muted">{t('coach.endedSub', { date: fmtDay(e.ended, 'EEE d MMM'), coach: e.coach ?? t('coach.yourCoach') })}</div>
    </div>
  )
}

/** This week of a coach's workout: how it moves on (more reps, more weight, a lighter week). */
function WeekLine({ plan }: { plan: CoachPlan }) {
  const { t } = useTranslation()
  const p = plan.extras?.progression as Progression | null | undefined
  const w = weekOf(plan.start, studioToday())
  const line = thisWeek(p, w)
  if (!line) return null
  return (
    <div className="flex items-start gap-3 rounded-xl border border-gold/40 bg-gold/10 p-3" data-week-line={line.key}>
      <span className="font-display text-[22px] leading-none text-gold">{t('prog.week', { n: w })}</span>
      <p className="m-0 text-[13px] leading-snug">{t(line.key, line.vars)}</p>
    </div>
  )
}

/** The coach's extras on a diet: today's targets on a training or rest day, timing around training, supplements. */
function DietExtras({ plan }: { plan: CoachPlan }) {
  const { t } = useTranslation()
  const x = plan.extras
  if (!x) return null
  const wd = isoWeekday(studioToday())
  const cy = x.cycling
  const train = cy ? cy.train_days.includes(wd) : false
  const today = cy ? (train ? cy.train : cy.rest) : null
  return (
    <div className="flex flex-col gap-3" data-diet-extras>
      {today && (
        <div className="rounded-xl border border-line p-3 text-[13px]" data-today-targets={train ? 'train' : 'rest'}>
          <b>{t(train ? 'coach.trainDay' : 'coach.restDay')}</b> · {t('coach.todayTargets', { kcal: today.calories, p: today.protein, c: today.carbs, f: today.fats })}
        </div>
      )}
      {x.timing?.workout_at && (
        <p className="m-0 text-[13px]" data-coach-timing>{t('coach.timing', { at: x.timing.workout_at, pre: x.timing.pre ?? '—', post: x.timing.post ?? '—' })}</p>
      )}
      {x.supplements && x.supplements.length > 0 && (
        <details className="rounded-xl border border-line px-4 py-3" data-coach-supps>
          <summary className="cursor-pointer text-[14px] font-semibold">{t('coach.supps', { count: x.supplements.length })}</summary>
          <ul className="m-0 mt-2 flex list-none flex-col gap-2 p-0">
            {x.supplements.map((s) => <li key={s.id} className="text-[13px] leading-snug"><b>{s.name}</b>: {s.dose}. <span className="text-muted">{s.when}</span></li>)}
          </ul>
        </details>
      )}
    </div>
  )
}
