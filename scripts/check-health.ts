// Checks for part 51's rules, run with esbuild + node against the food list from the local database (a JSON dump):
//   psql … -Atc "select json_agg(f) from foods f where studio_id is null" > /tmp/foods.json
//   npx esbuild scripts/check-health.ts --bundle --platform=node --format=esm --outfile=/tmp/check-health.mjs && node /tmp/check-health.mjs /tmp/foods.json
// 1. Food rules: allergies, conditions, medicines, sex. 2. Made diets break no critical rule for any profile, and lean on
// proteins the body uses well. 3. Recipes come within reach of the meal's numbers and keep to the rules. 4. The workout plan
// check flags unsafe moves. 5. The assistant understands plain requests.
import { readFileSync } from 'node:fs'
import type { Food } from '../src/db/training'
import { allowed, checkDiet, foodRules, matches, openGuard, usableProtein, type Guard } from '../src/lib/nutrition'
import { dietTargets, makeDiet, type DietProfile, type Eats, type Style } from '../src/lib/diet'
import { RECIPES, recipeFit, recipesFor, weigh } from '../src/lib/recipes'
import { parse } from '../src/lib/assistant'
import { checkWorkout } from '../src/lib/planCheck'
import { EXERCISES as exercises } from '../src/data/exercises'
import { riskOf, lockedGoals, EMPTY_CHECK } from '../src/lib/health'

const foods = JSON.parse(readFileSync(process.argv[2] ?? '/tmp/foods.json', 'utf8')) as Food[]
const byName = (n: string) => foods.find((f) => f.name === n)!
let bad = 0
const ok = (c: boolean, what: string) => { if (!c) { bad++; console.log('FAIL', what) } }
const g = (p: Partial<Guard>): Guard => ({ ...openGuard('male'), ...p, conditions: new Set(p.conditions ?? []), medicines: new Set(p.medicines ?? []), labs: new Set(p.labs ?? []) })

// 1. Food rules -------------------------------------------------------------------------------------------------------------------
const lvl = (n: string, gg: Guard) => foodRules(byName(n), gg)[0]?.level ?? 'ok'
ok(lvl('Peanut chutney', g({ allergies: ['peanuts'] })) === 'critical', 'peanut allergy: peanut chutney')
ok(lvl('Pulihora (tamarind rice)', g({ allergies: ['groundnut'] })) === 'critical', 'groundnut allergy: pulihora (peanut tag)')
ok(lvl('Prawn curry', g({ allergies: ['prawns'] })) === 'critical' && lvl('Crab curry', g({ allergies: ['prawns'] })) === 'critical', 'prawn allergy covers shellfish')
ok(lvl('Cola / soft drink', g({ conditions: new Set(['diabetes']) })) === 'critical', 'diabetes: cola')
ok(lvl('Orange juice, fresh', g({ conditions: new Set(['diabetes']) })) === 'critical', 'diabetes: juice')
ok(lvl('White bread', g({ conditions: new Set(['diabetes']) })) === 'warning', 'diabetes: white bread warning')
ok(lvl('Avakaya (mango pickle)', g({ conditions: new Set(['hypertension']) })) === 'critical', 'BP: pickle')
ok(lvl('Chicken 65', g({ conditions: new Set(['high_cholesterol']) })) === 'critical', 'cholesterol: deep fried')
ok(lvl('Mutton curry', g({ conditions: new Set(['gout']) })) === 'critical', 'gout: mutton')
ok(lvl('Beer', g({ medicines: new Set(['metformin']) })) === 'critical', 'metformin: alcohol')
ok(lvl('Beer', g({})) === 'warning', 'men: alcohol warning')
ok(foodRules({ name: 'Grapefruit' }, g({ medicines: new Set(['statin']) }))[0]?.level === 'critical', 'statin: grapefruit')
ok(foodRules({ name: 'Star fruit' }, g({ conditions: new Set(['kidney']) }))[0]?.level === 'critical', 'kidney: star fruit')
ok(foodRules({ name: 'Mulethi tea' }, g({ conditions: new Set(['hypertension']) }))[0]?.level === 'critical', 'BP: licorice')
ok(lvl('Tuna, canned in water', g({ sex: 'female', special: 'pregnant' })) === 'warning', 'pregnancy: tuna limit')
ok(lvl('Milk, toned', g({ conditions: new Set(['lactose']) })) === 'warning' && lvl('Curd / dahi', g({ conditions: new Set(['lactose']) })) === 'ok', 'lactose: milk not curd')
ok(lvl('Chapati (with oil)', g({ conditions: new Set(['celiac']) })) === 'critical', 'celiac: chapati')
ok(lvl('Brinjal', g({ dislikes: ['vankaya'] })) === 'tip' && !allowed(byName('Brinjal'), g({ dislikes: ['brinjal'] })), 'dislike: brinjal left out')
ok(matches(byName('Paneer butter masala'), 'paneer') && !matches(byName('Chapati (with oil)'), 'paneer'), 'matches by word')
ok(Math.round(usableProtein(byName('Egg, whole'))) === 6 && usableProtein(byName('Rice, white (cooked)')) < 2, 'protein quality')

