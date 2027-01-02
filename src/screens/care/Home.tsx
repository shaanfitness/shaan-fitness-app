import './care.css'
import { useMemo, useState } from 'react'
import { Link, Navigate, useParams } from 'react-router-dom'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import { useCareDay, type CareClient, type CareDay } from '../../db/careApps'
import { recordDecision } from '../../db/care'
import type { DoctorDecisionValue } from '../../db/types'
import { CARE, CHECKS, areaName, groupOf, isCareKind, reason, story, type CareKind, type Group } from '../../lib/care'
import { fmtDay, plusDays } from '../../lib/dates'
import { Body } from '../../components/Body'
import { ContactButtons } from '../../components/client'
import { Notice, TextArea, TextInput } from '../../components/controls'
import { Avatar, Icon, Loading } from '../../components/ui'
import { useToast } from '../../components/toast'
import { LookPicker } from '../../looks/LookPicker'
import { useMyLook } from '../../looks/useMyLook'
import { CareNotices } from './Notices'

// The doctor's, physiotherapist's and dietitian's apps (part 96). One page each to open the day with, drawn around what that
// person does: the doctor decides one person at a time, the physiotherapist sees everyone's pain on one body, the dietitian
// sees a table with a plate for each client, quiet ones first.

const ORDER: Record<Group, number> = { now: 0, drifting: 1, ready: 2, fine: 3 }

export default function CareHome() {
  const { kind } = useParams()
  const me = useMe()
  // Each profession has its own app; the owner can open all three.
  if (me.care && me.care !== kind) return <Navigate to={`/care/${me.care}`} replace />
  if (!isCareKind(kind)) return <Navigate to="/" replace />
  return <Home key={kind} kind={kind} />
}

function Home({ kind }: { kind: CareKind }) {
  const look = useMyLook()
  const q = useCareDay(kind)
  const d = q.data
  return (
    <div className="flex flex-col gap-6 px-4 pt-5 pb-8 lg:px-8" data-care-home={kind}>
      <header className="flex flex-wrap items-center justify-between gap-3">
        <div><h1 className="m-0 text-[17px] font-bold">{CARE[kind].title}</h1>{d && <p className="m-0 text-[14px] text-muted">{d.name}, {fmtDay(d.today, 'EEEE d MMMM')}</p>}</div>
        <LookPicker look={look} />
      </header>
      {q.error ? <Notice tone="error">{(q.error as Error).message}</Notice> : !d ? <Loading /> : !d.clients.length ? <Empty kind={kind} owner={d.owner} /> : (
        <>
          <CareNotices />
          {kind === 'doctor' ? <Triage d={d} /> : kind === 'physio' ? <BodyRoom d={d} /> : <Table d={d} />}
          <Everyone d={d} kind={kind} />
        </>
      )}
    </div>
  )
}

function Empty({ kind, owner }: { kind: CareKind; owner: boolean }) {
  return (
    <section className="card flex max-w-[620px] flex-col gap-2 p-6">
      <h2 className="m-0 font-display text-[26px] leading-tight font-semibold">No clients on this list yet</h2>
      <p className="m-0 text-[15px] text-ink-soft">{owner ? 'Every client with a current plan shows here for you.' : `The studio adds clients to your list: on a client’s page, under Care team, they choose you as the ${CARE[kind].who.toLowerCase()}.`}</p>
    </section>
  )
}

const Why = ({ c, d, kind }: { c: CareClient; d: CareDay; kind: CareKind }) => {
  const g = groupOf(c, d.today, kind)
  return <>{reason(c, d.today, kind) ?? (g === 'drifting' ? (c.last_in ? `Last came ${fmtDay(c.last_in, 'd MMM')}` : 'Home work not ticked this week') : g === 'ready' ? 'Ready for the next step' : 'Nothing needed')}</>
}

