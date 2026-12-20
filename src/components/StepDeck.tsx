import { useEffect, useRef, useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { Icon } from './ui'

// A form asked one card at a time: the question, what it's for, the inputs, and Next. The cards behind show how many
// are left, a bar fills as they go, and each card slides in from the side it came from. Enter goes to the next card.
// Used for joining on the website and for the client's details in the app.

export interface DeckStep {
  key: string
  /** Shown in the badge at the top of the card. */
  icon: string
  /** The question, in a few words. */
  title: string
  hint?: ReactNode
  body: ReactNode
  /** null when the card can move on; otherwise what to fix (shown on the card when they press Next). */
  check: () => string | null
  /** May be left empty: the card shows Skip. */
  optional?: boolean
  /** The label for Next on this card (the last card says what happens). */
  next?: string
}

export function StepDeck({ steps, start = 0, onFinish, busy, error, top, labelledBy, startNote }: {
  steps: DeckStep[]
  start?: number
  /** Runs on the last card's Next; the deck stays on that card while it runs. */
  onFinish: () => void | Promise<void>
  busy?: boolean
  /** An error from finishing, shown on the last card. */
  error?: string | null
  /** Above the deck (a chosen plan, for instance). */
  top?: ReactNode
  labelledBy?: string
  /** Shown on the first card shown, until they move (why the deck opened there). */
  startNote?: string | null
}) {
  const { t } = useTranslation()
  const [i, setI] = useState(Math.min(Math.max(start, 0), steps.length - 1))
  const [dir, setDir] = useState<'fwd' | 'back'>('fwd')
  const [problem, setProblem] = useState<string | null>(null)
  const card = useRef<HTMLElement>(null)
  const step = steps[i]
  const last = i === steps.length - 1

  // The first field of each new card gets the focus (not on the very first card, so a page doesn't jump on load).
  const moved = useRef(false)
  useEffect(() => {
    if (!moved.current) return
    const el = card.current?.querySelector<HTMLElement>('input:not([type=hidden]):not([tabindex="-1"]), select, textarea, button[data-deck-pick]')
    ;(el ?? card.current)?.focus({ preventScroll: true })
    // Up or down only, so the card is in view (never sideways).
    const r = card.current?.getBoundingClientRect()
    if (r && (r.top < 72 || r.top > window.innerHeight * .6)) window.scrollBy({ top: r.top - 88, behavior: 'smooth' })
  }, [i])

  const [note, setNote] = useState(startNote ?? null)
  const go = (to: number) => { moved.current = true; setNote(null); setDir(to > i ? 'fwd' : 'back'); setProblem(null); setI(to) }
  const next = async () => {
    const p = step.check()
    if (p) { setProblem(p); return }
    setProblem(null)
    if (last) { await onFinish(); return }
    go(i + 1)
  }
  // A problem shown stays only while it's still true (adding the photo clears "Add your photo").
  const still = problem ? step.check() : null
  const shown = still || (last && error) || note

  return (
    <form className="deck" noValidate aria-labelledby={labelledBy} onSubmit={(e) => { e.preventDefault(); if (!busy) void next() }}>
      {top}
      <div className="deck-top">
        <ol className="deck-bar" aria-label={t('deck.progress', { n: i + 1, total: steps.length })}>
          {steps.map((s, k) => (
            <li key={s.key} data-state={k < i ? 'done' : k === i ? 'now' : 'todo'}>
              <span className="sr-only">{s.title}</span>
            </li>
          ))}
        </ol>
        <span className="deck-count" aria-hidden="true">{i + 1}<span>/{steps.length}</span></span>
      </div>
      <div className="deck-stack">
        {steps.length - i > 2 && <span aria-hidden="true" className="deck-ghost deck-ghost-2" />}
        {steps.length - i > 1 && <span aria-hidden="true" className="deck-ghost deck-ghost-1" />}
        <section key={step.key} ref={card} tabIndex={-1} className="deck-card" data-dir={dir} aria-labelledby={`deck-q-${step.key}`} data-deck-step={step.key}>
          <span aria-hidden="true" className="deck-light" />
          <span aria-hidden="true" className="deck-badge"><Icon name={step.icon} size={24} /></span>
          <h2 id={`deck-q-${step.key}`} className="deck-q">{step.title}</h2>
          {step.hint && <div className="deck-hint">{step.hint}</div>}
          <div className="deck-body">{step.body}</div>
          {shown && <p className="deck-err" role="alert"><Icon name="alert" size={16} />{shown}</p>}
        </section>
      </div>
      <div className="deck-nav">
        <button type="button" className="deck-back" onClick={() => go(i - 1)} disabled={i === 0 || busy} aria-label={t('deck.back')}>
          <Icon name="chevronLeft" size={22} />
        </button>
        {step.optional && !last && (
          <button type="button" className="deck-skip" onClick={() => go(i + 1)} disabled={busy}>{t('deck.skip')}</button>
        )}
        <button type="submit" className="deck-next" disabled={busy} data-deck-next>
          <span>{busy ? t('deck.wait') : step.next ?? t('deck.next')}</span>
          {!busy && <Icon name="chevronRight" size={20} />}
        </button>
      </div>
    </form>
  )
}

/** Big tappable choices for a card (one answer). */
export function DeckChoices({ name, options, value, onChange, columns = 3 }: {
  name: string; options: { value: string; label: string; icon?: string; note?: string }[]; value: string; onChange: (v: string) => void; columns?: 2 | 3 | 4
}) {
  return (
    <div className="deck-choices" role="radiogroup" data-cols={columns}>
      {options.map((o) => (
        <button key={o.value} type="button" role="radio" aria-checked={value === o.value} data-deck-pick={name} className="deck-choice"
          onClick={() => onChange(value === o.value ? '' : o.value)}>
          {o.icon && <span aria-hidden="true" className="deck-choice-ic"><Icon name={o.icon} size={20} /></span>}
          <span className="deck-choice-l">{o.label}</span>
          {o.note && <span className="deck-choice-n">{o.note}</span>}
          <span aria-hidden="true" className="deck-tick"><Icon name="check" size={14} /></span>
        </button>
      ))}
    </div>
  )
}

/** Six boxes for a code (one input underneath, so paste and the phone's one-time-code fill work). */
export function CodeBoxes({ id, value, onChange, label }: { id: string; value: string; onChange: (v: string) => void; label: string }) {
  const digits = value.padEnd(6, ' ').slice(0, 6).split('')
  return (
    <div className="deck-code">
      <input id={id} className="deck-code-input" inputMode="numeric" autoComplete="one-time-code" maxLength={6} aria-label={label}
        value={value} onChange={(e) => onChange(e.target.value.replace(/\D/g, '').slice(0, 6))} />
      <div aria-hidden="true" className="deck-code-boxes">
        {digits.map((d, k) => <span key={k} data-on={k === Math.min(value.length, 5) || undefined} data-full={d.trim() ? true : undefined}>{d.trim()}</span>)}
      </div>
    </div>
  )
}

/** The moment it's done: a tick with a burst of light, then the next screen. */
export function DeckDone({ title, text, children }: { title: string; text?: ReactNode; children?: ReactNode }) {
  return (
    <div className="deck-done" role="status">
      <span aria-hidden="true" className="deck-burst">{Array.from({ length: 12 }, (_, k) => <i key={k} style={{ ['--k' as string]: k }} />)}</span>
      <span aria-hidden="true" className="deck-done-tick"><Icon name="check" size={34} /></span>
      <h2 className="deck-q">{title}</h2>
      {text && <div className="deck-hint">{text}</div>}
      {children}
    </div>
  )
}

/** How strong a password is, 0 to 4, for the bar under it. */
export function passwordScore(p: string) {
  let s = 0
  if (p.length >= 8) s++
  if (p.length >= 12) s++
  if (/[a-z]/.test(p) && /[A-Z]/.test(p)) s++
  if (/\d/.test(p) && /[^A-Za-z0-9]/.test(p)) s++
  return Math.min(s, 4)
}
