import { useEffect, useRef, useState } from 'react'
import { Ic } from '../art'
import { fill } from '../content'
import type { BookCopy } from './copy'

// After paying: "Create your password". The client's app login (their mobile number) was made when they paid; here
// they choose its password, are signed in, and the app opens on their purchases. A glass pop-up like the booking one.

export function AccountPopup({ open, b, mobile, onClose, onCreate }: {
  open: boolean
  b: BookCopy
  mobile: string
  onClose: () => void
  /** Saves the password and signs in; throws with a message to show. */
  onCreate: (password: string) => Promise<void>
}) {
  const ref = useRef<HTMLDialogElement>(null)
  const input = useRef<HTMLInputElement>(null)
  const [pw, setPw] = useState('')
  const [show, setShow] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const a = b.receipt.account

  useEffect(() => {
    const d = ref.current
    if (!d) return
    if (open && !d.open) { d.showModal(); window.setTimeout(() => input.current?.focus(), 60) }
    if (!open && d.open) d.close()
  }, [open])

  const submit = async () => {
    if (busy) return
    if (pw.length < 8) { setError(a.tooShort); input.current?.focus(); return }
    setBusy(true); setError(null)
    try {
      await onCreate(pw)
    } catch (e) {
      setError((e as Error).message)
      setBusy(false)
    }
  }

  return (
    <dialog ref={ref} className="sf-pw" aria-labelledby="sf-pw-title" aria-describedby="sf-pw-sub"
      onCancel={(e) => { e.preventDefault(); if (!busy) onClose() }}>
      <div className="sf-bk-glass">
        <span className="sf-bk-glow" aria-hidden="true" />
        <form className="sf-pw-body" noValidate onSubmit={(e) => { e.preventDefault(); void submit() }}>
          <span className="sf-pw-icon" aria-hidden="true">{Ic.lock(22)}</span>
          <h2 id="sf-pw-title" className="sf-pw-h">{a.title}</h2>
          <p id="sf-pw-sub" className="sf-pw-sub"><b>{a.ready}</b> {fill(a.sub, { mobile })}</p>
          <p className="sf-pw-what">{a.what}</p>
          <div className="sf-gfield">
            <label htmlFor="sf-pw-input">{a.password}</label>
            <div className="sf-pw-field">
              <input ref={input} id="sf-pw-input" type={show ? 'text' : 'password'} autoComplete="new-password" minLength={8} maxLength={72}
                value={pw} onChange={(e) => { setPw(e.target.value); if (error) setError(null) }}
                aria-invalid={error ? 'true' : undefined} aria-describedby="sf-pw-hint" />
              <button type="button" className="sf-pw-eye" aria-label={show ? a.hide : a.show} aria-pressed={show} onClick={() => setShow((v) => !v)}>
                {show ? Ic.eyeOff(20) : Ic.eye(20)}
              </button>
            </div>
            <p id="sf-pw-hint" className="sf-gfield-hint">{a.hint}</p>
          </div>
          {error && <p className="sf-form-err" role="alert">{error}</p>}
          <button type="submit" className="sf-btn sf-btn-red" disabled={busy} aria-busy={busy}>{busy ? a.creating : a.create}</button>
          <button type="button" className="sf-pw-later" onClick={onClose} disabled={busy}>{a.later}</button>
        </form>
      </div>
    </dialog>
  )
}
