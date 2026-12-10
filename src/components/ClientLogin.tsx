import { olderDb } from '../lib/supabase'
import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { clientLogin, clientLoginLink, sendClientLoginLink } from '../db/booking'
import { clientSetPassword } from '../db/access'
import { fmtDateTime } from '../lib/dates'
import { waLink } from '../lib/format'
import { useToast } from './toast'
import { Notice, TextInput } from './controls'
import { Icon } from './ui'

// Client profile (front desk): the client's app login. Clients sign in with their mobile number; a login is made when
// they pay online, or here. "Password link" gives a link that works once, for 3 days: the client opens it, chooses a
// password and the app opens. Use it for clients who joined at the desk or came from YDL, and for forgotten passwords.
// Or "Set password": the desk chooses one and tells the client; the client gets a WhatsApp saying where to sign in.

const pretty = (m: string | null) => (m && m.length === 10 ? `${m.slice(0, 5)} ${m.slice(5)}` : m ?? '')

export function ClientLoginCard({ memberId, name }: { memberId: string; name: string }) {
  const qc = useQueryClient()
  const toast = useToast()
  const q = useQuery({ queryKey: ['client-login', memberId], queryFn: () => clientLogin(memberId) })
  const [link, setLink] = useState<{ url: string; mobile: string; first: string; token: string } | null>(null)
  const [pw, setPw] = useState<string | null>(null)
  const setPassword = useMutation({
    mutationFn: () => clientSetPassword(memberId, pw ?? ''),
    onSuccess: () => { setPw(null); toast('App password set. Tell the client; they sign in with their mobile number.'); void qc.invalidateQueries({ queryKey: ['client-login', memberId] }) },
  })
  const make = useMutation({
    mutationFn: () => clientLoginLink(memberId),
    onSuccess: (r) => {
      setLink({ url: `${window.location.origin}/set-password/${r.token}`, mobile: r.mobile, first: r.name, token: r.token })
      void qc.invalidateQueries({ queryKey: ['client-login', memberId] })
    },
  })
  const l = q.data
  const status = !l ? '' : l.state === 'none' ? 'No app login yet.'
    : l.by === 'email' ? 'Signs in with their own email. For a forgotten password they use "Forgot password" on the sign-in page.'
    : l.state === 'new' ? `Login: mobile ${pretty(l.mobile)}. Waiting for ${name.split(' ')[0]} to choose a password.`
    : `Signs in with mobile ${pretty(l.mobile)}${l.password_set_at ? `. Password chosen ${fmtDateTime(l.password_set_at)}` : ''}.`
  const message = link ? `Hi ${link.first}, here is your Shaan Fitness app link. Open it, choose your password, and sign in with your mobile number. It works once, for 3 days: ${link.url}` : ''
  // Through the gym's connected WhatsApp. Without one (or when the gym's WhatsApp can't send it, or the database is
  // older than this screen), WhatsApp on this device opens with the message ready, with a button in case it was blocked.
  const [here, setHere] = useState<string | null>(null)
  const openHere = (why: string) => { setHere(why); window.open(waLink(link!.mobile, message), '_blank', 'noopener') }
  const send = useMutation({
    mutationFn: () => sendClientLoginLink(memberId, link!.token),
    onMutate: () => setHere(null),
    onSuccess: (r) => {
      if (r.connected) toast(r.queued ? 'Sent on the gym’s WhatsApp' : 'Already sent on the gym’s WhatsApp')
      else openHere('The gym’s WhatsApp isn’t connected (WhatsApp › QR Manager), so WhatsApp on this device opened with the message ready.')
    },
    onError: (e: Error) => openHere(olderDb(e.message)
      ? 'The gym’s WhatsApp can’t send this yet (the database update isn’t in), so WhatsApp on this device opened with the message ready.'
      : `The gym’s WhatsApp couldn’t send it (${e.message}), so WhatsApp on this device opened with the message ready.`),
  })
  const copy = () => { if (link) { void navigator.clipboard?.writeText(link.url); toast('Password link copied') } }

  return (
    <div className="card flex flex-col gap-3 p-5" aria-labelledby="client-login-h">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 id="client-login-h" className="eyebrow">App login</h2>
        {l && l.by === 'mobile' && l.can_link && (
          <div className="flex flex-wrap gap-2">
            <button type="button" className="btn btn-sm" onClick={() => setPw(pw == null ? '' : null)} aria-expanded={pw != null}>
              <Icon name="edit" size={14} />Set password
            </button>
            <button type="button" className="btn btn-sm" onClick={() => make.mutate()} disabled={make.isPending}>
              <Icon name="lock" size={14} />{make.isPending ? 'Making link…' : l.state === 'ready' ? 'New password link' : 'Password link'}
            </button>
          </div>
        )}
      </div>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p> : <p className="m-0 text-[13px] leading-relaxed text-ink-soft" data-login-status>{status}</p>}
      {l && l.by === 'mobile' && !l.can_link && <p className="m-0 text-[13px] text-muted">Add a 10-digit mobile number to make an app login.</p>}
      {pw != null && (
        <form className="flex flex-wrap items-end gap-2 rounded-xl border border-line bg-surface-2 p-3" onSubmit={(e) => { e.preventDefault(); if (pw.length >= 8) setPassword.mutate() }}>
          <label className="flex min-w-[220px] flex-1 flex-col gap-1 text-[13px] font-semibold" htmlFor="cl-pw">
            New password for {name.split(' ')[0]}
            <TextInput id="cl-pw" value={pw} onChange={setPw} autoComplete="off" plain />
          </label>
          <button type="submit" className="btn-gold min-h-10 px-4" disabled={pw.length < 8 || setPassword.isPending}>{setPassword.isPending ? 'Saving…' : 'Save password'}</button>
          <p className="m-0 w-full text-[12px] text-muted">At least 8 characters. Tell the client in person; their WhatsApp only says where to sign in.</p>
        </form>
      )}
      {setPassword.error && <Notice tone="error">{(setPassword.error as Error).message}</Notice>}
      {make.error && <Notice tone="error">{(make.error as Error).message}</Notice>}
      {link && (
        <div className="flex flex-col gap-2 rounded-xl border border-line bg-surface-2 p-3">
          <code className="text-[12px] break-all" data-login-link>{link.url}</code>
          <p className="m-0 text-[12px] text-muted">Works once, for 3 days. Send it to the client; it opens their app with the password they choose.</p>
          <div className="flex flex-wrap gap-2">
            <button type="button" className="btn btn-sm" onClick={() => send.mutate()} disabled={send.isPending} data-send-link><Icon name="whatsapp" size={14} />{send.isPending ? 'Sending…' : 'Send on WhatsApp'}</button>
            <button type="button" className="btn btn-sm" onClick={copy}><Icon name="copy" size={14} />Copy link</button>
          </div>
          {here && (
            <div className="flex flex-col gap-2" data-send-here>
              <p className="m-0 text-[12px] text-muted">{here}</p>
              <a className="btn btn-sm self-start" href={waLink(link.mobile, message)} target="_blank" rel="noopener noreferrer"><Icon name="whatsapp" size={14} />Open WhatsApp on this device</a>
            </div>
          )}
        </div>
      )}
    </div>
  )
}
