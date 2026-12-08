import { useTranslation } from 'react-i18next'
import { KIT, KIT_PRESETS, type KitId } from '../lib/library'
import { haptic } from '../lib/haptics'

/** What someone has to train with: none, home kit or a full gym, or item by item. Bodyweight moves always count. */
export function KitPicker({ value, onChange }: { value: KitId[]; onChange: (v: KitId[]) => void }) {
  const { t } = useTranslation()
  const same = (a: KitId[], b: KitId[]) => a.length === b.length && a.every((x) => b.includes(x))
  const preset = (Object.keys(KIT_PRESETS) as (keyof typeof KIT_PRESETS)[]).find((k) => same(KIT_PRESETS[k], value))
  return (
    <div className="flex flex-col gap-2.5" data-kit>
      <div role="group" aria-label={t('kit.where')} className="grid grid-cols-3 gap-2">
        {(['none', 'home', 'gym'] as const).map((k) => (
          <button key={k} type="button" aria-pressed={preset === k} onClick={() => { haptic('select'); onChange(KIT_PRESETS[k]) }}
            className={`flex flex-col items-start gap-0.5 rounded-2xl border px-3 py-2.5 text-left ${preset === k ? 'border-gold bg-accent-tint' : 'border-line bg-surface'}`}>
            <span className="text-[14px] font-bold">{t(`kit.preset.${k}`)}</span>
            <span className="text-[11px] leading-tight text-muted">{t(`kit.presetSub.${k}`)}</span>
          </button>
        ))}
      </div>
      <div role="group" aria-label={t('kit.items')} className="flex flex-wrap gap-1.5">
        {KIT.map((k) => {
          const on = value.includes(k.id)
          return (
            <button key={k.id} type="button" aria-pressed={on} onClick={() => { haptic('select'); onChange(on ? value.filter((x) => x !== k.id) : [...value, k.id]) }}
              className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${on ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t(`kit.${k.id}`)}</button>
          )
        })}
      </div>
    </div>
  )
}
