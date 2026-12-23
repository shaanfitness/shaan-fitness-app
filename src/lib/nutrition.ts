import type { Food } from '../db/training'

// Strict food rules for diets (part 51): what a client's health report, medicines, sex, allergies and dislikes rule out or
// limit; food-and-medicine clashes and food combinations that cut absorption; and protein quality, so made diets lean on
// proteins the body can use (eggs, dairy, fish, meat, soy) instead of counting grains and nuts as if they were equal.
//
// These are plain rules from nutrition guidance, kept honest: they don't flag food myths with no evidence (fish with milk,
// say), and limits (soy for men) are limits, not bans, where the evidence is about large amounts. The doctor's word wins.

export type Sex = 'male' | 'female' | 'other'
export type Level = 'critical' | 'warning' | 'tip'
export interface Guard {
  sex: Sex; age: number | null; weightKg: number | null
  conditions: Set<string>; medicines: Set<string>; labs: Set<string>
  allergies: string[]; dislikes: string[]; likes: string[]
  /** Pregnant or breastfeeding, from the diet form. */ special?: 'none' | 'pregnant' | 'breastfeeding'
}
export const openGuard = (sex: Sex = 'other'): Guard => ({ sex, age: null, weightKg: null, conditions: new Set(), medicines: new Set(), labs: new Set(), allergies: [], dislikes: [], likes: [] })

type F = Pick<Food, 'name'> & Partial<Pick<Food, 'category' | 'tags' | 'quantity' | 'unit' | 'protein' | 'calories'>>
const N = (f: F) => f.name.toLowerCase()
const T = (f: F) => new Set(f.tags ?? [])

// What a food is ---------------------------------------------------------------------------------------------------------------
export const is = {
  soy: (f: F) => T(f).has('soy') || /\bsoy|soya|tofu|tempeh|edamame|miso/.test(N(f)),
  flax: (f: F) => /flax|alsi/.test(N(f)),
  licorice: (f: F) => /licorice|liquorice|mulethi|jethimadh/.test(N(f)),
  grapefruit: (f: F) => /grapefruit|pomelo|chakotra/.test(N(f)),
  starfruit: (f: F) => /star ?fruit|carambola|kamrakh/.test(N(f)),
  alcohol: (f: F) => T(f).has('alcohol') || /\bbeer|wine|whisk|\brum\b|vodka|toddy|kallu/.test(N(f)),
  caffeine: (f: F) => /coffee|\btea\b|cola|energy drink|espresso|cappuccino|latte/.test(N(f)) && !/herbal|spearmint|chamomile/.test(N(f)),
  spearmint: (f: F) => /spearmint|pudina tea/.test(N(f)),
  vitK: (f: F) => /spinach|palak|palakura|kale|methi|fenugreek|broccoli|amaranth|thotakura|gongura|sarson|mustard green|lettuce|moringa leaves|cabbage/.test(N(f)),
  highK: (f: F) => /banana|coconut water|potato|sweet potato|avocado|orange juice|dates|raisins|jackfruit|tomato|spinach|palak/.test(N(f)),
  purine: (f: F) => /liver|kidney|brain|mutton|beef|lamb|keema|prawn|shrimp|crab|sardine|mackerel|bangda|anchov|beer/.test(N(f)),
  oxalate: (f: F) => /spinach|palak|palakura|beetroot|almond|cashew|sesame|peanut|chia/.test(N(f)),
  ironRich: (f: F) => /spinach|palak|palakura|rajma|chana|chickpea|masoor|lentil|moong|dal|pappu|ragi|dates|soya|tofu|tempeh|pumpkin seed|sesame|liver|mutton|lamb|beef|keema|egg/.test(N(f)),
  hemeIron: (f: F) => T(f).has('meat') || T(f).has('fish') || T(f).has('shellfish'),
  vitC: (f: F) => /lemon|lime|amla|orange|guava|kiwi|tomato|capsicum|strawberr|papaya|pineapple|sprouts|broccoli|mango|berries|pomegranate/.test(N(f)),
  calciumRich: (f: F) => (T(f).has('dairy') && !/butter|ghee/.test(N(f))) || /ragi|sesame|tofu|soy milk/.test(N(f)),
  salty: (f: F) => /pickle|avakaya|papad|achar|chips|namkeen|salted|soy sauce|instant noodle|sausage|bacon|\bham\b|salami|cheese spread|processed|maggi/.test(N(f)),
  processedMeat: (f: F) => /sausage|bacon|\bham\b|salami|pepperoni|nugget|luncheon/.test(N(f)),
  redMeat: (f: F) => /mutton|lamb|beef|pork|keema|goat/.test(N(f)),
  rich: (f: F) => /ghee|butter|makhani|cream|malai|coconut milk/.test(N(f)),
  deepFried: (f: F) => T(f).has('fried') || /pakora|bhaji|samosa|vada|puri|chips|chicken 65|bonda|bajji|mirchi bajji/.test(N(f)),
  sugary: (f: F) => T(f).has('sugar') || f.category === 'sweet' || /juice|cola|soft drink|sugarcane|jaggery|honey|sweet/.test(N(f)),
  highGi: (f: F) => T(f).has('highgi'),
  juice: (f: F) => /juice/.test(N(f)),
  highMercury: (f: F) => /shark|swordfish|king mackerel|surmai|tilefish|marlin/.test(N(f)),
  tuna: (f: F) => /tuna/.test(N(f)),
  rawOrSoft: (f: F) => /sushi|raw egg|runny|soft.?boiled|half.?boiled|tartare|unpasteuri|brie|camembert|blue cheese/.test(N(f)),
  papaya: (f: F) => /papaya/.test(N(f)),
  collagen: (f: F) => /collagen|gelatin/.test(N(f)),
  rawEggWhite: (f: F) => /raw egg white/.test(N(f)),
  proteinPowder: (f: F) => /whey|protein powder|protein shake|plant protein/.test(N(f)),
  seaweed: (f: F) => /seaweed|kelp|nori|kombu/.test(N(f)),
  spicyOrSour: (f: F) => /pickle|avakaya|gongura|chilli|mirchi|pulihora|tamarind/.test(N(f)),
  lactoseHigh: (f: F) => T(f).has('dairy') && !/curd|dahi|yogurt|hung|buttermilk|chaas|cheddar|mozzarella|cheese|paneer|ghee|butter|whey isolate/.test(N(f)),
  gluten: (f: F) => T(f).has('gluten') || /wheat|atta|maida|roti|chapati|phulka|naan|bread|rava|semolina|semiya|pasta|bulgur|couscous|barley/.test(N(f)),
}

