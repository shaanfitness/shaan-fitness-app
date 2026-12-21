import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { haptic } from '../lib/haptics'
import { Icon } from './ui'

// A form asked one card at a time: the question, what it's for, the inputs, and Next. The cards behind show how many
// are left, a bar fills as they go, and each card slides in from the side it came from. Enter goes to the next card.
// Used for joining on the website, the client's details, the health check and the plan makers in the app.
// A long deck comes in parts (You, Medical, Food…): the bar shows the parts and each one can be opened from it.
// A single choice that finishes its card moves on by itself, a moment after the tap.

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
  /** The part of a long deck this card is in. */
  section?: string
}

/** Lets a choice on the card move the deck on by itself. */
const DeckCtx = createContext<{ advance: () => void } | null>(null)
const useDeck = () => useContext(DeckCtx)

export function StepDeck({ steps, start = 0, onFinish, busy, error, top, labelledBy, startNote, name }: {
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
  /** Names the deck for tests and styles (data-deck). */
  name?: string
}) {
  const { t } = useTranslation()
  const [at, setAt] = useState(Math.min(Math.max(start, 0), steps.length - 1))
  // Cards can come and go as they answer (the blood test values only when they have a report): stay in range.
  const i = Math.min(at, steps.length - 1)
  const [dir, setDir] = useState<'fwd' | 'back'>('fwd')
  const [problem, setProblem] = useState<string | null>(null)
  const card = useRef<HTMLElement>(null)
  const step = steps[i]
  const last = i === steps.length - 1

  // The first field of each new card gets the focus (not on the very first card, so a page doesn't jump on load).
  const moved = useRef(false)
  useEffect(() => {
    if (!moved.current) return
    const el = card.current?.querySelector<HTMLElement>('input:not([type=hidden]):not([tabindex="-1"]):not([type=date]), select, textarea, button[data-deck-pick]')
    ;(el ?? card.current)?.focus({ preventScroll: true })
    // Up or down only, so the card is in view (never sideways).
    const r = card.current?.getBoundingClientRect()
    if (r && (r.top < 72 || r.top > window.innerHeight * .6)) window.scrollBy({ top: r.top - 88, behavior: 'smooth' })
  }, [i])

  const timer = useRef<number | undefined>(undefined)
  useEffect(() => () => window.clearTimeout(timer.current), [])
  const [note, setNote] = useState(startNote ?? null)
  const go = (to: number) => {
    window.clearTimeout(timer.current)
    moved.current = true; setNote(null); setDir(to > i ? 'fwd' : 'back'); setProblem(null); setAt(to)
  }
  const next = async () => {
    window.clearTimeout(timer.current)
    const p = step.check()
    if (p) { setProblem(p); haptic('error'); return }
    setProblem(null)
    if (last) { await onFinish(); return }
    haptic('tap')
    go(i + 1)
  }
  // A choice that finishes the card: on to the next one after a beat, with this render's answers (never the last card,
  // which saves: that waits for its button).
  const latest = useRef({ next, last, busy })
  latest.current = { next, last, busy }
  const advance = useCallback(() => {
    window.clearTimeout(timer.current)
    timer.current = window.setTimeout(() => {
      const l = latest.current
      if (!l.last && !l.busy) void l.next()
    }, 420)
  }, [])
  const ctx = useMemo(() => ({ advance }), [advance])

  // Opening a part from the bar: earlier cards must be answered first (it stops at the first that isn't).
  const jump = (to: number) => {
    if (busy || to === i) return
    if (to > i) for (let k = 0; k < to; k++) {
      const p = steps[k].check()
      if (p) { go(k); setProblem(p); haptic('error'); return }
    }
    haptic('select')
    go(to)
  }

  // Parts: where each starts and how far through it they are.
  const parts = useMemo(() => {
    const out: { name: string; from: number; to: number }[] = []
    steps.forEach((s, k) => {
      if (!s.section) return
      const p = out[out.length - 1]
      if (p && p.name === s.section) p.to = k
      else out.push({ name: s.section, from: k, to: k })
    })
    return out.length > 1 ? out : null
  }, [steps])
  const part = parts?.find((p) => i >= p.from && i <= p.to) ?? null

  // A problem shown stays only while it's still true (adding the photo clears "Add your photo").
  const still = problem ? step.check() : null
  const shown = still || (last && error) || note

  return (
    <DeckCtx.Provider value={ctx}>
      <form className="deck" noValidate aria-labelledby={labelledBy} data-deck={name} data-deck-at={step.key}
        onSubmit={(e) => { e.preventDefault(); if (!busy) void next() }}>
        {top}
        {parts && part ? (
          <div className="deck-top" data-parts>
            <ol className="deck-parts" aria-label={t('deck.progress', { n: i + 1, total: steps.length })}>
              {parts.map((p) => {
                const state = i > p.to ? 'done' : i >= p.from ? 'now' : 'todo'
                const fill = state === 'done' ? 1 : state === 'now' ? Math.max((i - p.from) / (p.to - p.from + 1), .08) : 0
                return (
                  <li key={p.name} data-state={state}>
                    <button type="button" onClick={() => jump(p.from)} disabled={busy} aria-current={state === 'now' ? 'step' : undefined} data-deck-part={p.name}>
                      <span aria-hidden="true" className="deck-part-bar" style={{ ['--fill' as string]: fill }} />
                      <span className="deck-part-name">{p.name}</span>
                    </button>
                  </li>
                )
              })}
            </ol>
            <span className="deck-count" aria-hidden="true">{i - part.from + 1}<span>/{part.to - part.from + 1}</span></span>
          </div>
        ) : (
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
        )}
        <div className="deck-stack">
          {steps.length - i > 2 && <span aria-hidden="true" className="deck-ghost deck-ghost-2" />}
          {steps.length - i > 1 && <span aria-hidden="true" className="deck-ghost deck-ghost-1" />}
          <section key={step.key} ref={card} tabIndex={-1} className="deck-card" data-dir={dir} aria-labelledby={`deck-q-${step.key}`} data-deck-step={step.key}>
            <span aria-hidden="true" className="deck-light" />
            <span aria-hidden="true" className="deck-badge"><Icon name={step.icon} size={24} /></span>
            <h2 id={`deck-q-${step.key}`} className="deck-q" data-long={step.title.length > 34 || undefined}>{step.title}</h2>
            {step.hint && <div className="deck-hint">{step.hint}</div>}
            <div className="deck-body">{step.body}</div>
            {shown && <p className="deck-err" role="alert"><Icon name="alert" size={16} />{shown}</p>}
          </section>
        </div>
        <div className="deck-nav">
          <button type="button" className="deck-back" onClick={() => { haptic('tap'); go(i - 1) }} disabled={i === 0 || busy} aria-label={t('deck.back')}>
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
    </DeckCtx.Provider>
  )
}

