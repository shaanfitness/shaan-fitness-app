import { useState } from 'react'
import { useSwitches } from '../../lib/switches'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { changeMyTime, myTimes, type MyTimes } from '../../db/access'
import { fmtClock, fmtDay } from '../../lib/dates'
import { Notice } from '../../components/controls'
import { Icon, Loading } from '../../components/ui'
import { haptic } from '../../lib/haptics'

// The client's start time and the times they may move to: only the open times that cost the same as theirs did when
// they bought their plan (turned-off, filled and other-price times never show). Used by the Home card's sheet and the
// app's Start time page.
export function TimesPanel({ d }: { d: MyTimes }) {
  const { t } = useTranslation()
  // Fitness Center › Class Limiter (part 83): seats left on each time, or just open or full.
  const limiter = useSwitches().center('class_limiter')
  const qc = useQueryClient()
  const [msg, setMsg] = useState<{ tone: 'success' | 'error'; text: string } | null>(null)
  const move = useMutation({
    mutationFn: changeMyTime,
    onSuccess: (n: MyTimes) => {
      qc.setQueryData(['my-times'], n)
      void qc.invalidateQueries({ queryKey: ['memberHome'] })
      haptic('success')
      setMsg({ tone: 'success', text: t('times.moved', { time: fmtClock(n.start) }) })
    },
    onError: (e: Error) => { haptic('error'); setMsg({ tone: 'error', text: e.message }) },
  })
  const others = d.options.filter((o) => !o.current)
  return (
    <div className="flex flex-col gap-3" data-times-sheet>
      <p className="m-0 text-[14px] leading-relaxed text-muted">{t('times.sub')}</p>
      {d.trained_today && <Notice>{t('times.trained')}</Notice>}
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      {others.length === 0 && <Notice>{t('times.none')}</Notice>}
      <ul className="m-0 flex list-none flex-col gap-2 p-0">
        {d.options.map((o) => {
          const full = !o.current && (o.left ?? 0) <= 0
          return (
            <li key={o.id} className={`card flex items-center justify-between gap-3 p-3.5 ${o.current ? 'border-gold' : ''}`} data-time={o.start}>
              <div className="min-w-0">
                <div className="text-[16px] font-bold">{fmtClock(o.start)} – {fmtClock(o.end)}</div>
                <div className="text-[13px] text-muted">{o.current ? t('times.current') : full ? t('times.full') : limiter ? t('times.left', { count: o.left ?? 0 }) : t('sw.timeOpen')}</div>
              </div>
              {!o.current && (
                <button type="button" className="btn-gold btn-sm" disabled={full || d.trained_today || move.isPending}
                  onClick={() => { setMsg(null); move.mutate(o.id) }}>{t('times.move', { time: fmtClock(o.start) })}</button>
              )}
            </li>
          )
        })}
      </ul>
    </div>
  )
}

// /app/book: the client's start time, and the times they can change to.
export default function TimesPage() {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['my-times'], queryFn: myTimes, retry: false })
  const d = q.data
  return (
    <div className="flex flex-col gap-4 px-5 pt-6 pb-6 lg:mx-auto lg:max-w-[720px]" data-times-page>
      <Link to="/app" className="flex items-center gap-1 self-start text-[13px] font-semibold no-underline lg:hidden"><Icon name="chevronLeft" size={16} />{t('app.back')}</Link>
      <h1 className="title text-[36px]">{t('times.title')}</h1>
      {q.isLoading ? <Loading /> : q.error ? <Notice tone="error">{(q.error as Error).message}</Notice> : !d ? (
        <div className="card flex flex-col gap-3 p-5">
          <p className="m-0 text-[15px] leading-relaxed">{t('times.noPlan')}</p>
          <Link to="/app/plans" className="btn-gold btn-sm self-start no-underline">{t('times.seePlans')}</Link>
        </div>
      ) : (
        <>
          <div className="card flex items-center justify-between gap-3 p-4">
            <div className="min-w-0">
              <div className="text-[13px] font-semibold text-muted">{d.name}</div>
              <div className="text-[18px] font-bold">{fmtClock(d.start)} – {fmtClock(d.end)}</div>
            </div>
            <div className="text-right text-[13px] text-muted">{t('times.until', { date: fmtDay(d.ends, 'd MMM') })}</div>
          </div>
          <TimesPanel d={d} />
        </>
      )}
    </div>
  )
}
