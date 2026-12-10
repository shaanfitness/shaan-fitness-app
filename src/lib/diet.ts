import type { Food } from '../db/training'
import { allowed, favour, proteinQuality, usableProtein, type Guard } from './nutrition'

// Diets made from a person: their daily targets (Mifflin–St Jeor for the body's resting needs, times how active they
// are, then the goal), and a day (or a week) of meals from the food list that fits how they eat, the style of diet,
// what they avoid and the cuisines they like, with portions worked out to hit the calories and protein. Any food can
// be swapped for a like one at the same calories.

export type Sex = 'male' | 'female' | 'other'
export type Activity = 'sedentary' | 'light' | 'moderate' | 'active' | 'athlete'
export type DietGoal = 'lose' | 'recomp' | 'maintain' | 'muscle' | 'gain'
export type Pace = 'slow' | 'steady' | 'fast'
export type Eats = 'anything' | 'nonveg' | 'pescatarian' | 'egg' | 'veg' | 'vegan' | 'jain' | 'halal'
export type Style = 'balanced' | 'highprotein' | 'lowcarb' | 'keto' | 'mediterranean' | 'lowgi' | 'paleo'
export type Avoid = 'gluten' | 'dairy' | 'nuts' | 'peanut' | 'soy' | 'egg' | 'fish' | 'shellfish'
export type Cuisine = 'south' | 'north' | 'global'
export type Special = 'none' | 'pregnant' | 'breastfeeding'
export interface DietProfile {
  age: number; sex: Sex; heightCm: number; weightKg: number; targetKg?: number | null; activity: Activity; goal: DietGoal; pace: Pace
  eats: Eats; style: Style; avoid: Avoid[]; cuisines: Cuisine[]; meals: number; fasting: boolean; special: Special
}
export interface Targets { bmr: number; tdee: number; calories: number; protein: number; carbs: number; fats: number; fibre: number; waterMl: number; notes: string[] }

export const ACTIVITY: Record<Activity, number> = { sedentary: 1.2, light: 1.375, moderate: 1.55, active: 1.725, athlete: 1.9 }
const DELTA: Record<DietGoal, Record<Pace, number>> = {
  lose: { slow: -250, steady: -500, fast: -750 }, recomp: { slow: -150, steady: -250, fast: -350 }, maintain: { slow: 0, steady: 0, fast: 0 },
  muscle: { slow: 150, steady: 250, fast: 400 }, gain: { slow: 250, steady: 400, fast: 600 },
}
const PROTEIN_PER_KG: Record<DietGoal, number> = { lose: 1.8, recomp: 2.2, maintain: 1.4, muscle: 1.8, gain: 1.6 }
/** Building muscle on the way down to a lower goal weight: a lean cut (deficits like losing fat, protein high). */
const LEAN_CUT: Record<Pace, number> = { slow: -250, steady: -400, fast: -550 }

/** The goal the numbers follow, from the goal and the goal weight: building muscle with a goal weight below the
 *  current one is a lean cut that keeps building muscle; losing fat with a higher goal weight is a recomposition; and
 *  so on. Notes say why, so the screen can explain it. */
export function goalPlan(p: Pick<DietProfile, 'goal' | 'pace' | 'weightKg' | 'targetKg'>): { goal: DietGoal; delta: number; note: string | null } {
  const tk = p.targetKg && p.targetKg >= 25 && p.targetKg <= 300 ? p.targetKg : null
  const diff = tk == null ? 0 : tk - p.weightKg
  if (tk != null && p.goal === 'muscle' && diff < -1) return { goal: 'recomp', delta: LEAN_CUT[p.pace], note: 'muscleCut' }
  if (tk != null && p.goal === 'recomp' && diff < -3) return { goal: 'recomp', delta: LEAN_CUT[p.pace], note: 'recompCut' }
  if (tk != null && p.goal === 'lose' && diff > 1) return { goal: 'recomp', delta: DELTA.recomp[p.pace], note: 'loseUp' }
  if (tk != null && p.goal === 'gain' && diff < -1) return { goal: 'lose', delta: DELTA.lose[p.pace], note: 'gainDown' }
  if (tk != null && p.goal === 'maintain' && Math.abs(diff) > 1) return diff < 0 ? { goal: 'lose', delta: DELTA.lose.slow, note: 'maintainMove' } : { goal: 'muscle', delta: DELTA.muscle.slow, note: 'maintainMove' }
  return { goal: p.goal, delta: DELTA[p.goal][p.pace], note: p.goal === 'recomp' ? 'recomp' : null }
}
const r10 = (n: number) => Math.round(n / 10) * 10