type Choice = { value: string; label: string; icon?: string; note?: string; disabled?: boolean }

/** Big tappable choices for a card (one answer). With auto, a tap that answers the card moves on by itself
 *  (a function says which answers do: "Yes" may open a follow-up question on the same card). */
export function DeckChoices({ name, options, value, onChange, columns = 3, auto, keep, chips }: {
  name: string; options: Choice[]; value: string; onChange: (v: string) => void; columns?: 1 | 2 | 3 | 4
  auto?: boolean | ((v: string) => boolean)
  /** Tapping the chosen one again keeps it (a required answer), instead of clearing it. */
  keep?: boolean
  /** Short answers in a row of chips (how bad, which side, how many) instead of tiles. */
  chips?: boolean
}) {
  const deck = useDeck()
  const pick = (o: Choice) => {
    haptic('select')
    const v = value === o.value && !keep ? '' : o.value
    onChange(v)
    if (v && deck && (auto === true || (typeof auto === 'function' && auto(v)))) deck.advance()
  }
  if (chips) return (
    <div className="deck-chips" role="radiogroup">
      {options.map((o) => (
        <button key={o.value} type="button" role="radio" aria-checked={value === o.value} data-deck-pick={name} data-value={o.value} className="deck-chip" disabled={o.disabled} onClick={() => pick(o)}>
          {value === o.value && <span aria-hidden="true" className="deck-chip-mark"><Icon name="check" size={12} stroke={2.4} /></span>}
          <span>{o.label}</span>
        </button>
      ))}
    </div>
  )
  return (
    <div className="deck-choices" role="radiogroup" data-cols={columns}>
      {options.map((o) => (
        <button key={o.value} type="button" role="radio" aria-checked={value === o.value} data-deck-pick={name} data-value={o.value} className="deck-choice" disabled={o.disabled} onClick={() => pick(o)}>
          {o.icon && <span aria-hidden="true" className="deck-choice-ic"><Icon name={o.icon} size={20} /></span>}
          <span className="deck-choice-l">{o.label}</span>
          {o.note && <span className="deck-choice-n">{o.note}</span>}
          <span aria-hidden="true" className="deck-tick"><Icon name="check" size={14} /></span>
        </button>
      ))}
    </div>
  )
}

