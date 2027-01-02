import { useEffect, useState, type CSSProperties } from 'react'
import { Link } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { differenceInCalendarDays, format, parseISO } from 'date-fns'
import { te as teDates } from 'date-fns/locale/te'
import { mySession } from '../../db/access'
import { trainedDays } from '../../db/trained'
import type { SubscriptionOverview } from '../../db/types'
import { fmtClock, fmtDay, fmtTime, plusDays, studioToday } from '../../lib/dates'
import { isoWeekday } from '../../lib/format'
import { LINES } from '../../lib/print'
import { Print } from '../../components/Print'
import { Icon, Loading } from '../../components/ui'

// The client home in Dawn and Night: their print with one large number, the one thing to do now, and their week.
// The number counts up while the lines draw, and both finish together.

export interface SpotNext { date: string; today: boolean; time: string; batch: { name: string } }
interface Props { memberId: string; first: string; c: SubscriptionOverview | undefined; next: SpotNext | null; gym: boolean; onCheckIn?: () => void }

const still = () => typeof matchMedia === 'function' && matchMedia('(prefers-reduced-motion: reduce)').matches
let counted = false
function useCount(to: number, ready: boolean) {
  const [n, setN] = useState(() => (counted || still() ? null : 0))
  useEffect(() => {
    if (!ready || n === null) return
    counted = true
    let raf = 0
    const t0 = performance.now()
    const step = (t: number) => {
      const k = Math.min((t - t0) / 1400, 1)
      if (k >= 1) return setN(null)
      setN(Math.round(to * (1 - (1 - k) ** 2)))
      raf = requestAnimationFrame(step)
    }
    raf = requestAnimationFrame(step)
    return () => cancelAnimationFrame(raf)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ready, to])
  return n ?? to
}
const turn = (i: number): CSSProperties => ({ animationDelay: `${i * 90}ms` })

export default function SpotHome({ memberId, first, c, next, gym, onCheckIn }: Props) {
  const { t, i18n } = useTranslation()
  const q = useQuery({ queryKey: ['trained-days', memberId], queryFn: () => trainedDays(memberId), staleTime: 60_000 })
  const session = useQuery({ queryKey: ['my-session'], queryFn: mySession, refetchInterval: 60_000, retry: false, enabled: gym })
  const today = studioToday()
  const days = q.data ?? []
  const last = days.at(-1) ?? null
  const inPrint = days.length ? ((days.length - 1) % LINES) + 1 : 0
  const count = useCount(inPrint, q.isSuccess)
  const hour = new Date().getHours()
  const greet = hour < 12 ? 'member.goodMorning' : hour < 17 ? 'member.goodAfternoon' : 'member.goodEvening'
  const ready = q.isSuccess || q.isError
  const loc = i18n.language === 'te' ? { locale: teDates } : undefined
  const week = Array.from({ length: 7 }, (_, i) => plusDays(today, i - (isoWeekday(today) - 1)))
  const came = new Set(days)
  const thisWeek = week.filter((d) => came.has(d)).length
  const no = days.length ? Math.ceil(days.length / LINES) : 1
  const howText = !days.length ? t(gym ? 'spot.none' : 'spot.noneHome') : inPrint === LINES ? t('spot.full') : t('spot.how', { count: LINES - inPrint })

  if (!ready) return <div className="min-h-dvh"><Loading /></div>
  return (
    <div className="flex flex-col gap-3 px-5 pt-5" data-spot-home>
      <div className="sp-in">
        <p className="m-0 text-[14px] font-semibold text-muted">{format(new Date(), 'EEEE, d MMMM', loc)}</p>
        <h1 className="headline mt-1 text-[32px]">{t(greet, { name: first })}</h1>
      </div>

      {q.isError ? <div className="card p-5 text-[15px]" role="alert"><p className="m-0">{t('spot.offline')}</p><button type="button" className="btn mt-3" onClick={() => void q.refetch()}>{t('spot.again')}</button></div> : <>
      <Link to={gym ? '/app/attendance' : '/app/plan?tab=progress'} className="card sp-hero sp-in relative block overflow-hidden p-5 text-ink no-underline" style={turn(1)} data-spot-print>
        <div className="pointer-events-none absolute -top-7 -right-[62px] w-[clamp(264px,76vw,330px)] sm:right-0">
          {q.isSuccess && <Print id={memberId} days={days} label={t('spot.printLabel', { count: inPrint })} />}
        </div>
        <div className="relative flex min-h-[280px] max-w-[62%] flex-col justify-between">
          <span className="text-[14px] font-semibold text-muted">{no > 1 ? t('spot.printNo', { n: no }) : t('spot.yourPrint')}</span>
          <div className="flex flex-col gap-2">
            <span className="sp-num font-display" data-spot-count={inPrint}>{count}</span>
            <span className="text-[17px] leading-tight font-semibold">{t('spot.daysTrained', { count: inPrint })}</span>
          </div>
        </div>
        <p className="relative m-0 mt-3 max-w-[34ch] text-[14px] leading-snug text-ink-soft">{howText}</p>
      </Link>

      {c && gym && q.isSuccess && <NextStep {...{ last, next, onCheckIn, today, came }} ends={session.data && new Date(session.data.ends_at) > new Date() ? session.data.ends_at : null} line={inPrint} />}

      <section className="card sp-in p-5" style={turn(3)} aria-label={t('spot.week')}>
        <div className="flex items-baseline justify-between gap-3"><h2 className="eyebrow">{t('spot.week')}</h2><span className="text-[14px] font-semibold" data-spot-week={thisWeek}>{t('spot.weekDays', { count: thisWeek })}</span></div>
        <ol className="m-0 mt-3 grid list-none grid-cols-7 gap-1.5 p-0">
          {week.map((d) => {
            const on = came.has(d), now = d === today
            return (
              <li key={d} className="flex flex-col items-center gap-1.5">
                <span className={`text-[12px] ${now ? 'font-bold text-ink' : 'text-muted'}`}>{format(parseISO(d), 'EEEEE', loc)}</span>
                <span className={`sp-day flex h-11 w-full items-center justify-center rounded-2xl text-[15px] font-semibold tabular-nums ${on ? 'bg-gold text-on-gold' : now ? 'border-2 border-gold text-ink' : 'border border-dashed border-line-strong text-muted'}`}>
                  {on ? <><Icon name="check" size={18} stroke={2.4} /><span className="sr-only">{fmtDay(d, 'd MMM')} {t('spot.trained')}</span></> : format(parseISO(d), 'd')}
                </span>
              </li>
            )
          })}
        </ol>
        {c && <p className="m-0 mt-4 text-[13px] text-muted">{c.plan_name} · {t('member.cycleEnds')} {fmtDay(c.end_date, 'd MMM')} · {c.days_left > 0 ? t('member.daysLeft', { count: c.days_left }) : c.days_left === 0 ? t('member.endsToday') : t('member.ended')}</p>}
      </section>
      </>}
    </div>
  )
}