/** Daily targets. Notes say what was held back and why (under 18, pregnancy, a safe floor). */
export function dietTargets(p: DietProfile): Targets {
  const notes: string[] = []
  const s = p.sex === 'male' ? 5 : p.sex === 'female' ? -161 : -78
  const bmr = Math.round(10 * p.weightKg + 6.25 * p.heightCm - 5 * p.age + s)
  const tdee = Math.round(bmr * ACTIVITY[p.activity])
  const plan = goalPlan(p)
  let delta = plan.delta
  if (plan.note) notes.push(plan.note)
  if (p.age < 18 && delta < 0) { delta = 0; notes.push('teen') }
  if (p.special !== 'none') {
    if (delta < 0) delta = 0
    delta += p.special === 'pregnant' ? 300 : 400
    notes.push(p.special)
  }
  let calories = tdee + delta
  const floor = Math.max(Math.round(bmr * 1.05), p.sex === 'male' ? 1500 : 1200)
  if (delta < 0 && calories < floor) { calories = floor; notes.push('floor') }
  calories = r10(calories)
  // Protein by a healthy reference weight when body weight is well above it (BMI over 27).
  const h = p.heightCm / 100
  const refW = p.weightKg / (h * h) > 27 ? 25 * h * h : p.weightKg
  let gkg = PROTEIN_PER_KG[plan.goal]
  if (p.style === 'highprotein') gkg = Math.min(2.2, gkg + 0.4)
  if (p.style === 'keto') gkg = Math.min(gkg, 1.8)
  if (p.special !== 'none') gkg = Math.max(gkg, 1.2)
  let protein = Math.round(refW * gkg)
  protein = Math.min(protein, Math.round((calories * 0.4) / 4))
  let fats: number, carbs: number
  const fatPct: Record<Style, number> = { balanced: 0.27, highprotein: 0.25, lowcarb: 0, keto: 0, mediterranean: 0.35, lowgi: 0.3, paleo: 0 }
  if (p.style === 'keto') { carbs = 30; fats = Math.round((calories - protein * 4 - carbs * 4) / 9) }
  else if (p.style === 'lowcarb') { carbs = Math.round((calories * 0.22) / 4); fats = Math.round((calories - protein * 4 - carbs * 4) / 9) }
  else if (p.style === 'paleo') { carbs = Math.round((calories * 0.3) / 4); fats = Math.round((calories - protein * 4 - carbs * 4) / 9) }
  else { fats = Math.round((calories * fatPct[p.style]) / 9); carbs = Math.round((calories - protein * 4 - fats * 9) / 4) }
  carbs = Math.max(0, carbs)
  return { bmr, tdee, calories, protein, carbs, fats, fibre: Math.round((calories / 1000) * 14), waterMl: Math.round((p.weightKg * 35) / 250) * 250, notes }
}

// Which foods fit --------------------------------------------------------------------------------------------------------------
type F = Food & { category?: string | null; meals?: string | null; cuisine?: string | null; tags?: string[] | null }
const tagsOf = (f: F) => new Set(f.tags ?? [])
const carbShare = (f: F) => (Number(f.calories) > 0 ? (Number(f.carbs) * 4) / Number(f.calories) : 0)
const carbsPer100 = (f: F) => (f.unit === 'g' || f.unit === 'ml' ? (Number(f.carbs) / (Number(f.quantity) || 100)) * 100 : Number(f.carbs))