// Doctor --------------------------------------------------------------------------------------------------------------------
const DECISIONS: [Exclude<DoctorDecisionValue, 'pending'>, string][] = [['approved', 'Can train'], ['approved_with_limits', 'With limits'], ['hold', 'Hold']]
function Triage({ d }: { d: CareDay }) {
  const risk = { high: 0, moderate: 1, low: 2 }
  const queue = useMemo(() => d.clients.filter((c) => groupOf(c, d.today, 'doctor') === 'now')
    .sort((a, b) => Number(b.decision === 'hold') - Number(a.decision === 'hold') || Number(!!b.pain && !b.pain.seen) - Number(!!a.pain && !a.pain.seen) || risk[a.risk ?? 'low'] - risk[b.risk ?? 'low']), [d]) // eslint-disable-line react-hooks/exhaustive-deps
  const [skip, setSkip] = useState(0)
  const c = queue.length ? queue[skip % queue.length] : null
  return (
    <section aria-label="Decide next" className="flex flex-col gap-4" data-triage={queue.length}>
      <p className="m-0 max-w-[16em] text-balance font-display text-[clamp(30px,4.2vw,52px)] leading-[1.07] font-semibold">{!queue.length ? 'Nobody is waiting for you.' : queue.length === 1 ? 'One person is waiting for you.' : `${queue.length} people are waiting for you.`}</p>
      {c && (
        <div className="relative max-w-[760px] pt-5">
          {queue.length > 2 && <span aria-hidden className="card absolute inset-x-8 top-0 h-20 opacity-60" />}
          {queue.length > 1 && <span aria-hidden className="card absolute inset-x-4 top-2.5 h-20 opacity-80" />}
          <Decide key={c.id} c={c} d={d} onNext={queue.length > 1 ? () => setSkip((v) => v + 1) : undefined} />
        </div>
      )}
    </section>
  )
}
export function Decide({ c, d, onNext }: { c: CareClient; d: CareDay; onNext?: () => void }) {
  const me = useMe(), qc = useQueryClient(), toast = useToast()
  const [choice, setChoice] = useState<DoctorDecisionValue | null>(c.decision === 'pending' ? null : c.decision)
  const [why, setWhy] = useState('')
  const [error, setError] = useState<string | null>(null)
  const m = useMutation({
    mutationFn: () => recordDecision(me.studioId, c.id, choice!, choice === 'approved' ? null : why.trim()),
    onSuccess: () => { void qc.invalidateQueries({ queryKey: ['care-day'] }); toast('Decision saved. The coach can see it now.') },
    onError: (e: Error) => setError(e.message),
  })
  const save = () => {
    setError(null)
    if (choice !== 'approved' && !why.trim()) return setError(choice === 'hold' ? 'Write the reason for the hold.' : 'Write the limits for the coach.')
    m.mutate()
  }
  return (
    <article className="card care-in relative flex flex-col gap-4 p-5 sm:p-7" data-decide={c.id}>
      <div className="flex items-center gap-3.5">
        <Avatar name={c.name} size={52} />
        <div className="min-w-0 flex-1"><h2 className="m-0 text-[22px] leading-tight font-bold"><Link className="text-ink no-underline hover:underline" to={`/care/doctor/${c.id}`}>{c.name}</Link></h2><p className="m-0 text-[14px] font-semibold text-gold"><Why c={c} d={d} kind="doctor" /></p></div>
      </div>
      <p className="m-0 max-w-[62ch] text-[16px] leading-relaxed" data-story>{story(c, d.today, 'doctor')}</p>
      <div role="group" aria-label="Decision" className="grid grid-cols-3 gap-2">
        {DECISIONS.map(([k, l]) => <button key={k} type="button" aria-pressed={choice === k} onClick={() => setChoice(k)} data-decision={k} className={`min-h-12 rounded-2xl border text-[14px] font-semibold ${choice === k ? 'border-gold bg-gold text-on-gold' : 'border-line-strong bg-transparent text-ink'}`}>{l}</button>)}
      </div>
      {choice && choice !== 'approved' && <div className="field"><label htmlFor={`why-${c.id}`}>{choice === 'hold' ? 'Reason for the hold' : 'Limits, in words the coach can use'}</label><TextArea id={`why-${c.id}`} rows={2} value={why} onChange={setWhy} /></div>}
      {error && <Notice tone="error">{error}</Notice>}
      <div className="flex flex-wrap gap-2.5">
        <button type="button" className="btn-gold min-w-[150px]" disabled={!choice || m.isPending} onClick={save} data-save-decision>Save decision</button>
        <Link to={`/care/doctor/${c.id}`} className="btn no-underline">Open their record</Link>
        {onNext && <button type="button" className="btn" onClick={onNext}>Later</button>}
      </div>
    </article>
  )
}

