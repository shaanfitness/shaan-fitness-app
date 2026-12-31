import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { metaAdmin, metaTest, saveMetaSettings, saveMetaToken, type MetaAdmin } from '../db/meta'
import { META_PIXEL_ID } from '../site/pixel'
import { fmtDateTime } from '../lib/dates'
import { Checkbox, Field, Notice, TextInput } from './controls'
import { useToast } from './toast'

// Dashboard › Online booking › Meta ads (owner): the pixel that every website page carries, and the Conversions API,
// which sends checkouts, purchases, requests and enquiries from the database to Meta.

const NAMES: Record<string, string> = { InitiateCheckout: 'Checkout started', Purchase: 'Purchase', Schedule: 'Start time requested', Lead: 'Lead', PageView: 'Page view' }
const STATUS: Record<string, string> = { queued: 'Waiting to send', sent: 'Received by Meta', failed: 'Not taken', skipped: 'Too old to send' }

export function MetaAds({ studioId }: { studioId: string }) {
  const q = useQuery({ queryKey: ['meta-admin', studioId], queryFn: () => metaAdmin(studioId), retry: false })
  return (
    <section className="card flex flex-col gap-4 p-5" aria-labelledby="meta-h">
      <h2 id="meta-h" className="eyebrow">Meta ads: Pixel and Conversions API</h2>
      <p className="m-0 text-[13px] leading-relaxed text-ink-soft">
        The Meta Pixel (dataset <code>{META_PIXEL_ID}</code>) is on every website page: page views, "ViewContent" when someone opens a program's
        start times, <b>lead</b> when someone leaves their name and WhatsApp number at the start of the coaching questions, <b>checkout started</b>
        when Razorpay opens and <b>purchase</b> once the payment is confirmed. The Conversions API sends what
        really happens from the database, so payments count even when a browser blocks the pixel: <b>checkout started</b> (a seat held while
        paying), <b>purchase</b> (paid: the amount paid, in rupees, the plan and the receipt number), <b>start time requested</b>,{' '}
        <b>lead</b> (the name and number at the start, and the website's enquiry forms). A lead, checkout or purchase sent both ways carries the
        same event ID, so Meta counts it once. Emails, mobile numbers and names
        go scrambled (SHA-256), never in plain text.
      </p>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p>
        : q.isError ? <Notice tone="error">{(q.error as Error).message}. If this is new, paste supabase/update.sql into Supabase first.</Notice>
        : q.data && <MetaForm key={q.dataUpdatedAt} m={q.data} studioId={studioId} />}
    </section>
  )
}

