import { Fragment, useEffect, useRef, useState, type ReactNode } from 'react'
import { useLocation } from 'react-router-dom'
import { useSite, whatsappLink, telLink, prettyPhone } from '../db/site'
import { Ic } from './art'
import { useCopy } from './layout'
import { BookLink } from './book/modal'

// "Ask Shaan Fitness": a chat on every website page. Questions go to the website's worker (/assistant/chat), which
// answers from the gym's live facts (with an AI when one is connected), within the owner's limits, and keeps each
// question and answer for 30 days for the owner. The visitor can always hand over to WhatsApp or a call.
// The conversation lives in this tab only (sessionStorage), and nothing personal is asked.

/** An answer keeps its step in the conversation (sent back, so the next answer knows where they are) and its taps. */
interface Msg { role: 'user' | 'assistant'; content: string; step?: string | null; chips?: string[] }
const KEY = 'sf-assist'

function load(): { session: string; msgs: Msg[] } {
  try {
    const v = JSON.parse(sessionStorage.getItem(KEY) || 'null') as { session: string; msgs: Msg[] } | null
    if (v && typeof v.session === 'string' && Array.isArray(v.msgs)) return v
  } catch { /* a blocked or empty store starts a new chat */ }
  const r = crypto.getRandomValues(new Uint8Array(12))
  return { session: `s-${[...r].map((b) => b.toString(16).padStart(2, '0')).join('')}`, msgs: [] }
}
function keep(v: { session: string; msgs: Msg[] }) {
  try { sessionStorage.setItem(KEY, JSON.stringify({ session: v.session, msgs: v.msgs.slice(-30) })) } catch { /* fine without */ }
}

/** Links and numbers in an answer become tappable; line breaks stay. */
function Rich({ text }: { text: string }) {
  const parts: ReactNode[] = []
  const re = /(https?:\/\/[^\s)]+[^\s).,!?])|(\+91[\s\d]{10,14}\d)/g
  let last = 0, m: RegExpExecArray | null, k = 0
  while ((m = re.exec(text))) {
    if (m.index > last) parts.push(<Fragment key={k++}>{text.slice(last, m.index)}</Fragment>)
    if (m[1]) {
      const url = m[1]
      const inside = /^https:\/\/(www\.)?shaanfitness\.com/.test(url)
      parts.push(<a key={k++} href={url} target={inside ? undefined : '_blank'} rel={inside ? undefined : 'noreferrer'}>{url.replace(/^https:\/\/(www\.)?/, '')}</a>)
    } else {
      const num = m[2].replace(/\s/g, '')
      parts.push(<a key={k++} href={num === '+919963547869' ? `https://wa.me/${num.slice(1)}` : `tel:${num}`} target={num === '+919963547869' ? '_blank' : undefined} rel="noreferrer">{m[2]}</a>)
    }
    last = m.index + m[0].length
  }
  if (last < text.length) parts.push(<Fragment key={k++}>{text.slice(last)}</Fragment>)
  return <>{parts}</>
}

