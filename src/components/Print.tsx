import { useEffect, useMemo, useState } from 'react'
import { printOf } from '../lib/print'
import './print.css'

let drawnOnce = false
/** The print itself. It draws line by line the first time the app opens, then only the newest line moves. */
export function Print({ id, days, label, className = '', draw = true }: { id: string; days: string[]; label: string; className?: string; draw?: boolean }) {
  const p = useMemo(() => printOf(id, days), [id, days])
  const [full] = useState(() => draw && !drawnOnce)
  useEffect(() => { if (draw) drawnOnce = true }, [draw])
  const n = p.done.length
  return (
    <svg viewBox="-150 -178 300 340" role="img" aria-label={label} className={`print ${className}`} data-print={p.lines} data-print-no={p.number}>
      {p.rest && <path d={p.rest} className="print-rest" />}
      {p.done.map((r, i) => (
        <path key={r.date} d={r.d} pathLength={1} className={`print-line ${i === n - 1 ? 'print-new' : ''} ${full || i === n - 1 ? 'print-draw' : ''}`}
          style={{ animationDelay: `${full ? Math.round((i / Math.max(n, 1)) * 900) : 120}ms`, strokeOpacity: 0.45 + 0.55 * ((i + 1) / n) }} />
      ))}
    </svg>
  )
}
