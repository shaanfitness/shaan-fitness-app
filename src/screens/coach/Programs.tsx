import { useMemo, useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../auth'
import { programByCode, type PDay, type PItem } from '../../data/coachPrograms'
import { copyOf, personalProgram } from '../../lib/coachEngine'
import { getClient } from '../../db/clients'
import { archiveLibraryProgram, AUDIENCE, saveLibraryProgram, type Audience, type LibraryProgram } from '../../db/programsApi'
import { MoveFigure } from '../../components/MoveFigure'
import { Notice } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading, PageHeader, Sheet } from '../../components/ui'
import { ItemEditor, useCoachLibrary, useLibMap } from './Program'
import { callName } from '../../lib/callName'

// The coach app › Your programs (part 79): the programs the coach made, who each suits (women, men or anyone) and who
// has it now. Make a new one, change one, and assign it from a client's Program tab. A change here is for clients
// assigned it from now on; clients who already have it keep their own copy.

const BASES: { base: 'ffl8' | 'aes6'; label: string; hint: string }[] = [
  { base: 'ffl8', label: '8 weeks, strength and conditioning', hint: 'Full-body strength days, intervals and steady cardio; loads go up as reps reach the top of the range.' },
  { base: 'aes6', label: '6 weeks, muscle-building split', hint: 'Monday to Sunday: upper, lower and shoulder days with supersets, a time cap and a Week 4 extra set.' },
]
const AUD: Audience[] = ['women', 'men', 'all']
const training = (d: PDay) => d.kind !== 'rest'

/** Your programs. */
export function CoachPrograms() {
  const q = useCoachLibrary()
  return (
    <>
      <PageHeader title="Your programs" sub="Made in the coach app and assigned to your clients"
        actions={<Link to="/coach/programs/new" className="btn btn-sm" data-new-program><Icon name="plus" size={14} />New program</Link>} />
      <div className="flex flex-col gap-3 px-5 pt-3 pb-10 lg:px-8" data-programs>
        {q.isLoading && <Loading />}
        {q.error && <Notice tone="error">{(q.error as Error).message}</Notice>}
        {q.data && q.data.length === 0 && <div className="card p-5 text-[14px] text-muted">No programs yet. Make your first one.</div>}
        <div className="grid gap-3 md:grid-cols-2">
          {(q.data ?? []).map((l) => {
            const p = personalProgram(programByCode(l.base)!, l.program)
            return (
              <Link key={l.id} to={`/coach/programs/${l.id}`} className="card flex flex-col gap-2 p-4 no-underline" data-library-card={l.base}>
                <div className="flex items-start justify-between gap-2">
                  <span className="text-[16px] font-bold text-ink">{l.name}</span>
                  <span className="chip shrink-0">{AUDIENCE[l.audience]}</span>
                </div>
                <span className="text-[12px] text-muted">Made by Coach {l.by?.split(' ')[0] ?? 'you'} · {p.weeks.length} weeks · {p.days.filter(training).length} training days a week</span>
                {l.intro && <span className="line-clamp-2 text-[13px] text-ink-soft">{l.intro}</span>}
                <span className="text-[13px] text-ink">{l.assigned.length ? `On it: ${l.assigned.map((a) => a.name.split(' ')[0]).join(', ')}` : 'Nobody on it yet'}</span>
              </Link>
            )
          })}
        </div>
      </div>
    </>
  )
}