/** Can this person eat it at all (how they eat, what they avoid, their diet style)? */
export function fits(f: F, p: Pick<DietProfile, 'eats' | 'avoid' | 'style'>): boolean {
  const t = tagsOf(f)
  const meatish = t.has('meat') || t.has('fish') || t.has('shellfish')
  switch (p.eats) {
    case 'halal': if (t.has('pork') || t.has('alcohol')) return false; break
    case 'pescatarian': if (t.has('meat')) return false; break
    case 'egg': if (meatish) return false; break
    case 'veg': if (meatish || t.has('egg') || !f.is_veg) return false; break
    case 'vegan': if (meatish || t.has('egg') || t.has('dairy') || t.has('honey') || !f.is_veg) return false; break
    case 'jain': if (meatish || t.has('egg') || t.has('root') || !f.is_veg) return false; break
    default: break
  }
  for (const a of p.avoid) if (t.has(a)) return false
  const c = f.category ?? ''
  switch (p.style) {
    case 'keto':
      if (c === 'veg') { if (carbsPer100(f) > 7) return false }
      else if (carbShare(f) > 0.2) return false
      if (['grain', 'bread', 'tiffin', 'fruit', 'dal'].includes(c) && !/berr|avocado|strawberr/i.test(f.name)) return false
      break
    case 'lowcarb': if (carbShare(f) > 0.5 && !['veg', 'fruit'].includes(c)) return false; break
    case 'lowgi': if (t.has('highgi') || t.has('sugar')) return false; break
    case 'paleo':
      if (['grain', 'bread', 'tiffin', 'dal'].includes(c) || t.has('dairy') || t.has('sugar') || t.has('soy') || t.has('gluten') || t.has('peanut')) return false
      if (/sprout|chana|bean|hummus|falafel|rice cake|corn|peas/i.test(f.name)) return false   // pulses and grains
      break
    default: break
  }
  return true
}
/** Foods the maker may put in a made diet (whole foods and home dishes; not sweets, junk, fried food or drinks with sugar). */
const makeable = (f: F) => {
  const t = tagsOf(f), c = f.category ?? ''
  if (!c || ['sweet', 'snack', 'meal', 'ingredient'].includes(c)) return /roasted chana|makhana|popcorn|sprouts|rice cakes/i.test(f.name) && c === 'snack'
  if (t.has('fried') || t.has('alcohol') || (t.has('sugar') && c !== 'fruit')) return false
  if (c === 'drink' && !/green tea|black coffee|coconut water|buttermilk|protein shake|smoothie/i.test(f.name)) return false
  return f.active !== false
}

// Portions ----------------------------------------------------------------------------------------------------------------------
const COUNT_UNITS = new Set(['piece', 'slice', 'pieces'])
/** How much of a food a meal may have, in the food's own unit: [least, most, step]. */
export function portionRange(f: F): [number, number, number] {
  const q = Number(f.quantity), u = f.unit, c = f.category ?? ''
  if (u === 'g' || u === 'ml') {
    const R: Record<string, [number, number, number]> = {
      grain: [80, 300, 10], dal: [100, 300, 10], protein: [60, 220, 10], dairy: [100, 400, 10], veg: [80, 250, 10], fruit: [80, 300, 10],
      nuts: [10, 40, 5], fat: [5, 20, 5], tiffin: [30, 250, 10], condiment: [15, 45, 5], curry: [100, 250, 10], drink: [100, 300, 10], snack: [20, 60, 5],
    }
    if (/whey|protein powder/i.test(f.name)) return [0.5, 2, 0.5]
    if (/oats \(dry\)|muesli|cornflakes|granola/i.test(f.name)) return [30, 90, 10]
    if (/soya chunks \(dry\)/i.test(f.name)) return [20, 60, 10]
    if (/dates|raisins/i.test(f.name)) return [15, 40, 5]
    if (/cheese|feta|mozzarella/i.test(f.name)) return [20, 60, 10]
    if (/coconut milk/i.test(f.name)) return [30, 200, 10]
    if (/coconut, fresh/i.test(f.name)) return [15, 40, 5]
    if (/paneer|tofu|tempeh|cottage/i.test(f.name)) return [50, 200, 10]
    return R[c] ?? [Math.max(10, q / 2), q * 3, 10]
  }
  if (COUNT_UNITS.has(u)) {
    if (q > 1) return [q, q * 2, q]                       // "5 pieces" and the like: whole servings
    if (/idli/i.test(f.name)) return [2, 5, 1]
    if (/egg white/i.test(f.name)) return [2, 6, 1]
    if (/egg/i.test(f.name)) return [1, 4, 1]
    if (c === 'bread') return [1, 4, 1]
    if (c === 'fruit') return [1, 2, 1]
    return [1, 3, 1]
  }
  if (u === 'tsp' || u === 'tbsp') return [0.5, 3, 0.5]
  if (u === 'scoop') return [0.5, 2, 0.5]
  if (c === 'protein' || c === 'tiffin') return [0.5, 2, 0.5]
  return [0.5, 2.5, 0.5]                                  // cup, bowl, glass, serving, plate, jar, can, pack
}
const snap = (v: number, [lo, hi, step]: [number, number, number]) => Math.min(hi, Math.max(lo, Math.round(v / step) * step))
const per = (f: F) => {
  const q = Number(f.quantity) || 1
  return { kcal: Number(f.calories) / q, p: Number(f.protein) / q, c: Number(f.carbs) / q, fat: Number(f.fats) / q, fi: Number(f.fibre) / q }
}
const r1 = (n: number) => Math.round(n * 10) / 10