// Protein quality -------------------------------------------------------------------------------------------------------------
/** How well the body uses a food's protein, about its DIAAS (1 = fully, eggs and milk; grains about 0.45, nuts about 0.4). */
export function proteinQuality(f: F): number {
  const n = N(f), t = T(f), c = f.category ?? ''
  if (is.collagen(f)) return 0.05
  if (t.has('egg') || /egg|omelette/.test(n)) return 1
  if (/whey|milk|curd|dahi|yogurt|paneer|cheese|buttermilk|chaas|lassi|cottage/.test(n) || (t.has('dairy') && (c === 'protein' || c === 'dairy'))) return 1
  if (t.has('meat') || t.has('fish') || t.has('shellfish')) return 1
  if (is.soy(f)) return 0.9
  if (/quinoa|buckwheat|amaranth/.test(n)) return 0.75
  if (/dal|pappu|sambar|rajma|chana|chickpea|lentil|moong|masoor|toor|urad|sprout|bean|pea|hummus|besan|chilla|pesarattu|dhokla/.test(n) || c === 'dal') return 0.65
  if (/idli|dosa|uttapam|pongal|vada/.test(n)) return 0.55
  if (/peanut|almond|cashew|walnut|pistachio|seed|nut|makhana/.test(n) || c === 'nuts') return 0.45
  if (['grain', 'bread', 'tiffin'].includes(c) || /rice|roti|chapati|bread|oats|millet|ragi|upma|poha|pasta/.test(n)) return 0.45
  return 0.6
}
/** The protein the body can use: protein × quality (capped at 1). */
export const usableProtein = (f: F, protein = Number(f.protein ?? 0)) => protein * Math.min(1, proteinQuality(f))

