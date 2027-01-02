import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { reportPain, tickTask, useMyCare, type MyCare } from '../../db/careApps'
import { Body } from '../../components/Body'
import { Notice, TextInput } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Avatar, Icon, Loading, Sheet } from '../../components/ui'
import { AREAS } from '../../lib/coaching'
import { FEELS } from '../../lib/care'
import { fmtDay } from '../../lib/dates'

// My care (part 96): say where it hurts and see that someone read it, what to leave out of training for now, what to do at
// home, and the notes the doctor, physiotherapist or dietitian wrote for the client.

const usePlace = () => { const { t } = useTranslation(); return (area: string, side: string | null) => { const a = AREAS.some((x) => x.id === area) ? t(`hc.area.${area}`) : t(`care.area.${area}`); return side ? `${a}, ${t(`care.side.${side}`)}` : a } }

/** On Home: what's left to do today for the care team, or a way to say something hurts. Nothing before part 96 is in. */
export function CareCard({ className = '' }: { className?: string }) {
  const { t } = useTranslation()
  const d = useMyCare().data
  if (!d || (!d.team.length && !d.tasks.length)) return null
  const left = d.tasks.filter((x) => !x.done).length
  return (
    <div className={className}><Link to="/app/care" className="card flex items-center gap-3 p-4 text-ink no-underline" data-care-card>
      <Icon name="heart" size={22} /><span className="min-w-0 flex-1"><b className="block text-[15px]">{t('care.title')}</b><span className="text-[13px] text-muted">{left ? t('care.left', { count: left }) : d.limits.length ? t('care.limitsOn', { count: d.limits.length }) : t('care.hurt')}</span></span><Icon name="chevronRight" size={16} /></Link></div>
  )
}

export function MemberCare() {
  const { t } = useTranslation()
  const q = useMyCare()
  const [pain, setPain] = useState(false)
  if (q.isLoading) return <Loading />
  const d = q.data
  return (
    <div className="flex flex-col gap-7 px-5 pt-6 pb-8 lg:mx-auto lg:max-w-[860px]" data-my-care>
      <header className="flex flex-col items-start gap-4">
        <h1 className="m-0 title [&:lang(te)]:leading-[1.35] text-[clamp(32px,7vw,48px)] leading-[1.05] font-semibold">{t('care.title')}</h1>
        {d && <button type="button" className="btn-gold" onClick={() => setPain(true)} data-report-pain>{t('care.report')}</button>}
      </header>
      {q.error ? <Notice tone="error">{(q.error as Error).message}</Notice> : !d ? <Notice>{t('care.soon')}</Notice> : <>
        {d.limits.length > 0 && <Part title={t('care.limits')}><ul className="m-0 flex list-none flex-col gap-2.5 p-0">{d.limits.map((l) => (
          <li key={l.id} className="card flex flex-col gap-2 p-4" data-my-limit><p className="m-0 flex flex-wrap gap-1.5">{l.avoid.map((a) => <span key={a} className="chip chip-amber">{t(`care.avoid.${a}`)}</span>)}</p>{l.note && <p className="m-0 text-[15px]">{l.note}</p>}<p className="m-0 text-[13px] text-muted">{l.by}. {l.until ? t('care.until', { date: fmtDay(l.until, 'd MMM') }) : t('care.untilLifted')}</p></li>))}</ul><p className="m-0 text-[13px] text-muted">{t('care.limitsNote')}</p></Part>}
        <Tasks d={d} />
        {d.pain.length > 0 && <Part title={t('care.pain')}><PainDays d={d} /></Part>}
        {d.notes.length > 0 && <Part title={t('care.notes')}><ul className="m-0 flex list-none flex-col gap-2.5 p-0">{d.notes.map((n) => <li key={n.id} className="card p-4" data-my-note><p className="m-0 text-[16px] whitespace-pre-line">{n.text}</p><p className="m-0 mt-2 text-[13px] text-muted">{n.by ? `${n.by}, ` : ''}{fmtDay(n.on, 'd MMM')}{n.follow_up ? `. ${t('care.again', { date: fmtDay(n.follow_up, 'd MMM') })}` : ''}</p></li>)}</ul></Part>}
        {d.team.length > 0 && <Part title={t('care.team')}><ul className="m-0 grid list-none gap-2.5 p-0 sm:grid-cols-2">{d.team.map((p) => <li key={p.name + p.kind} className="card flex items-center gap-3 p-4"><Avatar name={p.name} size={42} /><span><b className="block text-[15px]">{p.name}</b><span className="text-[13px] text-muted">{t(`care.kind.${p.kind}`)}</span></span></li>)}</ul></Part>}
        <Sheet open={pain} onClose={() => setPain(false)} title={t('care.report')}>{pain && <PainForm onDone={() => setPain(false)} />}</Sheet>
      </>}
    </div>
  )
}
const Part = ({ title, children }: { title: string; children: React.ReactNode }) => <section className="flex flex-col gap-3" aria-label={title}><h2 className="m-0 text-[19px] font-bold">{title}</h2>{children}</section>