export interface MadeRow {
  weekday: number; meal: string; meal_time: string | null; food_id: string; item_name: string; quantity: number; unit: string
  calories: number; protein: number; carbs: number; fats: number; fibre: number; role: Role
}
type Role = 'main' | 'protein' | 'side' | 'extra'
export function rowFor(f: F, qty: number, meal: string, time: string | null, weekday: number, role: Role): MadeRow {
  const x = per(f)
  return { weekday, meal, meal_time: time, food_id: f.id, item_name: f.name, quantity: qty, unit: f.unit, role,
    calories: r1(x.kcal * qty), protein: r1(x.p * qty), carbs: r1(x.c * qty), fats: r1(x.fat * qty), fibre: r1(x.fi * qty) }
}

// Meals ----------------------------------------------------------------------------------------------------------------------------
type Slot = { meal: string; time: string; share: number; kind: 'b' | 'l' | 'd' | 's' }
export function mealSlots(n: number, fasting: boolean): Slot[] {
  if (fasting) return [
    { meal: 'Lunch', time: '12:30', share: 0.4, kind: 'l' }, { meal: 'Evening Snack', time: '16:30', share: 0.15, kind: 's' }, { meal: 'Dinner', time: '20:00', share: 0.45, kind: 'd' },
  ]
  const B = { meal: 'Breakfast', time: '08:00', kind: 'b' as const }, L = { meal: 'Lunch', time: '13:30', kind: 'l' as const }, D = { meal: 'Dinner', time: '20:30', kind: 'd' as const }
  const MM = { meal: 'Mid Morning', time: '11:00', kind: 's' as const }, ES = { meal: 'Evening Snack', time: '17:00', kind: 's' as const }, EM = { meal: 'Early Morning', time: '06:30', kind: 's' as const }
  if (n <= 3) return [{ ...B, share: 0.3 }, { ...L, share: 0.4 }, { ...D, share: 0.3 }]
  if (n === 4) return [{ ...B, share: 0.25 }, { ...L, share: 0.35 }, { ...ES, share: 0.1 }, { ...D, share: 0.3 }]
  if (n === 5) return [{ ...B, share: 0.22 }, { ...MM, share: 0.1 }, { ...L, share: 0.33 }, { ...ES, share: 0.1 }, { ...D, share: 0.25 }]
  return [{ ...EM, share: 0.05 }, { ...B, share: 0.2 }, { ...MM, share: 0.1 }, { ...L, share: 0.3 }, { ...ES, share: 0.1 }, { ...D, share: 0.25 }]
}
type Part = { role: Role; cats: string[]; share: number }
function template(kind: Slot['kind'], style: Style, early = false): Part[] {
  const fatty = style === 'keto' || style === 'paleo'
  if (kind === 's') return early ? [{ role: 'extra', cats: ['nuts', 'fruit'], share: 1 }]
    : [{ role: 'protein', cats: ['protein', 'dairy'], share: 0.6 }, { role: 'side', cats: fatty ? ['nuts', 'veg'] : ['fruit', 'nuts'], share: 0.4 }]
  if (kind === 'b') return fatty
    ? [{ role: 'protein', cats: ['protein'], share: 0.6 }, { role: 'extra', cats: ['nuts', 'dairy'], share: 0.25 }, { role: 'side', cats: ['veg', 'fruit'], share: 0.15 }]
    : [{ role: 'main', cats: ['tiffin', 'bread'], share: 0.55 }, { role: 'protein', cats: ['protein', 'dairy'], share: 0.3 }, { role: 'side', cats: ['fruit'], share: 0.15 }]
  if (fatty) return [{ role: 'protein', cats: ['protein'], share: 0.55 }, { role: 'side', cats: ['veg', 'curry'], share: 0.25 }, { role: 'extra', cats: ['fat', 'nuts'], share: 0.2 }]
  if (style === 'mediterranean') return [{ role: 'main', cats: ['grain', 'bread'], share: 0.35 }, { role: 'protein', cats: ['protein', 'dal'], share: 0.3 }, { role: 'side', cats: ['veg', 'curry'], share: 0.15 }, { role: 'extra', cats: ['fat', 'nuts'], share: 0.2 }]
  if (style === 'lowcarb') return [{ role: 'protein', cats: ['protein', 'dal'], share: 0.5 }, { role: 'main', cats: ['grain', 'bread'], share: 0.2 }, { role: 'side', cats: ['curry', 'veg'], share: 0.2 }, { role: 'extra', cats: ['dairy', 'veg'], share: 0.1 }]
  return [{ role: 'main', cats: ['grain', 'bread'], share: 0.4 }, { role: 'protein', cats: ['dal', 'protein'], share: 0.35 }, { role: 'side', cats: ['curry', 'veg'], share: 0.15 }, { role: 'extra', cats: kind === 'l' ? ['dairy', 'veg'] : ['veg', 'dairy'], share: 0.1 }]
}
function rng(seed: number) { let s = seed >>> 0 || 1; return () => { s = (s * 1664525 + 1013904223) >>> 0; return s / 4294967296 } }