/** A new program: a name, who it's for, and what it starts from (one of your programs, or the weeks and rules only). */
export function NewProgram() {
  const me = useMe()
  const nav = useNavigate()
  const [params] = useSearchParams()
  const forId = params.get('for')
  const qc = useQueryClient()
  const lib = useCoachLibrary()
  const client = useQuery({ queryKey: ['client', forId], enabled: !!forId, queryFn: () => getClient(forId!) })
  const who = client.data?.member
  const [name, setName] = useState('')
  const [audience, setAudience] = useState<Audience | null>(null)
  const [from, setFrom] = useState<string>('')   // a library id, or 'base:ffl8' / 'base:aes6'
  const aud = audience ?? (who?.gender === 'female' ? 'women' : who?.gender === 'male' ? 'men' : 'all')
  const save = useMutation({
    mutationFn: async () => {
      const src = (lib.data ?? []).find((l) => l.id === from)
      const base = src ? src.base : (from.replace('base:', '') as 'ffl8' | 'aes6')
      const guide = programByCode(base)!
      const program = src ? copyOf(personalProgram(guide, src.program)) : { days: guide.days.map((d) => ({ n: d.n, title: d.title, items: [] as PItem[] })) }
      return saveLibraryProgram(me.studioId, { base, name: name.trim(), audience: aud, intro: src?.intro ?? null, program })
    },
    onSuccess: async (r) => {
      await qc.invalidateQueries({ queryKey: ['coach-library'] })
      nav(`/coach/programs/${r.id}${forId ? `?for=${forId}` : ''}`, { replace: true })
    },
  })
  return (
    <>
      <PageHeader title="New program" sub={who ? `For ${who.full_name}, and anyone you assign it to later` : 'One of your programs, to assign to clients'} />
      <form className="flex flex-col gap-4 px-5 pt-3 pb-10 lg:max-w-[760px] lg:px-8" onSubmit={(e) => { e.preventDefault(); save.mutate() }} data-new-program-form>
        <label className="flex flex-col gap-1 text-[13px] font-semibold">Name
          <input className="input" value={name} maxLength={80} onChange={(e) => setName(e.target.value)} placeholder="8-Week Fat Loss for Men" autoFocus data-np-name />
        </label>
        <fieldset className="flex flex-col gap-2">
          <legend className="mb-1 text-[13px] font-semibold">Who it's for</legend>
          <div className="flex flex-wrap gap-2" role="radiogroup">
            {AUD.map((a) => <button key={a} type="button" role="radio" aria-checked={aud === a} onClick={() => setAudience(a)} data-np-audience={a}
              className={`rounded-full border px-4 py-2 text-[14px] font-semibold ${aud === a ? 'border-gold bg-accent-tint text-gold' : 'border-line'}`}>{AUDIENCE[a]}</button>)}
          </div>
        </fieldset>
        <fieldset className="flex flex-col gap-2">
          <legend className="mb-1 text-[13px] font-semibold">Start from</legend>
          {(lib.data ?? []).map((l) => (
            <label key={l.id} className={`flex items-start gap-3 rounded-xl border p-3 text-[14px] ${from === l.id ? 'border-gold bg-accent-tint' : 'border-line'}`}>
              <input type="radio" name="from" className="mt-1" checked={from === l.id} onChange={() => setFrom(l.id)} data-np-from={l.base} />
              <span><b>A copy of {l.name}</b><span className="block text-[12px] text-muted">All its days and exercises, ready to change. {AUDIENCE[l.audience]}.</span></span>
            </label>
          ))}
          {BASES.map((b) => (
            <label key={b.base} className={`flex items-start gap-3 rounded-xl border p-3 text-[14px] ${from === `base:${b.base}` ? 'border-gold bg-accent-tint' : 'border-line'}`}>
              <input type="radio" name="from" className="mt-1" checked={from === `base:${b.base}`} onChange={() => setFrom(`base:${b.base}`)} data-np-base={b.base} />
              <span><b>Empty days: {b.label}</b><span className="block text-[12px] text-muted">{b.hint} You add every exercise.</span></span>
            </label>
          ))}
        </fieldset>
        {save.error && <Notice tone="error">{(save.error as Error).message}</Notice>}
        <button type="submit" className="btn-gold" disabled={save.isPending || !name.trim() || !from} data-np-make>{save.isPending ? 'Making…' : 'Make it, then add the exercises'}</button>
      </form>
    </>
  )
}

