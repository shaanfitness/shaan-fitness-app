import { useEffect, useMemo, useRef } from 'react'
import { drawFigure } from '../lib/moves/draw'
import { moveFor } from '../lib/moves/patterns'
import { loopMs, poseAt, type Muscle } from '../lib/moves/rig'

export interface AnimSpec { m: string; o?: Record<string, string | number | boolean> }

/** An exercise's figure, moving through its reps (or still, at a point of the movement). It only moves while on screen. */
export function MoveFigure({ anim, primary = [], secondary = [], at, className = '', label, speed = 1, crop }: {
  anim: AnimSpec | undefined; primary?: string[]; secondary?: string[]; at?: number; className?: string; label?: string; speed?: number
  /** A tighter frame for small thumbnails. */ crop?: boolean
}) {
  const g = useRef<SVGGElement>(null)
  const box = useRef<SVGSVGElement>(null)
  const move = useMemo(() => moveFor(anim), [anim])
  const key = JSON.stringify(anim)
  useEffect(() => {
    const el = g.current
    if (!el || !move) return
    const pm = primary as Muscle[], sm = secondary as Muscle[]
    const paint = (ms: number) => { const { pose, u } = poseAt(move, ms); el.innerHTML = drawFigure(move, pose, u, pm, sm) }
    if (at !== undefined) { paint(at * loopMs(move)); return }
    let raf = 0, start = 0, visible = true
    const tick = (now: number) => {
      if (!start) start = now
      paint((now - start) * speed)
      if (visible) raf = requestAnimationFrame(tick)
    }
    paint(0)
    const io = typeof IntersectionObserver !== 'undefined' && box.current
      ? new IntersectionObserver(([e]) => {
        const was = visible
        visible = e.isIntersecting
        if (visible && !was) raf = requestAnimationFrame(tick)
        if (!visible) cancelAnimationFrame(raf)
      })
      : null
    if (io && box.current) io.observe(box.current)
    raf = requestAnimationFrame(tick)
    return () => { cancelAnimationFrame(raf); io?.disconnect() }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, at, speed, primary.join(), secondary.join()])
  return (
    <svg ref={box} viewBox={crop ? '12 14 216 180' : '0 0 240 200'} className={`mv ${className}`} role="img" aria-label={label}>
      <g ref={g} fill="none" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  )
}
