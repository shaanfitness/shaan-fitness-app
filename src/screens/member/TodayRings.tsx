import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import { dailyLogs, foodLogs, myGoals } from '../../db/health'
import { totals, workoutLogs } from '../../db/training'
import { plusDays, studioToday } from '../../lib/dates'
import { isoWeekday } from '../../lib/format'
import { useCalorieTarget } from './Health'
import { ShareButton } from '../../components/ShareCard'
import { fmtDay } from '../../lib/dates'

// The member's day at a glance, like a sports watch: one Day score out of 100 and three rings.
//   Move     steps against their goal, and whether they trained (a workout ticked off)
//   Fuel     food eaten against their calorie target, with protein
//   Recover  sleep and water against their goals
// Seven small bars show the week. The rings draw in once when the page opens. Tapping opens Track.

const clamp = (n: number) => Math.max(0, Math.min(1, Number.isFinite(n) ? n : 0))

interface DayParts { move: number; fuel: number; recover: number; score: number }
function partsOf(v: { steps: number | null; stepsGoal: number; trained: boolean; eaten: number; target: number | null; sleep: number | null; sleepGoal: number; water: number; waterGoal: number }): DayParts {
  const move = clamp(0.7 * clamp((v.steps ?? 0) / v.stepsGoal) + 0.3 * (v.trained ? 1 : 0))
  const fuel = v.target ? clamp(v.eaten / v.target > 1.1 ? 1 - (v.eaten / v.target - 1.1) : v.eaten / v.target) : clamp(v.eaten / 2000)
  const recover = clamp(0.6 * clamp((v.sleep ?? 0) / v.sleepGoal) + 0.4 * clamp(v.water / v.waterGoal))
  return { move, fuel, recover, score: Math.round(((move + fuel + recover) / 3) * 100) }
}

function Ring({ r, value, color, drawn }: { r: number; value: number; color: string; drawn: boolean }) {
  const c = 2 * Math.PI * r
  return (
    <>
      <circle cx="60" cy="60" r={r} fill="none" stroke={color} strokeOpacity={0.16} strokeWidth="9" />
      <circle cx="60" cy="60" r={r} fill="none" stroke={color} strokeWidth="9" strokeLinecap="round" transform="rotate(-90 60 60)"
        strokeDasharray={c} strokeDashoffset={drawn ? c * (1 - Math.max(value, 0.001)) : c}
        style={{ transition: 'stroke-dashoffset 1100ms cubic-bezier(.2,.8,.2,1)' }} />
    </>
  )
}