export function Assistant() {
  const { c, lang } = useCopy()
  const a = c.assist
  const { data: site } = useSite()
  const { pathname } = useLocation()
  const [open, setOpen] = useState(false)
  const [state, setState] = useState(load)
  const [text, setText] = useState('')
  const [busy, setBusy] = useState(false)
  const [off, setOff] = useState(false)
  const list = useRef<HTMLDivElement>(null)
  const input = useRef<HTMLTextAreaElement>(null)
  const waNo = site?.website.whatsapp || null
  const wa = whatsappLink(waNo || site?.studio.mobile, a.waText)
  const phone = site?.studio.mobile

  useEffect(() => { keep(state) }, [state])
  useEffect(() => { list.current?.scrollTo({ top: list.current.scrollHeight, behavior: 'smooth' }) }, [state.msgs.length, busy, open])
  useEffect(() => { if (open) input.current?.focus({ preventScroll: true }) }, [open])
  useEffect(() => {
    if (!open) return
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false) }
    window.addEventListener('keydown', esc)
    return () => window.removeEventListener('keydown', esc)
  }, [open])

  if (pathname.startsWith('/booking/') || off) return null

  const send = async (q: string) => {
    const question = q.trim().slice(0, 500)
    if (!question || busy) return
    const msgs: Msg[] = [...state.msgs, { role: 'user', content: question }]
    setState({ ...state, msgs }); setText(''); setBusy(true)
    let answer: string
    let step: string | null = null
    let chips: string[] = []
    try {
      const res = await fetch('/assistant/chat', {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ session: state.session, lang, page: pathname, messages: msgs.slice(-10).map(({ role, content, step }) => ({ role, content, step })) }),
      })
      const j = await res.json() as { answer?: string | null; off?: boolean; step?: string | null; chips?: string[] }
      if (j.off) { setOff(true); return }
      answer = j.answer || a.fallback
      step = j.answer ? j.step ?? null : null
      chips = j.answer && Array.isArray(j.chips) ? j.chips.slice(0, 6).map(String) : []
    } catch { answer = a.fallback }
    setState((s) => ({ ...s, msgs: [...msgs, { role: 'assistant', content: answer, step, chips }] }))
    setBusy(false)
  }

  return (
    <>
      <button type="button" className={`sf-ask-fab ${open ? 'is-open' : ''}`} aria-expanded={open} aria-controls="sf-ask" onClick={() => setOpen((o) => !o)}
        aria-label={open ? a.close : a.open} data-assistant-open>
        <span aria-hidden="true" className="sf-ask-fab-ic">{open ? Ic.close(22) : Ic.chat(22)}</span>
        {!open && <span className="sf-ask-fab-l">{a.fab}</span>}
      </button>
      {open && (
        <section id="sf-ask" className="sf-ask" role="dialog" aria-modal="false" aria-labelledby="sf-ask-title">
          <header className="sf-ask-head">
            <span aria-hidden="true" className="sf-ask-avatar">{Ic.sparkle(18)}</span>
            <div className="min-w-0">
              <h2 id="sf-ask-title">{a.title}</h2>
              <p>{a.sub}</p>
            </div>
            <button type="button" className="sf-ask-x" onClick={() => setOpen(false)} aria-label={a.close}>{Ic.close(18)}</button>
          </header>
          <div className="sf-ask-list" ref={list} aria-live="polite">
            <div className="sf-ask-msg is-bot"><p>{a.hello}</p></div>
            {state.msgs.map((m, i) => (
              <div key={i} className={`sf-ask-msg ${m.role === 'user' ? 'is-me' : 'is-bot'}`}>
                <p>{m.role === 'assistant' ? <Rich text={m.content} /> : m.content}</p>
              </div>
            ))}
            {/* The latest answer's taps: one touch answers it. */}
            {!busy && (() => {
              const last = state.msgs[state.msgs.length - 1]
              return last?.role === 'assistant' && last.chips?.length ? (
                <div className="sf-ask-chips" data-assistant-chips>
                  {last.chips.map((q) => <button key={q} type="button" onClick={() => void send(q)}>{q}</button>)}
                </div>
              ) : null
            })()}
            {busy && <div className="sf-ask-msg is-bot is-typing" aria-label={a.typing}><span /><span /><span /></div>}
            {state.msgs.length === 0 && !busy && (
              <div className="sf-ask-chips">
                {a.chips.map((q) => <button key={q} type="button" onClick={() => void send(q)}>{q}</button>)}
              </div>
            )}
          </div>
          <form className="sf-ask-form" onSubmit={(e) => { e.preventDefault(); void send(text) }}>
            <textarea ref={input} rows={1} value={text} maxLength={500} placeholder={a.placeholder} aria-label={a.placeholder}
              onChange={(e) => setText(e.target.value)}
              onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); void send(text) } }} />
            <button type="submit" disabled={busy || !text.trim()} aria-label={a.send}>{Ic.send(18)}</button>
          </form>
          <footer className="sf-ask-foot">
            <div className="sf-ask-acts">
              {wa && <a href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(16)}{waNo ? prettyPhone(waNo) : 'WhatsApp'}</a>}
              {phone && <a href={telLink(phone) ?? undefined}>{Ic.phone(16)}{c.nav.call}</a>}
              <BookLink className="is-book">{c.nav.trial}</BookLink>
            </div>
            <p>{a.note}</p>
          </footer>
        </section>
      )}
    </>
  )
}
