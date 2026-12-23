import { useMemo, useState } from 'react'
import { mealName } from '../../lib/mealName'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import type { Food } from '../../db/training'
import { pickFoods } from '../../db/health'
import { MEAL_TIME, myDietStart, r1, saveDietProfile, saveMyDiet, type DietStart, type OwnDiet, type OwnDietItem } from '../../db/ownPlans'
import {
  ACTIVITY, ageFrom, dietTargets, goalPlan, fits, makeDiet, matchQty, swapsFor,
  type Activity, type Avoid, type Cuisine, type DietGoal, type DietProfile, type Eats, type Pace, type Sex, type Special, type Style, type Targets,
} from '../../lib/diet'
import { BarcodeAdd } from '../../components/BarcodeFood'
import { Notice, TextInput } from '../../components/controls'
import { DeckChoices, DeckNone, DeckNumber, DeckPicks, StepDeck, type DeckStep } from '../../components/StepDeck'
import { Icon, Loading, Sheet } from '../../components/ui'
import { haptic } from '../../lib/haptics'
import { studioToday } from '../../lib/dates'
import { isoWeekday } from '../../lib/format'
import { useTrainingLists } from '../staff/training/common'
import { Pills } from './OwnPlans'
import { Link } from 'react-router-dom'
import { LockNote, TierBadge, useMakerRules } from '../../components/Tier'
import { guardFrom } from '../../lib/health'
import { allowed, autoFixDiet, boosters, checkDiet, foodRules, matches, type Finding, type Guard } from '../../lib/nutrition'
import { answer, foodsNamed, parse } from '../../lib/assistant'
import { saveFoodPrefs } from '../../db/healthCheck'

// Member app › Plan › diet maker. Three steps: about you (age, sex, height, weight, activity, goal and pace, how you eat,
// diet style, foods to leave out, cuisines, meals a day, fasting), your targets (calories and macros worked out from those,
// yours to change), and your diet (meals made from the food list for those targets, the same every day or different each
// day; swap any food for a like one at the same calories, change amounts, add your own). Saving keeps the targets for Track.

const ACTIVITIES = Object.keys(ACTIVITY) as Activity[]
const GOALS: DietGoal[] = ['lose', 'recomp', 'maintain', 'muscle', 'gain']
const PACES: Pace[] = ['slow', 'steady', 'fast']
const EATS: Eats[] = ['anything', 'nonveg', 'egg', 'veg', 'vegan', 'pescatarian', 'jain', 'halal']
const STYLES: Style[] = ['balanced', 'highprotein', 'lowcarb', 'keto', 'mediterranean', 'lowgi', 'paleo']
const AVOIDS: Avoid[] = ['gluten', 'dairy', 'nuts', 'peanut', 'soy', 'egg', 'fish', 'shellfish']
const CUISINES: Cuisine[] = ['south', 'north', 'global']
const SEXES: Sex[] = ['male', 'female', 'other']
const MEAL_ORDER = ['Early Morning', 'Breakfast', 'Mid Morning', 'Lunch', 'Evening Snack', 'Dinner', 'Bed Time']
const PLAN_GOAL: Record<DietGoal, string> = { lose: 'Fat Loss', recomp: 'Body Recomposition', maintain: 'General Fitness', muscle: 'Muscle Gain', gain: 'Weight Gain' }
const goalFromPlan = (g: string | null | undefined): DietGoal | null =>
  /recomp/i.test(g ?? '') ? 'recomp' : /fat|loss/i.test(g ?? '') ? 'lose' : /muscle/i.test(g ?? '') ? 'muscle' : /gain/i.test(g ?? '') ? 'gain' : g ? 'maintain' : null
const num = (v: string) => (v.trim() === '' || Number.isNaN(Number(v)) ? null : Number(v))
const toggle = <T,>(xs: T[], x: T) => (xs.includes(x) ? xs.filter((y) => y !== x) : [...xs, x])

type Row = OwnDietItem & { weekday: number; base: Food | null }
const scaled = (f: Pick<Food, 'quantity' | 'calories' | 'protein' | 'fats' | 'carbs' | 'fibre'>, qty: number) => {
  const k = Number(f.quantity) > 0 ? qty / Number(f.quantity) : 1
  return { calories: r1(Number(f.calories) * k), protein: r1(Number(f.protein) * k), fats: r1(Number(f.fats) * k), carbs: r1(Number(f.carbs) * k), fibre: r1(Number(f.fibre) * k) }
}
const sum = (rows: OwnDietItem[]) => rows.reduce((a, r) => ({
  calories: a.calories + Number(r.calories), protein: a.protein + Number(r.protein), carbs: a.carbs + Number(r.carbs), fats: a.fats + Number(r.fats), fibre: a.fibre + Number(r.fibre ?? 0),
}), { calories: 0, protein: 0, carbs: 0, fats: 0, fibre: 0 })
/** A day's rows: that day's own meals, and every-day meals it has no own version of. */
const dayRows = (rows: Row[], day: number) => (day === 0 ? rows.filter((r) => r.weekday === 0)
  : rows.filter((r) => r.weekday === day || (r.weekday === 0 && !rows.some((x) => x.weekday === day && x.meal === r.meal))))

interface Form {
  age: string; sex: Sex | null; height: string; hUnit: 'cm' | 'ft'; ft: string; inch: string; weight: string; target: string
  activity: Activity; goal: DietGoal; pace: Pace; eats: Eats; style: Style; avoid: Avoid[]; cuisines: Cuisine[]; meals: number; fasting: boolean; special: Special
}
type Rules = ReturnType<typeof useMakerRules>
const AVOID_OF: Record<string, Avoid> = { peanut: 'peanut', peanuts: 'peanut', nut: 'nuts', nuts: 'nuts', milk: 'dairy', dairy: 'dairy', egg: 'egg', eggs: 'egg', gluten: 'gluten', wheat: 'gluten', soy: 'soy', fish: 'fish', shellfish: 'shellfish', prawns: 'shellfish' }
/** Diet styles open to them: Basic has balanced and high-protein; Premium all; their health can require low-GI or rule out keto. */
function styleRules(r: Rules) {
  const forced: Style | null = r.conds.has('diabetes') || r.conds.has('prediabetes') || r.conds.has('pcos') ? 'lowgi' : null
  const noKeto = ['pregnancy', 'kidney', 'gout', 'heart'].some((c) => r.conds.has(c)) || r.h?.answers?.diabetes_type === 'type1' || (r.h?.medicines ?? []).some((m) => m === 'insulin' || m === 'sugar_tablet')
  const ok = (st: Style) => (forced ? st === forced : (r.premium || st === 'balanced' || st === 'highprotein')) && !(st === 'keto' && noKeto)
  return { forced, ok, list: STYLES.filter(ok), locked: STYLES.some((st) => !ok(st) && !forced) && !r.premium }
}
function startForm(s: DietStart | null, initial: OwnDiet | null, r?: Rules): Form {
  const p = s?.profile
  const h = s?.height ? Number(s.height) : null
  const hc = r?.h
  const sr = r ? styleRules(r) : null
  const style0 = (p?.style ?? 'balanced') as Style
  return {
    age: p?.age ? String(p.age) : String(ageFrom(s?.dob) ?? ''), sex: s?.gender ?? null,
    height: h ? String(Math.round(h)) : '', hUnit: 'cm', ft: h ? String(Math.floor(h / 30.48)) : '', inch: h ? String(Math.round((h / 2.54) % 12)) : '',
    weight: s?.weight ? String(Number(s.weight)) : '', target: p?.target_kg ? String(Number(p.target_kg)) : '',
    activity: p?.activity ?? 'light', goal: p?.goal ?? goalFromPlan(initial?.goal) ?? 'maintain', pace: p?.pace ?? 'steady',
    eats: (p?.eats ?? (hc?.habits?.eats as Eats | undefined) ?? 'anything'), style: sr && !sr.ok(style0) ? (sr.forced ?? 'balanced') : style0,
    avoid: [...new Set([...((p?.avoid ?? []) as Avoid[]), ...(hc?.allergies ?? []).map((a) => AVOID_OF[a]).filter((a): a is Avoid => !!a)])], cuisines: (p?.cuisines ?? ['south']) as Cuisine[],
    meals: p?.meals ?? 4, fasting: p?.fasting ?? false, special: p?.special ?? (r?.conds.has('pregnancy') ? 'pregnant' : 'none'),
  }
}
/** The form as a profile, or the first thing to fix. */
function toProfile(f: Form): { p: DietProfile } | { bad: 'age' | 'sex' | 'height' | 'weight' | 'target' } {
  const age = num(f.age), w = num(f.weight), tk = num(f.target)
  const h = f.hUnit === 'cm' ? num(f.height) : (num(f.ft) ?? 0) * 30.48 + (num(f.inch) ?? 0) * 2.54
  if (age == null || age < 13 || age > 90) return { bad: 'age' }
  if (!f.sex) return { bad: 'sex' }
  if (h == null || h < 100 || h > 250) return { bad: 'height' }
  if (w == null || w < 25 || w > 300) return { bad: 'weight' }
  if (tk != null && (tk < 25 || tk > 300)) return { bad: 'target' }
  return { p: {
    age: Math.round(age), sex: f.sex, heightCm: Math.round(h), weightKg: w, targetKg: tk, activity: f.activity, goal: f.goal, pace: f.pace,
    eats: f.eats, style: f.style, avoid: f.avoid, cuisines: f.cuisines, meals: f.meals, fasting: f.fasting, special: f.sex === 'female' ? f.special : 'none',
  } }
}

