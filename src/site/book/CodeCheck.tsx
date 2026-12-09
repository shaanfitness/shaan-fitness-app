import { useEffect, useRef, useState } from 'react'
import { otpSend, otpVerify } from '../../db/access'
import { Ic } from '../art'
import { fill } from '../content'
import type { BookCopy } from './copy'

// A code to confirm the mobile number (WhatsApp) or the email, under its field in the booking form. "Send code" → the
// 6-digit code → "Confirm" → confirmed (the proof goes with the booking). Changing the number starts again.

export interface Proof { token: string; for: string }

/** The gym's WhatsApp (or mailbox) can't send right now: an answer of "down", or the older database's error. */
const isDown = (e: string) => /couldn.t be sent on (WhatsApp|email): /i.test(e)

export function CodeCheck({ b, channel, value, valid, proof, onProof, optional, onDown }: {
  b: BookCopy
  channel: 'whatsapp' | 'email'
  /** The number or email as typed. */
  value: string
  /** The normalised number or email, when it is complete. */
  valid: string | null
  proof: Proof | null
  onProof: (p: Proof | null) => void
  optional?: boolean
  /** Called when codes can't go out at all (the gym's side), instead of showing an error here. */
  onDown?: () => void
}) {
  const o = b.pay.otp
  const [sent, setSent] = useState<{ token: string; to: string; for: string } | null>(null)
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState<'send' | 'verify' | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [wait, setWait] = useState(0)
  const input = useRef<HTMLInputElement>(null)
  const id = `sf-otp-${channel}`

  // A different number or email: start again.
  useEffect(() => {
    if (proof && proof.for !== valid) onProof(null)
    if (sent && sent.for !== valid) { setSent(null); setCode(''); setError(null) }
  }, [valid]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    if (wait <= 0) return
    const t = window.setTimeout(() => setWait((s) => s - 1), 1000)
    return () => window.clearTimeout(t)
  }, [wait])

  if (!valid && !sent) return null
  if (proof && proof.for === valid) {
    return <p className="sf-otp-ok" role="status">{Ic.check(16)}{channel === 'whatsapp' ? o.verified : o.emailVerified}</p>
  }
  const send = async () => {
    if (!valid || busy) return
    setBusy('send'); setError(null)
    try {
      const r = await otpSend(channel, valid)
      if (!r.sent || !r.token) { if (r.reason?.endsWith('_down') && onDown) onDown(); else setError(o.unavailable); return }
      setSent({ token: r.token, to: r.to ?? value, for: valid }); setCode(''); setWait(30)
      window.setTimeout(() => input.current?.focus(), 50)
    } catch (e) {
      const m = (e as Error).message
      if (isDown(m) && onDown) onDown(); else setError(isDown(m) ? o.unavailable : m)
    } finally { setBusy(null) }
  }
  const verify = async () => {
    if (!sent || busy) return
    if (!/^\d{6}$/.test(code.trim())) { setError(o.sixDigits); input.current?.focus(); return }
    setBusy('verify'); setError(null)
    try {
      const r = await otpVerify(sent.token, code.trim())
      if (r.verified) onProof({ token: r.token, for: sent.for })
    } catch (e) { setError((e as Error).message); input.current?.focus() } finally { setBusy(null) }
  }

  return (
    <div className="sf-otp" data-otp={channel}>
      {!sent ? (
        <button type="button" className={`sf-otp-send ${optional ? 'is-optional' : ''}`} onClick={() => { void send() }} disabled={!!busy}>
          {channel === 'whatsapp' ? Ic.whatsapp(16) : Ic.check(16)}{busy === 'send' ? o.sending : channel === 'whatsapp' ? o.send : o.sendEmail}
        </button>
      ) : (
        <>
          <label htmlFor={id} className="sf-otp-l">{fill(o.sent, { to: sent.to })}</label>
          <div className="sf-otp-row">
            <input ref={input} id={id} type="text" inputMode="numeric" autoComplete="one-time-code" maxLength={6} placeholder="••••••"
              value={code} onChange={(e) => { setCode(e.target.value.replace(/\D/g, '').slice(0, 6)); if (error) setError(null) }}
              onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); void verify() } }}
              aria-invalid={error ? 'true' : undefined} aria-describedby={error ? `${id}-err` : undefined} />
            <button type="button" className="sf-btn" onClick={() => { void verify() }} disabled={!!busy}>{busy === 'verify' ? o.verifying : o.verify}</button>
          </div>
          <button type="button" className="sf-otp-again" onClick={() => { void send() }} disabled={wait > 0 || !!busy}>
            {wait > 0 ? fill(o.resendIn, { s: wait }) : o.resend}
          </button>
        </>
      )}
      {error && <p id={`${id}-err`} className="sf-field-err" role="alert">{error}</p>}
    </div>
  )
}
