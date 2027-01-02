import './skins.css'
import './client.css'
import './styles.css'
import { useEffect } from 'react'
import type { LookId } from './look'
import { LOOPS } from './shapes'
import { useNow } from './day'
import { loadFonts } from './fonts'
import { STYLE_FONTS, STYLES, type StyleId } from './styles'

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
    if (look === 'glass' || look === 'dawn' || look === 'night') loadFonts(['instrument'])
    if (look in STYLE_FONTS) loadFonts(STYLE_FONTS[look as StyleId])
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
  if (look === 'dawn' || look === 'night') return <div className={`absolute inset-0 ${look === 'dawn' ? 'cb-dawn' : 'cb-night'}`} data-backdrop={look} />
  if (STYLES.some((s) => s.id === look)) return <div className="absolute inset-0" style={{ background: 'var(--look-bg)' }} data-backdrop={look}>{look === 'coast' ? <Shore /> : look === 'orbit' ? <Rings /> : null}</div>
  return null
}

/** Coast: a cut-paper shore along the foot of the page, drawn by us: sun, sea in three layers, a boat and two palms. */
function Shore() {
  return (
    <svg viewBox="0 0 1200 420" preserveAspectRatio="xMidYMax slice" className="absolute inset-x-0 bottom-0 h-[38%] min-h-[240px] w-full" data-shore>
      <circle cx="820" cy="170" r="92" fill="#FBE6AE" />
      <path d="M0 232 C180 196 320 226 520 206 S900 176 1200 214 V420 H0 Z" fill="#9CCBC6" />
      <g transform="translate(560 196)"><path d="M-46 22 H46 L30 42 H-30 Z" fill="#B4512E" /><path d="M0 18 V-62 L40 10 Z" fill="#FFF8EC" /><path d="M-6 18 V-44 L-34 10 Z" fill="#F6DCC2" /></g>
      <path d="M0 282 C220 244 420 296 640 262 S1000 236 1200 272 V420 H0 Z" fill="#5FA3A3" />
      <path d="M0 344 C260 300 460 356 700 322 S1040 306 1200 334 V420 H0 Z" fill="#2F7680" />
      {[[96, 330, 1], [1094, 322, -1]].map(([x, y, f]) => (
        <g key={x} transform={`translate(${x} ${y}) scale(${f} 1)`}><path d="M-6 92 C2 20 14 -40 34 -96" stroke="#7A4A2C" strokeWidth="12" fill="none" strokeLinecap="round" />
          {[-150, -115, -80, -45, -10, 25].map((r) => <path key={r} d="M0 0 C26 -22 62 -22 92 4 C60 -4 30 2 0 0 Z" transform={`translate(34 -96) rotate(${r})`} fill="#17535F" />)}</g>
      ))}
    </svg>
  )
}
/** Orbit: three still rings in the corner. */
function Rings() {
  return <svg viewBox="-400 -400 800 800" className="absolute -top-[280px] -right-[280px] h-[720px] w-[720px]" fill="none" stroke="#4C555F">{[170, 260, 350].map((r, i) => <circle key={r} r={r} strokeDasharray={i === 1 ? '3 11' : undefined} opacity={.5 - i * .12} />)}<circle cx="184" cy="184" r="9" fill="#FF8552" stroke="none" /></svg>
}