// Physiotherapist -------------------------------------------------------------------------------------------------------------
const GROUPS: [Group, string, string][] = [['now', 'Needs you now', 'Nobody right now.'], ['drifting', 'Drifting', 'Everyone is keeping up.'], ['ready', 'Ready for more', 'Nobody yet: three training days with pain at 2 or less gets someone here.']]
function BodyRoom({ d }: { d: CareDay }) {
  const [at, setAt] = useState<{ area: string; side: string | null } | null>(null)
  const hurt = d.clients.filter((c) => c.pain)
  const here = (c: CareClient) => !at || (c.pain?.area === at.area && (c.pain.side === at.side || c.pain.side === 'both' || !c.pain.side || !at.side))
  const open = hurt.filter((c) => !c.pain!.seen).length
  return (
    <div className="flex flex-wrap items-start gap-x-10 gap-y-6">
      <section aria-label="Where it hurts" className="min-w-0 flex-[1_1_320px]">
        <p className="m-0 mb-4 max-w-[13em] text-balance font-display text-[clamp(30px,4.2vw,52px)] leading-[1.07] font-semibold">{!hurt.length ? 'No pain reported this month.' : open ? `${open} ${open === 1 ? 'person is' : 'people are'} in pain and not answered yet.` : 'Everyone in pain has heard from you.'}</p>
        <div className="mx-auto max-w-[460px]"><Body marks={hurt.map((c) => ({ ...c.pain!, side: c.pain!.side }))} picked={at} onPick={(area, side) => setAt(at?.area === area && at.side === side ? null : { area, side })} /></div>
        <p className="m-0 text-center text-[13px] text-muted">{at ? <button type="button" className="btn btn-sm" onClick={() => setAt(null)}>Show everyone</button> : 'Pain from the last 30 days. Press a place to see who.'}</p>
      </section>
      <div className="flex min-w-0 flex-[1_1_380px] flex-col gap-6">
        {GROUPS.map(([g, title, none]) => {
          const rows = d.clients.filter((c) => groupOf(c, d.today, 'physio') === g && here(c))
          return (
            <section key={g} aria-labelledby={`g-${g}`} className="flex flex-col gap-2.5" data-group={g} data-count={rows.length}>
              <h2 id={`g-${g}`} className="m-0 text-[18px] font-bold">{title} <span className="text-muted">{rows.length || ''}</span></h2>
              {!rows.length ? <p className="m-0 text-[14px] text-muted">{at ? 'Nobody with pain here.' : none}</p> : <div className="card overflow-hidden">{rows.slice(0, 12).map((c) => <Row key={c.id} c={c} d={d} kind="physio" />)}</div>}
            </section>
          )
        })}
        <Checks d={d} />
      </div>
    </div>
  )
}
/** The next planned visits. The dates come from each client's last visit note. */
function Checks({ d }: { d: CareDay }) {
  const rows = d.clients.filter((c) => c.follow_up && c.follow_up > d.today && c.follow_up <= plusDays(d.today, 30)).sort((a, b) => a.follow_up!.localeCompare(b.follow_up!)).slice(0, 6)
  if (!rows.length) return null
  return (
    <section aria-labelledby="chk-h" className="flex flex-col gap-2.5"><h2 id="chk-h" className="m-0 text-[18px] font-bold">Coming up</h2>
      <ol className="m-0 flex list-none gap-2.5 overflow-x-auto p-0 pb-1">{rows.map((c) => <li key={c.id} className="card flex-none p-4"><Link to={`/care/${d.kind}/${c.id}`} className="text-ink no-underline"><b className="block text-[20px] leading-none">{fmtDay(c.follow_up!, 'd MMM')}</b><span className="mt-1.5 block text-[14px] text-muted">{c.name}</span></Link></li>)}</ol>
      <p className="m-0 text-[13px] text-muted">Good times to check movement again: {CHECKS.join(', ')} days after the first visit.</p>
    </section>
  )
}

