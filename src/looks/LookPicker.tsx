import { useState, type ReactNode } from 'react'
import { Sheet } from '../components/ui'
import { LOOKS, setLook, type LookId, type LookSlot } from './look'

/** Every style, light and dark apart, each with a small picture of itself. */
export function LookGrid({ look, slot = 'team', onPick }: { look: LookId; slot?: LookSlot; onPick?: () => void }) {
  return (
    <div className="flex flex-col gap-4" data-look-grid>
      {(['light', 'dark'] as const).map((tone) => (
        <div key={tone} role="radiogroup" aria-label={tone === 'light' ? 'Light styles' : 'Dark styles'} className="grid grid-cols-2 gap-2.5 sm:grid-cols-3">
          {LOOKS.filter((l) => l.tone === tone).map((l) => (
            <button key={l.id} type="button" role="radio" aria-checked={l.id === look} data-look-pick={l.id} onClick={() => { setLook(l.id, slot); onPick?.() }}
              className={`flex flex-col overflow-hidden rounded-2xl border-2 bg-surface-2 text-left text-ink ${l.id === look ? 'border-gold' : 'border-line'}`}>
              <span aria-hidden className="h-16 w-full" style={{ background: l.swatch }} />
              <span className="flex flex-col gap-0.5 px-3 py-2"><span className="text-[15px] font-bold">{l.name}</span><span className="text-[12px] leading-snug text-muted">{l.about}</span></span>
            </button>
          ))}
        </div>
      ))}
    </div>
  )
}

/** "Look": change how the whole app looks, on this phone or computer only. */
export function LookPicker({ look, slot = 'team', className = 'btn btn-sm', children = 'Look' }: { look: LookId; slot?: LookSlot; className?: string; children?: ReactNode }) {
  const [open, setOpen] = useState(false)
  return (
    <>
      <button type="button" className={className} onClick={() => setOpen(true)} data-look-button>{children}</button>
      <Sheet open={open} onClose={() => setOpen(false)} title="How the app looks">
        {open && <LookGrid look={look} slot={slot} onPick={() => setOpen(false)} />}
        <p className="m-0 mt-4 text-[13px] text-muted">This changes every page, only for you, on this phone or computer.</p>
      </Sheet>
    </>
  )
}
