import { useRef, useState } from 'react'
import type { Finding } from '../lib/nutrition'
import type { Answer } from '../lib/planCheck'
import { Icon } from './ui'

// The plan check panel in the coach studio (part 51): what the app found in a workout or diet the coach made or changed.
// For each critical or warning point the coach either lets the app fix it, edits the plan themselves, or keeps it and
// says why. Sending waits until every point is answered; the answers are kept with the plan.

export function usePlanReview() {
  const [answers, setAnswers] = useState(new Map<string, Answer>())
  const seen = useRef(new Map<string, Finding>())
  const reset = () => { setAnswers(new Map()); seen.current = new Map() }
  /** Everything seen while making the plan: kept with a reason, or changed (fixed by the app or edited away). */
  const review = (now: Finding[]): Answer[] => {
    const current = new Set(now.map((f) => f.id))
    const out: Answer[] = []
    for (const [id, f] of seen.current) {
      if (f.level === 'tip') continue
      const a = answers.get(id)
      if (current.has(id)) { if (a) out.push(a) } else out.push({ id, level: f.level, text: f.text, decision: 'changed' })
    }
    return out.slice(0, 80)
  }
  return { answers, setAnswers, seen, reset, review }
}

export function PlanCheckPanel({ findings, answers, setAnswers, seen, onFix, who }: {
  findings: Finding[]; answers: Map<string, Answer>; setAnswers: (m: Map<string, Answer>) => void; seen: React.MutableRefObject<Map<string, Finding>>
  onFix: (f: Finding) => void; who: string
}) {
  for (const f of findings) if (!seen.current.has(f.id)) seen.current.set(f.id, f)
  const [keeping, setKeeping] = useState<string | null>(null)
  const open = findings.filter((f) => f.level !== 'tip' && !(answers.get(f.id)?.decision === 'kept' && (answers.get(f.id)?.reason ?? '').trim().length >= 3))
  const set = (f: Finding, patch: Partial<Answer>) => {
    const m = new Map(answers)
    m.set(f.id, { id: f.id, level: f.level, text: f.text, decision: 'kept', ...(answers.get(f.id) ?? {}), ...patch })
    setAnswers(m)
  }
  if (!findings.length) return <p className="m-0 flex items-center gap-2 text-[13px] text-green" data-plan-check="clear"><Icon name="check" size={16} />The plan check found nothing to change for {who}.</p>
  return (
    <section className="card flex flex-col gap-3 border-amber/50 p-4" data-plan-check={open.length ? 'open' : 'answered'}>
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <h3 className="m-0 text-[16px] font-bold">Plan check</h3>
        <span className="text-[12px] text-muted">{open.length ? `${open.length} to answer before sending` : 'All answered'}</span>
      </div>
      <p className="m-0 text-[12px] text-muted">From {who}’s brief and good programming. Fix it, change the plan yourself, or keep it and say why; your answers are kept with the plan.</p>
      <ul className="m-0 flex list-none flex-col gap-2 p-0">
        {findings.map((f) => {
          const a = answers.get(f.id)
          const kept = a?.decision === 'kept'
          return (
            <li key={f.id} className="flex flex-col gap-2 rounded-xl border border-line p-3" data-check={f.level} data-check-id={f.id}>
              <div className="flex items-start gap-2 text-[13px] leading-snug">
                <span className={`chip shrink-0 text-[10px] ${f.level === 'critical' ? 'chip-red' : f.level === 'warning' ? 'chip-amber' : ''}`}>{f.level === 'critical' ? 'Critical' : f.level === 'warning' ? 'Warning' : 'Tip'}</span>
                <span>{f.text}</span>
              </div>
              {f.level !== 'tip' && (
                <div className="flex flex-wrap items-center gap-2">
                  {f.fix && f.fix !== 'none' && <button type="button" className="btn btn-sm" onClick={() => onFix(f)} data-check-fix>Fix it</button>}
                  <button type="button" className={`btn btn-sm ${kept ? 'border-gold text-gold' : ''}`} onClick={() => { setKeeping(f.id); set(f, { decision: 'kept' }) }} data-check-keep>Keep it</button>
                  {(kept || keeping === f.id) && (
                    <input className="input h-10 min-w-0 flex-1" maxLength={300} value={a?.reason ?? ''} placeholder="Why it’s right for them (e.g. cleared by their physio)" aria-label={`Why keep: ${f.text}`}
                      onChange={(e) => set(f, { decision: 'kept', reason: e.target.value })} data-check-reason />
                  )}
                </div>
              )}
            </li>
          )
        })}
      </ul>
    </section>
  )
}