// Allergies, dislikes, likes ----------------------------------------------------------------------------------------------------
const SYN: Record<string, (f: F) => boolean> = {
  peanut: (f) => T(f).has('peanut') || /peanut|groundnut|verusenaga|pulihora/.test(N(f)),
  nut: (f) => T(f).has('nuts') || /almond|cashew|walnut|pistachio|badam|kaju|hazelnut|pecan/.test(N(f)),
  milk: (f) => T(f).has('dairy') || /milk|curd|dahi|paneer|cheese|ghee|butter|yogurt|whey|lassi|khoya|buttermilk|chaas|cream/.test(N(f)),
  egg: (f) => T(f).has('egg') || /egg|omelette|mayonnaise/.test(N(f)),
  gluten: is.gluten, soy: is.soy,
  fish: (f) => T(f).has('fish') || /fish|salmon|tuna|sardine|mackerel|rohu|bangda/.test(N(f)),
  shellfish: (f) => T(f).has('shellfish') || /prawn|shrimp|crab|lobster|squid|oyster|mussel|clam/.test(N(f)),
  sesame: (f) => /sesame|til\b|gingelly/.test(N(f)),
  mustard: (f) => /mustard|sarson/.test(N(f)),
  meat: (f) => T(f).has('meat'), chicken: (f) => /chicken/.test(N(f)), mutton: (f) => /mutton|goat|lamb/.test(N(f)),
  onion: (f) => /onion|uttapam/.test(N(f)), garlic: (f) => /garlic/.test(N(f)),
  brinjal: (f) => /brinjal|vankaya|eggplant|baingan/.test(N(f)), 'bitter gourd': (f) => /bitter gourd|karela|kakarakaya/.test(N(f)),
}
const ALIAS: Record<string, string> = {
  peanuts: 'peanut', groundnut: 'peanut', groundnuts: 'peanut', nuts: 'nut', 'tree nuts': 'nut', almonds: 'nut', cashews: 'nut', dairy: 'milk', lactose: 'milk',
  eggs: 'egg', wheat: 'gluten', atta: 'gluten', maida: 'gluten', soya: 'soy', prawns: 'shellfish', prawn: 'shellfish', shrimp: 'shellfish', crab: 'shellfish',
  seafood: 'shellfish', fishes: 'fish', til: 'sesame', 'non veg': 'meat', 'non-veg': 'meat', karela: 'bitter gourd', eggplant: 'brinjal', baingan: 'brinjal',
  vankaya: 'brinjal', onions: 'onion',
}
/** Does this food contain what the word names? ("peanuts", "prawns", "milk", or any food name.) */
export function matches(f: F, word: string): boolean {
  const w = word.trim().toLowerCase()
  if (w.length < 2) return false
  const key = ALIAS[w] ?? w
  if (SYN[key]) return SYN[key](f)
  const stem = key.replace(/(es|s)$/, '')
  return new RegExp(`\\b${stem.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}`, 'i').test(f.name)
}

// One food against the guard ----------------------------------------------------------------------------------------------------
export interface Rule { level: Level; code: string; text: string }
const has = (g: Guard, ...ids: string[]) => ids.some((x) => g.conditions.has(x))
const med = (g: Guard, ...ids: string[]) => ids.some((x) => g.medicines.has(x))
const pregnant = (g: Guard) => g.special === 'pregnant' || g.conditions.has('pregnancy')
const nursing = (g: Guard) => g.special === 'breastfeeding'