// 2. Made diets: no critical rule, protein the body uses ---------------------------------------------------------------------------
const EATS: Eats[] = ['anything', 'nonveg', 'egg', 'veg', 'vegan', 'jain']
const CONDS = [[], ['diabetes'], ['hypertension', 'high_cholesterol'], ['gout'], ['kidney'], ['fatty_liver', 'diabetes'], ['celiac'], ['lactose'], ['pcos']]
let diets = 0, lowQ = 0
for (const eats of EATS) for (const conds of CONDS) for (const sex of ['male', 'female'] as const) {
  const style: Style = conds.some((c) => ['diabetes', 'pcos'].includes(c)) ? 'lowgi' : 'balanced'
  const p: DietProfile = { age: 34, sex, heightCm: sex === 'male' ? 172 : 160, weightKg: sex === 'male' ? 80 : 64, activity: 'light', goal: 'lose', pace: 'steady', eats, style, avoid: [], cuisines: ['south'], meals: 4, fasting: false, special: 'none' }
  const t = dietTargets(p)
  if (conds.includes('kidney')) { t.protein = Math.round(p.weightKg * 0.8); t.carbs = Math.round((t.calories - t.protein * 4 - t.fats * 9) / 4) }
  const guard = g({ sex, weightKg: p.weightKg, conditions: new Set(conds), allergies: ['peanut'], dislikes: ['brinjal'] })
  const rows = makeDiet(foods, { profile: p, targets: t, days: [0], seed: 7, guard, personal: true })
  diets++
  const fs = checkDiet(rows, guard, foods, t)
  const crit = fs.filter((f) => f.level === 'critical')
  ok(crit.length === 0, `${eats} ${conds.join('+') || 'healthy'} ${sex}: ${crit.map((f) => f.text).join(' | ')}`)
  ok(!rows.some((r) => /peanut|brinjal/i.test(r.item_name)), `${eats} ${conds} ${sex}: allergy or dislike in the diet`)
  if (fs.some((f) => f.id === 'quality')) lowQ++
}
console.log(`diets ${diets}; low protein quality in ${lowQ} (vegan and Jain days can't always reach it)`)