/** Several answers on a card, as chips. numbered shows the order they were picked (the first is the main one). */
export function DeckPicks({ name, options, values, onToggle, numbered, label, max }: {
  name: string; options: (Choice & { why?: string })[]; values: string[]; onToggle: (v: string) => void; numbered?: boolean; label: string; max?: number
}) {
  const full = max != null && values.length >= max
  return (
    <div className="deck-chips" role="group" aria-label={label}>
      {options.map((o) => {
        const k = values.indexOf(o.value)
        return (
          <button key={o.value} type="button" aria-pressed={k >= 0} data-deck-chip={name} data-value={o.value} className="deck-chip" disabled={o.disabled}
            data-dim={(k < 0 && full) || undefined} onClick={() => { haptic('select'); onToggle(o.value) }}>
            {k >= 0 && <span aria-hidden="true" className="deck-chip-mark">{numbered ? k + 1 : <Icon name="check" size={12} stroke={2.4} />}</span>}
            <span>{o.label}</span>
            {o.why && <span className="deck-chip-why">{o.why}</span>}
          </button>
        )
      })}
    </div>
  )
}

/** "None of these": clears the card's picks and moves on. */
export function DeckNone({ on, onChange, label, id }: { on: boolean; onChange: (on: boolean) => void; label: string; id: string }) {
  const deck = useDeck()
  return (
    <button type="button" role="checkbox" aria-checked={on} className="deck-none" data-deck-none={id}
      onClick={() => { haptic('select'); onChange(!on); if (!on) deck?.advance() }}>
      <span aria-hidden="true" className="deck-none-box"><Icon name="check" size={14} stroke={2.4} /></span>
      <span>{label}</span>
    </button>
  )
}

/** One number, big, with − and + either side (typing works too). Empty until they set it. */
export function DeckNumber({ id, value, onChange, label, unit, step = 1, min = 0, max = 999, start, decimal }: {
  id: string; value: string; onChange: (v: string) => void; label: string; unit?: string; step?: number; min?: number; max?: number
  /** Where − and + start from when it's empty. */
  start: number
  decimal?: boolean
}) {
  const { t } = useTranslation()
  const n = value.trim() === '' || Number.isNaN(Number(value)) ? null : Number(value)
  const bump = (by: number) => {
    haptic('tap')
    const from = n ?? start - by
    const v = Math.min(max, Math.max(min, Math.round((from + by) / step) * step))
    onChange(String(Number(v.toFixed(2))))
  }
  return (
    <div className="deck-num">
      <button type="button" className="deck-num-btn" onClick={() => bump(-step)} disabled={n != null && n <= min} aria-label={t('deck.less', { label })}>
        <Icon name="minus" size={22} stroke={2} />
      </button>
      <label className="deck-num-field" htmlFor={id}>
        <input id={id} className="deck-num-input" inputMode={decimal ? 'decimal' : 'numeric'} aria-label={label} value={value} placeholder="–"
          onChange={(e) => onChange(e.target.value.replace(decimal ? /[^\d.]/g : /\D/g, '').slice(0, 6))} />
        {unit && <span className="deck-num-unit">{unit}</span>}
      </label>
      <button type="button" className="deck-num-btn" onClick={() => bump(step)} disabled={n != null && n >= max} aria-label={t('deck.more', { label })}>
        <Icon name="plus" size={22} stroke={2} />
      </button>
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