/** Every rule this food breaks for this person, worst first. */
export function foodRules(f: F, g: Guard): Rule[] {
  const out: Rule[] = []
  const add = (level: Level, code: string, text: string) => out.push({ level, code, text })
  for (const a of g.allergies) if (matches(f, a)) add('critical', `allergy:${a}`, `Allergy: ${a}. Never in the diet.`)
  if (is.starfruit(f) && has(g, 'kidney', 'kidney_stones')) add('critical', 'starfruit', 'Star fruit is toxic with kidney disease.')
  if (is.grapefruit(f) && med(g, 'statin', 'bp_tablet')) add('critical', 'grapefruit', 'Grapefruit changes how cholesterol and some BP tablets work.')
  if (is.alcohol(f)) {
    if (has(g, 'fatty_liver', 'gout', 'heart', 'kidney', 'pregnancy') || pregnant(g) || nursing(g) || med(g, 'metformin', 'insulin', 'sugar_tablet', 'blood_thinner', 'painkiller'))
      add('critical', 'alcohol', 'No alcohol with this health condition or medicine.')
    else if (g.sex === 'male') add('warning', 'alcohol_male', 'Alcohol lowers testosterone and slows recovery.')
    else add('warning', 'alcohol', 'Alcohol slows fat loss and recovery.')
  }
  if (is.licorice(f)) {
    if (has(g, 'hypertension', 'heart', 'kidney') || pregnant(g)) add('critical', 'licorice', 'Licorice (mulethi) raises blood pressure.')
    else if (g.sex === 'male') add('warning', 'licorice_male', 'Licorice (mulethi) can lower testosterone.')
  }
  if (pregnant(g) || nursing(g)) {
    if (is.highMercury(f)) add('critical', 'mercury', 'High-mercury fish (shark, swordfish, king mackerel) isn’t safe in pregnancy or breastfeeding.')
    if (is.rawOrSoft(f)) add('critical', 'raw', 'Raw or undercooked food and soft unpasteurised cheese aren’t safe in pregnancy.')
    if (is.tuna(f)) add('warning', 'tuna', 'Tuna: twice a week at most in pregnancy (mercury).')
    if (pregnant(g) && is.papaya(f)) add('tip', 'papaya', 'Ripe papaya only; avoid raw (green) papaya in pregnancy.')
  }
  if (has(g, 'celiac') && is.gluten(f)) add('critical', 'gluten', 'Gluten intolerance: no wheat, rava, maida, barley or regular oats.')
  if (has(g, 'diabetes') && (is.sugary(f) || is.juice(f))) add('critical', 'sugar', 'Diabetes: no sugar, sweets or juice.')
  else if (has(g, 'prediabetes', 'pcos', 'fatty_liver') && is.sugary(f) && f.category !== 'fruit') add('warning', 'sugar', 'Sugar and sweets push blood sugar up.')
  if (has(g, 'diabetes', 'prediabetes', 'pcos') && is.highGi(f) && !is.sugary(f)) add('warning', 'highgi', 'Fast-acting carbs: pick millets, brown rice or whole wheat instead.')
  if (has(g, 'hypertension', 'kidney', 'heart') && is.salty(f)) add('critical', 'salty', 'Salty food (pickle, papad, chips) raises blood pressure.')
  if (has(g, 'gout') && is.purine(f)) add('critical', 'purine', 'High uric acid: no organ meat, red meat, shellfish or oily small fish.')
  if (has(g, 'high_cholesterol', 'fatty_liver', 'heart') && is.deepFried(f)) add('critical', 'fried', 'Deep-fried food raises cholesterol and liver fat.')
  else if (has(g, 'high_cholesterol', 'fatty_liver', 'heart') && (is.redMeat(f) || is.rich(f) || is.processedMeat(f))) add('warning', 'rich', 'Red meat, ghee, butter and cream raise cholesterol; small amounts only.')
  if (is.processedMeat(f)) add('warning', 'processed', 'Processed meat (sausage, salami, ham) is best left out.')
  if (has(g, 'fatty_liver') && is.sugary(f)) add('critical', 'sugar_liver', 'Fatty liver: no sugar, sweets or sugary drinks.')
  if (has(g, 'kidney')) {
    if (is.highK(f)) add('warning', 'potassium', 'Kidney: potassium-rich food in small amounts, as your doctor says.')
    if (is.proteinPowder(f)) add('warning', 'powder_kidney', 'Kidney: protein powder only with your doctor’s OK.')
  }
  if (med(g, 'bp_tablet', 'diuretic') && /salt substitute|low sodium salt|lona/.test(N(f))) add('critical', 'k_salt', 'Salt substitutes are potassium salt: not with BP tablets.')
  if (has(g, 'kidney_stones') && is.oxalate(f)) add('warning', 'oxalate', 'Kidney stones: spinach, beetroot and nuts in small amounts; drink plenty of water.')
  if (has(g, 'hyperthyroid') && is.seaweed(f)) add('warning', 'iodine', 'Hyperthyroid: no seaweed or iodine supplements.')
  if (has(g, 'acidity') && (is.deepFried(f) || is.spicyOrSour(f))) add('warning', 'acid', 'Acidity: fried, spicy and sour food make it worse.')
  if (has(g, 'lactose') && is.lactoseHigh(f)) add('warning', 'lactose', 'Lactose: milk upsets you; curd, buttermilk and paneer are usually fine.')
  if (med(g, 'blood_thinner') && is.vitK(f)) add('tip', 'vitk', 'Blood thinner: keep green leafy vegetables about the same every day, not more one week and none the next.')
  if (is.collagen(f)) add('warning', 'collagen', 'Collagen isn’t a complete protein; count on eggs, dairy, fish, meat or soy.')
  if (is.rawEggWhite(f)) add('warning', 'raw_egg', 'Cook egg whites: raw ones carry salmonella and block biotin.')
  if (g.sex === 'male' && is.spearmint(f)) add('tip', 'spearmint', 'Spearmint tea every day can lower testosterone.')
  for (const d of g.dislikes) if (matches(f, d)) add('tip', `dislike:${d}`, `You don’t like ${d}.`)
  const rank = { critical: 0, warning: 1, tip: 2 }
  return out.sort((a, b) => rank[a.level] - rank[b.level])
}
/** May the maker put this food in a diet for this person (no critical or warning rule, nothing they dislike)? */
export const allowed = (f: F, g: Guard) => !foodRules(f, g).some((r) => r.level !== 'tip' || r.code.startsWith('dislike:'))