/** Nudge portions, one step at a time and within each food's sensible range, until the day's calories, protein, carbs and fats
 *  are as near the targets as they can get (protein short counts more than protein over), and each meal stays near its share. */
function balance(rows: MadeRow[], all: F[], t: Targets, slots: Slot[], style: Style, pMax: number | null = null) {
  const food = new Map(all.map((f) => [f.id, f]))
  const items = rows.map((r) => ({ r, f: food.get(r.food_id)!, range: portionRange(food.get(r.food_id)!) })).filter((x) => x.f)
  const W = { k: 5, c: style === 'keto' ? 2 : style === 'lowcarb' ? 1.5 : 1, f: style === 'keto' || style === 'paleo' ? 2 : 1.2 }
  const share = new Map(slots.map((s) => [s.meal, s.share * t.calories]))
  const rel = (v: number, want: number) => (v - want) / Math.max(1, want)
  const score = () => {
    let k = 0, p = 0, c = 0, fa = 0
    const meal = new Map<string, number>()
    for (const { r } of items) { k += r.calories; p += r.protein; c += r.carbs; fa += r.fats; meal.set(r.meal, (meal.get(r.meal) ?? 0) + r.calories) }
    const rp = rel(p, t.protein)
    let e = W.k * rel(k, t.calories) ** 2 + (rp < 0 ? 3 * rp * rp : Math.max(0, rp - 0.1) ** 2) + W.c * (style === 'keto' ? Math.max(0, c - t.carbs) / 50 : rel(c, t.carbs)) ** 2 + W.f * rel(fa, t.fats) ** 2
    for (const [m, v] of meal) { const want = share.get(m); if (want) e += 0.4 * rel(v, want) ** 2 }
    if (pMax != null && p > pMax) e += 20 * ((p - pMax) / pMax) ** 2     // a hard protein limit (kidney)
    return e
  }
  let best = score()
  for (let iter = 0; iter < 80; iter++) {
    let moved = false
    for (const it of items) {
      const [lo, hi, step] = it.range
      for (const dir of [1, -1]) {
        const q = Math.round((it.r.quantity + dir * step) * 100) / 100
        if (q < lo - 1e-9 || q > hi + 1e-9) continue
        const keep = { ...it.r }
        Object.assign(it.r, rowFor(it.f, q, it.r.meal, it.r.meal_time, it.r.weekday, it.r.role))
        const e = score()
        if (e < best - 1e-7) { best = e; moved = true; break }
        Object.assign(it.r, keep)
      }
    }
    if (!moved) break
  }
}

