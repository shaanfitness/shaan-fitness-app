// Dev only (dev-moves.html, not in the build): every exercise figure at a few points of its loop, to check the poses.
import { createRoot } from 'react-dom/client'
import '../styles.css'
import { MoveFigure, type AnimSpec } from '../components/MoveFigure'
import { EXERCISES } from '../data/exercises'

const q = new URLSearchParams(location.search)
const at = (q.get('at') ?? '0,0.5').split(',').map(Number)
const only = q.get('ids')?.split(',')
const from = Number(q.get('from') ?? 0), count = Number(q.get('n') ?? 999)
const list = EXERCISES.filter((e) => !only || only.includes(e.id)).slice(from, from + count)

function App() {
  return (
    <div style={{ display: 'grid', gridTemplateColumns: `repeat(${Number(q.get('cols') ?? 4)}, 1fr)`, gap: 8, padding: 8, background: 'var(--color-ground)', color: 'var(--color-ink)', fontFamily: 'sans-serif' }}>
      {list.map((e) => (
        <div key={e.id} style={{ border: '1px solid var(--color-line)', borderRadius: 10, padding: 6 }}>
          <div style={{ fontSize: 11, marginBottom: 2 }}>{e.name} <span style={{ opacity: .5 }}>{e.id}</span></div>
          <div style={{ display: 'grid', gridTemplateColumns: `repeat(${at.length}, 1fr)` }}>
            {at.map((t) => <MoveFigure key={t} anim={e.anim as AnimSpec} primary={e.primary} secondary={e.secondary} at={t} />)}
          </div>
        </div>
      ))}
    </div>
  )
}
createRoot(document.getElementById('root')!).render(<App />)
