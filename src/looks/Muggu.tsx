import '@fontsource/baloo-tammudu-2/400.css'
import '@fontsource/baloo-tammudu-2/600.css'
import '@fontsource/baloo-tammudu-2/700.css'
import './muggu.css'
import { useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { Link } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { dashboardDesigns } from '../db/dashboard'
import { AlertsBell } from '../screens/staff/Alerts'
import { fmtDay } from '../lib/dates'
import { LookPicker } from './LookPicker'
import { useDay } from './day'
import { NextPerson, inr, many, moneyLine } from './parts'

// The Muggu look: the day draws a muggu. Each petal is a start time, as long as the people due, filled by those who came.
// Every day of the last week leaves its own small one.

const COL = ['#FFC22E', '#FF6F91', '#5FD0A0', '#FFF8EA']
const leaf = (a: number, b: number, w: number) => `M0 ${-a} C${w} ${-(a + (b - a) * .35)} ${w * .9} ${-(a + (b - a) * .72)} 0 ${-b} C${-w * .9} ${-(a + (b - a) * .72)} ${-w} ${-(a + (b - a) * .35)} 0 ${-a} Z`
const loop = (R: number, A: number, n: number, ph: number) => {
  let d = ''
  for (let i = 0; i <= 420; i++) { const a = (i / 420) * 2 * Math.PI, r = R + A * Math.sin(n * a + ph); d += `${i ? 'L' : 'M'}${(Math.cos(a) * r).toFixed(1)} ${(Math.sin(a) * r).toFixed(1)}` }
  return d + 'Z'
}
const LOOPS = [loop(348, 26, 21, 0), loop(348, 26, 21, Math.PI), loop(98, 9, 21, 0)]

function Small({ n, top, turn }: { n: number; top: number; turn: number }) {
  const r = 20 + (n / Math.max(1, top)) * 30
  return <svg viewBox="-60 -60 120 120" aria-hidden className="h-[72px] w-[72px] flex-none">{n > 0 && Array.from({ length: 14 }, (_, i) => <path key={i} d={leaf(11, r + ((i * (turn + 3)) % 5) * 1.6, 7)} transform={`rotate(${i * 360 / 14})`} fill={COL[(i + turn) % 4]} />)}<circle r={7} fill="#FFC22E" /></svg>
}

export default function Muggu({ studioId, place, canMonth, children }: { studioId: string; place: string; canMonth: boolean; children: ReactNode }) {
  const { today, now, slots, batches, summary, growth } = useDay(studioId)
  const [sel, setSel] = useState<number | null>(null)
  const [run, setRun] = useState(0)
  const past = useQuery({ queryKey: ['dashboard', 'designs', studioId], queryFn: () => dashboardDesigns(studioId), retry: false })
  const s = summary.data, g = growth.data, total = s?.checkins_today ?? 0
  const counted = total > 0 || slots.some((x) => x.came > 0)
  const i = Math.min(sel ?? Math.max(0, slots.filter((x) => x.start <= now).length - 1), Math.max(0, slots.length - 1)), x = slots[i]
  const top = Math.max(1, ...slots.map((v) => v.expected)), w = Math.min(44, 620 / Math.max(8, slots.length))
  const days = (past.data?.days ?? []).slice(-7), best = Math.max(1, ...days.map((d) => d.checkins))
  const headline = batches.isLoading || summary.isLoading ? 'Opening the day…' : batches.error ? 'Today’s times couldn’t load.' : !slots.length ? 'No one is down to train today.'
    : total ? `${many(total, 'person has', 'people have')} drawn today’s muggu.` : 'Today’s muggu is waiting for its first petal.'
  const line = !x ? '' : x.state === 'ahead' ? `${x.label}: ${many(x.expected, 'person is', 'people are')} due. The petal opens as they arrive.`
    : !counted ? `${x.label}: ${x.expected} were due. No check-ins recorded today yet.` : x.came >= x.expected ? `${x.label}: everyone came. The petal is full.` : `${x.label}: ${x.came} of ${x.expected} came.`
  const backdrop = document.getElementById('page-backdrop')

  return (
    <div data-look="muggu" className="mu">
      {backdrop && createPortal(<div className="mu-ground absolute inset-0" />, backdrop)}
      <header className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 px-4 pt-5 lg:px-8">
        <div className="min-w-0"><h1 className="m-0 text-[19px] leading-tight font-bold">Dashboard <span lang="te" className="ml-2 font-normal">నేటి ముగ్గు</span></h1><p className="m-0 text-[15px]">{place}{place ? ', ' : ''}{fmtDay(today, 'EEEE d MMMM')}</p></div>
        <div className="flex items-center gap-2"><LookPicker look="muggu" /><AlertsBell /></div>
      </header>
      <div className="flex flex-wrap items-center gap-x-12 gap-y-5 px-4 pt-3 lg:px-8">
        {slots.length > 0 && (
          <div className="min-w-0 flex-[999_1_500px]">
            <svg key={run} viewBox="-400 -400 800 800" className="mx-auto block w-full max-w-[700px]" role="img" aria-label={`Today’s muggu: ${slots.length} start times, ${total} people came`} data-muggu>
              <g fill="none" strokeLinecap="round"><path className="mu-line" d={LOOPS[0]} pathLength={1} stroke="#FFF8EA" strokeWidth={4} /><path className="mu-line" d={LOOPS[1]} pathLength={1} stroke="#FFC22E" strokeWidth={4} style={{ animationDelay: '.3s' }} /><path className="mu-line" d={LOOPS[2]} pathLength={1} stroke="#FFF8EA" strokeWidth={3} /></g>
              {Array.from({ length: 21 }, (_, k) => { const a = ((k + .25) / 21) * 2 * Math.PI; return <circle key={k} cx={Math.cos(a) * 348} cy={Math.sin(a) * 348} r={5} fill="#FFF8EA" /> })}
              {slots.map((v, k) => {
                const L = 150 + (v.expected / top) * 162, on = k === i
                return (
                  <g key={v.start} transform={`rotate(${(k / slots.length) * 360})`}><g className="mu-petal mu-hit" style={{ animationDelay: `${.2 + k * .07}s` }} onClick={() => setSel(k)}>
                    <path d={leaf(106, L, on ? w * 1.15 : w)} fill={on ? '#4A0F0A' : '#5E1610'} stroke={on ? '#FFC22E' : '#FFF8EA'} strokeWidth={on ? 5 : 2.5} />
                    {v.came > 0 && <path d={leaf(112, 112 + (L - 118) * Math.min(1, v.came / v.expected), (on ? w * 1.15 : w) * .68)} fill={COL[k % 4]} />}
                  </g></g>
                )
              })}
              <circle r={84} fill="#7C1F17" stroke="#FFF8EA" strokeWidth={4} />
              <g className="mu-turn">{Array.from({ length: 8 }, (_, k) => <path key={k} d="M0 -24 Q17 -52 0 -76 Q-17 -52 0 -24 Z" transform={`rotate(${k * 45})`} fill={k % 2 ? '#FF6F91' : '#FFF8EA'} />)}</g>
              <circle r={26} fill="#FFC22E" /><path className="mu-flame" d="M0 -24 Q15 -3 0 13 Q-15 -3 0 -24 Z" fill="#E0144C" />
            </svg>
          </div>
        )}
        <section aria-label="The day" className="min-w-0 flex-[1_1_360px]">
          <p className="m-0 font-bold text-balance" style={{ fontSize: 'clamp(36px, 4.2vw, 56px)', lineHeight: 1.05 }} data-look-headline>{headline}</p>
          {x && <p className="m-0 mt-3 mb-4 text-[19px]" aria-live="polite" data-muggu-line>{line}</p>}
          <div role="group" aria-label="Start times" className="flex flex-wrap gap-2">
            {slots.map((v, k) => <button key={v.start} type="button" aria-pressed={k === i} onClick={() => setSel(k)} className={`mu-chip min-h-11 min-w-[74px] rounded-[22px_22px_6px_22px] border-2 px-3 font-semibold ${k === i ? 'border-ink bg-ink text-[#7C1F17]' : 'border-line-strong bg-transparent text-ink'}`}>{v.label}</button>)}
          </div>
          <div className="mt-5 flex flex-wrap gap-3"><Link to="/attendance/mark" className="btn-gold min-h-[54px] text-[18px]">Mark who came</Link>{slots.length > 0 && <button type="button" className="btn min-h-[54px] text-[18px]" onClick={() => setRun((v) => v + 1)}>Draw it again</button>}</div>
        </section>
      </div>
      {days.length > 0 && (
        <section aria-labelledby="mu-week" className="mx-4 mt-5 rounded-[26px] bg-[#58120D] p-6 lg:mx-8" data-muggu-week>
          <h2 id="mu-week" className="m-0 mb-2 text-[21px] font-bold">This week, one muggu a day</h2>
          <div className="grid gap-4" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(132px, 1fr))' }}>
            {days.map((d, k) => <div key={d.date} className="flex items-center gap-2.5"><Small n={d.checkins} top={best} turn={k} /><span><strong className="block leading-tight">{d.date === today ? 'Today' : fmtDay(d.date, 'EEEE')}</strong>{d.checkins} came</span></div>)}
          </div>
        </section>
      )}
      {canMonth && g && (
        <div className="mx-4 mt-5 flex flex-wrap gap-5 lg:mx-8">
          <section aria-label="Do this next" className="min-w-0 flex-[2_1_320px] rounded-[26px] bg-[#58120D] p-6" data-look-next><NextPerson g={g} enter="mu-in" titleClass="m-0 text-[30px] leading-[1.1] font-bold" /></section>
          <section aria-label={`${g.month}’s money`} className="flex min-w-0 flex-[1_1_280px] flex-col rounded-[26px] bg-[#FFC22E] p-6 text-[#4A0F0A]" data-look-money>
            <h2 className="m-0 text-[17px] font-semibold">{g.month} so far</h2>
            <p className="m-0 text-[42px] leading-tight font-bold">{inr(g.collected)}</p>
            <p className="m-0 mb-4">{moneyLine(g)}</p>
            <Link to="/quick-billing" className="btn-gold mt-auto self-start" style={{ background: '#4A0F0A', color: '#FFF8EA' }}>Take a payment</Link>
          </section>
        </div>
      )}
      {children}
    </div>
  )
}