export interface MakeOpts {
  profile: DietProfile; targets: Targets; days: number[]; seed?: number
  /** The person's health report, medicines, allergies and likes (part 51): foods it rules out are never picked. */ guard?: Guard
  /** Premium: favour liked foods and foods for their blood report. Basic keeps to the safety rules only. */ personal?: boolean
}
/** The diet: for each day asked (0 = every day, or 1–7), meals with portions that add up to the targets. */
export function makeDiet(foods: Food[], o: MakeOpts): MadeRow[] {
  const all = (foods as F[]).filter((f) => f.studio_id === null && makeable(f) && fits(f, o.profile) && (!o.guard || allowed(f, o.guard)))
  const rand = rng(o.seed ?? Date.now())
  const slots = mealSlots(o.profile.meals, o.profile.fasting)
  const usedWeek = new Map<string, number>()
  const wantP = o.targets.protein
  const out: MadeRow[] = []
  const food = new Map(all.map((f) => [f.id, f]))
  // Kidney: protein is a limit, not a goal (about 0.8 g per kg).
  const pMax = o.guard?.conditions.has('kidney') && o.guard.weightKg ? Math.min(o.targets.protein, o.guard.weightKg * 0.8) * 1.05 : null
  for (const day of o.days) {
    const usedDay = new Set<string>()
    const rows: MadeRow[] = []
    for (const s of slots) {
      const kcal = o.targets.calories * s.share
      const pMeal = wantP * s.share
      const parts = template(s.kind, o.profile.style, s.meal === 'Early Morning')
      const picked: { f: F; part: Part }[] = []
      for (const part of parts) {
        const ok = (f: F) => part.cats.includes(f.category ?? '') && (f.meals ?? '').includes(s.kind)
          && !(part.role === 'side' && picked.some((x) => x.f.category === f.category && x.part.role === 'main'))
        let pool = all.filter((f) => ok(f) && !usedDay.has(f.id))
        // Few proteins fit (vegan keto, say)? Then one may come twice in a day, at different meals.
        if (!pool.length && part.role === 'protein') pool = all.filter((f) => ok(f) && !picked.some((x) => x.f.id === f.id))
        if (!pool.length) continue
        const weight = (f: F) => {
          let w = 1
          const cu = f.cuisine ?? 'any'
          if (o.profile.cuisines.length) w *= o.profile.cuisines.includes(cu as Cuisine) ? 3 : cu === 'any' ? 1.5 : 0.12
          const indian = !o.profile.cuisines.length || o.profile.cuisines.some((x) => x !== 'global')
          if (part.role === 'side' && f.category === 'curry' && indian) w *= 2.5
          if (part.role === 'extra' && s.kind !== 'b' && f.category === 'dairy') w *= 3
          if (part.role === 'protein') { const x = per(f); w *= (0.6 + Math.min(3, (x.p * 4) / Math.max(1, x.kcal) * 6)) * proteinQuality(f) ** 2 }
          if (o.guard) w *= o.personal ? favour(f, o.guard) : (o.guard.sex === 'male' && /soy|tofu|tempeh/i.test(f.name) ? 0.5 : 1)
          if (o.profile.style === 'mediterranean' && /olive|fish|salmon|sardine|mackerel|lentil|chickpea|hummus|feta|bulgur|couscous|greek/i.test(f.name)) w *= 2.5
          if (o.profile.eats === 'nonveg' && part.role === 'protein' && tagsOf(f).has('meat')) w *= 2
          if (o.profile.style === 'lowgi' && /millet|brown rice|quinoa|jowar|bajra|ragi|oats|dal|sprouts/i.test(f.name)) w *= 2
          if (/dates|raisins|figs/i.test(f.name)) w *= 0.3
          const fatShare = (Number(f.fats) * 9) / Math.max(1, Number(f.calories))
          if (!['keto', 'paleo', 'mediterranean'].includes(o.profile.style) && fatShare > 0.6) w *= 0.35
          w /= 1 + (usedWeek.get(f.id) ?? 0) * 1.5
          return w
        }
        const ws = pool.map(weight)
        let r = rand() * ws.reduce((a, b) => a + b, 0)
        let k = 0
        while (k < pool.length - 1 && (r -= ws[k]) > 0) k++
        picked.push({ f: pool[k], part })
        usedDay.add(pool[k].id)
      }
      // Portions: sides at a usual amount, protein to the meal's protein, the main fills the calories.
      const qty = new Map<F, number>()
      for (const { f, part } of picked) if (part.role === 'side' || part.role === 'extra') {
        const range = portionRange(f)
        qty.set(f, snap(Math.max(range[0], Math.min(range[1], (kcal * part.share) / Math.max(1, per(f).kcal))), range))
      }
      const sum = (key: 'kcal' | 'p') => [...qty.entries()].reduce((a, [f, q]) => a + per(f)[key] * q, 0)
      for (const { f, part } of picked) if (part.role === 'protein') {
        const x = per(f)
        const byP = x.p > 0.5 ? Math.max(0, pMeal - sum('p')) / x.p : (kcal * part.share) / Math.max(1, x.kcal)
        const byK = (kcal * (part.share + 0.15)) / Math.max(1, x.kcal)
        qty.set(f, snap(Math.min(byP, byK), portionRange(f)))
      }
      for (const { f, part } of picked) if (part.role === 'main') {
        qty.set(f, snap(Math.max(0, kcal - sum('kcal')) / Math.max(1, per(f).kcal), portionRange(f)))
      }
      for (const { f, part } of picked) rows.push(rowFor(f, qty.get(f) ?? Number(f.quantity), s.meal, s.time, day, part.role))
    }
    // The day: top up protein if short, then bring calories near the target through the mains (fat for keto).
    const total = (key: 'calories' | 'protein') => rows.reduce((a, x) => a + x[key], 0)
    // Protein the body can use (eggs, dairy, fish, meat and soy count fully; grains, dal and nuts less).
    const usable = () => rows.reduce((a, x) => a + usableProtein(food.get(x.food_id) ?? { name: x.item_name }, x.protein), 0)
    for (let k = 0; k < 3 && (total('protein') < wantP * 0.92 || (pMax == null && usable() < wantP * 0.8)) && (pMax == null || total('protein') < pMax * 0.85); k++) {
      const boosters = all.filter((f) => (f.category === 'protein' || f.category === 'dairy') && /[sb]/.test(f.meals ?? '') && per(f).p * 4 / Math.max(1, per(f).kcal) > 0.35 && !usedDay.has(f.id) && proteinQuality(f) >= 0.9)
        .sort((a, b) => (per(b).p / Math.max(1, per(b).kcal)) * (o.guard && o.personal ? favour(b, o.guard) : 1) - (per(a).p / Math.max(1, per(a).kcal)) * (o.guard && o.personal ? favour(a, o.guard) : 1))
      const f = boosters[Math.floor(rand() * Math.min(4, boosters.length))]
      if (!f) break
      const snacks = slots.filter((x) => x.kind === 's')
      const slot = snacks[k] ?? slots.find((x) => x.kind === 'b') ?? slots[k % slots.length]
      const q = snap(Math.max(wantP - total('protein'), wantP * 0.8 - usable(), 8) / Math.max(0.1, per(f).p), portionRange(f))
      rows.push(rowFor(f, q, slot.meal, slot.time, day, 'extra'))
      usedDay.add(f.id)
    }
    balance(rows, all, o.targets, slots, o.profile.style, pMax)
    // Still short on fats or carbs (a menu with no fat source, say)? Add one where it fits, and balance again.
    for (let k = 0; k < 2; k++) {
      const got = (key: 'fats' | 'carbs' | 'calories') => rows.reduce((a, x) => a + x[key], 0)
      const fatGap = o.targets.fats - got('fats'), carbGap = o.targets.carbs - got('carbs')
      const want: { cats: string[]; gap: number; per: (f: F) => number } | null =
        fatGap > o.targets.fats * 0.12 ? { cats: ['fat', 'nuts'], gap: fatGap, per: (f) => per(f).fat }
        : o.profile.style !== 'keto' && carbGap > Math.max(25, o.targets.carbs * 0.15) ? { cats: ['fruit', 'grain', 'bread', 'tiffin'], gap: carbGap, per: (f) => per(f).c }
        : null
      if (!want) break
      const main = [...slots].sort((x, y) => y.share - x.share)
      const slot = main.find((sl) => all.some((f) => want.cats.includes(f.category ?? '') && (f.meals ?? '').includes(sl.kind) && !usedDay.has(f.id))) ?? main[0]
      const pool = all.filter((f) => want.cats.includes(f.category ?? '') && (f.meals ?? '').includes(slot.kind) && !usedDay.has(f.id))
        .sort((x, y) => want.per(y) / Math.max(1, per(y).kcal) - want.per(x) / Math.max(1, per(x).kcal))
      const f = pool[Math.floor(rand() * Math.min(3, pool.length))]
      if (!f) break
      rows.push(rowFor(f, snap(want.gap / Math.max(0.01, want.per(f)), portionRange(f)), slot.meal, slot.time, day, 'extra'))
      usedDay.add(f.id)
      balance(rows, all, o.targets, slots, o.profile.style, pMax)
    }
    for (const x of rows) usedWeek.set(x.food_id, (usedWeek.get(x.food_id) ?? 0) + 1)
    out.push(...rows)
  }
  return out
}

