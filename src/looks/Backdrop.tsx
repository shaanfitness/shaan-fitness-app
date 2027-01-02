import './skins.css'
import { useEffect } from 'react'
import type { LookId } from './look'
import { LOOPS } from './shapes'
import { useNow } from './day'

// Each look's background, behind every page of the staff app. Glass takes the colour of the hour; its tones stay dark enough
// to read words straight on them, because most pages have text outside their cards.
const HOURS: [number, string][] = [
  [0, 'linear-gradient(180deg,#0B1236 0,#1A2A63 190px,#0B1535 620px,#090F26 1400px)'],
  [300, 'linear-gradient(180deg,#1B1F5A 0,#5A3A78 190px,#2F1D52 620px,#1A0F30 1400px)'],
  [420, 'linear-gradient(180deg,#17508F 0,#1E5E99 190px,#0C3E70 620px,#062A50 1400px)'],
  [990, 'linear-gradient(180deg,#3A2A6E 0,#843A68 190px,#47245A 620px,#1F1238 1400px)'],
  [1125, 'linear-gradient(180deg,#0B1236 0,#1A2A63 190px,#0B1535 620px,#090F26 1400px)'],
]

export function Backdrop({ look }: { look: LookId }) {
  const now = useNow()
  useEffect(() => {
    if (look === 'glass') void import('./fonts-glass')
    if (look === 'muggu') void import('./fonts-muggu')
  }, [look])
  if (look === 'glass') {
    const at = HOURS.filter(([m]) => now >= m).length - 1
    return <div className="absolute inset-0" data-backdrop="glass">{HOURS.map(([m, bg], i) => <div key={m} className="bd-sky absolute inset-0" style={{ background: bg, opacity: i === at ? 1 : 0 }} />)}<div className="bd-light" /></div>
  }
  if (look === 'pulse') {
    return (
      <div className="absolute inset-0 bg-[#0C0B0A]" data-backdrop="pulse">
        <svg viewBox="-400 -400 800 800" className="bd-ring absolute -top-[300px] -right-[300px] h-[760px] w-[760px]" fill="none" stroke="#D6B878">
          {[150, 210, 270, 330, 390].map((r, i) => <circle key={r} r={r} strokeWidth={1.5} strokeDasharray={i % 2 ? '2 10' : undefined} opacity={.26 - i * .04} />)}
        </svg>
      </div>
    )
  }
  if (look === 'muggu') {
    return (
      <div className="mu-ground absolute inset-0" data-backdrop="muggu">
        <svg viewBox="-400 -400 800 800" className="bd-turn absolute -top-[290px] -right-[290px] h-[700px] w-[700px]" fill="none" opacity={.2}>
          <path d={LOOPS[0]} stroke="#FFF8EA" strokeWidth={5} /><path d={LOOPS[1]} stroke="#FFC22E" strokeWidth={5} />
          {Array.from({ length: 12 }, (_, k) => <path key={k} d="M0 -110 C40 -180 36 -250 0 -300 C-36 -250 -40 -180 0 -110 Z" transform={`rotate(${k * 30})`} stroke="#FFF8EA" strokeWidth={4} />)}
        </svg>
      </div>
    )
  }
  return null
}
