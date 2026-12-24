import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { failKind, payWithRazorpay } from '../../db/booking'
import { onlineCheckin, onlineConfirm, onlineOffer, onlineStart, type CheckinInput, type MyOnline, type OfferPackage } from '../../db/online'
import { fmtDay } from '../../lib/dates'
import { moneyIn } from '../../lib/format'
import { haptic } from '../../lib/haptics'
import { Notice } from '../../components/controls'
import { Icon, Loading, Sheet } from '../../components/ui'
import { MemberPage } from './Health'

// Member app › Online training (part 84). Without it: the gym's online coaching packages, one card each, bought here
// (Razorpay) or asked about. With it: the coach, the week, the video call, and the weekly check-in, one question at a
// time, with the coach's answers below.

export default function MemberOnline() {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['online-offer'], queryFn: onlineOffer })
  return (
    <MemberPage title={t('onl.title')}>
      {q.isLoading ? <Loading /> : q.error ? <Notice tone="error">{(q.error as Error).message}</Notice> : q.data && (
        q.data.mine && ['active', 'paused'].includes(q.data.mine.status)
          ? <Mine m={q.data.mine} />
          : <Offer packages={q.data.packages} payReady={q.data.pay_ready} asked={q.data.mine?.status === 'requested' ? q.data.mine.package : null} />
      )}
    </MemberPage>
  )
}

function Offer({ packages, payReady, asked }: { packages: OfferPackage[]; payReady: boolean; asked: string | null }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const [msg, setMsg] = useState<{ tone: 'success' | 'error'; text: string } | null>(asked ? { tone: 'success', text: t('onl.asked', { name: asked }) } : null)
  const buy = useMutation({
    mutationFn: async (p: OfferPackage) => {
      const s = await onlineStart(p.id)
      if (s.mode === 'request') return 'asked' as const
      let failed: string | null = null
      const paid = await payWithRazorpay({ ...s, hold_until: '' }, { color: '#C9A227', onFail: (m, e) => { failed = failKind(e) === 'bank' ? t('prem.bankStopped') : m } })
      if (!paid) throw new Error(failed ?? t('onl.notPaid'))
      await onlineConfirm({ token: s.token, order_id: paid.razorpay_order_id, payment_id: paid.razorpay_payment_id, signature: paid.razorpay_signature })
      return 'paid' as const
    },
    onSuccess: async (r, p) => {
      haptic('success')
      setMsg({ tone: 'success', text: r === 'paid' ? t('onl.paid') : t('onl.asked', { name: p.name }) })
      await qc.invalidateQueries({ queryKey: ['online-offer'] })
      await qc.invalidateQueries({ queryKey: ['app-tier'] })
    },
    onError: (e: Error) => setMsg({ tone: 'error', text: e.message }),
  })
  return (
    <div className="flex flex-col gap-4" data-online-offer>
      <p className="m-0 text-[14px] text-muted">{t('onl.intro')}</p>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      {packages.length === 0 && <Notice>{t('onl.none')}</Notice>}
      {packages.map((p) => {
        const price = p.price?.amount != null ? moneyIn(Number(p.price.amount), p.price.currency) : null
        const canPay = payReady && !!price
        return (
          <section key={p.id} className="card flex flex-col gap-3 p-5" data-online-offer-pkg={p.name}>
            <div className="flex flex-wrap items-baseline justify-between gap-2">
              <h2 className="m-0 text-[19px] font-bold">{p.name}</h2>
              <span className="text-[13px] text-muted">{t('onl.weeks', { n: p.weeks })}</span>
            </div>
            {p.summary && <p className="m-0 text-[14px]">{p.summary}</p>}
            {p.includes.length > 0 && <ul className="m-0 flex list-none flex-col gap-1.5 p-0">
              {p.includes.map((x) => <li key={x} className="flex items-start gap-2 text-[14px]"><Icon name="check" size={16} className="mt-0.5 shrink-0 text-gold" />{x}</li>)}
            </ul>}
            <div className="flex flex-wrap items-center justify-between gap-3 pt-1">
              <span className="text-[17px] font-bold tabular-nums">{price ?? ''}</span>
              <button type="button" className={canPay ? 'btn-gold' : 'btn'} disabled={buy.isPending} onClick={() => { setMsg(null); buy.mutate(p) }} data-online-buy={canPay ? 'pay' : 'ask'}>
                {canPay ? t('onl.buy') : price ? t('onl.askCall') : t('onl.askPrice')}</button>
            </div>
          </section>
        )
      })}
      <p className="m-0 text-[12px] text-muted">{t('onl.how')}</p>
    </div>
  )
}

const DAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']

