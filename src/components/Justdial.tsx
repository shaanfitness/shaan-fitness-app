import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { justdialAdmin, justdialLink, justdialSave, justdialTest, type JustdialAdmin } from '../db/justdial'
import { fmtDateTime } from '../lib/dates'
import { Checkbox, Notice } from './controls'
import { useToast } from './toast'

// Dashboard › Online booking › Justdial (owner): the gym's own link for Justdial's lead push. Justdial's account manager sets
// it up on their side; then each new lead becomes an enquiry (source "Just Dial") with a follow-up to call and a
// notification for the front desk.

const RESULT: Record<JustdialLead['result'], [string, string]> = {
  new: ['New enquiry', 'chip-green'], known: ['Already with you', 'chip-info'], repeat: ['Sent again', 'chip-muted'], test: ['Test', 'chip-muted'], no_mobile: ['No mobile number', 'chip-amber'],
}
type JustdialLead = JustdialAdmin['leads'][number]

export function Justdial({ studioId }: { studioId: string }) {
  const q = useQuery({ queryKey: ['justdial-admin', studioId], queryFn: () => justdialAdmin(studioId), retry: false, refetchInterval: 60_000 })
  return (
    <section className="card flex flex-col gap-4 p-5" aria-labelledby="jd-h" data-justdial>
      <h2 id="jd-h" className="eyebrow">Justdial leads</h2>
      <p className="m-0 text-[13px] leading-relaxed text-ink-soft">
        Justdial can send each new lead to the gym the moment it comes in. Each one becomes an <b>enquiry</b> with source “Just Dial” (or, for someone
        you already have, a follow-up on their record), a <b>follow-up to call now</b> with what they wrote, and a <b>notification</b> for the front desk.
        The same mobile sent again within a day is listed as “Sent again”, without a second call. Justdial’s account manager switches it on for your
        listing once your Justdial package is active: send them the message below.
      </p>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p>
        : q.isError ? <Notice tone="error">{(q.error as Error).message}. If this is new, paste supabase/update.sql into Supabase first.</Notice>
        : q.data && <JustdialForm a={q.data} studioId={studioId} />}
    </section>
  )
}

