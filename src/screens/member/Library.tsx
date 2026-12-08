import { useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import type { LibExercise } from '../../data/exercises'
import { MoveFigure } from '../../components/MoveFigure'
import { ExerciseSheet } from '../../components/ExerciseSheet'
import { KitPicker } from '../../components/KitPicker'
import { Icon, Loading, Sheet } from '../../components/ui'
import { TextInput } from '../../components/controls'
import { canDo, kitTags, saveKit, savedKit, useLibrary, type KitId } from '../../lib/library'
import { haptic } from '../../lib/haptics'
import { MemberPage } from './Health'

// Member app › Exercise library: every exercise with its moving figure and how-to, by type, muscle and equipment.

const TYPES: Record<string, string[]> = {
  all: [], strength: ['strength', 'machine'], bodyweight: ['bodyweight'], cardio: ['cardio', 'hiit', 'plyometric'], core: ['core'],
  stretch: ['stretch', 'mobility'], yoga: ['yoga'], power: ['kettlebell', 'olympic'],
}
const PARTS = ['Chest', 'Back', 'Shoulder', 'Biceps', 'Triceps', 'Abs', 'Quadriceps', 'Hamstrings', 'Glutes', 'Calves', 'Lower Back', 'Full Body', 'Cardio']

export default function ExerciseLibrary() {
  const { t } = useTranslation()
  const lib = useLibrary()
  const [q, setQ] = useState('')
  const [type, setType] = useState('all')
  const [part, setPart] = useState('')
  const [mine, setMine] = useState(false)
  const [kit, setKit] = useState<KitId[]>(savedKit)
  const [editKit, setEditKit] = useState(false)
  const [open, setOpen] = useState<LibExercise | null>(null)
  const list = useMemo(() => {
    const s = q.trim().toLowerCase()
    const tags = kitTags(kit)
    return (lib.data ?? []).filter((e) => (type === 'all' || TYPES[type].includes(e.type)) && (!part || e.part === part) && (!mine || canDo(e, tags))
      && (!s || e.name.toLowerCase().includes(s) || e.alias.some((a) => a.toLowerCase().includes(s)) || e.primary.some((m) => t(`muscle.${m}`).toLowerCase().includes(s))))
  }, [lib.data, q, type, part, mine, kit, t])
  return (
    <MemberPage title={t('lib.title')} wide>
      <p className="-mt-2 m-0 text-[14px] text-muted">{t('lib.sub')}</p>
      <div className="flex items-center gap-2">
        <TextInput value={q} onChange={setQ} placeholder={t('lib.search')} ariaLabel={t('lib.search')} />
        <Link to="/app/train" className="btn-gold btn-sm shrink-0 no-underline"><Icon name="bolt" size={15} />{t('train.short')}</Link>
      </div>
      <div className="-mx-5 flex gap-1.5 overflow-x-auto px-5 pb-1" role="group" aria-label={t('lib.types')}>
        {Object.keys(TYPES).map((k) => (
          <button key={k} type="button" aria-pressed={type === k} onClick={() => { haptic('select'); setType(k) }}
            className={`shrink-0 rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${type === k ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t(`lib.tab.${k}`)}</button>
        ))}
      </div>
      <div className="-mx-5 flex gap-1.5 overflow-x-auto px-5 pb-1" role="group" aria-label={t('lib.muscle')}>
        {['', ...PARTS].map((p) => (
          <button key={p || 'all'} type="button" aria-pressed={part === p} onClick={() => setPart(p)}
            className={`shrink-0 rounded-full border px-3 py-1 text-[12px] font-semibold ${part === p ? 'border-gold text-gold' : 'border-line bg-surface text-muted'}`}>{p ? t(`part.${p}`, { defaultValue: p }) : t('lib.allMuscles')}</button>
        ))}
      </div>
      <div className="flex items-center justify-between gap-3">
        <label className="flex items-center gap-2 text-[14px] font-semibold">
          <input type="checkbox" className="check" checked={mine} onChange={(e) => setMine(e.target.checked)} data-only-mine />{t('lib.onlyMine')}
        </label>
        <button type="button" className="link-btn text-[13px]" onClick={() => setEditKit(true)}>{t('kit.edit')}</button>
      </div>
      {lib.isLoading ? <Loading /> : (
        <>
          <p className="m-0 text-[13px] text-muted" aria-live="polite">{t('lib.count', { count: list.length })}</p>
          <ul className="m-0 grid list-none grid-cols-2 gap-2.5 p-0 sm:grid-cols-3 lg:grid-cols-4" data-library>
            {list.map((e) => (
              <li key={e.id}>
                <button type="button" className="card flex h-full w-full flex-col gap-1 p-2.5 pb-3 text-left" data-ex={e.id} onClick={() => { haptic('tap'); setOpen(e) }}>
                  <MoveFigure anim={e.anim} primary={e.primary} secondary={e.secondary} crop label={e.name} />
                  <span className="px-1 text-[14px] leading-snug font-semibold">{e.name}</span>
                  <span className="px-1 text-[12px] text-muted">{t(`part.${e.part}`, { defaultValue: e.part })} · {e.equip.length ? t(`equip.${e.equip[0]}`) : t('equip.none')}</span>
                </button>
              </li>
            ))}
          </ul>
          {list.length === 0 && <div className="card p-5 text-[14px] text-muted">{t('lib.none')}</div>}
        </>
      )}
      <ExerciseSheet ex={open} onClose={() => setOpen(null)} />
      <Sheet open={editKit} onClose={() => setEditKit(false)} title={t('kit.title')}>
        <div className="flex flex-col gap-4">
          <KitPicker value={kit} onChange={(v) => { setKit(v); saveKit(v) }} />
          <button type="button" className="btn-gold" onClick={() => { setMine(true); setEditKit(false) }}>{t('kit.done')}</button>
        </div>
      </Sheet>
    </MemberPage>
  )
}