function MetaForm({ m, studioId }: { m: MetaAdmin; studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const [dataset, setDataset] = useState(m.settings.dataset_id ?? META_PIXEL_ID)
  const [capi, setCapi] = useState(m.settings.capi)
  const [code, setCode] = useState(m.settings.test_code ?? '')
  const [token, setToken] = useState('')
  const save = useMutation({
    mutationFn: async () => {
      if (token.trim()) await saveMetaToken(studioId, token.trim())
      await saveMetaSettings(studioId, { dataset_id: dataset.trim() || null, capi, test_code: code.trim() || null })
    },
    onSuccess: () => { setToken(''); toast('Meta ads saved'); void qc.invalidateQueries({ queryKey: ['meta-admin'] }) },
  })
  const test = useMutation({ mutationFn: () => metaTest(studioId), onSettled: () => { void qc.invalidateQueries({ queryKey: ['meta-admin'] }) } })
  // Nothing reaches Meta without the token: say so first, loudly (a silent gap cost Day Club its purchase data from 21 Nov).
  const gap = !m.token_saved_at || !m.settings.capi
  return (
    <>
      {gap && (
        <Notice tone="error">
          <span data-meta-gap>
            <b>Checkouts and purchases are not reaching Meta.</b>{' '}
            {!m.token_saved_at ? 'No Conversions API access token is saved. ' : 'Sending is switched off below. '}
            {m.counts.queued ? `${m.counts.queued} events are waiting; ` : ''}Meta takes events up to 7 days old, so older ones are lost.{' '}
            {!m.token_saved_at && 'Events Manager › your dataset › Settings › Conversions API › Generate access token, then paste it below (never in a chat) and Save.'}
          </span>
        </Notice>
      )}
      <div className="grid gap-4 md:grid-cols-3">
        <Field label="Dataset ID" id="meta-ds" hint="Events Manager › Data sources › your dataset"><TextInput id="meta-ds" inputMode="numeric" value={dataset} onChange={setDataset} autoComplete="off" /></Field>
        <Field label="Conversions API access token" id="meta-token"
          hint={m.token_saved_at ? `Saved ${fmtDateTime(m.token_saved_at)}. Paste a new one to replace it.` : 'Not saved. Events Manager › your dataset › Settings › Conversions API › Generate access token. Paste it here only, never in a chat.'}>
          <TextInput id="meta-token" type="password" value={token} onChange={setToken} autoComplete="new-password" placeholder="EAA…" />
        </Field>
        <Field label="Test event code (optional)" id="meta-test" hint="Events Manager › Test events. While set, events show there and don't count for ads, and the test button also sends a test lead, checkout and purchase: clear it when done.">
          <TextInput id="meta-test" value={code} onChange={setCode} autoComplete="off" placeholder="TEST12345" />
        </Field>
      </div>
      <Checkbox checked={capi} onChange={setCapi} label="Send checkouts, purchases, requests and enquiries to Meta (Conversions API)" />
      <div className="flex flex-wrap items-center gap-3">
        <button type="button" className="btn-gold" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save Meta ads'}</button>
        <button type="button" className="btn" disabled={test.isPending || !m.token_saved_at} onClick={() => test.mutate()}>{test.isPending ? 'Sending…' : 'Send a test event'}</button>
        <span className="text-[13px] text-muted">Last 30 days: {m.counts.sent} received, {m.counts.failed} not taken{m.counts.queued ? `, ${m.counts.queued} waiting` : ''}</span>
      </div>
      {save.isError && <Notice tone="error">Not saved: {(save.error as Error).message}</Notice>}
      {(test.data || test.error) && (
        <p role="status" className={`m-0 text-[13px] ${test.data?.ok ? 'text-[var(--ok,#16a34a)]' : 'text-[var(--danger,#dc2626)]'}`}>
          {test.data?.ok ? `Meta received the test ${test.data.events?.includes('Purchase') ? (test.data.events.includes('Lead') ? 'page view, lead, checkout and purchase' : 'page view, checkout and purchase') : 'event'}${test.data.test_code ? ` (see Events Manager › Test events, code ${test.data.test_code})` : ''}.`
            : `Not received: ${test.data?.error ?? (test.error as Error).message}`}
        </p>
      )}
      {m.recent.length > 0 && (
        <div className="overflow-x-auto">
          <table className="w-full text-[13px]">
            <caption className="sr-only">Events sent to Meta</caption>
            <thead><tr className="text-left text-muted"><th className="py-2 pr-3 font-semibold">Event</th><th className="py-2 pr-3 font-semibold">When</th><th className="py-2 pr-3 font-semibold">What</th><th className="py-2 pr-3 font-semibold">Value</th><th className="py-2 font-semibold">Meta</th></tr></thead>
            <tbody>
              {m.recent.map((e) => (
                <tr key={e.id} className="border-t border-line">
                  <td className="py-2 pr-3 font-semibold text-ink">{NAMES[e.event] ?? e.event}</td>
                  <td className="py-2 pr-3">{fmtDateTime(e.at)}</td>
                  <td className="py-2 pr-3">{e.what ?? '—'}</td>
                  <td className="py-2 pr-3">{e.value != null ? `₹${Number(e.value).toLocaleString('en-IN')}` : '—'}</td>
                  <td className={`py-2 ${e.status === 'failed' ? 'text-[var(--danger,#dc2626)]' : e.status === 'sent' ? 'text-[var(--ok,#16a34a)]' : 'text-muted'}`}>
                    {STATUS[e.status]}{e.status !== 'sent' && e.result ? `: ${e.result}` : ''}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}