// 3. Recipes ----------------------------------------------------------------------------------------------------------------------
let near = 0, all = 0
for (const k of ['b', 'l', 'd', 's'] as const) for (const kcal of [300, 500, 700]) {
  const target = { kcal, protein: Math.round(kcal * 0.3 / 4), carbs: Math.round(kcal * 0.45 / 4), fats: Math.round(kcal * 0.25 / 9) }
  for (const m of recipesFor(k, target, { eats: 'anything', guard: null, premium: true })) { all++; if (Math.abs(m.kcal - kcal) / kcal <= 0.1) near++ }
}
console.log(`recipes within 10% of calories: ${near}/${all}`)
ok(near / all > 0.7, 'most recipes reach the calories')
const best = recipesFor('l', { kcal: 600, protein: 40, carbs: 60, fats: 20 }, { eats: 'anything', guard: null, premium: true })[0]
ok(Math.abs(best.kcal - 600) <= 30 && Math.abs(best.protein - 40) <= 6, `best lunch is close: ${best.recipe.id} ${best.kcal} kcal ${best.protein} g`)
const curdRice = RECIPES.find((r) => r.id === 'curd-rice')!
const off = recipeFit(curdRice, 'veg', g({ allergies: ['peanut'] }))
ok(!!off && off.size === 1 && weigh(curdRice, { kcal: 450, protein: 15, carbs: 60, fats: 12 }, off!).lines.every((l) => l.ing !== 'peanuts'), 'peanut allergy: optional peanuts left out')
ok(recipesFor('l', { kcal: 600, protein: 40, carbs: 60, fats: 20 }, { eats: 'vegan', guard: null, premium: true }).every((m) => !m.lines.some((l) => /curd|paneer|milk|egg|chicken|fish/i.test(l.name))), 'vegan recipes')
ok(recipesFor('l', { kcal: 600, protein: 40, carbs: 60, fats: 20 }, { eats: 'anything', guard: null, premium: false }).every((m) => !m.recipe.best), 'basic: no best recipes')

// 4. Plan check ------------------------------------------------------------------------------------------------------------------
const dl = exercises.find((e) => /deadlift/i.test(e.name) && e.equip.includes('barbell'))!
const f = checkWorkout([{ day: 1, exercise_name: dl.name, library_key: dl.id, body_part: dl.part, exercise_type: 'Weight Training', sets: 4, reps: 5, time: null, time_unit: 'secs', rest_secs: 120, rpe: 9 }],
  { lib: exercises, injuries: [], conditions: new Set(['disc_herniation', 'hypertension']), level: 'Beginner', goal: 'Strength', age: 40, risk: 'high', cleared: false })
ok(f.some((x) => x.level === 'critical' && x.id.startsWith('unsafe:')), 'disc: deadlift is critical')
ok(f.some((x) => x.id.startsWith('rpe:')) && f.some((x) => x.id === 'clearance'), 'BP effort cap and clearance')

// 5. Assistant and risk --------------------------------------------------------------------------------------------------------------
const k = (s: string) => parse(s)[0]
ok(k('I am allergic to prawns and peanuts').kind === 'allergy' && (k('I am allergic to prawns and peanuts') as { words: string[] }).words.join() === 'prawns,peanuts', 'allergy words')
ok(k('no brinjal').kind === 'dislike' && k('I love paneer').kind === 'like' && k('swap rice for millet').kind === 'swap', 'dislike, like, swap')
ok(k('more protein please').kind === 'more_protein' && k('can I eat mango?').kind === 'question', 'protein, question')
const r1 = riskOf({ ...EMPTY_CHECK, answers: { chest_pain: true }, dob: '1990-01-01', height_cm: 170, weight_kg: 70 })
ok(r1.risk === 'high' && r1.red.includes('chest_pain'), 'chest pain: high')
ok(riskOf({ ...EMPTY_CHECK, conditions: ['hypothyroid'], dob: '1990-01-01', height_cm: 170, weight_kg: 70 }).risk === 'moderate', 'condition: moderate')
const lk = lockedGoals('basic', { ...EMPTY_CHECK, conditions: ['disc_herniation'], checked_at: '2026-12-10T00:00:00Z' })
ok(lk.get('crossfit') === 'coach' && lk.get('bodybuilding') === 'premium' && !lk.has('lowimpact'), 'locked goals')
ok(lockedGoals('coaching', null).size === 0, 'coaching: nothing locked')

console.log(bad ? `${bad} problem(s)` : 'all good')
process.exit(bad ? 1 : 0)