// Dietitian -------------------------------------------------------------------------------------------------------------------
/** Their plate this week: how the calories split between protein, carbs and fat. Dashed and empty when nothing is logged. */
export function Plate({ food, size = 120, children }: { food: CareClient['food']; size?: number; children?: React.ReactNode }) {
  const p = (food?.protein ?? 0) * 4, k = (food?.carbs ?? 0) * 4, f = (food?.fats ?? 0) * 9, sum = p + k + f, C = 2 * Math.PI * 42
  let off = 0
  const arc = (v: number, color: string, key: string) => { const len = (v / sum) * C; const el = <circle key={key} className="care-arc" cx="60" cy="60" r="42" fill="none" stroke={color} strokeWidth="17" strokeDasharray={`${Math.max(0, len - 2.5)} ${C}`} strokeDashoffset={-off} transform="rotate(-90 60 60)" />; off += len; return el }
  return (
    <span className="relative inline-flex flex-none items-center justify-center" style={{ width: size, height: size }} data-plate={sum ? 'full' : 'empty'}>
      <svg viewBox="0 0 120 120" aria-hidden className="absolute inset-0"><circle cx="60" cy="60" r="57" fill="var(--color-surface)" stroke="var(--color-line-strong)" strokeWidth="1.5" strokeDasharray={sum ? undefined : '5 6'} />
        {sum > 0 && <>{arc(p, 'var(--color-gold)', 'p')}{arc(k, 'var(--color-stripe)', 'k')}{arc(f, 'var(--color-line-strong)', 'f')}</>}</svg>
      <span className="relative text-center leading-tight">{children}</span>
    </span>
  )
}
function Table({ d }: { d: CareDay }) {
  const quiet = (c: CareClient) => !c.food?.days
  const seats = [...d.clients].sort((a, b) => Number(quiet(b)) - Number(quiet(a)) || ORDER[groupOf(a, d.today, 'dietitian')] - ORDER[groupOf(b, d.today, 'dietitian')] || (a.food?.days ?? 0) - (b.food?.days ?? 0))
  const n = seats.filter(quiet).length
  const [all, setAll] = useState(false)
  return (
    <section aria-label="The morning table" className="flex flex-col gap-5" data-table={seats.length}>
      <p className="m-0 max-w-[17em] text-balance font-display text-[clamp(30px,4.2vw,52px)] leading-[1.07] font-semibold">{!n ? 'Everyone ate with you this week.' : n === 1 ? 'One plate has been empty all week.' : `${n} plates have been empty all week.`}</p>
      <ul className="m-0 grid list-none grid-cols-2 gap-3 p-0 sm:grid-cols-3 lg:grid-cols-5">
        {(all ? seats : seats.slice(0, 15)).map((c, i) => {
          const part = c.food?.kcal && c.target?.kcal ? Math.round((c.food.kcal / c.target.kcal) * 100) : null
          return (
            <li key={c.id} className="care-seat card" style={{ animationDelay: `${Math.min(i, 14) * 35}ms` }} data-seat={quiet(c) ? 'quiet' : 'eating'}>
              <Link to={`/care/dietitian/${c.id}`} className="flex h-full flex-col items-center gap-2.5 p-4 text-center text-ink no-underline">
                <Plate food={c.food}>{c.food?.kcal ? <><b className="block text-[17px] tabular-nums">{c.food.kcal.toLocaleString('en-IN')}</b><span className="text-[12px] text-muted">kcal</span></> : <span className="text-[13px] text-muted">empty</span>}</Plate>
                <b className="text-[15px] leading-tight">{c.name}</b>
                <span className="text-[13px] leading-snug text-muted">{reason(c, d.today, 'dietitian') ?? (part ? `${part}% of their target, ${c.food!.days} of 7 days` : `${c.food?.days ?? 0} of 7 days logged`)}</span>
              </Link>
            </li>
          )
        })}
      </ul>
      <p className="m-0 flex flex-wrap items-center gap-x-5 gap-y-1 text-[13px] text-muted">
        {[['var(--color-gold)', 'Protein'], ['var(--color-stripe)', 'Carbs'], ['var(--color-line-strong)', 'Fat']].map(([c, l]) => <span key={l} className="inline-flex items-center gap-2"><span aria-hidden className="h-3 w-3 rounded-full" style={{ background: c }} />{l}</span>)}
        <span>A daily average from what they logged in 7 days.</span>
        {seats.length > 15 && !all && <button type="button" className="btn btn-sm" onClick={() => setAll(true)}>Show all {seats.length}</button>}
      </p>
    </section>
  )
}

