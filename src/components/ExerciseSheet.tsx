import { useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { useQuery } from '@tanstack/react-query'
import type { LibExercise } from '../data/exercises'
import { loadTeHowTo } from '../data/exercisesTe'
import { MoveFigure } from './MoveFigure'
import { useAuth } from '../auth'
import { useSwitches } from '../lib/switches'
import { Icon, Sheet } from './ui'
import { haptic } from '../lib/haptics'

/** The steps, tips and mistakes in the app's language (Telugu when chosen, English otherwise or when missing). */
function useHowTo(ex: LibExercise) {
  const { i18n } = useTranslation()
  const te = (i18n.language ?? '').startsWith('te')
  const q = useQuery({ queryKey: ['exercises-te'], queryFn: loadTeHowTo, enabled: te, staleTime: Infinity, gcTime: Infinity })
  const tr = te ? q.data?.[ex.id] : undefined
  return { steps: tr?.s ?? ex.steps, cues: tr?.c ?? ex.cues, mistakes: tr?.m ?? ex.mistakes, english: te && !!q.data && !tr }
}

/** The moving figure and the how-to for an exercise: muscles, equipment, steps, tips, mistakes. */
export function ExerciseDetail({ ex, footer }: { ex: LibExercise; footer?: ReactNode }) {
  const { t } = useTranslation()
  const how = useHowTo(ex)
  const [slow, setSlow] = useState(false)
  const muscles = (xs: string[]) => xs.filter((m) => m !== 'cardio').map((m) => t(`muscle.${m}`, { defaultValue: m })).join(', ')
  // Fitness Center › Exercise Display Type (part 83): the moving figure (Gif), the muscles (Anatomy) and a YouTube
  // search, each for coaches and for clients as ticked. A list with nothing ticked shows everything.
  const role = useAuth().user?.role
  const sw = useSwitches()
  const shown = sw.centerList(role === 'member' ? 'exercise_customer' : 'exercise_coach')
  const show = (k: 'gif' | 'anatomy' | 'youtube') => !sw.ready || !shown.length || shown.includes(k)
  return (
    <div className="flex flex-col gap-5" data-exercise={ex.id}>
      {show('gif') && <div className="relative overflow-hidden rounded-[20px] border border-line bg-surface-2 px-4 pt-3 pb-1">
        <MoveFigure anim={ex.anim} primary={ex.primary} secondary={ex.secondary} speed={slow ? 0.45 : 1} label={t('lib.figure', { name: ex.name })} className="mx-auto max-w-[420px]" />
        <button type="button" className="absolute top-3 right-3 rounded-full border border-line bg-surface px-3 py-1 text-[12px] font-semibold" aria-pressed={slow}
          onClick={() => { haptic('select'); setSlow((s) => !s) }}>{slow ? t('lib.normal') : t('lib.slow')}</button>
        <p className="m-0 flex items-center gap-1.5 pb-2 text-[12px] text-muted"><span aria-hidden="true" className="inline-block h-2 w-2 rounded-full bg-gold" />{t('lib.goldIs')}</p>
      </div>}
      {show('youtube') && (
        <a className="btn btn-sm self-start no-underline" href={`https://www.youtube.com/results?search_query=${encodeURIComponent(`${ex.name} exercise proper form`)}`} target="_blank" rel="noreferrer" data-ex-youtube>
          <Icon name="play" size={15} />{t('sw.youtube')}</a>
      )}
      <div className="flex flex-wrap gap-1.5">
        <span className="chip">{t(`lib.level.${ex.level}`)}</span>
        <span className="chip chip-muted">{t(`lib.type.${ex.type}`)}</span>
        {ex.equip.length ? ex.equip.map((q) => <span key={q} className="chip chip-muted">{t(`equip.${q}`)}</span>) : <span className="chip chip-muted">{t('equip.none')}</span>}
      </div>
      <dl className="m-0 grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-[14px]">
        {show('anatomy') && <><dt className="text-muted">{t('lib.works')}</dt><dd className="m-0 font-semibold">{muscles(ex.primary) || t('muscle.cardio')}</dd></>}
        {show('anatomy') && ex.secondary.length > 0 && <><dt className="text-muted">{t('lib.helps')}</dt><dd className="m-0">{muscles(ex.secondary)}</dd></>}
        <dt className="text-muted">{t('lib.try')}</dt><dd className="m-0">{ex.dose.secs ? t('lib.trySecs', { n: ex.dose.secs >= 300 ? Math.round(ex.dose.secs / 60) : ex.dose.secs, unit: ex.dose.secs >= 300 ? t('lib.min') : t('lib.sec') }) : t('lib.tryReps')}</dd>
      </dl>
      <section aria-labelledby={`how-${ex.id}`} className="flex flex-col gap-2">
        <h3 id={`how-${ex.id}`} className="m-0 text-[16px] font-bold">{t('lib.how')}</h3>
        <ol className="m-0 flex list-none flex-col gap-2.5 p-0">
          {how.steps.map((s, i) => (
            <li key={i} className="flex gap-3 text-[15px] leading-relaxed">
              <span aria-hidden="true" className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-accent-tint text-[12px] font-bold text-gold">{i + 1}</span>{s}
            </li>
          ))}
        </ol>
      </section>
      <section className="grid gap-3 sm:grid-cols-2">
        <div className="card flex flex-col gap-2 p-4">
          <h3 className="m-0 flex items-center gap-2 text-[14px] font-bold"><Icon name="check" size={16} className="text-gold" />{t('lib.tips')}</h3>
          <ul className="m-0 flex list-none flex-col gap-1.5 p-0 text-[14px] leading-snug text-ink-soft">{how.cues.map((c) => <li key={c}>{c}</li>)}</ul>
        </div>
        <div className="card flex flex-col gap-2 p-4">
          <h3 className="m-0 flex items-center gap-2 text-[14px] font-bold"><Icon name="alert" size={16} className="text-red" />{t('lib.avoid')}</h3>
          <ul className="m-0 flex list-none flex-col gap-1.5 p-0 text-[14px] leading-snug text-ink-soft">{how.mistakes.map((c) => <li key={c}>{c}</li>)}</ul>
        </div>
      </section>
      {how.english && <p className="m-0 text-[12px] text-muted">{t('lib.english')}</p>}
      {footer}
    </div>
  )
}

/** A sheet with an exercise's how-to, opened from anywhere. */
export function ExerciseSheet({ ex, onClose, footer }: { ex: LibExercise | null; onClose: () => void; footer?: ReactNode }) {
  return (
    <Sheet wide open={!!ex} onClose={onClose} title={ex?.name ?? ''}>
      {ex && <ExerciseDetail ex={ex} footer={footer} />}
    </Sheet>
  )
}

/** A small button that opens an exercise's how-to. */
export function HowToButton({ ex, onOpen, compact }: { ex: LibExercise; onOpen: (ex: LibExercise) => void; compact?: boolean }) {
  const { t } = useTranslation()
  return (
    <button type="button" className={compact ? 'icon-btn shrink-0' : 'btn btn-sm shrink-0'} aria-label={t('lib.howFor', { name: ex.name })} data-howto={ex.id}
      onClick={(e) => { e.stopPropagation(); haptic('tap'); onOpen(ex) }}>
      <Icon name="play" size={compact ? 16 : 14} />{!compact && t('lib.howShort')}
    </button>
  )
}
