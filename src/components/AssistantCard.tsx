import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { assistantAdmin, assistantSave, assistantStatus, type AssistantAdmin, type AssistantSettings } from '../db/assistant'
import { fmtDateTime } from '../lib/dates'
import { Checkbox, Notice, TextArea } from './controls'
import { useToast } from './toast'

// Dashboard › Online booking › Website assistant (owner): the "Ask Shaan Fitness" chat on the website. Its switch, the
// daily limits, notes the assistant should know, which AI answers, and the latest questions with their answers.

const ENGINE: Record<string, string> = {
  claude: 'Claude (Anthropic): the best answers, English and Telugu',
  'workers-ai': 'Cloudflare Workers AI: free daily allowance; good in English, simpler in Telugu',
  facts: 'No AI connected: answers the common questions (fees, times, location, booking) from the gym’s own facts',
}

export function AssistantCard({ studioId }: { studioId: string }) {
  const q = useQuery({ queryKey: ['assistant-admin', studioId], queryFn: () => assistantAdmin(studioId), retry: false, refetchInterval: 60_000 })
  const st = useQuery({ queryKey: ['assistant-status'], queryFn: assistantStatus, staleTime: 60_000 })
  return (
    <section className="card flex flex-col gap-4 p-5" aria-labelledby="as-h" data-assistant-card>
      <h2 id="as-h" className="eyebrow">Website assistant</h2>
      <p className="m-0 text-[13px] leading-relaxed text-ink-soft">
        “Ask Shaan Fitness” answers visitors’ questions on every page of the website, in English or Telugu, from the gym’s live start times, prices
        and hours. It never gives medical advice, promises results, offers discounts or free trials, and hands anything personal to your WhatsApp.
        Questions and answers are kept for 30 days for you to read below.
      </p>
      <p className="m-0 text-[13px] text-ink-soft" data-assistant-engine>
        <b>Answering with:</b> {st.data ? ENGINE[st.data.engine] ?? st.data.engine : 'the website will say once it is live'}
      </p>
      {st.data?.engine === 'facts' && (
        <details className="rounded-xl border border-line p-3 text-[13px] leading-relaxed text-ink-soft">
          <summary className="cursor-pointer font-semibold text-ink">Connect an AI (in Cloudflare, never in chat)</summary>
          <ol className="m-0 mt-2 flex flex-col gap-1.5 pl-5">
            <li><b>Free:</b> Cloudflare › Workers &amp; Pages › the website’s project › Settings › Bindings › Add › Workers AI. Variable name <code>AI</code>. Save, then Deployments › Retry the latest deployment.</li>
            <li><b>Best answers:</b> create an API key at console.anthropic.com (with billing), then Settings › Variables and Secrets › Add › Secret, name <code>ANTHROPIC_API_KEY</code>, paste the key there. Retry the latest deployment.</li>
          </ol>
        </details>
      )}
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p>
        : q.isError ? <Notice tone="error">{(q.error as Error).message}. If this is new, paste the database update (part 67) into Supabase first.</Notice>
        : q.data && <AssistantForm a={q.data} studioId={studioId} />}
    </section>
  )
}

function AssistantForm({ a, studioId }: { a: AssistantAdmin; studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const [s, setS] = useState<AssistantSettings>(a.settings)
  const save = useMutation({
    mutationFn: () => assistantSave(studioId, s),
    onSuccess: async () => { toast('Website assistant saved'); await qc.invalidateQueries({ queryKey: ['assistant-admin', studioId] }) },
  })
  const num = (k: 'daily' | 'per_person') => (v: string) => setS((x) => ({ ...x, [k]: Math.max(0, Number(v.replace(/\D/g, '')) || 0) }))
  return (
    <>
      <div className="flex flex-wrap gap-x-6 gap-y-1 text-[13px] text-ink-soft">
        <span><b className="text-ink">{a.today}</b> questions today</span>
        <span><b className="text-ink">{a.week}</b> this week, from <b className="text-ink">{a.people_week}</b> people</span>
      </div>
      <Checkbox checked={s.enabled} onChange={(v) => setS((x) => ({ ...x, enabled: v }))} label="Show the assistant on the website" />
      <div className="grid gap-3 sm:grid-cols-2">
        <label className="field"><span className="text-[12px] font-semibold text-muted">Questions a day, for the whole website</span>
          <input className="input" inputMode="numeric" value={String(s.daily)} onChange={(e) => num('daily')(e.target.value)} /></label>
        <label className="field"><span className="text-[12px] font-semibold text-muted">Questions a day, for one person</span>
          <input className="input" inputMode="numeric" value={String(s.per_person)} onChange={(e) => num('per_person')(e.target.value)} /></label>
      </div>
      <div className="field">
        <label htmlFor="as-notes">Notes for the assistant (it reads these; visitors don’t see them)</label>
        <TextArea id="as-notes" rows={4} value={s.notes} onChange={(v) => setS((x) => ({ ...x, notes: v.slice(0, 2000) }))}
          placeholder="For example: Parking is in the PNR Enclave basement. Women-only coaching is available at 10:30 AM." />
        <span className="text-[12px] text-muted">{s.notes.length} / 2000. Don’t put anything private here.</span>
      </div>
      {save.error && <Notice tone="error">{(save.error as Error).message}</Notice>}
      <button type="button" className="btn-gold self-start" onClick={() => save.mutate()} disabled={save.isPending}>{save.isPending ? 'Saving…' : 'Save'}</button>
      <div className="flex flex-col gap-2">
        <h3 className="m-0 text-[14px] font-bold">Latest questions</h3>
        {a.chats.length === 0 ? <p className="m-0 text-[13px] text-muted">No questions yet.</p> : (
          <ul className="m-0 flex list-none flex-col gap-2 p-0" data-assistant-chats>
            {a.chats.map((c, i) => (
              <li key={i} className="rounded-xl border border-line p-3 text-[13px]">
                <div className="flex flex-wrap justify-between gap-2 text-[12px] text-muted">
                  <span>{fmtDateTime(c.at)}{c.page ? ` · ${c.page}` : ''} · visitor {c.session}</span>
                  <span>{c.engine === 'facts' ? 'gym facts' : c.engine === 'limit' ? 'limit reached' : c.engine ?? 'no answer'}</span>
                </div>
                <p className="m-0 mt-1.5 font-semibold text-ink">{c.q}</p>
                {c.a && <p className="m-0 mt-1 leading-relaxed whitespace-pre-wrap text-ink-soft">{c.a}</p>}
              </li>
            ))}
          </ul>
        )}
      </div>
    </>
  )
}