function Tasks({ d }: { d: MyCare }) {
  const { t } = useTranslation(), qc = useQueryClient(), toast = useToast()
  const m = useMutation({
    mutationFn: ({ id, done }: { id: string; done: boolean }) => tickTask(id, done),
    onMutate: ({ id, done }) => { qc.setQueryData<MyCare | null>(['my-care'], (x) => x && { ...x, tasks: x.tasks.map((k) => k.id === id ? { ...k, done, week: k.week + (done ? 1 : -1) } : k) }) },
    onError: (e: Error) => { toast(e.message); void qc.invalidateQueries({ queryKey: ['my-care'] }) },
  })
  if (!d.tasks.length) return null
  return (
    <Part title={t('care.today')}>
      <ul className="m-0 flex list-none flex-col gap-2.5 p-0">
        {d.tasks.map((k) => (
          <li key={k.id} className="card flex items-start gap-3.5 p-4" data-my-task={k.done ? 'done' : 'open'}>
            <button type="button" role="checkbox" aria-checked={k.done} aria-label={k.title} onClick={() => m.mutate({ id: k.id, done: !k.done })} className={`flex h-12 w-12 flex-none items-center justify-center rounded-full border-2 ${k.done ? 'border-gold bg-gold text-on-gold' : 'border-line-strong bg-transparent text-transparent'}`}><Icon name="check" size={22} stroke={2.4} /></button>
            <span className="min-w-0 flex-1"><b className="block text-[16px]">{k.title}</b>{k.dose && <span className="block text-[14px]">{k.dose}</span>}{k.how && <span className="mt-1 block text-[14px] text-muted">{k.how}</span>}<span className="mt-1 block text-[13px] text-muted">{k.by ? `${k.by}. ` : ''}{t('care.week', { count: k.week })}</span></span>
          </li>
        ))}
      </ul>
    </Part>
  )
}
function PainDays({ d }: { d: MyCare }) {
  const { t } = useTranslation(), place = usePlace()
  return (
    <div className="flex flex-wrap items-start gap-5">
      <div className="mx-auto w-full max-w-[280px] flex-[1_1_220px]"><Body marks={d.pain.slice(0, 6)} words={{ front: t('care.front'), back: t('care.back') }} name={place} /></div>
      <ol className="m-0 flex min-w-0 flex-[2_1_300px] list-none flex-col gap-2.5 p-0">
        {d.pain.slice(0, 8).map((p) => (
          <li key={p.id} className="card flex flex-col gap-1.5 p-4" data-my-pain={p.seen ? 'seen' : 'sent'}>
            <b className="text-[15px]">{place(p.area, p.side)}, {t('care.of10', { n: p.level })}</b>
            <span className="text-[13px] text-muted">{t(`care.feel.${p.feel}`)}. {fmtDay(p.at, 'd MMM')}. {p.seen ? (p.by ? t('care.seenBy', { name: p.by }) : t('care.seen')) : t('care.sent')}</span>
            {p.answer && <p className="m-0 border-l-2 border-gold pl-3 text-[15px]">{p.answer}</p>}
          </li>
        ))}
      </ol>
    </div>
  )
}

function PainForm({ onDone }: { onDone: () => void }) {
  const { t } = useTranslation(), qc = useQueryClient(), toast = useToast(), place = usePlace()
  const [f, setF] = useState<{ area: string; side: string; feel: string; level: number; doing: string }>({ area: '', side: '', feel: '', level: 0, doing: '' })
  const m = useMutation({ mutationFn: () => reportPain({ ...f, note: '' }), onSuccess: () => { void qc.invalidateQueries({ queryKey: ['my-care'] }); toast(t('care.sentToast')); onDone() } })
  // Chest pain or pressure isn't something to message a coach about.
  const urgent = f.area === 'chest'
  const pill = (on: boolean) => `min-h-11 rounded-full border px-4 text-[14px] font-semibold ${on ? 'border-gold bg-gold text-on-gold' : 'border-line-strong bg-transparent text-ink'}`
  return (
    <form className="flex flex-col gap-5" onSubmit={(e) => { e.preventDefault(); m.mutate() }} data-pain-form>
      <div><p className="m-0 text-[16px] font-bold">{t('care.where')}</p><div className="mx-auto mt-2 max-w-[380px]"><Body picked={f.area ? { area: f.area, side: f.side || null } : null} onPick={(area, side) => setF({ ...f, area, side: side ?? '' })} words={{ front: t('care.front'), back: t('care.back') }} name={place} /></div>{f.area && <p className="m-0 text-center text-[15px] font-semibold" aria-live="polite">{place(f.area, f.side || null)}</p>}</div>
      {urgent && <Notice tone="error"><b>{t('care.chest')}</b> <a href="tel:108" className="font-bold">{t('care.call108')}</a></Notice>}
      <div role="group" aria-label={t('care.how')}><p className="m-0 mb-2 text-[16px] font-bold">{t('care.how')}</p><div className="flex flex-wrap gap-2">{FEELS.map(([k]) => <button key={k} type="button" aria-pressed={f.feel === k} data-feel={k} onClick={() => setF({ ...f, feel: k })} className={pill(f.feel === k)}>{t(`care.feel.${k}`)}</button>)}</div></div>
      <div role="group" aria-label={t('care.much')}><p className="m-0 mb-2 text-[16px] font-bold">{t('care.much')}</p><div className="grid grid-cols-5 gap-2 sm:grid-cols-10">{Array.from({ length: 10 }, (_, i) => i + 1).map((n) => <button key={n} type="button" aria-pressed={f.level === n} data-level={n} onClick={() => setF({ ...f, level: n })} className={`${pill(f.level === n)} px-0`}>{n}</button>)}</div><p className="m-0 mt-1.5 flex justify-between text-[13px] text-muted"><span>{t('care.little')}</span><span>{t('care.worst')}</span></p></div>
      <div className="field"><label htmlFor="pn-doing">{t('care.doing')}</label><TextInput id="pn-doing" value={f.doing} maxLength={120} onChange={(v) => setF({ ...f, doing: v })} /></div>
      {m.error && <Notice tone="error">{(m.error as Error).message}</Notice>}
      <button type="submit" className="btn-gold" disabled={!f.area || !f.feel || !f.level || m.isPending}>{t('care.send')}</button>
    </form>
  )
}
