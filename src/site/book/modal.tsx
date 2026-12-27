import { lazy, Suspense, useEffect, useRef, type AnchorHTMLAttributes, type MouseEvent } from 'react'
import { useLocation, useNavigate, useNavigationType, useSearchParams } from 'react-router-dom'
import { PATHS } from '../content'
import { useCopy } from '../layout'
import { BOOK_COPY } from './copy'
import { track } from './track'
import type { FlowStep } from './flow'

// The booking pop-up: a glass panel over whatever page the visitor is on, opened by any "Book your plan" button.
// Its step is in the address (?booking=q2), so the browser's Back goes back a question and a shared link opens it.
// Its contents load the first time it opens, so pages stay light.

const Flow = lazy(() => import('./flow'))
export const BOOKING = 'booking'
const STEPS = /^(q[0-9]|lead|plan|times|pay)$/

/** Opens the pop-up on the page you're on (a program from a card answers "how do you want to train"). */
export function useOpenBooking() {
  const [params, setParams] = useSearchParams()
  return (o?: { plan?: string | null; program?: string | null }) => {
    const next = new URLSearchParams(params)
    next.set(BOOKING, o?.program ? 'times' : 'q0')
    for (const k of ['plan', 'program'] as const) { const v = o?.[k]; if (v) next.set(k, v); else next.delete(k) }
    setParams(next, { preventScrollReset: true })
  }
}

/** A "Book your plan" link: a real link to /book (search engines, new tabs), opening the pop-up in place when clicked. */
export function BookLink({ plan, program, onClick, children, ...rest }: AnchorHTMLAttributes<HTMLAnchorElement> & { plan?: string | null; program?: string | null }) {
  const open = useOpenBooking()
  const href = plan ? `${PATHS.book}?plan=${plan}` : program ? `${PATHS.book}?program=${program}` : PATHS.book
  const click = (e: MouseEvent<HTMLAnchorElement>) => {
    onClick?.(e)
    if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return
    e.preventDefault()
    open({ plan, program })
  }
  return <a href={href} onClick={click} {...rest}>{children}</a>
}

// A page left open while a newer website went live would book with old code: when the pop-up opens, a newer build
// reloads the page (once per build; the booking steps are in the address and the answers are kept for the tab).
function reloadIfOutdated() {
  if (!import.meta.env.PROD || typeof fetch === 'undefined') return
  fetch('/build.json', { cache: 'no-store' }).then((r) => (r.ok ? r.json() : null)).then((j: { id?: string } | null) => {
    if (!j?.id || j.id === __BUILD_ID__) return
    try { if (sessionStorage.getItem('sf-build-reload') === j.id) return; sessionStorage.setItem('sf-build-reload', j.id) } catch { return }
    location.reload()
  }).catch(() => { /* offline or blocked: carry on with this build */ })
}

export function BookingModal() {
  const { lang } = useCopy()
  const [params, setParams] = useSearchParams()
  const navigate = useNavigate()
  const navType = useNavigationType()
  const loc = useLocation()
  const raw = params.get(BOOKING)
  const step = raw && STEPS.test(raw) ? (raw as FlowStep) : null
  const ref = useRef<HTMLDialogElement>(null)
  const depth = useRef(0)
  const wasOpen = useRef(false)

  // How many of the pop-up's own steps are in the browser's history, so closing can step back over them all.
  useEffect(() => {
    if (!step) { depth.current = 0; return }
    if (navType === 'PUSH') depth.current += 1
    else if (navType === 'POP') depth.current = Math.max(0, depth.current - 1)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [loc.key])

  useEffect(() => {
    const d = ref.current
    if (!d) return
    const html = document.documentElement
    if (step && !d.open) {
      d.showModal()
      html.classList.add('sf-locked')
      if (!wasOpen.current) { track('open'); reloadIfOutdated() }
      wasOpen.current = true
    } else if (!step && d.open) {
      d.close()
    }
    d.dataset.wanted = step ? '1' : '0'   // read by payWithRazorpay when the payment window closes
    if (!step) { html.classList.remove('sf-locked'); wasOpen.current = false }
    return () => html.classList.remove('sf-locked')
  }, [step])

  const go = (to: FlowStep, replace = false) => {
    const next = new URLSearchParams(params)
    next.set(BOOKING, to)
    // A campaign link (…&start=) keeps its plan length to the end; any other link's program and length are used once.
    next.delete('program'); if (!next.get('start')) next.delete('length')
    setParams(next, { replace, preventScrollReset: true })
  }
  const close = () => {
    if (depth.current > 0) { const n = depth.current; depth.current = 0; navigate(-n); return }
    const next = new URLSearchParams(params)
    for (const k of [BOOKING, 'plan', 'program', 'length', 'start']) next.delete(k)
    setParams(next, { replace: true, preventScrollReset: true })
  }

  return (
    <dialog ref={ref} className="sf-bk" aria-labelledby="sf-bk-title" lang={lang === 'te' ? 'te' : 'en'}
      onCancel={(e) => { e.preventDefault(); close() }}
      onClick={(e) => { if (e.target === e.currentTarget) close() }}>
      <div className="sf-bk-glass">
        <span className="sf-bk-glow" aria-hidden="true" />
        {step && (
          <Suspense fallback={<p className="sf-bk-wait" role="status"><span className="sf-spinner" aria-hidden="true" />{BOOK_COPY[lang].loading}</p>}>
            <Flow step={step} go={go} close={close} plan={params.get('plan')} program={params.get('program')} length={params.get('length')} start={params.get('start')} />
          </Suspense>
        )}
      </div>
    </dialog>
  )
}