/** How much the maker should favour this food for this person (likes, their blood report, protein quality). */
export function favour(f: F, g: Guard): number {
  let w = 1
  if (g.likes.some((l) => matches(f, l))) w *= 2.5
  if ((g.labs.has('hb') || g.labs.has('ferritin') || g.conditions.has('anaemia')) && (is.hemeIron(f) || is.ironRich(f))) w *= 1.6
  if ((g.labs.has('hb') || g.labs.has('ferritin')) && is.vitC(f)) w *= 1.4
  if (g.labs.has('b12') && (T(f).has('dairy') || T(f).has('egg') || T(f).has('fish') || T(f).has('meat'))) w *= 1.5
  if (g.labs.has('vit_d') && (T(f).has('egg') || T(f).has('fish'))) w *= 1.5
  if ((g.labs.has('calcium') || g.conditions.has('osteoporosis') || (g.sex === 'female' && (g.age ?? 0) >= 50)) && is.calciumRich(f)) w *= 1.5
  if (g.sex === 'male' && is.soy(f)) w *= 0.5
  if (g.medicines.has('thyroxine') && is.soy(f)) w *= 0.6
  return w
}

// A whole day ---------------------------------------------------------------------------------------------------------------------
export interface Row { meal: string; item_name: string; food_id?: string | null; quantity: number | null; unit: string | null; calories: number; protein: number; carbs: number; fats: number; fibre?: number; weekday?: number }
export interface Finding {
  id: string; level: Level; text: string
  /** The rows it's about (indexes into the list checked). */ rows?: number[]
  /** What "Change" does: leave the food out, swap it for a safe like food, or add a good protein. */ fix?: 'remove' | 'swap' | 'boost' | 'none'
  /** The days it's about (weekdays 1–7, or 0 for every day), for a point about a whole day. */ days?: number[]
}
export interface DayTargets { calories: number; protein: number; carbs: number; fats: number }
const sumOf = (rows: Row[], k: 'calories' | 'protein' | 'carbs' | 'fats' | 'fibre') => rows.reduce((a, r) => a + Number(r[k] ?? 0), 0)
const gramsOf = (r: Row, f: F) => (r.unit === 'g' || r.unit === 'ml' ? Number(r.quantity ?? 0) : Number(r.quantity ?? 1) * (f.unit === 'g' || f.unit === 'ml' ? Number(f.quantity ?? 100) : 100))

