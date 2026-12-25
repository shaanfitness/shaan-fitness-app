import { useState } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import { useMe } from '../auth'
import { useStudio } from '../db/studio'
import { savePrivacy, type PrivacySettings } from '../db/privacy'
import { fmtDateTime } from '../lib/dates'
import { Field, Notice, TextArea } from './controls'
import { Sheet } from './ui'
import { useToast } from './toast'

// Owner only: whether the front desk reads clients' medical answers and medical documents (part 87). Off unless the
// owner turns it on with the business or legal reason, which is kept with the date.
export function PrivacyCard() {
  const me = useMe()
  const { data: studio } = useStudio()
  const [open, setOpen] = useState(false)
  if (me.role !== 'owner' || !studio) return null
  const p = ((studio.settings as unknown as Record<string, unknown>).privacy ?? {}) as PrivacySettings
  return (
    <section className="card flex flex-col gap-2 p-4">
      <h2 className="eyebrow">Privacy · Medical details</h2>
      <p className="m-0 text-[13px]">
        {p.desk_medical
          ? <>The front desk <strong>can</strong> read clients’ medical answers and medical documents. Reason: {p.reason}</>
          : <>Clients’ medical answers and medical documents are read only by you, the client’s coach and doctor, and the client. The front desk can record answers the first time.</>}
      </p>
      {p.decided_at && <p className="m-0 text-[12px] text-muted">Decided {fmtDateTime(p.decided_at)}</p>}
      <button type="button" className="btn btn-sm self-start" onClick={() => setOpen(true)}>Change</button>
      <PrivacySheet open={open} onClose={() => setOpen(false)} studioId={studio.id} current={!!p.desk_medical} />
    </section>
  )
}

function PrivacySheet({ open, onClose, studioId, current }: { open: boolean; onClose: () => void; studioId: string; current: boolean }) {
  const toast = useToast()
  const qc = useQueryClient()
  const [step, setStep] = useState<'ask' | 'reason'>('ask')
  const [reason, setReason] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const close = () => { setStep('ask'); setReason(''); setError(null); onClose() }
  const save = async (on: boolean) => {
    setError(null); setBusy(true)
    try {
      await savePrivacy(studioId, on, on ? reason : null)
      await qc.invalidateQueries({ queryKey: ['studio'] })
      toast(on ? 'The front desk can now read medical details' : 'Medical details are hidden from the front desk')
      close()
    } catch (e) { setError((e as Error).message) } finally { setBusy(false) }
  }
  return (
    <Sheet open={open} onClose={close} title="Medical details">
      {step === 'ask' ? (
        <div className="flex flex-col gap-3">
          <p className="m-0 text-[14px]">Should the front desk read clients’ medical answers and medical documents?</p>
          <button type="button" className={`btn ${!current ? 'btn-gold' : ''}`} disabled={busy} onClick={() => save(false)}>No, keep them with me and the coaches</button>
          <button type="button" className={`btn ${current ? 'btn-gold' : ''}`} onClick={() => setStep('reason')}>Yes, the desk needs them</button>
          {error && <Notice tone="error">{error}</Notice>}
        </div>
      ) : (
        <form className="flex flex-col gap-3" onSubmit={(e) => { e.preventDefault(); save(true) }}>
          <Field label="Why does the front desk need them? (a business or legal reason, kept on record)" id="privacy-reason">
            <TextArea id="privacy-reason" value={reason} onChange={setReason} rows={4} />
          </Field>
          {error && <Notice tone="error">{error}</Notice>}
          <div className="flex gap-2">
            <button type="button" className="btn flex-1" onClick={() => setStep('ask')}>Back</button>
            <button type="submit" className="btn-gold flex-1" disabled={busy || reason.trim().length < 15}>Save</button>
          </div>
        </form>
      )}
    </Sheet>
  )
}