/** One program: its details, every day's exercises to change, and who has it. */
export function ProgramEditor() {
  const { id = '' } = useParams()
  const me = useMe()
  const nav = useNavigate()
  const [params] = useSearchParams()
  const forId = params.get('for')
  const qc = useQueryClient()
  const toast = useToast()
  const q = useCoachLibrary()
  const libMap = useLibMap()
  const l = (q.data ?? []).find((x) => x.id === id) ?? null
  const client = useQuery({ queryKey: ['client', forId], enabled: !!forId, queryFn: () => getClient(forId!) })
  const who = client.data?.member
  const program = useMemo(() => (l ? personalProgram(programByCode(l.base)!, l.program) : null), [l])
  const [details, setDetails] = useState<{ name: string; audience: Audience; intro: string } | null>(null)
  const [editing, setEditing] = useState<{ day: PDay; item: PItem | null } | null>(null)
  const done = () => qc.invalidateQueries({ queryKey: ['coach-library'] })
  const save = useMutation({
    mutationFn: (p: Partial<Pick<LibraryProgram, 'name' | 'audience' | 'intro' | 'program'>>) =>
      saveLibraryProgram(me.studioId, { id, name: p.name ?? l!.name, audience: p.audience ?? l!.audience, ...(p.intro !== undefined ? { intro: p.intro } : {}), ...(p.program !== undefined ? { program: p.program } : {}) }),
    onSuccess: () => { done(); toast('Saved') },
  })
  const archive = useMutation({ mutationFn: () => archiveLibraryProgram(id), onSuccess: async () => { await done(); nav('/coach/programs', { replace: true }) } })
  if (q.isLoading) return <Loading />
  if (q.error) return <div className="p-6"><Notice tone="error">{(q.error as Error).message}</Notice></div>
  if (!l || !program) return <div className="p-6"><Notice tone="error">This program is no longer there.</Notice></div>
  const editItem = (dayN: number, key: string | null, next: PItem | null) => {
    const copy = copyOf(program)
    const d = copy.days.find((x) => x.n === dayN)!
    if (key == null) { if (next) d.items.push(next) } else d.items = next ? d.items.map((i) => (i.key === key ? next : i)) : d.items.filter((i) => i.key !== key)
    save.mutate({ program: copy })
    setEditing(null)
  }
  const whoName = who ? callName(who.first_name, who.full_name) : null
  return (
    <>
      <PageHeader title={l.name} sub={`${AUDIENCE[l.audience]} · made by Coach ${l.by?.split(' ')[0] ?? 'you'} · ${program.weeks.length} weeks`}
        actions={<button type="button" className="btn btn-sm" onClick={() => setDetails({ name: l.name, audience: l.audience, intro: l.intro ?? '' })} data-edit-details>Name and who it's for</button>} />
      <div className="flex flex-col gap-4 px-5 pt-3 pb-10 lg:px-8" data-program-editor>
        {who && (
          <div className="card flex flex-wrap items-center justify-between gap-3 border-gold/40 p-4" data-assign-to>
            <span className="text-[14px]">Ready for {who.full_name}? They get their own copy, named for them.</span>
            <Link to={`/coach/clients/${who.id}?tab=program&lib=${l.id}`} className="btn-gold btn-sm" data-assign-now>Assign to {whoName}</Link>
          </div>
        )}
        {l.intro && <p className="m-0 text-[14px] text-ink-soft">{l.intro}</p>}
        <p className="m-0 text-[13px] text-muted">{l.assigned.length ? `On it now: ${l.assigned.map((a) => a.name).join(', ')}. Changes here are for clients you assign it to from now on; they keep their own copies.` : 'Nobody on it yet. Assign it from a client’s Program tab.'}</p>
        {program.days.map((d) => (
          <section key={d.n} className="card flex flex-col gap-2 p-4" data-lib-day={d.n}>
            <div className="flex items-baseline justify-between gap-2">
              <h2 className="m-0 text-[15px] font-bold">Day {d.n} · {d.title}</h2>
              <span className="text-[12px] text-muted">{d.kind === 'rest' ? 'Rest' : `${d.items.length} exercise${d.items.length === 1 ? '' : 's'}`}</span>
            </div>
            {d.hiit && <p className="m-0 text-[13px] text-muted">Intervals: the level moves up a week at a time by the program's rules.</p>}
            {d.items.map((it) => {
              const ex = libMap.get(it.lib ?? '')
              const sets = typeof it.sets === 'number' ? it.sets : `${it.sets[0]}–${it.sets[1]}`
              return (
                <div key={it.key} className="flex items-center gap-3 rounded-xl border border-line p-2.5 text-[13px]" data-lib-item={it.key}>
                  {ex && <span className="w-11 shrink-0"><MoveFigure anim={ex.anim} at={0.5} crop label={ex.name} /></span>}
                  <span className="min-w-0 flex-1"><b>{it.pair && <span className="text-gold">{it.pair} </span>}{it.name}</b>
                    <span className="block text-ink-soft">{sets} sets · {it.lo}–{it.hi}{it.measure === 'reps' ? ' reps' : ` ${it.measure}`}{it.rest ? ` · rest ${it.rest[0]}–${it.rest[1]} s` : ''}</span></span>
                  <button type="button" className="btn btn-sm shrink-0" onClick={() => setEditing({ day: d, item: it })} data-lib-edit={it.key}><Icon name="edit" size={14} />Edit</button>
                </div>
              )
            })}
            {d.kind !== 'rest' && !d.hiit && <button type="button" className="btn btn-sm self-start" onClick={() => setEditing({ day: d, item: null })} data-lib-add={d.n}><Icon name="plus" size={14} />Add an exercise</button>}
          </section>
        ))}
        <button type="button" className="btn self-start border-red/50 text-red" disabled={archive.isPending} onClick={() => archive.mutate()} data-archive>Put this program away</button>
      </div>
      <Sheet open={!!editing} onClose={() => setEditing(null)} title={editing?.item ? editing.item.name : `Add to Day ${editing?.day.n ?? ''}`} wide>
        {editing && <ItemEditor item={editing.item} lib={libMap} first="" scope="program" busy={save.isPending}
          onSave={(next) => editItem(editing.day.n, editing.item?.key ?? null, next)} onRemove={editing.item ? () => editItem(editing.day.n, editing.item!.key, null) : undefined} />}
      </Sheet>
      <Sheet open={!!details} onClose={() => setDetails(null)} title="Name and who it's for">
        {details && (
          <form className="flex flex-col gap-3" onSubmit={(e) => { e.preventDefault(); save.mutate({ name: details.name.trim(), audience: details.audience, intro: details.intro }); setDetails(null) }}>
            <label className="flex flex-col gap-1 text-[13px] font-semibold">Name<input className="input" value={details.name} maxLength={80} onChange={(e) => setDetails({ ...details, name: e.target.value })} /></label>
            <div className="flex flex-wrap gap-2" role="radiogroup" aria-label="Who it's for">
              {AUD.map((a) => <button key={a} type="button" role="radio" aria-checked={details.audience === a} onClick={() => setDetails({ ...details, audience: a })} data-audience={a}
                className={`rounded-full border px-4 py-2 text-[14px] font-semibold ${details.audience === a ? 'border-gold bg-accent-tint text-gold' : 'border-line'}`}>{AUDIENCE[a]}</button>)}
            </div>
            <label className="flex flex-col gap-1 text-[13px] font-semibold">What it does<textarea className="input min-h-[80px]" value={details.intro} maxLength={600} onChange={(e) => setDetails({ ...details, intro: e.target.value })} /></label>
            <button type="submit" className="btn-gold" disabled={!details.name.trim()}>Save</button>
          </form>
        )}
      </Sheet>
    </>
  )
}
