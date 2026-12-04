import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { clientLogin, clientLoginLink } from '../db/booking'
import { fmtDateTime } from '../lib/dates'
import { waLink } from '../lib/format'
import { useToast } from './toast'
import { Notice } from './controls'
import { Icon } from './ui'

// Client profile (front desk): the client's app login. Clients sign in with their mobile number; a login is made when
// they pay online, or here. "Password link" gives a link that works once, for 3 days: the client opens it, chooses a
// password and the app opens. Use it for clients who joined at the desk or came from YDL, and for forgotten passwords.

const pretty = (m: string | null) => (m && m.length === 10 ? `${m.slice(0, 5)} ${m.slice(5)}` : m ?? '')

export function ClientLoginCard({ memberId, name }: { memberId: string; name: string }) {
  const qc = useQueryClient()
  const toast = useToast()
  const q = useQuery({ queryKey: ['client-login', memberId], queryFn: () => clientLogin(memberId) })
  const [link, setLink] = useState<{ url: string; mobile: string; first: string } | null>(null)
  const make = useMutation({
    mutationFn: () => clientLoginLink(memberId),
    onSuccess: (r) => {
      setLink({ url: `${window.location.origin}/set-password/${r.token}`, mobile: r.mobile, first: r.name })
      void qc.invalidateQueries({ queryKey: ['client-login', memberId] })
    },
  })
  const l = q.data
  const status = !l ? '' : l.state === 'none' ? 'No app login yet.'
    : l.by === 'email' ? 'Signs in with their own email. For a forgotten password they use "Forgot password" on the sign-in page.'
    : l.state === 'new' ? `Login: mobile ${pretty(l.mobile)}. Waiting for ${name.split(' ')[0]} to choose a password.`
    : `Signs in with mobile ${pretty(l.mobile)}${l.password_set_at ? `. Password chosen ${fmtDateTime(l.password_set_at)}` : ''}.`
  const message = link ? `Hi ${link.first}, here is your Shaan Fitness app link. Open it, choose your password, and sign in with your mobile number. It works once, for 3 days: ${link.url}` : ''
  const copy = () => { if (link) { void navigator.clipboard?.writeText(link.url); toast('Password link copied') } }

  return (
    <div className="card flex flex-col gap-3 p-5" aria-labelledby="client-login-h">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 id="client-login-h" className="eyebrow">App login</h2>
        {l && l.by === 'mobile' && l.can_link && (
          <button type="button" className="btn btn-sm" onClick={() => make.mutate()} disabled={make.isPending}>
            <Icon name="lock" size={14} />{make.isPending ? 'Making link…' : l.state === 'ready' ? 'New password link' : 'Password link'}
          </button>
        )}
      </div>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p> : <p className="m-0 text-[13px] leading-relaxed text-ink-soft" data-login-status>{status}</p>}
      {l && l.by === 'mobile' && !l.can_link && <p className="m-0 text-[13px] text-muted">Add a 10-digit mobile number to make an app login.</p>}
      {make.error && <Notice tone="error">{(make.error as Error).message}</Notice>}
      {link && (
        <div className="flex flex-col gap-2 rounded-xl border border-line bg-surface-2 p-3">
          <code className="text-[12px] break-all" data-login-link>{link.url}</code>
          <p className="m-0 text-[12px] text-muted">Works once, for 3 days. Send it to the client; it opens their app with the password they choose.</p>
          <div className="flex flex-wrap gap-2">
            <a className="btn btn-sm no-underline" href={waLink(link.mobile, message)} target="_blank" rel="noreferrer"><Icon name="whatsapp" size={14} />Send on WhatsApp</a>
            <button type="button" className="btn btn-sm" onClick={copy}><Icon name="copy" size={14} />Copy link</button>
          </div>
        </div>
      )}
    </div>
  )
}