function Mine({ m }: { m: MyOnline }) {
  const { t } = useTranslation()
  const [check, setCheck] = useState(false)
  const day = m.checkin_weekday ? t(`onl.day.${DAYS[m.checkin_weekday - 1]}`) : null
  return (
    <div className="flex flex-col gap-4" data-online-mine={m.status}>
      <section className="card flex flex-col gap-3 border-gold p-5">
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <h2 className="m-0 text-[19px] font-bold">{m.package}</h2>
          {m.week_no && <span className="chip" data-online-week>{t('onl.weekOf', { n: Math.min(m.week_no, m.weeks), of: m.weeks })}</span>}
        </div>
        <p className="m-0 text-[13px] text-muted">{fmtDay(m.start_date, 'd MMM')} – {fmtDay(m.end_date, 'd MMM yyyy')}{m.coach ? ` · ${t('onl.coach', { name: m.coach.name })}` : ''}</p>
        {m.status === 'paused' && <Notice tone="warn">{t('onl.paused')}</Notice>}
        <div className="flex flex-wrap gap-2">
          {m.status === 'active' && (m.checked_this_week
            ? <span className="chip chip-green" data-online-checked>{t('onl.checkedIn')}</span>
            : <button type="button" className="btn-gold" onClick={() => setCheck(true)} data-online-checkin-open>{t('onl.checkIn')}</button>)}
          {m.call_link && <a className="btn no-underline" href={m.call_link} target="_blank" rel="noreferrer" data-online-call><Icon name="play" size={16} />{t('onl.call')}</a>}
          <Link to="/app/plan" className="btn no-underline"><Icon name="dumbbell" size={16} />{t('onl.plans')}</Link>
          <Link to="/app/chat" className="btn no-underline"><Icon name="chat" size={16} />{t('onl.chat')}</Link>
        </div>
        {day && <p className="m-0 text-[12px] text-muted">{t('onl.everyWeek', { day })}</p>}
      </section>
      <h2 className="m-0 text-[16px] font-bold">{t('onl.history')}</h2>
      {m.checkins.length === 0 && <p className="m-0 text-[14px] text-muted">{t('onl.noHistory')}</p>}
      {m.checkins.map((k) => (
        <article key={k.id} className="card flex flex-col gap-2 p-4" data-online-past={k.week_no}>
          <div className="text-[13px] font-semibold">{t('onl.weekN', { n: k.week_no })} · {fmtDay(k.checked_on, 'd MMM')}</div>
          <p className="m-0 flex flex-wrap gap-1.5 text-[12px]">
            {k.weight != null && <span className="chip">{k.weight} kg</span>}
            {k.workouts_done != null && <span className="chip">{t('onl.workoutsN', { n: k.workouts_done })}</span>}
            {k.energy != null && <span className="chip">{t('onl.energyN', { n: k.energy })}</span>}
          </p>
          {k.coach_reply
            ? <div className="rounded-xl bg-surface-2 p-3 text-[14px]" data-online-reply-text><div className="mb-1 text-[12px] font-semibold text-gold">{t('onl.coachSaid')}</div>{k.coach_reply}</div>
            : <p className="m-0 text-[12px] text-muted">{t('onl.waiting')}</p>}
        </article>
      ))}
      <Sheet open={check} onClose={() => setCheck(false)} title={t('onl.checkIn')}>{check && <CheckinSteps onDone={() => setCheck(false)} />}</Sheet>
    </div>
  )
}

type Key = keyof CheckinInput
const STEPS: { key: Key; kind: 'number' | 'scale' | 'text'; max?: number }[] = [
  { key: 'weight', kind: 'number' }, { key: 'waist', kind: 'number' }, { key: 'workouts_done', kind: 'scale', max: 7 },
  { key: 'sleep_hours', kind: 'number' }, { key: 'energy', kind: 'scale', max: 5 }, { key: 'diet_score', kind: 'scale', max: 5 },
  { key: 'wins', kind: 'text' }, { key: 'struggles', kind: 'text' }, { key: 'question', kind: 'text' },
]
const EMPTY: CheckinInput = { weight: '', waist: '', sleep_hours: '', energy: '', workouts_done: '', diet_score: '', wins: '', struggles: '', question: '' }

/** The weekly check-in, one question at a time; every question can be skipped. */
function CheckinSteps({ onDone }: { onDone: () => void }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const [i, setI] = useState(0)
  const [v, setV] = useState<CheckinInput>(EMPTY)
  const send = useMutation({
    mutationFn: () => onlineCheckin(v),
    onSuccess: async () => { haptic('success'); await qc.invalidateQueries({ queryKey: ['online-offer'] }); onDone() },
  })
  const s = STEPS[i]
  const last = i === STEPS.length - 1
  const next = () => (last ? send.mutate() : setI(i + 1))
  const set = (x: string) => setV({ ...v, [s.key]: x })
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); next() }} data-online-step={s.key}>
      <p className="m-0 text-[12px] text-muted">{t('onl.stepOf', { n: i + 1, of: STEPS.length })}</p>
      <label className="flex flex-col gap-2">
        <span className="text-[18px] font-bold">{t(`onl.q.${s.key}`)}</span>
        {s.kind === 'number' && <input className="input" inputMode="decimal" value={v[s.key]} onChange={(e) => set(e.target.value.replace(/[^\d.]/g, ''))} autoFocus />}
        {s.kind === 'text' && <textarea className="input min-h-[110px]" value={v[s.key]} onChange={(e) => set(e.target.value)} maxLength={1000} autoFocus />}
      </label>
      {s.kind === 'scale' && <div className="flex flex-wrap gap-2" role="group" aria-label={t(`onl.q.${s.key}`)}>
        {Array.from({ length: (s.max ?? 5) + (s.key === 'workouts_done' ? 1 : 0) }, (_, n) => String(s.key === 'workouts_done' ? n : n + 1)).map((n) => (
          <button key={n} type="button" aria-pressed={v[s.key] === n} onClick={() => set(n)}
            className={`h-12 min-w-12 rounded-xl border px-3 text-[16px] font-bold ${v[s.key] === n ? 'border-gold bg-gold text-on-gold' : 'border-line'}`}>{n}</button>
        ))}
        {s.key !== 'workouts_done' && <p className="m-0 w-full text-[12px] text-muted">{t('onl.scale')}</p>}
      </div>}
      {send.error && <Notice tone="error">{(send.error as Error).message}</Notice>}
      <div className="flex gap-2">
        {i > 0 && <button type="button" className="btn" onClick={() => setI(i - 1)}>{t('onl.back')}</button>}
        <button type="submit" className="btn-gold flex-1" disabled={send.isPending} data-online-next>
          {last ? t('onl.send') : v[s.key] ? t('onl.next') : t('onl.skip')}</button>
      </div>
    </form>
  )
}
