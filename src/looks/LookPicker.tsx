import { useState, type ReactNode } from 'react'
import { Sheet } from '../components/ui'
import { LOOKS, setLook, type LookId } from './look'

/** "Look": change how the whole staff app looks, on this phone or computer only. */
export function LookPicker({ look, className = 'btn btn-sm', children = 'Look' }: { look: LookId; className?: string; children?: ReactNode }) {
  const [open, setOpen] = useState(false)
  return (
    <>
      <button type="button" className={className} onClick={() => setOpen(true)} data-look-button>{children}</button>
      <Sheet open={open} onClose={() => setOpen(false)} title="How the app looks">
        <div className="flex flex-col gap-3">
          {LOOKS.map((l) => (
            <button key={l.id} type="button" aria-pressed={l.id === look} data-look-pick={l.id} onClick={() => { setLook(l.id); setOpen(false) }}
              className={`flex min-h-[76px] items-center gap-4 rounded-2xl border bg-surface-2 p-3 text-left text-ink ${l.id === look ? 'border-gold' : 'border-line'}`}>
              <span aria-hidden className="h-14 w-14 flex-none rounded-xl" style={{ background: l.swatch }} />
              <span className="min-w-0 flex-1"><span className="block text-[16px] font-bold">{l.name}{l.id === look ? ' (on now)' : ''}</span><span className="block text-[13px] text-muted">{l.about}</span></span>
            </button>
          ))}
          <p className="m-0 text-[13px] text-muted">This changes every page, only for you, on this phone or computer.</p>
        </div>
      </Sheet>
    </>
  )
}