export function DietBuilder({ initial, onDone }: { initial: OwnDiet | null; onDone: () => void }) {
  const me = useMe()
  const start = useQuery({ queryKey: ['diet-start'], queryFn: myDietStart })
  const foods = useQuery({ queryKey: ['foods-pick', me.studioId], queryFn: () => pickFoods(me.studioId), staleTime: 10 * 60_000 })
  const rules = useMakerRules()
  if (start.isLoading || foods.isLoading || rules.loading) return <Loading />
  return <DietMaker initial={initial} start={start.data ?? null} foods={foods.data ?? []} onDone={onDone} rules={rules} />
}

function DietMaker({ initial, start, foods, onDone, rules }: { initial: OwnDiet | null; start: DietStart | null; foods: Food[]; onDone: () => void; rules: Rules }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const lists = useTrainingLists()
  const byId = useMemo(() => new Map(foods.map((f) => [f.id, f])), [foods])
  const [step, setStep] = useState<'about' | 'targets' | 'plan'>(initial?.items.length ? 'plan' : 'about')
  const [form, setForm] = useState<Form>(() => startForm(start, initial, rules))
  const sr = styleRules(rules)
  // Food notes from the assistant this visit, added to their health check's.
  const [extra, setExtra] = useState<{ allergies: string[]; dislikes: string[]; likes: string[] }>({ allergies: [], dislikes: [], likes: [] })
  const set = <K extends keyof Form>(k: K, v: Form[K]) => setForm((f) => ({ ...f, [k]: v }))
  const [bad, setBad] = useState<string | null>(null)
  // The about-you cards restart on a card when something there still needs an answer (key changes it).
  const [deck, setDeck] = useState({ key: 0, start: 0, note: null as string | null })
  // Targets: worked out from the form, or saved ones, or (an old plan) its calories with usual shares.
  const saved = start?.goals
  const [tg, setTg] = useState<Targets | null>(() => {
    const kcal = saved?.calories ?? initial?.calories_target ?? null
    if (!kcal) return null
    const protein = saved?.protein_g ?? Math.round((kcal * 0.25) / 4), fats = saved?.fats_g ?? Math.round((kcal * 0.27) / 9)
    return { bmr: 0, tdee: 0, calories: kcal, protein, fats, carbs: saved?.carbs_g ?? Math.max(0, Math.round((kcal - protein * 4 - fats * 9) / 4)),
      fibre: saved?.fibre_g ?? Math.round((kcal / 1000) * 14), waterMl: saved?.water_ml ?? 3000, notes: [] }
  })
  const [edit, setEdit] = useState({ calories: '', protein: '', fats: '', carbs: '' })
  const [touched, setTouched] = useState(false)
  const [rows, setRows] = useState<Row[]>(() => (initial?.items ?? []).map((i) => ({
    ...i, weekday: Number(i.weekday ?? 0), quantity: i.quantity == null ? null : Number(i.quantity), base: i.food_id ? byId.get(i.food_id) ?? null : null,
  })))
  const [weekly, setWeekly] = useState(() => rows.some((r) => r.weekday > 0))
  const [day, setDay] = useState(() => (rows.some((r) => r.weekday > 0) ? isoWeekday(studioToday()) : 0))
  const [seed, setSeed] = useState(() => Date.now() % 100000)
  const [name, setName] = useState(initial?.name ?? '')
  const [meal, setMeal] = useState('Breakfast')
  const [q, setQ] = useState('')
  const [scanning, setScanning] = useState(false)
  const [swap, setSwap] = useState<number | null>(null)
  const [err, setErr] = useState<string | null>(null)

  const made = toProfile(form)
  const profile: DietProfile | null = 'p' in made ? made.p : null
  // For swaps and search when they have not filled in the form (an older plan): how they eat, as far as we know.
  const prefs = profile ?? { ...(toProfile({ ...form, age: '30', sex: form.sex ?? 'other', height: '170', hUnit: 'cm', weight: '70', target: '' }) as { p: DietProfile }).p }
  // Their health check's food rules (conditions, blood report, medicines, allergies, likes), on every level (part 51).
  const guard: Guard = useMemo(() => {
    const g = guardFrom(rules.h, { sex: profile?.sex ?? form.sex ?? undefined, weightKg: profile?.weightKg ?? null, age: profile?.age ?? null, special: profile?.special ?? form.special })
    return { ...g, allergies: [...g.allergies, ...extra.allergies], dislikes: [...g.dislikes, ...extra.dislikes], likes: [...g.likes, ...extra.likes] }
  }, [rules.h, profile, form.sex, form.special, extra])
  const rest: 'carbs' | 'fats' = ['keto', 'lowcarb', 'paleo'].includes(form.style) ? 'fats' : 'carbs'

  const toTargets = () => {
    const r = toProfile(form)
    if ('bad' in r) { setBad(t(`dm.bad.${r.bad}`)); haptic('error'); return }
    setBad(null)
    const x = dietTargets(r.p)
    // Kidney: protein kept to about 0.8 g per kg; the rest from carbs.
    if (rules.conds.has('kidney') && x.protein > Math.round(r.p.weightKg * 0.8)) {
      x.protein = Math.round(r.p.weightKg * 0.8)
      x.carbs = Math.max(0, Math.round((x.calories - x.protein * 4 - x.fats * 9) / 4))
      x.notes = [...x.notes, 'kidney']
    }
    setTg(x)
    setEdit({ calories: String(x.calories), protein: String(x.protein), fats: String(x.fats), carbs: String(x.carbs) })
    setTouched(true)
    setStep('targets')
    haptic('success')
    window.scrollTo({ top: 0, behavior: 'smooth' })
  }
  // Changing calories or a macro: the "rest" macro (carbs, or fats for low-carb styles) takes up the difference.
  const editTarget = (k: 'calories' | 'protein' | 'fats' | 'carbs', v: string) => {
    const e = { ...edit, [k]: v }
    const kc = num(e.calories), p = num(e.protein), fa = num(e.fats), c = num(e.carbs)
    if (kc != null && p != null) {
      if (rest === 'carbs' && fa != null) e.carbs = String(Math.max(0, Math.round((kc - p * 4 - fa * 9) / 4)))
      if (rest === 'fats' && c != null) e.fats = String(Math.max(0, Math.round((kc - p * 4 - c * 4) / 9)))
    }
    setEdit(e)
  }
  const fixTargets = (): Targets | null => {
    if (!tg) return null
    const kc = num(edit.calories), p = num(edit.protein), fa = num(edit.fats), c = num(edit.carbs)
    if (kc == null || kc < 800 || kc > 6000 || p == null || p < 10 || p > 500 || fa == null || fa < 5 || fa > 400 || c == null || c < 0) { setBad(t('dm.badTargets')); haptic('error'); return null }
    setBad(null)
    const x = { ...tg, calories: Math.round(kc), protein: Math.round(p), fats: Math.round(fa), carbs: Math.round(c), fibre: Math.round((kc / 1000) * 14) }
    setTg(x)
    return x
  }
  const makeIt = (x: Targets, s = seed) => {
    if (!profile) return
    const days = weekly && rules.premium ? [1, 2, 3, 4, 5, 6, 7] : [0]
    const out = makeDiet(foods, { profile, targets: x, days, seed: s, guard, personal: rules.premium })
    // The diet check's own fixes first (part 82): nothing it warns about for their health stays in the diet.
    const made: Row[] = out.map(({ role: _r, ...m }) => ({ ...m, base: byId.get(m.food_id) ?? null }))
    setRows(autoFixDiet(made, {
      check: (xs) => checkDiet(xs, guard, foods, { calories: x.calories, protein: x.protein, carbs: x.carbs, fats: x.fats }),
      swap: (r) => swapOut(r), boost: (xs, at) => boostRow(xs, at.weekday, at.meal),
    }).rows)
    setDay(weekly && rules.premium ? isoWeekday(studioToday()) : 0)
    if (!rules.premium) setWeekly(false)
    setStep('plan')
    haptic('success')
    window.scrollTo({ top: 0, behavior: 'smooth' })
  }

  const save = useMutation({
    mutationFn: async () => {
      if (touched && profile && tg) await saveDietProfile(profile, tg)
      const goal = profile?.goal ?? goalFromPlan(initial?.goal) ?? 'maintain'
      return saveMyDiet({
        id: initial?.id, name: name.trim() || t('own.myDietName', { goal: t(`dm.goalShort.${goal}`) }), goal: PLAN_GOAL[goal],
        calories_target: tg ? Math.round(tg.calories) : Math.round(sum(dayRows(rows, weekly ? 1 : 0)).calories) || null,
        items: rows.map(({ base: _b, ...r }) => r),
      })
    },
    onSuccess: async () => {
      haptic('success')
      await Promise.all(['member-plans', 'my-own-plans', 'diet-plan', 'goals', 'my-goals', 'diet-start'].map((k) => qc.invalidateQueries({ queryKey: [k] })))
      onDone()
    },
    onError: (e: Error) => { haptic('error'); setErr(e.message) },
  })

  const steps = [{ k: 'about', label: t('dm.stepAbout') }, { k: 'targets', label: t('dm.stepTargets') }, { k: 'plan', label: t('dm.stepPlan') }] as const
  const stepper = (
    <ol className="m-0 flex list-none gap-1.5 p-0" aria-label={t('dm.steps')}>
      {steps.map((s, i) => {
        const here = s.k === step
        const can = s.k === 'about' || (s.k === 'targets' && !!profile && !!tg && touched) || (s.k === 'plan' && rows.length > 0)
        return (
          <li key={s.k} className="flex-1">
            <button type="button" disabled={!can || here} aria-current={here ? 'step' : undefined} onClick={() => { setBad(null); setStep(s.k) }}
              className={`flex w-full flex-col items-start gap-0.5 rounded-xl border px-2.5 py-2 text-left ${here ? 'border-gold bg-gold/10' : 'border-line bg-surface'} disabled:cursor-default`}>
              <span className={`text-[11px] font-bold tabular-nums ${here ? 'text-gold' : 'text-muted'}`}>{i + 1}</span>
              <span className={`text-[13px] font-semibold leading-tight ${!can && !here ? 'text-muted' : ''}`}>{s.label}</span>
            </button>
          </li>
        )
      })}
    </ol>
  )

  // Step 1 · About you, one question a card ------------------------------------------------------------------------------------
  // Swaps and added proteins, for the check's fixes (here, before the steps: making the diet uses them too).
  const swapOut = (r: Row): Row | null => {
    const alt = swapsFor(foods, r, prefs, undefined, guard)[0]
    return alt ? { ...r, food_id: alt.f.id, item_name: alt.f.name, quantity: alt.qty, unit: alt.f.unit, ...scaled(alt.f, alt.qty), base: alt.f } : null
  }
  /** A good protein (eggs, dairy, fish, meat or soy, as they eat) to add to a snack. */
  const boostRow = (xs: Row[], d0?: number, meal?: string | null): Row | null => {
    const d = d0 ?? (weekly ? day : 0)
    const have = new Set(dayRows(xs, d).map((r) => r.food_id))
    const b = boosters(foods, guard, (f) => fits(f, prefs)).find((f) => !have.has(f.id))
    if (!b) return null
    const snack = meal ?? [...new Set(xs.map((r) => r.meal))].find((m) => /snack|mid/i.test(m)) ?? 'Evening Snack'
    const q0 = Number(b.serving_qty ?? b.quantity)
    return { weekday: d, meal: snack, meal_time: MEAL_TIME[snack] ?? null, food_id: b.id, item_name: b.name, quantity: q0, unit: b.unit, ...scaled(b, q0), base: b }
  }
  if (step === 'about') {
    const age = num(form.age), w = num(form.weight), tk = num(form.target)
    const cm = form.hUnit === 'cm' ? num(form.height) : (num(form.ft) ?? 0) * 30.48 + (num(form.inch) ?? 0) * 2.54
    const setUnit = (v: 'cm' | 'ft') => setForm((f) => ({ ...f, hUnit: v, ...(cm ? { height: String(Math.round(cm)), ft: String(Math.floor(cm / 30.48)), inch: String(Math.round((cm / 2.54) % 12) % 12) } : {}) }))
    // What the goal weight means for the goal, said before the numbers are made (67 kg to 60 kg while building muscle = a lean cut).
    const gp = w && tk ? goalPlan({ goal: form.goal, pace: form.pace, weightKg: w, targetKg: tk }) : null
    const steps: DeckStep[] = [
      {
        key: 'age', icon: 'calendar', title: t('dm.d.ageQ'),
        body: <DeckNumber id="dm-age" label={t('dm.age')} unit={t('dm.years')} value={form.age} onChange={(v) => set('age', v)} start={28} min={13} max={90} />,
        check: () => (age == null || age < 13 || age > 90 ? t('dm.bad.age') : null),
      },
      {
        key: 'sex', icon: 'person', title: t('dm.d.sexQ'), hint: t('dm.d.sexH'),
        body: <DeckChoices name="dm-sex" columns={1} keep auto value={form.sex ?? ''} onChange={(v) => set('sex', v as Sex)} options={SEXES.map((x) => ({ value: x, label: t(`dm.sexes.${x}`) }))} />,
        check: () => (form.sex ? null : t('dm.bad.sex')),
      },
      {
        key: 'height', icon: 'ruler', title: t('dm.d.heightQ'),
        body: (
          <>
            <div className="deck-units" role="group" aria-label={t('dm.heightUnit')}>
              {([['cm', 'cm'], ['ft', t('dm.ftIn')]] as const).map(([v, l]) => (
                <button key={v} type="button" aria-pressed={form.hUnit === v} onClick={() => { haptic('select'); setUnit(v) }}>{l}</button>
              ))}
            </div>
            {form.hUnit === 'cm'
              ? <DeckNumber id="dm-cm" label={t('dm.heightCm')} unit="cm" value={form.height} onChange={(v) => set('height', v)} start={form.sex === 'female' ? 155 : 168} min={100} max={250} />
              : <>
                  <DeckNumber id="dm-ft" label={t('dm.feet')} unit={t('dm.ft')} value={form.ft} onChange={(v) => set('ft', v)} start={5} min={3} max={8} />
                  <DeckNumber id="dm-in" label={t('dm.inches')} unit={t('dm.inch')} value={form.inch} onChange={(v) => set('inch', v)} start={6} min={0} max={11} />
                </>}
          </>
        ),
        check: () => (cm == null || cm < 100 || cm > 250 ? t('dm.bad.height') : null),
      },
      {
        key: 'weight', icon: 'scale', title: t('dm.d.weightQ'),
        body: <DeckNumber id="dm-kg" label={t('dm.weightKg')} unit="kg" value={form.weight} onChange={(v) => set('weight', v)} start={form.sex === 'female' ? 58 : 70} step={0.5} min={25} max={300} decimal />,
        check: () => (w == null || w < 25 || w > 300 ? t('dm.bad.weight') : null),
      },
      {
        key: 'activity', icon: 'flame', title: t('dm.d.activityQ'),
        body: <DeckChoices name="dm-activity" columns={1} keep auto value={form.activity} onChange={(v) => set('activity', v as Activity)}
          options={ACTIVITIES.map((a) => ({ value: a, label: t(`dm.activity.${a}`), note: t(`dm.activityHow.${a}`) }))} />,
        check: () => null,
      },
      {
        key: 'goal', icon: 'target', title: t('dm.d.goalQ'),
        body: <DeckChoices name="dm-goal" columns={1} keep auto value={form.goal} onChange={(v) => set('goal', v as DietGoal)} options={GOALS.map((g) => ({ value: g, label: t(`dm.goal.${g}`) }))} />,
        check: () => null,
      },
      ...(form.goal !== 'maintain' ? [{
        key: 'pace', icon: 'bolt', title: t('dm.d.paceQ'),
        body: <DeckChoices name="dm-pace" columns={1} keep auto value={form.pace} onChange={(v) => set('pace', v as Pace)}
          options={PACES.map((p) => ({ value: p, label: t(`dm.pace.${p}`), note: t(`dm.paceHow.${form.goal}.${p}`) }))} />,
        check: () => null,
      } satisfies DeckStep] : []),
      {
        key: 'target', icon: 'flag', title: t('dm.d.targetQ'), hint: t('dm.d.targetH'), optional: true,
        body: (
          <>
            <DeckNumber id="dm-target" label={t('dm.targetKg')} unit="kg" value={form.target} onChange={(v) => set('target', v)} start={w ?? 65} step={0.5} min={25} max={300} decimal />
            {gp?.note && gp.note !== 'recomp' && <p className="deck-note" data-goal-plan={gp.note}>{t(`dm.notes.${gp.note}`)}</p>}
          </>
        ),
        check: () => (tk != null && (tk < 25 || tk > 300) ? t('dm.bad.target') : null),
      },
      {
        key: 'eats', icon: 'plate', title: t('dm.d.eatsQ'),
        body: <DeckChoices name="dm-eats" columns={2} keep auto value={form.eats} onChange={(v) => set('eats', v as Eats)}
          options={EATS.map((e) => ({ value: e, label: t(`dm.eats.${e}`), note: t(`dm.eatsHow.${e}`) }))} />,
        check: () => null,
      },
      {
        key: 'style', icon: 'leaf', title: t('dm.d.styleQ'),
        body: (
          <>
            <DeckChoices name="dm-style" columns={1} keep auto value={form.style} onChange={(v) => set('style', v as Style)}
              options={sr.list.map((x) => ({ value: x, label: t(`dm.style.${x}`), note: t(`dm.styleHow.${x}`) }))} />
            {sr.forced && <p className="deck-note" data-style-forced>{t('up.lowGiForced')}</p>}
            {sr.locked && <LockNote />}
          </>
        ),
        check: () => null,
      },
      {
        key: 'avoid', icon: 'block', title: t('dm.d.avoidQ'), hint: t('dm.d.avoidH'), optional: true,
        body: <DeckPicks name="dm-avoid" label={t('dm.avoidQ')} values={form.avoid} options={AVOIDS.map((a) => ({ value: a, label: t(`dm.avoid.${a}`) }))} onToggle={(v) => set('avoid', toggle(form.avoid, v as Avoid))} />,
        check: () => null,
      },
      {
        key: 'cuisine', icon: 'heart', title: t('dm.d.cuisineQ'), hint: t('dm.d.cuisineH'),
        body: <DeckPicks name="dm-cuisine" label={t('dm.cuisineQ')} values={form.cuisines} options={CUISINES.map((c) => ({ value: c, label: t(`dm.cuisine.${c}`) }))} onToggle={(v) => set('cuisines', toggle(form.cuisines, v as Cuisine))} />,
        check: () => (form.cuisines.length ? null : t('dm.d.needCuisine')),
      },
      {
        key: 'meals', icon: 'clock', title: t('dm.d.mealsQ'),
        body: (
          <>
            <DeckChoices name="dm-meals" chips keep value={String(form.fasting ? 3 : form.meals)} onChange={(v) => setForm((f) => ({ ...f, meals: Number(v), fasting: false }))}
              options={[3, 4, 5, 6].map((n) => ({ value: String(n), label: String(n) }))} />
            <DeckNone id="fasting" label={t('dm.fasting')} on={form.fasting} onChange={(on) => setForm((f) => ({ ...f, fasting: on, ...(on ? { meals: 3 } : {}) }))} />
          </>
        ),
        check: () => null,
      },
      ...(form.sex === 'female' ? [{
        key: 'special', icon: 'heart', title: t('dm.specialQ'),
        body: <DeckChoices name="dm-special" columns={1} keep auto value={form.special} onChange={(v) => set('special', v as Special)}
          options={(['none', 'pregnant', 'breastfeeding'] as Special[]).map((x) => ({ value: x, label: t(`dm.special.${x}`) }))} />,
        check: () => null,
      } satisfies DeckStep] : []),
    ]
    steps[steps.length - 1].next = t('dm.next')
    const finish = () => {
      const at = steps.findIndex((x) => x.check())
      if (at >= 0) { haptic('error'); setDeck((d) => ({ key: d.key + 1, start: at, note: steps[at].check() })); return }
      toTargets()
    }
    return (
      <div className="flex flex-col gap-5" data-diet-builder data-diet-step="about">
        {stepper}
        {!rules.premium && <p className="m-0 flex items-center gap-2 text-[12px] text-muted" data-general-plan><TierBadge tier={rules.tier} />{t('up.generalDiet')}</p>}
        <p className="m-0 text-[13px] text-muted">{t('dm.aboutSub')}</p>
        <StepDeck key={deck.key} name="diet-about" start={deck.start} startNote={deck.note} steps={steps} onFinish={finish} error={bad} />
        {rows.length > 0 && <button type="button" className="link-btn self-center text-[13px]" onClick={() => setStep('plan')}>{t('dm.backToDiet')}</button>}
      </div>
    )
  }

  // Step 2 · Your targets ------------------------------------------------------------------------------------------------------------
  if (step === 'targets' && tg && profile) {
    const kcalNow = num(edit.calories) ?? tg.calories
    const perDay = Math.round(kcalNow - tg.tdee)
    const tk = profile.targetKg
    const weeks = tk && perDay !== 0 && Math.sign(tk - profile.weightKg) === Math.sign(perDay) ? Math.ceil((Math.abs(tk - profile.weightKg) * 7700) / (Math.abs(perDay) * 7)) : null
    const field = (k: 'calories' | 'protein' | 'fats' | 'carbs', unit: string) => {
      const isRest = k === rest
      const v = num(edit[k]) ?? 0
      const kc = k === 'protein' || k === 'carbs' ? v * 4 : k === 'fats' ? v * 9 : null
      const share = kc != null && num(edit.calories) ? Math.round((kc / (num(edit.calories) ?? 1)) * 100) : null
      return (
        <div className="flex items-center justify-between gap-3 border-b border-line-soft py-2.5 last:border-b-0">
          <div className="min-w-0">
            <div className="text-[14px] font-semibold">{t(`dm.${k}`)}</div>
            <div className="text-[12px] text-muted">
              {k === 'protein' && t('dm.perKg', { n: r1(v / profile.weightKg) })}
              {isRest && t('dm.rest')}
              {share != null && <>{k === 'protein' || isRest ? ' · ' : ''}{t('dm.share', { n: share })}</>}
            </div>
          </div>
          {isRest
            ? <span className="text-[16px] font-bold tabular-nums" data-target={k}>{edit[k]} {unit}</span>
            : <span className="flex items-center gap-1.5"><TextInput small inputMode="numeric" className="w-20 text-right" value={edit[k]} onChange={(x) => editTarget(k, x)} ariaLabel={t(`dm.${k}`)} />
                <span className="w-7 text-[12px] text-muted">{unit}</span></span>}
        </div>
      )
    }
    return (
      <div className="flex flex-col gap-5" data-diet-builder data-diet-step="targets">
        {stepper}
        <section className="flex flex-col gap-1.5">
          <p className="m-0 text-[14px]">{t('dm.burns', { bmr: tg.bmr.toLocaleString('en-IN'), tdee: tg.tdee.toLocaleString('en-IN') })}</p>
          <p className="m-0 text-[14px] font-semibold">{t(`dm.lead.${profile.goal}`)} {Math.abs(perDay) < 30 ? t('dm.diffSame') : t(perDay > 0 ? 'dm.diffMore' : 'dm.diffLess', { diff: Math.abs(perDay).toLocaleString('en-IN') })}</p>
          {weeks != null && weeks < 300 && <p className="m-0 text-[13px] text-muted">{t('dm.weeks', { weeks, kg: tk })}</p>}
        </section>
        <section className="card flex flex-col px-4 py-1.5" aria-label={t('dm.perDay')} data-diet-targets>
          {field('calories', 'kcal')}
          {field('protein', 'g')}
          {field('carbs', 'g')}
          {field('fats', 'g')}
          <div className="flex items-center justify-between gap-3 py-2.5 text-[14px]"><span className="font-semibold">{t('dm.fibre')}</span><span className="tabular-nums">{Math.round(((num(edit.calories) ?? tg.calories) / 1000) * 14)} g</span></div>
          <div className="flex items-center justify-between gap-3 border-t border-line-soft py-2.5 text-[14px]"><span className="font-semibold">{t('dm.water')}</span><span className="tabular-nums">{(tg.waterMl / 1000).toLocaleString('en-IN', { maximumFractionDigits: 2 })} L</span></div>
        </section>
        {tg.notes.map((n) => <Notice key={n}>{t(`dm.notes.${n}`)}</Notice>)}
        <p className="m-0 text-[12px] text-muted">{t('dm.health')}</p>
        <section className="flex flex-col gap-2">
          <h3 className="m-0 text-[14px] font-bold">{t('dm.menuQ')}</h3>
          <Pills items={[{ v: 'same', label: t('dm.menu.same') }, ...(rules.premium ? [{ v: 'week', label: t('dm.menu.week') }] : [])]} value={weekly && rules.premium ? 'week' : 'same'} onChange={(v) => setWeekly(v === 'week')} label={t('dm.menuQ')} />
          {!rules.premium && <LockNote />}
        </section>
        {bad && <Notice tone="error">{bad}</Notice>}
        <button type="button" className="btn-gold" onClick={() => { const x = fixTargets(); if (x) makeIt(x) }} data-diet-make>{t('dm.make')}</button>
        {rows.length > 0 && <button type="button" className="btn" onClick={() => { if (fixTargets()) setStep('plan') }}>{t('dm.keepMeals')}</button>}
      </div>
    )
  }

  // Step 3 · Your diet ---------------------------------------------------------------------------------------------------------------
  const shown = dayRows(rows, weekly ? day : 0)
  const tot = sum(shown)
  const target = tg ?? { calories: initial?.calories_target ?? 2000, protein: Math.round(((initial?.calories_target ?? 2000) * 0.25) / 4), carbs: Math.round(((initial?.calories_target ?? 2000) * 0.48) / 4), fats: Math.round(((initial?.calories_target ?? 2000) * 0.27) / 9), fibre: 28 }
  const bars = [
    { k: 'calories', label: t('own.kcal'), v: tot.calories, max: target.calories, unit: '' },
    { k: 'protein', label: t('own.protein'), v: tot.protein, max: target.protein, unit: ' g' },
    { k: 'carbs', label: t('own.carbs'), v: tot.carbs, max: target.carbs, unit: ' g' },
    { k: 'fats', label: t('own.fats'), v: tot.fats, max: target.fats, unit: ' g' },
    { k: 'fibre', label: t('dm.fibre'), v: tot.fibre, max: target.fibre, unit: ' g' },
  ]
  const meals = [...new Set([...MEAL_ORDER, ...lists.meals, ...shown.map((r) => r.meal)])].filter((m) => shown.some((r) => r.meal === m))
  const add = (f: Food) => {
    haptic('tap')
    const q0 = Number(f.serving_qty ?? f.quantity)
    setRows((xs) => [...xs, { weekday: weekly ? day : 0, meal, meal_time: MEAL_TIME[meal] ?? null, food_id: f.id, item_name: f.name, quantity: q0, unit: f.unit, ...scaled(f, q0), base: f }])
  }
  const setQty = (r0: Row, v: string) => setRows((xs) => xs.map((r) => {
    if (r !== r0) return r
    const qty = num(v)
    const base = r.base ?? (r.food_id ? byId.get(r.food_id) ?? null : null)
    return base && qty ? { ...r, quantity: qty, base, ...scaled(base, qty) } : { ...r, quantity: qty }
  }))
  const found = q.trim().length < 2 ? [] : foods.filter((f) => fits(f, prefs) && !foodRules(f, guard).some((r) => r.level === 'critical') && f.name.toLowerCase().includes(q.trim().toLowerCase())).slice(0, 20)
  const swapRow = swap == null ? null : rows[swap]
  // The diet check: their health rules, food combinations and protein quality, on what they have now.
  const findings = checkDiet(rows, guard, foods, tg ? { calories: tg.calories, protein: tg.protein, carbs: tg.carbs, fats: tg.fats } : null)
  const boost = () => { const r = boostRow(rows); if (r) setRows((xs) => [...xs, r]); return r?.item_name ?? null }
  const fix = (fd: Finding) => {
    haptic('success')
    if (fd.fix === 'boost') { boost(); return }
    const at = new Set(fd.rows ?? [])
    if (fd.fix === 'remove') setRows((xs) => xs.filter((_, i) => !at.has(i)))
    if (fd.fix === 'swap') setRows((xs) => xs.flatMap((r, i) => (at.has(i) ? (swapOut(r) ? [swapOut(r)!] : []) : [r])))
  }
  // A recipe for a meal, weighed for its calories and macros.
  const recipeLink = (m: string, x: ReturnType<typeof sum>, names: string[]) => `/app/recipe-maker?meal=${encodeURIComponent(m)}&kcal=${Math.round(x.calories)}&p=${Math.round(x.protein)}&c=${Math.round(x.carbs)}&f=${Math.round(x.fats)}&foods=${encodeURIComponent(names.join('|').slice(0, 300))}`
  return (
    <div className="flex flex-col gap-5" data-diet-builder data-diet-step="plan">
      {stepper}
      {profile && (
        <div className="flex flex-wrap items-center justify-between gap-2">
          <p className="m-0 text-[13px] text-muted">{t('dm.madeFor', { eats: t(`dm.eats.${profile.eats}`), style: t(`dm.style.${profile.style}`), kcal: target.calories.toLocaleString('en-IN') })}</p>
          <button type="button" className="btn btn-sm" onClick={() => { const s = seed + 1; setSeed(s); if (tg) makeIt(tg, s) }} data-diet-remake><Icon name="shuffle" size={15} />{t('dm.remake')}</button>
        </div>
      )}
      {weekly && (
        <div role="tablist" aria-label={t('dm.days')} className="grid grid-cols-7 gap-1">
          {[1, 2, 3, 4, 5, 6, 7].map((d) => (
            <button key={d} type="button" role="tab" aria-selected={day === d} onClick={() => { haptic('select'); setDay(d) }}
              className={`rounded-xl border py-2 text-[12px] font-semibold ${day === d ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t(`plan.wd${d}`)}</button>
          ))}
        </div>
      )}
      <section className="card sticky top-0 z-10 flex flex-col gap-2 p-3.5" aria-label={weekly ? t('dm.dayTotal') : t('own.totals')} data-diet-totals>
        {bars.map((b) => (
          <div key={b.k} className="flex flex-col gap-1">
            <div className="flex items-baseline justify-between text-[12px]"><span className="font-semibold">{b.label}</span>
              <span className="tabular-nums text-muted">{Math.round(b.v)} / {Math.round(b.max)}{b.unit}</span></div>
            <div className="h-1.5 overflow-hidden rounded-full bg-surface-3" aria-hidden="true">
              <div className={`h-full rounded-full ${b.v > b.max * 1.1 && b.k !== 'fibre' && b.k !== 'protein' ? 'bg-red' : 'bg-gold'}`} style={{ width: `${Math.min(1, b.v / Math.max(b.max, 1)) * 100}%`, transition: 'width .4s ease' }} />
            </div>
          </div>
        ))}
      </section>
      {meals.map((m) => {
        const mine = shown.filter((r) => r.meal === m)
        const s = sum(mine)
        return (
          <section key={m} className="card overflow-hidden" aria-label={m} data-own-meal={m}>
            <div className="flex flex-wrap items-baseline justify-between gap-2 border-b border-line px-4 py-3">
              <h3 className="m-0 text-[15px] font-bold">{mealName(m)}</h3>
              <span className="text-[12px] tabular-nums text-muted">{Math.round(s.calories)} kcal · {r1(s.protein)} g {t('own.proteinShort')}</span>
              <Link to={recipeLink(m, s, mine.map((r) => r.item_name))} className="w-full text-[12px] font-semibold text-gold no-underline" data-meal-recipe={m}>{t('rm.forMeal')}</Link>
            </div>
            <ul className="m-0 flex list-none flex-col p-0">
              {mine.map((r) => {
                const idx = rows.indexOf(r)
                return (
                  <li key={idx} className="flex flex-col gap-2 border-b border-line-soft px-4 py-2.5 last:border-b-0" data-diet-item={r.item_name}>
                    <div className="flex items-start justify-between gap-3">
                      <div className="min-w-0 flex-1">
                        <div className="text-[14px] font-semibold">{r.item_name}</div>
                        <div className="text-[12px] tabular-nums text-muted">{Math.round(r.calories)} kcal · P {r1(r.protein)} · C {r1(r.carbs)} · F {r1(r.fats)}</div>
                      </div>
                      <button type="button" className="icon-btn" aria-label={t('own.remove', { name: r.item_name })} onClick={() => setRows((xs) => xs.filter((x) => x !== r))}><Icon name="trash" size={16} /></button>
                    </div>
                    <div className="flex items-center gap-2">
                      <TextInput small inputMode="decimal" className="w-20" value={r.quantity == null ? '' : String(r.quantity)} onChange={(v) => setQty(r, v)} ariaLabel={`${r.item_name} ${r.unit ?? ''}`} />
                      <span className="text-[12px] text-muted">{r.unit}</span>
                      <button type="button" className="btn btn-sm ml-auto" onClick={() => setSwap(idx)} aria-label={t('dm.swapTitle', { name: r.item_name })}><Icon name="shuffle" size={15} />{t('dm.swap')}</button>
                    </div>
                  </li>
                )
              })}
            </ul>
          </section>
        )
      })}
      {findings.length > 0 && (
        <section className="card flex flex-col gap-2 p-4" aria-label={t('ai.checkTitle')} data-diet-check>
          <h3 className="m-0 text-[15px] font-bold">{t('ai.checkTitle')}</h3>
          <ul className="m-0 flex list-none flex-col gap-2 p-0">
            {findings.slice(0, 12).map((fd) => (
              <li key={fd.id} className="flex items-start justify-between gap-2 border-b border-line-soft pb-2 last:border-b-0" data-finding={fd.level}>
                <span className="flex min-w-0 items-start gap-2 text-[13px] leading-snug">
                  <span className={`chip shrink-0 text-[10px] ${fd.level === 'critical' ? 'chip-red' : fd.level === 'warning' ? 'chip-amber' : ''}`}>{t(`ai.level.${fd.level}`)}</span>{fd.text}
                </span>
                {fd.fix && fd.fix !== 'none' && <button type="button" className="btn btn-sm shrink-0" onClick={() => fix(fd)} data-fix={fd.fix}>{t(`ai.fix.${fd.fix}`)}</button>}
              </li>
            ))}
          </ul>
        </section>
      )}
      <DietAssistant foods={foods} guard={guard} rules={rules} rows={rows} setRows={setRows} prefs={prefs} day={weekly ? day : 0} swapOut={swapOut} boostRow={boostRow}
        onPrefs={(k, words) => setExtra((e) => ({ ...e, [k]: [...new Set([...e[k], ...words])] }))} />
      <section className="flex flex-col gap-2">
        <h3 className="m-0 text-[14px] font-bold">{weekly ? t('dm.addToDay', { day: t(`plan.wd${day}`) }) : t('own.addTo')}</h3>
        <Pills items={lists.meals.map((m) => ({ v: m, label: mealName(m) }))} value={meal} onChange={setMeal} label={t('own.addTo')} />
        <div className="flex items-center gap-2">
          <TextInput value={q} onChange={setQ} placeholder={t('own.searchFood')} ariaLabel={t('own.searchFood')} />
          <button type="button" className="icon-btn shrink-0" aria-label={t('scan.title')} onClick={() => setScanning((v) => !v)} data-scan-food><Icon name="barcode" size={18} /></button>
        </div>
        {scanning && <div className="rounded-2xl border border-line bg-surface-2 p-3"><BarcodeAdd onFood={(food) => { setScanning(false); add(food) }} /></div>}
        {found.length > 0 && (
          <ul className="m-0 flex max-h-64 list-none flex-col overflow-y-auto rounded-2xl border border-line bg-surface-2 p-0" data-food-results>
            {found.map((f) => (
              <li key={f.id}>
                <button type="button" className="flex w-full items-center justify-between gap-3 border-b border-line-soft px-3 py-2.5 text-left" onClick={() => add(f)}>
                  <span className="min-w-0"><span className="block text-[14px] font-semibold">{f.name}</span>
                    <span className="text-[12px] text-muted">{Number(f.quantity)} {f.unit} · {Math.round(Number(f.calories))} kcal · {r1(Number(f.protein))} g {t('own.proteinShort')}</span></span>
                  <Icon name="plus" size={18} />
                </button>
              </li>
            ))}
          </ul>
        )}
        {q.trim().length >= 2 && found.length === 0 && <p className="m-0 text-[13px] text-muted">{t('own.noFood')}</p>}
      </section>
      {rows.length > 0 && (
        <section className="flex flex-col gap-2 border-t border-line pt-4">
          <label className="flex flex-col gap-1 text-[13px] font-semibold">{t('own.name')}
            <TextInput value={name} onChange={setName} placeholder={t('own.myDietName', { goal: t(`dm.goalShort.${profile?.goal ?? goalFromPlan(initial?.goal) ?? 'maintain'}`) })} maxLength={80} /></label>
          {err && <Notice tone="error">{err}</Notice>}
          <button type="button" className="btn-gold" disabled={save.isPending} onClick={() => { setErr(null); save.mutate() }} data-save-diet>
            {save.isPending ? t('own.saving') : t('own.saveDiet')}
          </button>
          <p className="m-0 text-[12px] text-muted">{weekly ? t('dm.saveNoteWeek') : t('own.saveDietNote')}</p>
        </section>
      )}
      {!profile && <button type="button" className="link-btn self-center text-[13px]" onClick={() => setStep('about')}>{t('dm.fromMe')}</button>}
      <SwapSheet row={swapRow} foods={foods} prefs={prefs} guard={guard} onClose={() => setSwap(null)} onPick={(f, qty) => {
        if (swap == null) return
        haptic('success')
        setRows((xs) => xs.map((r, i) => (i === swap ? { ...r, food_id: f.id, item_name: f.name, quantity: qty, unit: f.unit, ...scaled(f, qty), base: f } : r)))
        setSwap(null)
      }} />
    </div>
  )
}

/** Like foods at about the same calories, and a search for any food that fits how they eat. */
function SwapSheet({ row, foods, prefs, guard, onClose, onPick }: { row: Row | null; foods: Food[]; prefs: DietProfile; guard: Guard; onClose: () => void; onPick: (f: Food, qty: number) => void }) {
  const { t } = useTranslation()
  const [q, setQ] = useState('')
  const like = useMemo(() => (row ? swapsFor(foods, row, prefs, undefined, guard) : []), [row, foods, prefs, guard])
  const kcal = row ? Math.max(30, Number(row.calories)) : 0
  const list = q.trim().length >= 2
    ? foods.filter((f) => f.id !== row?.food_id && fits(f, prefs) && !foodRules(f, guard).some((r) => r.level === 'critical') && f.name.toLowerCase().includes(q.trim().toLowerCase())).slice(0, 20).map((f) => ({ f, qty: matchQty(f, kcal) }))
    : like.map(({ f, qty }) => ({ f, qty }))
  return (
    <Sheet open={!!row} onClose={() => { setQ(''); onClose() }} title={row ? t('dm.swapTitle', { name: row.item_name }) : ''}>
      {row && (
        <div className="flex flex-col gap-3" data-swap-sheet>
          <p className="m-0 text-[13px] text-muted">{t('dm.swapSub', { kcal: Math.round(Number(row.calories)) })}</p>
          <TextInput value={q} onChange={setQ} placeholder={t('dm.swapSearch')} ariaLabel={t('dm.swapSearch')} />
          {list.length === 0 && <p className="m-0 text-[13px] text-muted">{q.trim().length >= 2 ? t('own.noFood') : t('dm.noSwap')}</p>}
          <ul className="m-0 flex list-none flex-col p-0" data-swap-results>
            {list.map(({ f, qty }) => {
              const x = scaled(f, qty)
              return (
                <li key={f.id}>
                  <button type="button" className="flex w-full items-center justify-between gap-3 border-b border-line-soft py-2.5 text-left" onClick={() => { setQ(''); onPick(f, qty) }}>
                    <span className="min-w-0"><span className="block text-[14px] font-semibold">{f.name}</span>
                      <span className="text-[12px] tabular-nums text-muted">{qty} {f.unit} · {Math.round(x.calories)} kcal · P {r1(x.protein)} · C {r1(x.carbs)} · F {r1(x.fats)}</span></span>
                    <Icon name="chevronRight" size={16} />
                  </button>
                </li>
              )
            })}
          </ul>
        </div>
      )}
    </Sheet>
  )
}

/** The diet assistant: plain requests change the diet ("no brinjal", "allergic to prawns", "I love paneer", "swap rice for
 *  millet", "more protein"), answer "can I eat …?" from their health rules, and keep the rest as a note for their coach. */
function DietAssistant({ foods, guard, rules, rows, setRows, prefs, day, swapOut, boostRow, onPrefs }: {
  foods: Food[]; guard: Guard; rules: Rules; rows: Row[]; setRows: (xs: Row[]) => void; prefs: DietProfile; day: number
  swapOut: (r: Row) => Row | null; boostRow: (xs: Row[]) => Row | null; onPrefs: (k: 'allergies' | 'dislikes' | 'likes', words: string[]) => void
}) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const [text, setText] = useState('')
  const [msgs, setMsgs] = useState<{ me: boolean; text: string }[]>([])
  const [open, setOpen] = useState(false)
  const keep = useMutation({
    mutationFn: (p: Parameters<typeof saveFoodPrefs>[0]) => saveFoodPrefs(p),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['health-check'] }),
  })
  const h = rules.h
  const inDay = (r: Row) => (day === 0 ? true : r.weekday === day || r.weekday === 0)
  const fOf = (r: Row) => r.base ?? ({ name: r.item_name } as Food)
  const near: Record<string, string[]> = { grain: ['grain', 'bread'], bread: ['bread', 'grain', 'tiffin'], tiffin: ['tiffin', 'bread'], dal: ['dal', 'protein'], protein: ['protein', 'dal'], curry: ['curry', 'veg'], veg: ['veg', 'curry'], fruit: ['fruit'], dairy: ['dairy', 'protein'], nuts: ['nuts'] }
  const put = (r: Row, f: Food): Row => { const qty = matchQty(f, Math.max(30, Number(r.calories))); return { ...r, food_id: f.id, item_name: f.name, quantity: qty, unit: f.unit, ...scaled(f, qty), base: f } }
  const send = () => {
    const said = text.trim()
    if (!said) return
    haptic('tap')
    let cur = rows
    const replies: string[] = []
    // Likes and dislikes that name no food ("I prefer dinner before 8 pm") are notes for the coach.
    const asks = parse(said).map((a) => ((a.kind === 'like' || a.kind === 'dislike') && !a.words.some((w) => foodsNamed(foods, w).length > 0) ? { kind: 'note' as const, text: said.slice(0, 300) } : a))
    for (const a of asks) {
      if (a.kind === 'allergy' || a.kind === 'dislike') {
        const k = a.kind === 'allergy' ? 'allergies' : 'dislikes'
        onPrefs(k, a.words)
        keep.mutate({ [k]: [...new Set([...(h?.[k] ?? []), ...a.words])] })
        let n = 0
        cur = cur.flatMap((r) => {
          if (!a.words.some((w) => matches(fOf(r), w))) return [r]
          n++
          const alt = swapOut(r)
          return alt && !a.words.some((w) => matches(fOf(alt), w)) ? [alt] : []
        })
        replies.push(t(a.kind === 'allergy' ? (n ? 'ai.allergy' : 'ai.allergyNone') : (n ? 'ai.dislike' : 'ai.dislikeNone'), { words: a.words.join(', '), count: n }))
      } else if (a.kind === 'like') {
        onPrefs('likes', a.words)
        keep.mutate({ likes: [...new Set([...(h?.likes ?? []), ...a.words])] })
        const done: string[] = []
        for (const w of a.words) {
          const f = foodsNamed(foods, w).find((x) => allowed(x, guard) && fits(x, prefs))
          if (!f) continue
          const cats = near[f.category ?? ''] ?? [f.category ?? '']
          const idx = cur.findIndex((r) => inDay(r) && cats.includes(r.base?.category ?? '') && r.food_id !== f.id)
          if (idx < 0) continue
          done.push(`${f.name} (${mealName(cur[idx].meal)})`)
          cur = cur.map((r, i) => (i === idx ? put(r, f) : r))
        }
        replies.push(done.length ? t('ai.likeIn', { foods: done.join(', ') }) : t('ai.like', { words: a.words.join(', ') }))
      } else if (a.kind === 'swap') {
        const to = a.to ? foodsNamed(foods, a.to).find((x) => allowed(x, guard) && fits(x, prefs)) : null
        if (a.to && !to) { replies.push(t('ai.cantSwapTo', { food: a.to })); continue }
        let n = 0
        cur = cur.map((r) => {
          if (!inDay(r) || !matches(fOf(r), a.from)) return r
          n++
          return to ? put(r, to) : swapOut(r) ?? r
        })
        replies.push(n ? t('ai.swapped', { from: a.from, to: to?.name ?? t('ai.likeFood'), count: n }) : t('ai.notFound', { food: a.from }))
      } else if (a.kind === 'more_protein') {
        const b = boostRow(cur)
        if (b) cur = [...cur, b]
        replies.push(b ? t('ai.protein', { food: b.item_name }) : t('ai.noBoost'))
      } else if (a.kind === 'less_carbs') {
        let n = 0
        cur = cur.map((r) => {
          if (!inDay(r) || !['grain', 'bread', 'tiffin'].includes(r.base?.category ?? '') || !r.base || r.quantity == null) return r
          n++
          const qty = Math.max(Number(r.base.quantity) * 0.5, Math.round(r.quantity * 0.75 * 2) / 2)
          return { ...r, quantity: qty, ...scaled(r.base, qty) }
        })
        const b = boostRow(cur)
        if (b) cur = [...cur, b]
        replies.push(t('ai.lessCarbs', { count: n }) + (b ? ' ' + t('ai.protein', { food: b.item_name }) : ''))
      } else if (a.kind === 'less_oil') {
        const n = cur.filter((r) => inDay(r) && r.base?.category === 'fat').length
        cur = cur.filter((r) => !(inDay(r) && r.base?.category === 'fat'))
        replies.push(t('ai.lessOil', { count: n }))
      } else if (a.kind === 'question') {
        for (const x of answer(foods, a.words, guard)) replies.push(x.lines.length ? `${x.food}: ${x.lines.join(' ')}` : t('ai.fine', { food: x.food }))
      } else {
        keep.mutate({ food_notes: [h?.food_notes, a.text].filter(Boolean).join('\n').slice(0, 1000) })
        replies.push(t('ai.noted'))
      }
    }
    if (cur !== rows) setRows(cur)
    setMsgs((m) => [...m, { me: true, text: said }, ...replies.map((r) => ({ me: false, text: r }))].slice(-12))
    setText('')
  }
  return (
    <section className="card flex flex-col gap-3 p-4" aria-label={t('ai.title')} data-diet-assistant>
      <button type="button" className="flex items-center justify-between gap-2 text-left" onClick={() => setOpen((v) => !v)} aria-expanded={open}>
        <span className="flex flex-col gap-0.5"><span className="text-[15px] font-bold">{t('ai.title')}</span><span className="text-[12px] text-muted">{t('ai.sub')}</span></span>
        <Icon name="chat" size={20} />
      </button>
      {open && <>
        {msgs.length === 0 && <p className="m-0 text-[12px] text-muted">{t('ai.examples')}</p>}
        <ul className="m-0 flex list-none flex-col gap-1.5 p-0" data-ai-msgs>
          {msgs.map((m, i) => <li key={i} className={`max-w-[85%] rounded-2xl px-3 py-2 text-[13px] leading-snug ${m.me ? 'self-end bg-gold text-on-gold' : 'self-start bg-surface-2'}`} data-ai-msg={m.me ? 'me' : 'ai'}>{m.text}</li>)}
        </ul>
        <form className="flex gap-2" onSubmit={(e) => { e.preventDefault(); send() }}>
          <TextInput small value={text} onChange={setText} ariaLabel={t('ai.ask')} placeholder={t('ai.ask')} maxLength={300} />
          <button type="submit" className="btn btn-sm shrink-0" data-ai-send>{t('ai.send')}</button>
        </form>
        <p className="m-0 text-[11px] text-muted">{t('ai.saveNote')}</p>
      </>}
    </section>
  )
}
