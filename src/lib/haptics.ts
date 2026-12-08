// A light touch under the finger, like a native app: a soft tick on the main buttons, tabs and switches, a double
// tap when something is saved, a firmer buzz for a problem. Android phones vibrate (Vibration API). iPhones (iOS 18
// and later) give the system tick through a hidden switch, which Safari only allows during a tap. Computers and older
// phones simply feel nothing. Each person can turn it off (App › Profile › Settings).

export type Haptic = 'tap' | 'select' | 'success' | 'warning' | 'error'

const PATTERN: Record<Haptic, number | number[]> = {
  tap: 8, select: 12, success: [12, 70, 18], warning: [22, 90, 22], error: [30, 60, 30, 60, 40],
}
const TICKS: Record<Haptic, number> = { tap: 1, select: 1, success: 2, warning: 2, error: 3 }
const KEY = 'sf.haptics'

export const hapticsOn = () => { try { return localStorage.getItem(KEY) !== 'off' } catch { return true } }
export const setHaptics = (on: boolean) => { try { localStorage.setItem(KEY, on ? 'on' : 'off') } catch { /* this visit only */ } }

const ios = () => typeof navigator !== 'undefined' && (/iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1))

let label: HTMLLabelElement | null = null
function iosTick() {
  if (!label) {
    label = document.createElement('label')
    label.setAttribute('aria-hidden', 'true')
    label.dataset.haptic = 'off'
    label.style.cssText = 'position:fixed;width:1px;height:1px;overflow:hidden;opacity:0;pointer-events:none;left:-99px;top:0'
    const input = document.createElement('input')
    input.type = 'checkbox'
    input.setAttribute('switch', '')
    input.tabIndex = -1
    label.appendChild(input)
    document.body.appendChild(label)
  }
  label.click()
}

let last = 0
export function haptic(kind: Haptic = 'tap') {
  if (typeof window === 'undefined' || !hapticsOn()) return
  const now = Date.now()
  if (kind === 'tap' && now - last < 40) return   // one tick per tap, however many handlers ask
  last = now
  try {
    if (typeof navigator.vibrate === 'function' && !ios()) { navigator.vibrate(PATTERN[kind]); return }
    if (ios()) {
      iosTick()
      for (let i = 1; i < TICKS[kind]; i++) window.setTimeout(iosTick, i * 90)
    }
  } catch { /* no haptics here */ }
}

/** Once, at start: a tick on every main button, tab, chip and switch the person taps (anything can opt out with data-haptic="off"). */
export function installHaptics() {
  if (typeof document === 'undefined') return
  document.addEventListener('click', (e) => {
    const el = (e.target as Element | null)?.closest?.('button, [role="tab"], [role="switch"], a.btn, a.btn-gold, a.tab, input[type="checkbox"], input[type="radio"], label.check, [data-haptic]')
    if (!el || el.closest('[data-haptic="off"]') || (el as HTMLButtonElement).disabled) return
    if ((el as HTMLElement).dataset.haptic && (el as HTMLElement).dataset.haptic !== 'tap') return   // its own handler gives a stronger one
    if (el.matches('input[type="checkbox"], input[type="radio"], [role="switch"], [role="tab"]')) haptic('select')
    else haptic('tap')
  }, { capture: true, passive: true })
}