/** One card, one decision: what matters most right now. */
function NextStep({ last, next, ends, today, came, line, onCheckIn }: { last: string | null; next: SpotNext | null; ends: string | null; today: string; came: Set<string>; line: number; onCheckIn?: () => void }) {
  const { t } = useTranslation()
  const away = last ? differenceInCalendarDays(parseISO(today), parseISO(last)) : 0
  const when = next ? (next.today ? t('member.today') : fmtDay(next.date, 'EEEE')) : ''
  const step = ends ? { k: 'on', title: t('spot.onTitle'), body: t('spot.onBody', { time: fmtTime(ends) }), to: '/app/plan', label: t('spot.onBtn') }
    : came.has(today) ? { k: 'done', title: t('spot.doneTitle'), body: t('spot.doneBody', { n: line }), to: '/app/track', label: t('spot.doneBtn') }
    : next?.today ? { k: 'today', title: `${when}, ${fmtClock(next.time)}`, body: next.batch.name, to: '/app/plan', label: t('spot.seePlan'), check: true }
    : away >= 5 ? { k: 'away', title: t('spot.awayTitle'), body: t('spot.awayBody', { count: away }), to: '/app/train', label: t('spot.awayBtn') }
    : next ? { k: 'next', title: `${when}, ${fmtClock(next.time)}`, body: next.batch.name, to: '/app/plan', label: t('spot.seePlan') }
    : { k: 'free', title: t('spot.freeTitle'), body: t('spot.freeBody'), to: '/app/plan', label: t('spot.seePlan'), check: true }
  return (
    <section className="card sp-in flex flex-col gap-4 p-5" style={turn(2)} data-spot-step={step.k}>
      <div>
        <h2 className="font-display m-0 text-[24px] leading-tight font-semibold tracking-tight">{step.title}</h2>
        <p className="m-0 mt-1 text-[15px] text-ink-soft">{step.body}</p>
      </div>
      {'check' in step && onCheckIn
        ? <button type="button" className="btn-gold min-h-[52px]" onClick={onCheckIn}><Icon name="qr" size={18} stroke={1.8} />{t('member.checkIn')}</button>
        : <Link to={step.to} className="btn-gold min-h-[52px] no-underline">{step.label}</Link>}
    </section>
  )
}