/** Check a diet (one day's rows, or a week's: each day checked) for this person. Foods are looked up by id or name. */
export function checkDiet(rows: Row[], g: Guard, foods: Food[], targets0?: DayTargets | null | ((weekday: number) => DayTargets | null)): Finding[] {
  const byId = new Map(foods.map((f) => [f.id, f]))
  const byName = new Map(foods.map((f) => [f.name.toLowerCase(), f]))
  const foodOf = (r: Row): F => (r.food_id ? byId.get(r.food_id) : undefined) ?? byName.get(r.item_name.toLowerCase()) ?? { name: r.item_name }
  const out: Finding[] = []
  const seen = new Map<string, Finding>()
  const push = (f: Finding) => {
    const k = f.id
    const had = seen.get(k)
    if (had) { had.rows = [...new Set([...(had.rows ?? []), ...(f.rows ?? [])])]; return }
    seen.set(k, f); out.push(f)
  }
  // Each food.
  rows.forEach((r, i) => {
    for (const rule of foodRules(foodOf(r), g)) {
      push({ id: `${rule.code}:${r.item_name}`, level: rule.level, text: `${r.item_name}: ${rule.text}`, rows: [i], fix: rule.level === 'tip' && !rule.code.startsWith('dislike:') ? 'none' : 'swap' })
    }
  })
  const grouped = new Map<string, { level: Level; text: string; places: string[]; rows: number[]; fix: Finding['fix']; days: number[] }>()
  let dayNow = 0
  const perMeal = (id: string, level: Level, text: string, place: string, rows: number[] = [], fix: Finding['fix'] = 'none') => {
    const g0 = grouped.get(id) ?? { level, text, places: [], rows: [], fix, days: [] }
    g0.places.push(place); g0.rows.push(...rows.filter((r) => !g0.rows.includes(r)))
    if (!g0.days.includes(dayNow)) g0.days.push(dayNow)
    grouped.set(id, g0)
  }
  // Each day (a week's diet is checked day by day; every-day rows count on each).
  const days = [...new Set(rows.map((r) => r.weekday ?? 0))].filter((d) => d > 0)
  const dayList = days.length ? days : [0]
  for (const d of dayList) {
    dayNow = d
    const idx = rows.map((r, i) => ({ r, i })).filter(({ r }) => (d === 0 ? true : r.weekday === d || ((r.weekday ?? 0) === 0 && !rows.some((x) => x.weekday === d && x.meal === r.meal))))
    const dayRows = idx.map((x) => x.r)
    const tag = days.length ? ` (day ${d})` : ''
    const kcal = sumOf(dayRows, 'calories'), prot = sumOf(dayRows, 'protein'), fats = sumOf(dayRows, 'fats'), carbs = sumOf(dayRows, 'carbs'), fibre = sumOf(dayRows, 'fibre')
    const usable = idx.reduce((a, { r }) => a + usableProtein(foodOf(r), Number(r.protein)), 0)
    // Each day's own targets when they differ (training and rest days).
    const targets = typeof targets0 === 'function' ? targets0(d) : targets0
    const floor = g.sex === 'male' ? 1500 : 1200
    const day = days.length ? `day ${d}` : 'a day'
    if (kcal > 0 && kcal < floor && !(pregnant(g) || nursing(g))) perMeal('floor', 'critical', `Below the safe floor of ${floor} kcal a day`, `${day}: ${Math.round(kcal)} kcal`)
    if ((pregnant(g) || nursing(g)) && kcal > 0 && kcal < 1800) perMeal('floor', 'critical', 'Too few calories for pregnancy or breastfeeding', `${day}: ${Math.round(kcal)} kcal`)
    if (targets) {
      if (Math.abs(kcal - targets.calories) > targets.calories * 0.12) perMeal('kcal', 'warning', `Calories off the ${targets.calories} kcal planned`, `${day}: ${Math.round(kcal)} kcal`)
      if (prot < targets.protein * 0.85) perMeal('prot', 'warning', `Protein short of ${targets.protein} g`, `${day}: ${Math.round(prot)} g`, [], 'boost')
    }
    if (prot > 0 && usable < prot * 0.75) perMeal('quality', 'warning', 'Most protein is from grains, dal or nuts, which the body uses less well. Add curd, paneer, eggs, soy, fish or chicken as they eat', `${day}: ${Math.round(usable)} of ${Math.round(prot)} g used well`, [], 'boost')
    if (g.weightKg && has(g, 'kidney') && prot > g.weightKg * 0.8 * 1.1) perMeal('kidneyp', 'critical', `Protein over the kidney limit of about ${Math.round(g.weightKg * 0.8)} g`, `${day}: ${Math.round(prot)} g`)
    if (g.weightKg && prot > g.weightKg * 2.6) perMeal('toomuchp', 'warning', `More protein than the body uses (${Math.round(g.weightKg * 2.2)} g is plenty)`, `${day}: ${Math.round(prot)} g`)
    if (kcal > 0 && (fats * 9) / kcal < 0.2) perMeal('lowfat', 'warning', 'Fat under 20% of calories can lower hormone levels', `${day}: ${Math.round(((fats * 9) / kcal) * 100)}%`)
    if (kcal > 1200 && fibre < 20) perMeal('fibre', 'tip', 'Fibre under 25 g; add vegetables, dal, fruit and whole grains', `${day}: ${Math.round(fibre)} g`)
    if (med(g, 'insulin', 'sugar_tablet') && carbs < 100) perMeal('hypo', 'critical', 'Carbs too low on insulin or diabetes tablets; blood sugar can drop dangerously', `${day}: ${Math.round(carbs)} g`)
    // Soy and flax for men.
    if (g.sex === 'male') {
      const soyP = idx.filter(({ r }) => is.soy(foodOf(r))).reduce((a, { r }) => a + Number(r.protein), 0)
      if (soyP > 30) perMeal('soy', 'warning', 'For men, one serving of soy a day (about 25 g of soy protein) is plenty', `${day}: ${Math.round(soyP)} g`, idx.filter(({ r }) => is.soy(foodOf(r))).map((x) => x.i), 'swap')
      const flaxG = idx.filter(({ r }) => is.flax(foodOf(r))).reduce((a, { r }) => a + gramsOf(r, foodOf(r)), 0)
      if (flaxG > 15) perMeal('flax', 'tip', 'A tablespoon (10 g) of flax seeds a day is enough', `${day}: ${Math.round(flaxG)} g`)
    }
    // Caffeine.
    const caff = idx.filter(({ r }) => is.caffeine(foodOf(r)))
    const cups = caff.reduce((a, { r }) => a + Math.max(1, Number(r.quantity ?? 1) / (r.unit === 'ml' ? 200 : 1)), 0)
    if ((pregnant(g) || nursing(g)) && cups > 2) perMeal('caff', 'warning', 'Two cups of tea or coffee a day at most in pregnancy', `${day}: ${Math.round(cups)}`)
    if (has(g, 'osteoporosis', 'hypertension', 'acidity') && cups > 3) perMeal('caff', 'warning', 'Keep tea or coffee to 2–3 cups a day', `${day}: ${Math.round(cups)}`)
    // Meals (the same point at several meals or days is listed once, with where).
    const meals = [...new Set(dayRows.map((r) => r.meal))]
    for (const m of meals) {
      const mi = idx.filter(({ r }) => r.meal === m)
      const fs = mi.map(({ r }) => foodOf(r))
      const any = (p: (f: F) => boolean) => fs.some(p)
      const where = mi.map((x) => x.i)
      const at = `${m}${tag}`
      if (any(is.caffeine) && any(is.ironRich) && (g.labs.has('hb') || g.labs.has('ferritin') || has(g, 'anaemia') || g.sex === 'female'))
        perMeal('teairon', 'warning', 'Tea or coffee with an iron-rich meal cuts the iron absorbed by up to half; have it an hour later.', at, mi.filter(({ r }) => is.caffeine(foodOf(r))).map((x) => x.i), 'remove')
      if ((g.labs.has('hb') || g.labs.has('ferritin') || has(g, 'anaemia')) && any(is.ironRich) && !any(is.hemeIron) && !any(is.vitC))
        perMeal('vitc', 'tip', 'Squeeze lemon or add amla, tomato or guava: vitamin C helps the body take up iron from plant foods.', at)
      if (any((f) => /spinach|palak/.test(N(f))) && any((f) => /paneer|curd|milk/.test(N(f))))
        perMeal('palakpaneer', 'tip', 'Spinach binds the calcium in paneer or curd, so less of both is absorbed. Fine now and then; don’t count it as calcium.', at)
      if (has(g, 'diabetes', 'prediabetes', 'high_cholesterol', 'heart') && any(is.deepFried) && any(is.sugary))
        perMeal('friedsweet', 'warning', 'Fried food with sweets is the worst pair for blood sugar and cholesterol.', at, where, 'remove')
      const mc = mi.reduce((a, { r }) => a + Number(r.carbs), 0), mp = mi.reduce((a, { r }) => a + Number(r.protein), 0)
      if (has(g, 'diabetes', 'prediabetes', 'pcos') && mc > 30 && mp < 10)
        perMeal('carbonly', 'warning', 'Carbs with too little protein spike blood sugar; add dal, curd, egg or paneer.', `${at}: ${Math.round(mc)} g carbs, ${Math.round(mp)} g protein`, where, 'boost')
      if (mp > 70) perMeal('onebig', 'tip', 'Over 70 g protein in one meal; the body builds more from 25–40 g spread over the day.', at)
      if (med(g, 'thyroxine') && /early|breakfast/i.test(m) && (any(is.soy) || any(is.calciumRich) || any(is.caffeine)))
        perMeal('thyrox', 'warning', 'Take the thyroid tablet 30–60 minutes before this meal; keep soy, milk and coffee 4 hours from it if you can.', at)
      if (med(g, 'iron') && any(is.calciumRich) && any(is.ironRich)) perMeal('ironcal', 'tip', 'Don’t take the iron tablet with this meal; calcium blocks it.', at)
      if (/dinner|bed/i.test(m) && any(is.caffeine)) perMeal('latecaff', 'tip', 'Tea or coffee late in the day can spoil sleep.', at, where)
    }
  }
  for (const [id, x] of grouped) {
    const list = x.places.length > 4 ? `${x.places.slice(0, 4).join(', ')} and ${x.places.length - 4} more` : x.places.join(', ')
    push({ id, level: x.level, text: `${x.text} (${list})`, rows: x.rows.length ? x.rows : undefined, fix: x.fix, days: x.days })
  }
  if (med(g, 'metformin', 'acid')) push({ id: 'b12med', level: 'tip', text: 'Metformin or acidity tablets taken for a long time lower vitamin B12; curd, milk, eggs or fish daily, and a yearly B12 test.', fix: 'none' })
  if (med(g, 'steroid')) push({ id: 'steroid', level: 'tip', text: 'Steroids raise blood sugar and thin bones: little sugar, plenty of calcium and protein.', fix: 'none' })
  if (has(g, 'hypothyroid') && !med(g, 'thyroxine')) push({ id: 'thyro', level: 'tip', text: 'Hypothyroid: cooked cabbage and broccoli are fine; very large amounts of raw ones and soy every day are better avoided.', fix: 'none' })
  const rank = { critical: 0, warning: 1, tip: 2 }
  return out.sort((a, b) => rank[a.level] - rank[b.level])
}