function JustdialForm({ a, studioId }: { a: JustdialAdmin; studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const [sure, setSure] = useState(false)
  const set = (d: JustdialAdmin) => qc.setQueryData(['justdial-admin', studioId], d)
  const save = useMutation({
    mutationFn: (v: { active: boolean; newKey?: boolean }) => justdialSave(studioId, v.active, v.newKey),
    onSuccess: (d, v) => { set(d); setSure(false); toast(v.newKey ? 'New link made: give it to Justdial, the old one no longer works' : d.active ? 'Justdial leads are on' : 'Justdial leads are off') },
    onError: (e: Error) => toast(e.message),
  })
  const test = useMutation({
    mutationFn: () => justdialTest(a.key!),
    onSuccess: (word) => { toast(word === 'RECEIVED' ? 'Test lead received' : `The link answered: ${word}`); void qc.invalidateQueries({ queryKey: ['justdial-admin', studioId] }) },
    onError: () => toast('The link didn’t answer. Try again in a minute.'),
  })
  if (!a.key) {
    return <button type="button" className="btn-gold self-start" disabled={save.isPending} onClick={() => save.mutate({ active: true })} data-jd-make>Make our Justdial link</button>
  }
  const link = justdialLink(a.key)
  const message = `Hello Justdial team,

Please set up real-time lead push (API integration) for our listing: Shaan Fitness Gym, Godari Gunta, Kakinada (registered mobile +91 96424 67896).

Push URL (HTTPS, GET or POST):
${link}

For each new lead please send: leadid, prefix, name, mobile, phone, email, category, requirement, area, city, date and time. Our link answers RECEIVED (HTTP 200); please send a test lead once it is active.

Thank you,
Shaan Fitness
shaanfitnessgym@gmail.com`
  const copy = async (text: string, what: string) => {
    try { await navigator.clipboard.writeText(text); toast(`${what} copied`) } catch { toast('Copying was blocked: select the text and copy it') }
  }
  return (
    <>
      <div className="flex flex-wrap items-center gap-x-6 gap-y-1 text-[13px]">
        <span><b className="tabular-nums">{a.today}</b> today</span>
        <span><b className="tabular-nums">{a.total}</b> in all</span>
        {a.since && <span className="text-muted">Link made {fmtDateTime(a.since)}</span>}
      </div>
      <Checkbox checked={a.active} onChange={(v) => save.mutate({ active: v })} label="Take leads from Justdial" />
      <div className="flex flex-col gap-1.5">
        <span className="text-[13px] font-semibold">Your Justdial link</span>
        <code className="block break-all rounded-xl border border-line bg-surface-2 px-3 py-2.5 text-[12px]" data-jd-link>{link}</code>
        <span className="text-[12px] text-muted">Give it only to Justdial: anyone with it can add leads. Make a new link if it ever gets out.</span>
        <div className="flex flex-wrap gap-2 pt-1">
          <button type="button" className="btn btn-sm" onClick={() => { void copy(link, 'Link') }}>Copy link</button>
          <button type="button" className="btn btn-sm" disabled={!a.active || test.isPending} onClick={() => test.mutate()} data-jd-test>{test.isPending ? 'Sending…' : 'Send a test lead'}</button>
          {!sure
            ? <button type="button" className="btn btn-sm" onClick={() => setSure(true)}>Make a new link</button>
            : <button type="button" className="btn btn-sm border-red text-red" disabled={save.isPending} onClick={() => save.mutate({ active: a.active, newKey: true })}>Yes, the old link stops working</button>}
        </div>
      </div>
      <details className="rounded-xl border border-line px-3 py-2.5">
        <summary className="cursor-pointer text-[13px] font-semibold">Message for Justdial’s account manager</summary>
        <pre className="m-0 mt-2 whitespace-pre-wrap text-[12px] leading-relaxed" data-jd-message>{message}</pre>
        <button type="button" className="btn btn-sm mt-2" onClick={() => { void copy(message, 'Message') }}>Copy message</button>
      </details>
      <div className="flex flex-col gap-2">
        <span className="text-[13px] font-semibold">Latest leads</span>
        {a.leads.length === 0 ? <p className="m-0 text-[13px] text-muted">None yet. They appear here as Justdial sends them.</p> : (
          <div className="overflow-x-auto">
            <table className="w-full min-w-[640px] text-[13px]" data-jd-leads>
              <thead><tr className="text-left text-[12px] text-muted"><th className="py-1.5 pr-3 font-semibold">When</th><th className="py-1.5 pr-3 font-semibold">Name</th>
                <th className="py-1.5 pr-3 font-semibold">Mobile</th><th className="py-1.5 pr-3 font-semibold">Looked for</th><th className="py-1.5 font-semibold">In the CRM</th></tr></thead>
              <tbody>
                {a.leads.map((l, i) => (
                  <tr key={`${l.at}-${i}`} className="border-t border-line-soft">
                    <td className="whitespace-nowrap py-2 pr-3 tabular-nums">{fmtDateTime(l.at)}</td>
                    <td className="py-2 pr-3">{l.member_id ? <Link to={`/clients/${l.member_id}`}>{l.name ?? 'Justdial lead'}</Link> : (l.name ?? '—')}</td>
                    <td className="whitespace-nowrap py-2 pr-3 tabular-nums">{l.phone ?? '—'}</td>
                    <td className="py-2 pr-3">
                      {[l.category, l.area].filter(Boolean).join(' · ') || '—'}
                      {l.requirement && <span className="block text-[12px] text-muted" data-jd-wrote>“{l.requirement}”</span>}
                    </td>
                    <td className="py-2"><span className={`chip ${RESULT[l.result][1]}`}>{RESULT[l.result][0]}</span></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </>
  )
}
