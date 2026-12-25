import { useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useAuth } from '../auth'
import { haptic } from '../lib/haptics'
import {
  currentSubscription, disablePush, enablePush, pushAskedRecently, pushAskLater, pushConfig, pushPrefsSave, pushState, pushTest,
  type PushKind, type PushState,
} from '../lib/push'
import { Notice } from './controls'

// Phone notifications (part 86): the card that asks once (home, dashboard, coach home), and the full setting in
// Settings › Notifications on this phone.

const KINDS: Record<string, PushKind[]> = {
  member: ['app', 'chat'], owner: ['door', 'alert', 'coach', 'chat'], front_desk: ['door', 'alert', 'chat'], coach: ['coach', 'chat'], doctor: ['chat'],
}

function useHere() {
  const [subscribed, setSubscribed] = useState<boolean | null>(null)
  useEffect(() => { void currentSubscription().then((s) => setSubscribed(!!s)).catch(() => setSubscribed(false)) }, [])
  return { state: subscribed === null ? null : pushState(subscribed), setSubscribed }
}

/** The ask, once: shown only where notifications could be turned on and haven't been. */
export function PushPrompt({ className = '' }: { className?: string }) {
  const { t } = useTranslation()
  const { state, setSubscribed } = useHere()
  const [hidden, setHidden] = useState(pushAskedRecently)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  if (hidden || state !== 'off') return null
  const on = async () => {
    setBusy(true); setErr(null)
    try {
      const s = await enablePush()
      if (s === 'on') { haptic('success'); setSubscribed(true); setHidden(true); pushAskLater() } else if (s === 'denied') { setErr(t('push.denied')) }
    } catch (e) { setErr((e as Error).message) } finally { setBusy(false) }
  }
  return (
    <div className={className}>
      <section className="card flex flex-col gap-3 p-4" data-push-prompt aria-label={t('push.title')}>
        <div className="flex items-start gap-3">
          <span aria-hidden="true" className="grid h-10 w-10 flex-none place-items-center rounded-full bg-gold/15 text-gold">
            <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"><path d="M6 16V11a6 6 0 1 1 12 0v5l1.5 2h-15z" /><path d="M10 20a2 2 0 0 0 4 0" /></svg>
          </span>
          <div className="flex flex-col gap-0.5">
            <h2 className="m-0 text-[15px] font-bold">{t('push.askTitle')}</h2>
            <p className="m-0 text-[13px] text-muted">{t('push.askBody')}</p>
          </div>
        </div>
        {err && <Notice tone="error">{err}</Notice>}
        <div className="flex gap-2">
          <button type="button" className="btn-gold btn-sm" disabled={busy} onClick={on} data-push-on>{t('push.turnOn')}</button>
          <button type="button" className="btn btn-sm" onClick={() => { pushAskLater(); setHidden(true) }}>{t('push.notNow')}</button>
        </div>
      </section>
    </div>
  )
}

/** Settings › Notifications on this phone. */
export function PushSettings({ role }: { role: string }) {
  const { t } = useTranslation()
  const { user } = useAuth()
  const qc = useQueryClient()
  const { state, setSubscribed } = useHere()
  const cfg = useQuery({ queryKey: ['push-config', user?.userId], queryFn: pushConfig, enabled: !!user && state === 'on', retry: false })
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState<{ tone: 'success' | 'error' | 'info'; text: string } | null>(null)
  const kinds = KINDS[role] ?? ['chat']
  const [mine, setMine] = useState<Set<PushKind> | null>(null)   // what was just chosen here, before the database answers
  const off = mine ?? new Set(cfg.data?.off ?? [])
  const run = async (f: () => Promise<void>) => {
    setBusy(true); setMsg(null)
    try { await f() } catch (e) { setMsg({ tone: 'error', text: (e as Error).message }) } finally { setBusy(false); void qc.invalidateQueries({ queryKey: ['push-config'] }) }
  }
  const toggle = (on: boolean) => run(async () => {
    if (on) {
      const s: PushState = await enablePush()
      if (s === 'on') { haptic('success'); setSubscribed(true); setMsg({ tone: 'success', text: t('push.onNow') }) }
      else if (s === 'denied') setMsg({ tone: 'error', text: t('push.denied') })
    } else { await disablePush(); setSubscribed(false) }
  })
  const setKind = (k: PushKind, on: boolean) => run(async () => {
    const next = new Set(off)
    if (on) next.delete(k); else next.add(k)
    setMine(next)
    await pushPrefsSave([...next])
  })
  const test = () => run(async () => {
    const r = await pushTest()
    setMsg(r.sent > 0 ? { tone: 'success', text: t('push.testSent') } : { tone: 'error', text: t('push.testFailed', { why: r.result ?? '' }) })
  })
  if (state === null) return null
  return (
    <div className="flex max-w-[560px] flex-col gap-3" data-push-settings={state}>
      {state === 'unsupported' && <p className="m-0 text-[14px] text-muted">{t('push.unsupported')}</p>}
      {state === 'ios-install' && <Notice>{t('push.iosInstall')}</Notice>}
      {state === 'denied' && <Notice tone="warn">{t('push.blocked')}</Notice>}
      {(state === 'on' || state === 'off') && (
        <label className="flex items-center justify-between gap-4 rounded-2xl border border-line p-4">
          <span className="flex flex-col gap-0.5">
            <span className="text-[15px] font-semibold">{t('push.label')}</span>
            <span className="text-[13px] text-muted">{state === 'on' ? t('push.onHere') : t('push.offHere')}</span>
          </span>
          <input type="checkbox" role="switch" className="h-6 w-6 flex-none accent-[var(--color-gold)]" checked={state === 'on'} disabled={busy}
            onChange={(e) => toggle(e.target.checked)} data-push-switch />
        </label>
      )}
      {state === 'on' && (
        <>
          <fieldset className="m-0 flex flex-col gap-0 overflow-hidden rounded-2xl border border-line p-0">
            <legend className="sr-only">{t('push.which')}</legend>
            {kinds.map((k) => (
              <label key={k} className="flex items-center justify-between gap-4 border-b border-line px-4 py-3 last:border-b-0">
                <span className="flex flex-col"><span className="text-[14px] font-semibold">{t(`push.kind.${k}`)}</span><span className="text-[12px] text-muted">{t(`push.kindNote.${k}`)}</span></span>
                <input type="checkbox" role="switch" className="h-5 w-5 flex-none accent-[var(--color-gold)]" checked={!off.has(k)} disabled={busy || cfg.isLoading}
                  onChange={(e) => setKind(k, e.target.checked)} data-push-kind={k} />
              </label>
            ))}
          </fieldset>
          <button type="button" className="btn btn-sm self-start" disabled={busy} onClick={test} data-push-test>{t('push.test')}</button>
        </>
      )}
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  )
}