// Everyone --------------------------------------------------------------------------------------------------------------------
function Row({ c, d, kind }: { c: CareClient; d: CareDay; kind: CareKind }) {
  return (
    <div className="row" data-care-row={c.id}>
      <Link to={`/care/${kind}/${c.id}`} className="flex min-w-0 flex-1 items-center gap-3 text-ink no-underline">
        <Avatar name={c.name} size={38} />
        <span className="min-w-0"><b className="block truncate text-[15px]">{c.name}</b><span className="block text-[13px] text-muted">{c.pain && kind === 'physio' && !c.pain.seen ? `${areaName(c.pain)}, ${c.pain.level} out of 10` : <Why c={c} d={d} kind={kind} />}</span></span>
      </Link>
      <ContactButtons countryCode={c.country_code} phone={c.phone} />
      <Link to={`/care/${kind}/${c.id}`} aria-label={`Open ${c.name}`} className="text-muted"><Icon name="chevronRight" size={18} /></Link>
    </div>
  )
}
function Everyone({ d, kind }: { d: CareDay; kind: CareKind }) {
  const [find, setFind] = useState('')
  const rows = d.clients.filter((c) => c.name.toLowerCase().includes(find.trim().toLowerCase()))
    .sort((a, b) => ORDER[groupOf(a, d.today, kind)] - ORDER[groupOf(b, d.today, kind)] || a.name.localeCompare(b.name))
  return (
    <section aria-labelledby="all-h" className="flex max-w-[860px] flex-col gap-2.5" id="everyone">
      <div className="flex flex-wrap items-center justify-between gap-3"><h2 id="all-h" className="m-0 text-[18px] font-bold">{d.owner ? 'Every client' : 'My clients'} <span className="text-muted">{d.clients.length}</span></h2>
        {d.clients.length > 8 && <div className="w-[220px]"><TextInput id="care-find" small value={find} onChange={setFind} placeholder="Find a name" ariaLabel="Find a client" /></div>}</div>
      <div className="card overflow-hidden">{!rows.length ? <p className="m-0 p-5 text-[14px] text-muted">Nobody by that name.</p> : rows.slice(0, 100).map((c) => <Row key={c.id} c={c} d={d} kind={kind} />)}</div>
    </section>
  )
}