export function TodayRings() {
  const { t } = useTranslation()
  const me = useMe()
  const memberId = me.memberId ?? ''
  const today = studioToday()
  const from = plusDays(today, -6)
  const on = !!memberId
  const daily = useQuery({ queryKey: ['daily-logs', memberId, from, today], queryFn: () => dailyLogs(memberId, from, today), enabled: on })
  const goals = useQuery({ queryKey: ['my-goals', memberId], queryFn: () => myGoals(memberId), enabled: on })
  const food = useQuery({ queryKey: ['food-logs', memberId, from, today], queryFn: () => foodLogs(memberId, from, today), enabled: on })
  const work = useQuery({ queryKey: ['workout-logs', memberId, from, today], queryFn: () => workoutLogs(memberId, from, today), enabled: on })
  const target = useCalorieTarget(memberId)
  const [drawn, setDrawn] = useState(false)
  const ready = !!(daily.data && goals.data && food.data)
  useEffect(() => { if (ready) { const x = window.setTimeout(() => setDrawn(true), 60); return () => window.clearTimeout(x) } }, [ready])
  if (!ready) return null
  const g = goals.data!
  const days = Array.from({ length: 7 }, (_, i) => plusDays(from, i))
  const of = (d: string) => {
    const row = daily.data!.find((x) => x.date === d)
    const eat = totals(food.data!.filter((f) => f.date === d).map((f) => ({ calories: Number(f.calories ?? 0), protein: Number(f.protein ?? 0), fats: Number(f.fats ?? 0), carbs: Number(f.carbs ?? 0), fibre: 0 })))
    const trained = (work.data ?? []).some((w) => w.date === d)
    return {
      row, eat, trained,
      parts: partsOf({ steps: row?.steps ?? null, stepsGoal: g.steps, trained, eaten: eat.calories, target, sleep: row?.sleep_hours == null ? null : Number(row.sleep_hours), sleepGoal: g.sleep_hours,
        water: row?.water_ml ?? 0, waterGoal: g.water_ml }),
    }
  }
  const now = of(today)
  const p = now.parts
  const word = p.score >= 75 ? t('today.great') : p.score >= 45 ? t('today.good') : t('today.low')
  const n = (x: number) => Math.round(x).toLocaleString('en-IN')
  const rows = [
    { key: 'move', color: 'var(--color-gold)', v: p.move, label: t('today.move'),
      text: `${n(now.row?.steps ?? 0)} / ${n(g.steps)} ${t('today.steps')}${now.trained ? ` · ${t('today.trained')}` : ''}` },
    { key: 'fuel', color: 'var(--color-green)', v: p.fuel, label: t('today.fuel'),
      text: `${n(now.eat.calories)}${target ? ` / ${n(target)}` : ''} kcal · ${n(now.eat.protein)} g ${t('today.protein')}` },
    { key: 'recover', color: 'var(--color-info, #5ab0ff)', v: p.recover, label: t('today.recover'),
      text: `${now.row?.sleep_hours != null ? Number(now.row.sleep_hours).toLocaleString('en-IN', { maximumFractionDigits: 1 }) : '–'} / ${g.sleep_hours} h ${t('today.sleep')} · ${((now.row?.water_ml ?? 0) / 1000).toLocaleString('en-IN', { maximumFractionDigits: 1 })} / ${(g.water_ml / 1000).toLocaleString('en-IN', { maximumFractionDigits: 1 })} L` },
  ]
  const week = days.map((d) => ({ d, s: of(d).parts.score }))
  const WD = ['M', 'T', 'W', 'T', 'F', 'S', 'S']
  return (
    <div className="px-5 pt-3">
      <Link to="/app/track" className="card block p-5 text-ink no-underline hover:border-gold" data-today aria-label={`${t('today.score')} ${p.score}. ${word}`}>
        <div className="flex items-center gap-5">
          <svg viewBox="0 0 120 120" className="h-[132px] w-[132px] flex-none" aria-hidden="true">
            {rows.map((r, i) => <Ring key={r.key} r={52 - i * 13} value={r.v} color={r.color} drawn={drawn} />)}
          </svg>
          <div className="min-w-0">
            <div className="text-[12px] font-semibold tracking-wide text-muted">{t('today.score')}</div>
            <div className="font-display text-[56px] leading-none font-bold tabular-nums" data-score>{p.score}</div>
            <div className="mt-1 text-[14px] font-semibold">{word}</div>
          </div>
        </div>
        <ul className="m-0 mt-4 flex list-none flex-col gap-2.5 p-0">
          {rows.map((r) => (
            <li key={r.key} className="flex items-center gap-3" data-part={r.key}>
              <span className="h-2.5 w-2.5 flex-none rounded-full" style={{ background: r.color }} aria-hidden="true" />
              <span className="w-[68px] flex-none text-[13px] font-bold">{r.label}</span>
              <span className="min-w-0 flex-1 truncate text-[13px] text-muted">{r.text}</span>
              <span className="text-[13px] font-bold tabular-nums">{Math.round(r.v * 100)}%</span>
            </li>
          ))}
        </ul>
        <div className="mt-4 flex items-end justify-between gap-1.5" aria-label={t('today.week')}>
          {week.map((w) => (
            <div key={w.d} className="flex flex-1 flex-col items-center gap-1">
              <div className="flex h-12 w-full items-end overflow-hidden rounded-md bg-surface-2">
                <div className="w-full rounded-md" style={{ height: drawn ? `${Math.max(6, w.s)}%` : '0%', background: w.d === today ? 'var(--color-gold)' : 'color-mix(in srgb, var(--color-gold) 45%, transparent)',
                  transition: 'height 900ms cubic-bezier(.2,.8,.2,1)' }} />
              </div>
              <span className={`text-[11px] ${w.d === today ? 'font-bold text-ink' : 'text-muted'}`}>{WD[isoWeekday(w.d) - 1]}</span>
            </div>
          ))}
        </div>
      </Link>
      {p.score > 0 && (
        <div className="mt-2 flex justify-end">
          <ShareButton className="link-btn text-[13px]" label={t('share.day')}
            card={{ kind: 'day', score: p.score, date: fmtDay(today, 'EEEE d MMMM'), rings: [[t('today.move'), p.move * 100], [t('today.fuel'), p.fuel * 100], [t('today.recover'), p.recover * 100]] }} />
        </div>
      )}
    </div>
  )
}
