import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { KIT_GROUPS, KIT_PRESETS, cleanKit, type KitId, type KitPreset } from '../lib/library'
import { haptic } from '../lib/haptics'
import { supabase } from '../lib/supabase'
import { useStudio } from '../db/studio'

/** The gym's own equipment, when the team has set it (Coach studio › Save as our gym's equipment). */
export function useGymKit(): KitId[] | null {
  const { data: studio } = useStudio()
  const training = (studio?.settings as { training?: { kit?: unknown } } | undefined)?.training
  return cleanKit(training?.kit) ?? null
}

/** What someone has to train with: a preset (nothing, home, the gym, a CrossFit box), or item by item in groups.
 *  "Our gym" is the gym's saved equipment when it has one. Bodyweight moves always count. */
export function KitPicker({ value, onChange, gymKit, onSaveGym }: { value: KitId[]; onChange: (v: KitId[]) => void; gymKit?: KitId[] | null; onSaveGym?: (kit: KitId[]) => void }) {
  const { t } = useTranslation()
  const same = (a: KitId[], b: KitId[]) => a.length === b.length && a.every((x) => b.includes(x))
  const presets: { k: KitPreset; kit: KitId[]; label: string; sub: string }[] = [
    { k: 'none', kit: KIT_PRESETS.none, label: t('kit.preset.none'), sub: t('kit.presetSub.none') },
    { k: 'home', kit: KIT_PRESETS.home, label: t('kit.preset.home'), sub: t('kit.presetSub.home') },
    gymKit ? { k: 'gym', kit: gymKit, label: t('kit.ourGym'), sub: t('kit.ourGymSub') } : { k: 'gym', kit: KIT_PRESETS.gym, label: t('kit.preset.gym'), sub: t('kit.presetSub.gym') },
    { k: 'box', kit: KIT_PRESETS.box, label: t('kit.preset.box'), sub: t('kit.presetSub.box') },
  ]
  const preset = presets.find((p) => same(p.kit, value))?.k
  const toggle = (id: KitId) => { haptic('select'); onChange(value.includes(id) ? value.filter((x) => x !== id) : [...value, id]) }
  return (
    <div className="flex flex-col gap-2.5" data-kit>
      <div role="group" aria-label={t('kit.where')} className="grid grid-cols-2 gap-2 sm:grid-cols-4">
        {presets.map((p) => (
          <button key={p.k} type="button" aria-pressed={preset === p.k} onClick={() => { haptic('select'); onChange(p.kit) }} data-kit-preset={p.k}
            className={`flex flex-col items-start gap-0.5 rounded-2xl border px-3 py-2.5 text-left ${preset === p.k ? 'border-gold bg-accent-tint' : 'border-line bg-surface'}`}>
            <span className="text-[14px] font-bold">{p.label}</span>
            <span className="text-[11px] leading-tight text-muted">{p.sub}</span>
          </button>
        ))}
      </div>
      <details className="rounded-2xl border border-line px-3.5 py-2.5" data-kit-items>
        <summary className="cursor-pointer text-[13px] font-semibold">{t('kit.byItem')} · <span className="font-normal text-muted">{t('kit.count', { count: value.length })}</span></summary>
        <div className="mt-2.5 flex flex-col gap-3">
          {KIT_GROUPS.map((g) => (
            <div key={g.id} role="group" aria-label={t(`kit.group.${g.id}`)} className="flex flex-col gap-1.5">
              <span className="text-[12px] font-semibold text-muted">{t(`kit.group.${g.id}`)}</span>
              <div className="flex flex-wrap gap-1.5">
                {g.kit.map((id) => {
                  const on = value.includes(id)
                  return <button key={id} type="button" aria-pressed={on} onClick={() => toggle(id)} data-kit-item={id}
                    className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${on ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t(`kit.${id}`)}</button>
                })}
              </div>
            </div>
          ))}
          {onSaveGym && (
            <div className="flex flex-col gap-1 border-t border-line-soft pt-2.5">
              <button type="button" className="btn btn-sm self-start" onClick={() => onSaveGym(value)} data-save-gym-kit>{t('kit.saveGym')}</button>
              <span className="text-[12px] text-muted">{t('kit.gymNote')}</span>
            </div>
          )}
        </div>
      </details>
    </div>
  )
}

/** Saving the gym's equipment (the team only). */
export function useSaveGymKit(studioId: string, onDone?: () => void) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: async (kit: KitId[]) => { const r = await supabase.rpc('gym_kit_save', { p_studio: studioId, p_kit: kit }); if (r.error) throw new Error(r.error.message) },
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['studio'] }); onDone?.() },
  })
}
