import { useMemo, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import { logFood } from '../../db/health'
import { myDietStart } from '../../db/ownPlans'
import { useAppTier, useHealthCheck } from '../../db/healthCheck'
import { guardFrom, TIER_RANK } from '../../lib/health'
import { BUILD_GROUPS, buildRecipe, ING, ingOk, RECIPES, recipesFor, type Eats, type Made, type MealTarget } from '../../lib/recipes'
import { studioToday } from '../../lib/dates'
import { haptic } from '../../lib/haptics'
import { Notice, TextInput } from '../../components/controls'
import { Icon, Loading, Sheet } from '../../components/ui'
import { LockNote, TierBadge } from '../../components/Tier'
import { MemberPage } from './Health'
import { DeckChoices, StepDeck, type DeckStep } from '../../components/StepDeck'
import { Pills } from './OwnPlans'

// Member app › Recipe maker (part 51): a recipe for one meal with every ingredient weighed, to the gram, for the meal's
// calories and macros (from their diet targets, or numbers they type). Basic recipes on the free app; Premium adds the
// best ones and ranks them for their protein quality, blood report and likes. Every recipe keeps to their health check.

type Kind = 'b' | 'l' | 'd' | 's'
const MEALS: { k: Kind; meal: string; share: number }[] = [
  { k: 'b', meal: 'Breakfast', share: 0.25 }, { k: 'l', meal: 'Lunch', share: 0.35 }, { k: 'd', meal: 'Dinner', share: 0.3 }, { k: 's', meal: 'Evening Snack', share: 0.1 },
]
const kindOf = (meal: string | null): Kind => (/break/i.test(meal ?? '') ? 'b' : /lunch/i.test(meal ?? '') ? 'l' : /dinner/i.test(meal ?? '') ? 'd' : meal ? 's' : 'l')
const num = (v: string) => (v.trim() === '' || Number.isNaN(Number(v)) ? null : Number(v))

export default function RecipeMakerPage() {
  const { t } = useTranslation()
  const tier = useAppTier()
  const hc = useHealthCheck()
  const start = useQuery({ queryKey: ['diet-start'], queryFn: myDietStart })
  if (tier.isLoading || hc.isLoading || start.isLoading) return <MemberPage title={t('rm.title')}><Loading /></MemberPage>
  return <Maker />
}

function Maker() {
  const { t } = useTranslation()
  const [sp] = useSearchParams()
  const tier = useAppTier()
  const hc = useHealthCheck()
  const start = useQuery({ queryKey: ['diet-start'], queryFn: myDietStart })
  const premium = TIER_RANK[tier.data?.tier ?? 'basic'] >= 1
  const goals = start.data?.goals
  const [kind, setKind] = useState<Kind>(() => kindOf(sp.get('meal')))
  const daily = { kcal: goals?.calories ?? 2000, p: goals?.protein_g ?? 100, c: goals?.carbs_g ?? 240, f: goals?.fats_g ?? 60 }
  const fromUrl = sp.get('kcal') ? { kcal: num(sp.get('kcal')!) ?? 0, protein: num(sp.get('p') ?? '') ?? 0, carbs: num(sp.get('c') ?? '') ?? 0, fats: num(sp.get('f') ?? '') ?? 0 } : null
  const def = (k: Kind): Record<'kcal' | 'protein' | 'carbs' | 'fats', string> => {
    const sh = MEALS.find((m) => m.k === k)!.share
    return { kcal: String(Math.round(daily.kcal * sh)), protein: String(Math.round(daily.p * sh)), carbs: String(Math.round(daily.c * sh)), fats: String(Math.round(daily.f * sh)) }
  }
  const [edit, setEdit] = useState(() => (fromUrl && fromUrl.kcal > 0 ? { kcal: String(Math.round(fromUrl.kcal)), protein: String(Math.round(fromUrl.protein)), carbs: String(Math.round(fromUrl.carbs)), fats: String(Math.round(fromUrl.fats)) } : def(kind)))
  const [open, setOpen] = useState<Made | null>(null)
  const [asking, setAsking] = useState(() => !(sp.get('meal') && sp.get('kcal')))
  const [deckKey, setDeckKey] = useState(0)
  const target: MealTarget | null = useMemo(() => {
    const k = num(edit.kcal), p = num(edit.protein), c = num(edit.carbs), f = num(edit.fats)
    return k && k >= 80 && k <= 2500 && p != null && c != null && f != null ? { kcal: k, protein: p, carbs: c, fats: f } : null
  }, [edit])
  const h = hc.data ?? null
  const guard = useMemo(() => guardFrom(h, { sex: start.data?.gender ?? undefined, weightKg: start.data?.weight ?? null }), [h, start.data])
  const eats = (String(h?.habits?.eats ?? start.data?.profile?.eats ?? 'anything')) as Eats
  const cuisines = (start.data?.profile?.cuisines ?? []) as string[]
  // From the diet (part 52): the meal's foods come along, so recipes with them rank first and the builder starts with them.
  const prefer = useMemo(() => (sp.get('foods') ?? '').split('|').map((x) => x.trim()).filter(Boolean), [sp])
  const list = useMemo(() => (target ? recipesFor(kind, target, { eats, guard, premium, cuisines, prefer }) : []), [target, kind, eats, guard, premium, cuisines, prefer])
  const [mode, setMode] = useState<'ready' | 'own'>(() => (sp.get('mode') === 'own' ? 'own' : 'ready'))
  const okIng = (id: string) => ingOk(id, eats, guard)
  const [picked, setPicked] = useState<string[]>(() => {
    const words = prefer.join(' ').toLowerCase()
    return words ? Object.keys(ING).filter((id) => { const w = ING[id].name.split(/[,(]/)[0].trim().toLowerCase(); return w.length > 2 && words.includes(w) && ingOk(id, eats, guard) }).slice(0, 6) : []
  })
  const built = useMemo(() => (target && picked.length ? buildRecipe(picked, target) : null), [target, picked])
  const lockedBest = premium ? 0 : RECIPES.filter((r) => r.best && r.meals.includes(kind)).length
  const shown = list.slice(0, premium ? 8 : 6)

  // Opened from a diet meal, the meal and its numbers are known: straight to the recipes. Otherwise a card at a time.
  const steps: DeckStep[] = [
    {
      key: 'meal', icon: 'plate', title: t('rm.d.mealQ'),
      body: <DeckChoices name="rm-meal" columns={2} keep auto value={kind} onChange={(v) => { setKind(v as Kind); setEdit(def(v as Kind)) }} options={MEALS.map((m) => ({ value: m.k, label: t(`rm.meal.${m.k}`) }))} />,
      check: () => null,
    },
    {
      key: 'targets', icon: 'target', title: t('rm.d.targetsQ'), hint: goals?.calories ? t('rm.fromTargets') : t('rm.noTargets'),
      body: (
        <div className="grid grid-cols-2 gap-3" data-rm-targets>
          {(['kcal', 'protein', 'carbs', 'fats'] as const).map((k) => (
            <label key={k} className="flex flex-col gap-1 text-[13px] font-semibold">{t(`rm.${k}`)}
              <TextInput inputMode="numeric" className="input" value={edit[k]} onChange={(v) => setEdit((e) => ({ ...e, [k]: v.replace(/\D/g, '') }))} ariaLabel={t(`rm.${k}`)} /></label>
          ))}
        </div>
      ),
      check: () => (target ? null : t('rm.badTarget')),
    },
    {
      key: 'how', icon: 'sparkle', title: t('rm.d.howQ'), next: t('rm.d.show'),
      body: <DeckChoices name="rm-mode" columns={1} keep value={mode} onChange={(v) => setMode(v as 'ready' | 'own')} options={[{ value: 'ready', label: t('rm.mode.ready') }, { value: 'own', label: t('rm.mode.own') }]} />,
      check: () => null,
    },
  ]
  if (asking) {
    return (
      <MemberPage title={t('rm.title')} back="/app/plan">
        <div className="flex flex-col gap-4" data-recipe-maker data-premium={premium ? 'yes' : 'no'}>
          <p className="m-0 flex flex-wrap items-center gap-2 text-[13px] text-muted">{t(premium ? 'rm.introBest' : 'rm.introBasic')} <TierBadge tier={tier.data?.tier ?? 'basic'} /></p>
          <StepDeck key={deckKey} name="recipe" steps={steps} onFinish={() => { haptic('success'); setAsking(false); window.scrollTo({ top: 0, behavior: 'smooth' }) }} />
        </div>
      </MemberPage>
    )
  }

  return (
    <MemberPage title={t('rm.title')} back="/app/plan">
      <div className="flex flex-col gap-4" data-recipe-maker data-premium={premium ? 'yes' : 'no'}>
        <p className="m-0 flex flex-wrap items-center gap-2 text-[13px] text-muted">{t(premium ? 'rm.introBest' : 'rm.introBasic')} <TierBadge tier={tier.data?.tier ?? 'basic'} /></p>
        <section className="card flex items-center justify-between gap-3 p-4" aria-label={t('rm.targets')} data-rm-summary>
          <span className="min-w-0">
            <span className="block text-[15px] font-bold">{t(`rm.meal.${kind}`)}</span>
            <span className="block text-[13px] tabular-nums text-muted">{edit.kcal} kcal · P {edit.protein} · C {edit.carbs} · F {edit.fats}</span>
          </span>
          <button type="button" className="btn btn-sm shrink-0" onClick={() => { haptic('tap'); setDeckKey((k) => k + 1); setAsking(true) }} data-rm-change><Icon name="edit" size={15} />{t('rm.d.change')}</button>
        </section>
        {!target && <Notice tone="error">{t('rm.badTarget')}</Notice>}
        {prefer.length > 0 && <p className="m-0 text-[12px] text-muted" data-rm-from-diet>{t('rm.fromDiet', { foods: prefer.slice(0, 4).join(', ') })}</p>}
        <Pills items={[{ v: 'ready' as const, label: t('rm.mode.ready') }, { v: 'own' as const, label: t('rm.mode.own') }]} value={mode} onChange={setMode} label={t('rm.title')} />
        {mode === 'own' ? (
          <section className="flex flex-col gap-3" data-rm-own>
            <p className="m-0 text-[13px] text-muted">{t('rm.pick')}</p>
            {BUILD_GROUPS.map((g) => {
              const ids = g.ings.filter(okIng)
              if (!ids.length) return null
              return (
                <div key={g.id} className="flex flex-col gap-1.5">
                  <h3 className="m-0 text-[13px] font-bold">{t(`rm.groups.${g.id}`)}</h3>
                  <div className="flex flex-wrap gap-1.5">
                    {ids.map((id) => {
                      const on = picked.includes(id)
                      return <button key={id} type="button" aria-pressed={on} data-rm-ing={id} disabled={!on && picked.length >= 8}
                        className={`chip ${on ? 'border-gold bg-gold/15 font-semibold' : ''}`}
                        onClick={() => { haptic('tap'); setPicked((x) => (on ? x.filter((y) => y !== id) : [...x, id])) }}>{ING[id].name.split(/[,(]/)[0].trim()}</button>
                    })}
                  </div>
                </div>
              )
            })}
            {target && !built && <Notice>{t('rm.pickMore')}</Notice>}
            {built && target && (
              <button type="button" className="card flex w-full items-center justify-between gap-3 p-3.5 text-left" onClick={() => { haptic('tap'); setOpen(built) }} data-rm-built>
                <span className="min-w-0">
                  <span className="text-[15px] font-semibold">{built.recipe.name}</span>
                  <span className="block text-[12px] tabular-nums text-muted">{built.kcal} kcal · P {built.protein} · C {built.carbs} · F {built.fats}</span>
                  {Math.abs(built.protein - target.protein) > Math.max(6, target.protein * 0.2) && <span className="block text-[12px] text-amber">{t(built.protein < target.protein ? 'rm.lowP' : 'rm.highP')}</span>}
                </span>
                <Icon name="chevronRight" size={16} />
              </button>
            )}
          </section>
        ) : <>
        {target && shown.length === 0 && <Notice>{t('rm.none')}</Notice>}
        <ul className="m-0 flex list-none flex-col gap-2 p-0" data-rm-list>
          {shown.map((m) => {
            const off = Math.round(((m.kcal - target!.kcal) / target!.kcal) * 100)
            return (
              <li key={m.recipe.id}>
                <button type="button" className="card flex w-full items-center justify-between gap-3 p-3.5 text-left" onClick={() => { haptic('tap'); setOpen(m) }} data-rm-recipe={m.recipe.id}>
                  <span className="min-w-0">
                    <span className="flex flex-wrap items-center gap-1.5 text-[15px] font-semibold">{m.recipe.name}{m.recipe.best && <span className="chip text-[10px]">{t('rm.best')}</span>}</span>
                    <span className="text-[12px] tabular-nums text-muted">{m.kcal} kcal · P {m.protein} · C {m.carbs} · F {m.fats}{Math.abs(off) >= 3 ? ` · ${off > 0 ? '+' : ''}${off}%` : ''} · {t('rm.mins', { n: m.recipe.mins })}</span>
                  </span>
                  <Icon name="chevronRight" size={16} />
                </button>
              </li>
            )
          })}
        </ul>
        {lockedBest > 0 && <LockNote />}
        </>}
        <p className="m-0 text-[12px] text-muted">{t('rm.raw')}</p>
      </div>
      <RecipeSheet made={open} meal={MEALS.find((m) => m.k === kind)!.meal} premium={premium} onClose={() => setOpen(null)} />
    </MemberPage>
  )
}

function RecipeSheet({ made, meal, premium, onClose }: { made: Made | null; meal: string; premium: boolean; onClose: () => void }) {
  const { t } = useTranslation()
  const me = useMe()
  const qc = useQueryClient()
  const [done, setDone] = useState(false)
  const log = useMutation({
    mutationFn: () => logFood({ memberId: me.memberId!, date: studioToday(), meal, name: made!.recipe.name, quantity: 1, unit: 'serving',
      calories: made!.kcal, protein: made!.protein, carbs: made!.carbs, fats: made!.fats }),
    onSuccess: async () => { haptic('success'); setDone(true); await qc.invalidateQueries({ queryKey: ['food-logs'] }) },
  })
  return (
    <Sheet open={!!made} onClose={() => { setDone(false); onClose() }} title={made?.recipe.name ?? ''}>
      {made && (
        <div className="flex flex-col gap-4" data-rm-sheet={made.recipe.id}>
          <table className="w-full text-[13px] tabular-nums" data-rm-lines>
            <thead><tr className="text-left text-[11px] text-muted"><th className="py-1 font-semibold">{t('rm.ingredient')}</th><th className="py-1 text-right font-semibold">{t('rm.amount')}</th>
              <th className="py-1 text-right font-semibold">kcal</th><th className="py-1 text-right font-semibold">P</th><th className="py-1 text-right font-semibold">C</th><th className="py-1 text-right font-semibold">F</th></tr></thead>
            <tbody>
              {made.lines.map((l) => (
                <tr key={l.ing} className="border-t border-line-soft" data-rm-line={l.ing}>
                  <td className="py-1.5 pr-2">{l.name}</td><td className="py-1.5 text-right font-semibold whitespace-nowrap">{l.label}</td>
                  <td className="py-1.5 text-right">{l.kcal}</td><td className="py-1.5 text-right">{l.protein}</td><td className="py-1.5 text-right">{l.carbs}</td><td className="py-1.5 text-right">{l.fats}</td>
                </tr>
              ))}
              <tr className="border-t border-line font-bold" data-rm-total><td className="py-1.5">{t('rm.total')}</td><td /><td className="py-1.5 text-right">{made.kcal}</td><td className="py-1.5 text-right">{made.protein}</td><td className="py-1.5 text-right">{made.carbs}</td><td className="py-1.5 text-right">{made.fats}</td></tr>
            </tbody>
          </table>
          <p className="m-0 text-[12px] text-muted">{t('rm.fibre', { g: made.fibre })} · {t('rm.raw')}</p>
          <section className="flex flex-col gap-1.5"><h3 className="m-0 text-[14px] font-bold">{t('rm.method')}</h3>
            <ol className="m-0 flex list-decimal flex-col gap-1.5 pl-5 text-[14px] leading-snug">{made.recipe.steps.map((s) => <li key={s}>{s}</li>)}</ol></section>
          {premium && made.recipe.why && <Notice>{made.recipe.why}</Notice>}
          {done ? <Notice tone="success">{t('rm.logged', { meal })}</Notice>
            : <button type="button" className="btn-gold" disabled={log.isPending} onClick={() => log.mutate()} data-rm-log>{t('rm.log', { meal })}</button>}
          {log.error && <Notice tone="error">{(log.error as Error).message}</Notice>}
        </div>
      )}
    </Sheet>
  )
}