/** How much of a food gives about these calories, at a sensible portion. */
export function matchQty(f: Food, kcal: number) {
  return snap(kcal / Math.max(0.01, per(f as F).kcal), portionRange(f as F))
}
/** May the maker use this food (not sweets, junk, fried food or sugary drinks)? */
export const usable = (f: Food) => makeable(f as F)

/** Like foods to swap in (same kind of food, eaten at that meal, fits the person), each at about the same calories. */
export function swapsFor(foods: Food[], row: { food_id: string | null; calories: number; meal: string }, p: DietProfile, kind?: Slot['kind'], guard?: Guard): { f: Food; qty: number; row: MadeRow }[] {
  const all = foods as F[]
  const cur = all.find((f) => f.id === row.food_id)
  if (!cur) return []
  const near: Record<string, string[]> = {
    grain: ['grain', 'bread'], bread: ['bread', 'grain'], tiffin: ['tiffin', 'bread'], dal: ['dal', 'protein'], protein: ['protein', 'dal'],
    curry: ['curry', 'veg'], veg: ['veg', 'curry'], fruit: ['fruit'], dairy: ['dairy', 'protein'], nuts: ['nuts'], fat: ['fat'], drink: ['drink', 'dairy'], condiment: ['condiment'],
  }
  const cats = near[cur.category ?? ''] ?? [cur.category ?? '']
  const k = kind ?? (/breakfast/i.test(row.meal) ? 'b' : /lunch/i.test(row.meal) ? 'l' : /dinner/i.test(row.meal) ? 'd' : 's')
  const c = per(cur)
  const pDens = c.p / Math.max(1, c.kcal)
  return all.filter((f) => f.id !== cur.id && cats.includes(f.category ?? '') && (f.meals ?? '').includes(k) && makeable(f) && fits(f, p) && (!guard || allowed(f, guard)))
    .map((f) => {
      const x = per(f)
      const qty = snap(row.calories / Math.max(1, x.kcal), portionRange(f))
      return { f: f as Food, qty, score: Math.abs(x.p / Math.max(1, x.kcal) - pDens) * 4 + (f.category === cur.category ? 0 : 0.15) + (f.cuisine === cur.cuisine ? 0 : 0.05) }
    })
    .sort((a, b) => a.score - b.score).slice(0, 12)
    .map(({ f, qty }) => ({ f, qty, row: rowFor(f as F, qty, row.meal, null, 0, 'side') }))
}

/** Age in whole years from a date of birth. */
export function ageFrom(dob: string | null | undefined, today = new Date()) {
  if (!dob) return null
  const d = new Date(dob)
  let a = today.getFullYear() - d.getFullYear()
  if (today.getMonth() < d.getMonth() || (today.getMonth() === d.getMonth() && today.getDate() < d.getDate())) a--
  return a > 0 && a < 120 ? a : null
}