/** The diet check's own fixes, made before anyone sees the diet (part 82): a food it warns about is swapped for a safe
 *  like food or left out, and a day or meal short of good protein gets one (twice a day at most), until nothing it can
 *  fix is left. What's left (calories off target, say) is for the coach or the client to answer. */
export function autoFixDiet<R extends Row>(rows0: R[], o: {
  check: (rows: R[]) => Finding[]
  swap: (r: R) => R | null
  boost: (rows: R[], at: { weekday: number; meal: string | null }) => R | null
}): { rows: R[]; fixed: string[] } {
  let rows = rows0
  const fixed: string[] = [], stuck = new Set<string>(), boosted = new Map<number, number>()
  for (let pass = 0; pass < 60; pass++) {
    const f = o.check(rows).find((x) => x.level !== 'tip' && x.fix && x.fix !== 'none' && !stuck.has(x.id))
    if (!f) break
    let next = rows
    const at = new Set(f.rows ?? [])
    if (f.fix === 'remove' && at.size) next = rows.filter((_, i) => !at.has(i))
    else if (f.fix === 'swap' && at.size) next = rows.flatMap((r, i) => { if (!at.has(i)) return [r]; const alt = o.swap(r); return alt ? [alt] : [] })
    else if (f.fix === 'boost') {
      const where = f.rows?.length
        ? [...new Map(f.rows.filter((i) => rows[i]).map((i) => [`${rows[i].weekday ?? 0}|${rows[i].meal}`, { weekday: rows[i].weekday ?? 0, meal: rows[i].meal as string | null }])).values()]
        : (f.days?.length ? f.days : [0]).map((d) => ({ weekday: d, meal: null }))
      for (const w of where) {
        if ((boosted.get(w.weekday) ?? 0) >= 2) continue
        const b = o.boost(next, w)
        if (b) { next = [...next, b]; boosted.set(w.weekday, (boosted.get(w.weekday) ?? 0) + 1) }
      }
    }
    if (next === rows) { stuck.add(f.id); continue }
    rows = next; fixed.push(f.text)
  }
  return { rows, fixed }
}

/** The foods to add when protein is short or low in quality, best first: high quality, lean, fitting the person. */
export function boosters(foods: Food[], g: Guard, fits: (f: Food) => boolean): Food[] {
  return foods.filter((f) => f.studio_id === null && (f.category === 'protein' || f.category === 'dairy') && fits(f) && allowed(f, g) && proteinQuality(f) >= 0.9
      && (Number(f.protein) * 4) / Math.max(1, Number(f.calories)) > 0.35 && /s|b/.test(f.meals ?? ''))
    .sort((a, b) => (usableProtein(b) / Math.max(1, Number(b.calories))) * favour(b, g) - (usableProtein(a) / Math.max(1, Number(a.calories))) * favour(a, g))
}
