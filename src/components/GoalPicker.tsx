import { useId } from 'react'
import { useTranslation } from 'react-i18next'
import { DOSE, GOAL_GROUPS, type GoalCode } from '../lib/library'
import { LockNote } from './Tier'

/** The training goal or style, in groups (lose fat, build, perform, feel well), with a line on what the plan will be like. */
export function GoalPicker({ value, onChange, label, how = true, locked }: { value: GoalCode; onChange: (g: GoalCode) => void; label?: string; how?: boolean; locked?: Map<GoalCode, 'premium' | 'coach'> }) {
  const { t } = useTranslation()
  const id = useId()
  const d = DOSE[value]
  return (
    <div className="flex flex-col gap-1.5" data-goal-picker>
      <label htmlFor={id} className="text-[13px] font-semibold">{label ?? t('own.goalQ')}</label>
      <select id={id} className="input" value={value} onChange={(e) => onChange(e.target.value as GoalCode)} data-goal-select>
        {GOAL_GROUPS.map((g) => (
          <optgroup key={g.id} label={t(`own.goalGroup.${g.id}`)}>
            {g.goals.map((x) => {
              const why = locked?.get(x)
              return <option key={x} value={x} disabled={!!why} data-locked={why}>{t(`own.goal.${x}`)}{why ? ` · ${t(why === 'coach' ? 'up.needsCoach' : 'up.withPremium')}` : ''}</option>
            })}
          </optgroup>
        ))}
      </select>
      {how && <p className="m-0 text-[12px] leading-snug text-muted" data-goal-how>{t(`own.goalHow.${value}`, { sets: d.sets, reps: d.reps, rest: d.rest, cardio: d.cardio })}</p>}
      {locked && locked.size > 0 && <LockNote why={[...locked.values()].includes('coach') ? 'coach' : 'premium'} />}
    </div>
  )
}
