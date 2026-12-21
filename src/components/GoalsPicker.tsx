import { useTranslation } from 'react-i18next'
import { DOSE, GOAL_GROUPS, type GoalCode } from '../lib/library'
import { haptic } from '../lib/haptics'
import { LockNote } from './Tier'

// Up to three training goals, grouped; the first chosen is the main goal (it gets the most days). Mobility and core add a
// short part to every day. Goals locked by the client's level or health show why.

export function GoalsPicker({ value, onChange, locked, max = 3, label, bare }: {
  value: GoalCode[]; onChange: (gs: GoalCode[]) => void; locked?: Map<GoalCode, 'premium' | 'coach'>; max?: number; label?: string
  /** Without its own heading (a card that asks the question already). */
  bare?: boolean
}) {
  const { t } = useTranslation()
  const main = value[0] ?? 'general'
  const d = DOSE[main]
  const toggle = (g: GoalCode) => {
    haptic('select')
    if (value.includes(g)) { if (value.length > 1) onChange(value.filter((x) => x !== g)) }
    else if (value.length < max) onChange([...value, g])
    else onChange([...value.slice(0, max - 1), g])
  }
  return (
    <div className="flex flex-col gap-3" data-goals-picker>
      {!bare && (
        <div className="flex flex-col gap-0.5">
          <span className="text-[14px] font-bold">{label ?? t('own.goalsQ')}</span>
          <span className="text-[12px] text-muted">{t('own.goalsHint', { n: max })}</span>
        </div>
      )}
      {GOAL_GROUPS.map((grp) => (
        <div key={grp.id} className="flex flex-col gap-1.5">
          <span className="text-[12px] font-semibold text-muted">{t(`own.goalGroup.${grp.id}`)}</span>
          <div className="flex flex-wrap gap-1.5">
            {grp.goals.map((g) => {
              const why = locked?.get(g)
              const at = value.indexOf(g)
              return (
                <button key={g} type="button" disabled={!!why} aria-pressed={at >= 0} data-goal={g} data-locked={why}
                  onClick={() => toggle(g)}
                  className={`flex items-center gap-1.5 rounded-full border px-3 py-1.5 text-[13px] font-semibold ${at >= 0 ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'} ${why ? 'opacity-45' : ''}`}>
                  {at >= 0 && <span className="grid size-[18px] place-items-center rounded-full bg-black/15 text-[10px] tabular-nums">{at + 1}</span>}
                  {t(`own.goal.${g}`)}
                  {why && <span className="text-[10px] font-semibold">· {t(why === 'coach' ? 'up.needsCoach' : 'up.withPremium')}</span>}
                </button>
              )
            })}
          </div>
        </div>
      ))}
      <p className="m-0 text-[12px] leading-snug text-muted" data-goal-how>
        <b className="font-semibold text-ink">{t('own.mainGoal')}: {t(`own.goal.${main}`)}.</b> {t(`own.goalHow.${main}`, { sets: d.sets, reps: d.reps, rest: d.rest, cardio: d.cardio })}
        {value.length > 1 && <> {t('own.goalsMix', { goals: value.slice(1).map((g) => t(`own.goal.${g}`)).join(', ') })}</>}
      </p>
      {locked && locked.size > 0 && <LockNote why={[...locked.values()].includes('coach') ? 'coach' : 'premium'} />}
    </div>
  )
}
