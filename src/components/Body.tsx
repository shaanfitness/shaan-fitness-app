// A plain figure, front and back, to say where something hurts. Each place is a button; dots show what's recorded.
// Sides are the person's own: on the front view their right is on your left, on the back view it's the same side as yours.
export interface BodyMark { area: string; side: string | null; level: number; label?: string }
type Spot = [area: string, side: 'left' | 'right' | null, x: number, y: number]

const both = (area: string, dx: number, y: number, front: boolean): Spot[] => [[area, front ? 'right' : 'left', 100 - dx, y], [area, front ? 'left' : 'right', 100 + dx, y]]
const FRONT: Spot[] = [...both('shoulder', 36, 92, true), ['chest', null, 100, 112], ...both('wrist', 62, 196, true), ...both('hip', 24, 206, true), ...both('knee', 21, 292, true), ...both('ankle', 20, 378, true)]
const BACK: Spot[] = [['neck', null, 100, 66], ...both('shoulder', 36, 92, false), ['upper_back', null, 100, 112], ['lower_back', null, 100, 168], ...both('wrist', 62, 196, false), ...both('hip', 24, 212, false), ...both('knee', 21, 292, false), ...both('ankle', 20, 378, false)]
export const SIDED = new Set(['shoulder', 'wrist', 'hip', 'knee', 'ankle'])
const WORD: Record<string, string> = { shoulder: 'shoulder', wrist: 'wrist or elbow', hip: 'hip', knee: 'knee', ankle: 'ankle or foot', chest: 'chest', neck: 'neck', upper_back: 'upper back', lower_back: 'lower back' }

// Solid, so the limbs don't show through each other, and strong enough to see on every style's background.
const SKIN = 'color-mix(in srgb, var(--color-line-strong) 52%, var(--color-ground))'
function Figure({ x }: { x: number }) {
  return (
    <g transform={`translate(${x} 0)`} fill={SKIN} stroke={SKIN} strokeLinecap="round" strokeLinejoin="round" aria-hidden>
      <ellipse cx="100" cy="36" rx="19" ry="23" stroke="none" />
      <path d="M100 54 V74" strokeWidth="18" />
      <path d="M68 84 C80 76 120 76 132 84 C136 112 127 140 124 160 C124 180 130 194 130 210 C118 220 82 220 70 210 C70 194 76 180 76 160 C73 140 64 112 68 84 Z" strokeWidth="6" />
      {[-1, 1].map((s) => (
        <g key={s} fill="none">
          <path d={`M${100 + s * 36} 92 C${100 + s * 44} 118 ${100 + s * 50} 138 ${100 + s * 54} 156 S${100 + s * 62} 190 ${100 + s * 64} 204`} strokeWidth="19" />
          <path d={`M${100 + s * 18} 212 C${100 + s * 22} 246 ${100 + s * 21} 270 ${100 + s * 21} 292`} strokeWidth="32" />
          <path d={`M${100 + s * 21} 292 C${100 + s * 22} 326 ${100 + s * 20} 348 ${100 + s * 20} 378 M${100 + s * 20} 384 L${100 + s * 27} 390`} strokeWidth="21" />
        </g>
      ))}
    </g>
  )
}

export function Body({ marks = [], picked, onPick, words = { front: 'Front', back: 'Back' }, name = (a, s) => `${s ? `${s} ` : ''}${WORD[a] ?? a}`, className = '' }: {
  marks?: BodyMark[]; picked?: { area: string; side: string | null } | null; onPick?: (area: string, side: string | null) => void
  words?: { front: string; back: string }; name?: (area: string, side: string | null) => string; className?: string
}) {
  const at = (area: string, side: string | null) => marks.filter((m) => m.area === area && (m.side === side || m.side === 'both' || (!m.side && (side === 'right' || side === null)) || (m.side && side === null)))
  const view = (spots: Spot[], x: number) => spots.map(([area, side, sx, sy]) => {
    const here = at(area, side), worst = here.length ? Math.max(...here.map((m) => m.level)) : 0
    const on = picked?.area === area && (picked.side === side || picked.side === 'both' || side === null)
    const r = worst ? 7 + worst * .9 : 5.5
    const inside = (
      <>
        <circle cx={x + sx} cy={sy} r="21" fill="transparent" />
        {on && <circle cx={x + sx} cy={sy} r={r + 7} fill="none" stroke="var(--color-gold)" strokeWidth="3" />}
        <circle cx={x + sx} cy={sy} r={r} fill={worst ? 'var(--color-red)' : on ? 'var(--color-gold)' : 'var(--color-surface)'} stroke={worst ? 'var(--color-red)' : 'var(--color-line-strong)'} strokeWidth="1.5" fillOpacity={worst ? .35 + worst * .065 : 1} />
        {here.length > 1 && <text x={x + sx} y={sy + 5} textAnchor="middle" fontSize="14" fontWeight="700" fill="var(--color-ground)">{here.length}</text>}
      </>
    )
    const label = `${name(area, side)}${worst ? `, ${here.length > 1 ? `${here.length} people, up to ` : ''}${worst} of 10` : ''}`
    return onPick ? (
      <g key={`${area}${side}${x}`} role="button" tabIndex={0} aria-pressed={on} aria-label={label} className="body-spot cursor-pointer" data-spot={`${area}${side ? `-${side}` : ''}`}
        onClick={() => onPick(area, side)} onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); onPick(area, side) } }}>{inside}</g>
    ) : <g key={`${area}${side}${x}`}>{worst > 0 && inside}</g>
  })
  return (
    <svg viewBox="0 0 400 432" className={`block w-full ${className}`} role={onPick ? 'group' : 'img'} aria-label={onPick ? 'Body, front and back' : marks.length ? marks.map((m) => `${name(m.area, m.side)}, ${m.level} of 10`).join('; ') : 'No pain recorded'} data-body>
      <Figure x={0} /><Figure x={200} />
      {view(FRONT, 0)}{view(BACK.filter(([a]) => !onPick || !SIDED.has(a) || a !== 'chest'), 200)}
      <text x="100" y="424" textAnchor="middle" fontSize="15" fill="var(--color-muted)">{words.front}</text><text x="300" y="424" textAnchor="middle" fontSize="15" fill="var(--color-muted)">{words.back}</text>
    </svg>
  )
}
