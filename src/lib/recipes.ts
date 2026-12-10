import { allowed, favour, matches, proteinQuality, type Guard } from './nutrition'

// The recipe maker (part 51): a recipe for one meal, with every ingredient weighed to hit the meal's calories and macros.
// Raw weights (before cooking), from the Indian food composition tables (IFCT 2017) and USDA where IFCT has none.
// The free app makes basic recipes; Premium adds the best ones: proteins the body uses well, soaked, sprouted or fermented
// pulses and grains (less phytate, more minerals absorbed), vitamin C with plant iron, and their blood report and likes.

type Ing = { name: string; kcal: number; p: number; c: number; f: number; fi: number; tags?: string[]; piece?: { g: number; one: string; many: string } }
/** Per 100 g raw (or as named). */
export const ING: Record<string, Ing> = {
  rice: { name: 'Rice, raw', kcal: 360, p: 7, c: 79, f: 0.6, fi: 1.3, tags: ['highgi'] },
  brown_rice: { name: 'Brown rice, raw', kcal: 362, p: 7.5, c: 76, f: 2.7, fi: 3.4 },
  millet: { name: 'Foxtail millet, raw', kcal: 331, p: 12.3, c: 60, f: 4.3, fi: 6.7 },
  atta: { name: 'Whole wheat flour (atta)', kcal: 340, p: 12, c: 70, f: 1.7, fi: 11, tags: ['gluten'] },
  oats: { name: 'Rolled oats', kcal: 389, p: 16.9, c: 66, f: 6.9, fi: 10.6, tags: ['gluten'] },
  besan: { name: 'Gram flour (besan)', kcal: 387, p: 22, c: 58, f: 6.7, fi: 10.8 },
  ragi: { name: 'Ragi flour', kcal: 328, p: 7.3, c: 72, f: 1.3, fi: 11.5 },
  rava: { name: 'Semolina (rava)', kcal: 360, p: 12.7, c: 73, f: 1, fi: 3.9, tags: ['gluten', 'highgi'] },
  moong_dal: { name: 'Moong dal, raw', kcal: 347, p: 24, c: 60, f: 1.2, fi: 8 },
  moong_whole: { name: 'Whole green moong, raw', kcal: 347, p: 24, c: 63, f: 1.2, fi: 16 },
  masoor: { name: 'Masoor dal, raw', kcal: 352, p: 24.6, c: 63, f: 1.1, fi: 10.7 },
  toor: { name: 'Toor dal, raw', kcal: 343, p: 21.7, c: 63, f: 1.5, fi: 15 },
  urad: { name: 'Urad dal, raw', kcal: 341, p: 25, c: 59, f: 1.6, fi: 18 },
  rajma: { name: 'Rajma, raw', kcal: 333, p: 23.6, c: 60, f: 0.8, fi: 24.9 },
  chana: { name: 'Kabuli chana, raw', kcal: 364, p: 19.3, c: 61, f: 6, fi: 17 },
  soya: { name: 'Soya chunks, dry', kcal: 345, p: 52, c: 33, f: 0.5, fi: 13, tags: ['soy'] },
  paneer: { name: 'Paneer', kcal: 265, p: 18.3, c: 1.2, f: 20.8, fi: 0, tags: ['dairy'] },
  tofu: { name: 'Firm tofu', kcal: 144, p: 17.3, c: 2.8, f: 8.7, fi: 2.3, tags: ['soy'] },
  egg: { name: 'Eggs', kcal: 143, p: 12.6, c: 0.7, f: 9.5, fi: 0, tags: ['egg'], piece: { g: 50, one: 'egg', many: 'eggs' } },
  egg_white: { name: 'Egg whites', kcal: 52, p: 10.9, c: 0.7, f: 0.2, fi: 0, tags: ['egg'], piece: { g: 33, one: 'egg white', many: 'egg whites' } },
  chicken: { name: 'Chicken breast, raw', kcal: 120, p: 22.5, c: 0, f: 2.6, fi: 0, tags: ['meat'] },
  fish: { name: 'Fish (rohu or seer), raw', kcal: 97, p: 19, c: 0, f: 2, fi: 0, tags: ['fish'] },
  prawns: { name: 'Prawns, raw', kcal: 85, p: 20, c: 0.2, f: 0.5, fi: 0, tags: ['shellfish'] },
  mutton: { name: 'Lean mutton, raw', kcal: 109, p: 20.6, c: 0, f: 2.3, fi: 0, tags: ['meat'] },
  curd: { name: 'Curd (toned milk)', kcal: 61, p: 3.5, c: 4.7, f: 3.3, fi: 0, tags: ['dairy'] },
  hung_curd: { name: 'Hung curd or Greek yogurt', kcal: 97, p: 9, c: 4, f: 5, fi: 0, tags: ['dairy'] },
  milk: { name: 'Toned milk', kcal: 58, p: 3.1, c: 4.7, f: 3, fi: 0, tags: ['dairy'] },
  whey: { name: 'Whey protein', kcal: 400, p: 80, c: 10, f: 5, fi: 0, tags: ['dairy'] },
  oil: { name: 'Cooking oil', kcal: 900, p: 0, c: 0, f: 100, fi: 0 },
  ghee: { name: 'Ghee', kcal: 900, p: 0, c: 0, f: 100, fi: 0, tags: ['dairy'] },
  peanuts: { name: 'Peanuts', kcal: 567, p: 25.8, c: 16, f: 49, fi: 8.5, tags: ['peanut'] },
  almonds: { name: 'Almonds', kcal: 579, p: 21.2, c: 21.6, f: 49.9, fi: 12.5, tags: ['nuts'] },
  chia: { name: 'Chia seeds', kcal: 486, p: 16.5, c: 42, f: 30.7, fi: 34.4 },
  pumpkin_seeds: { name: 'Pumpkin seeds', kcal: 559, p: 30.2, c: 10.7, f: 49, fi: 6 },
  onion: { name: 'Onion', kcal: 40, p: 1.1, c: 9.3, f: 0.1, fi: 1.7, tags: ['root'] },
  tomato: { name: 'Tomato', kcal: 18, p: 0.9, c: 3.9, f: 0.2, fi: 1.2 },
  spinach: { name: 'Spinach (palak)', kcal: 23, p: 2.9, c: 3.6, f: 0.4, fi: 2.2 },
  capsicum: { name: 'Capsicum', kcal: 20, p: 0.9, c: 4.6, f: 0.2, fi: 1.7 },
  carrot: { name: 'Carrot', kcal: 41, p: 0.9, c: 9.6, f: 0.2, fi: 2.8, tags: ['root'] },
  beans: { name: 'Green beans', kcal: 31, p: 1.8, c: 7, f: 0.2, fi: 2.7 },
  peas: { name: 'Green peas', kcal: 81, p: 5.4, c: 14.5, f: 0.4, fi: 5.1 },
  cucumber: { name: 'Cucumber', kcal: 15, p: 0.7, c: 3.6, f: 0.1, fi: 0.5 },
  broccoli: { name: 'Broccoli', kcal: 34, p: 2.8, c: 6.6, f: 0.4, fi: 2.6 },
  ginger_garlic: { name: 'Ginger and garlic', kcal: 100, p: 4, c: 21, f: 0.3, fi: 2, tags: ['root'] },
  lemon: { name: 'Lemon juice', kcal: 22, p: 0.4, c: 6.9, f: 0.2, fi: 0.3 },
  amla: { name: 'Amla', kcal: 44, p: 0.9, c: 10, f: 0.6, fi: 4.3 },
  banana: { name: 'Banana', kcal: 89, p: 1.1, c: 22.8, f: 0.3, fi: 2.6, piece: { g: 110, one: 'banana', many: 'bananas' } },
  apple: { name: 'Apple', kcal: 52, p: 0.3, c: 13.8, f: 0.2, fi: 2.4 },
  guava: { name: 'Guava', kcal: 68, p: 2.6, c: 14.3, f: 1, fi: 5.4 },
  orange: { name: 'Orange', kcal: 47, p: 0.9, c: 11.8, f: 0.1, fi: 2.4 },
  berries: { name: 'Berries', kcal: 50, p: 0.8, c: 12, f: 0.3, fi: 3 },
}

type Role = 'protein' | 'carb' | 'fat' | 'veg' | 'fixed'
interface Part { ing: keyof typeof ING; g: number; min: number; max: number; role: Role; step?: number }
export interface Recipe {
  id: string; name: string; meals: string; best?: boolean; cuisine: 'south' | 'north' | 'global'; mins: number
  parts: Part[]; steps: string[]; why?: string
}
const P = (ing: keyof typeof ING, g: number, min: number, max: number, role: Role, step?: number): Part => ({ ing, g, min, max, role, step })

export const RECIPES: Recipe[] = [
  // Basic ------------------------------------------------------------------------------------------------------------------
  { id: 'egg-bhurji-roti', name: 'Egg bhurji with phulkas', meals: 'bld', cuisine: 'north', mins: 20, parts: [
    P('egg', 150, 100, 250, 'protein', 50), P('onion', 50, 30, 80, 'veg'), P('tomato', 60, 40, 100, 'veg'), P('oil', 5, 3, 12, 'fat', 1), P('atta', 60, 30, 120, 'carb')],
    steps: ['Knead the atta with water into a soft dough; rest 10 minutes.', 'Heat the oil, soften the chopped onion, add tomato, salt, turmeric and chilli.', 'Beat in the eggs and stir on low heat until just set.', 'Roll and cook the phulkas on a hot tawa; serve together.'] },
  { id: 'moong-dal-rice', name: 'Moong dal, rice and salad', meals: 'ld', cuisine: 'south', mins: 30, parts: [
    P('moong_dal', 60, 40, 100, 'protein'), P('rice', 70, 40, 130, 'carb'), P('tomato', 50, 30, 80, 'veg'), P('onion', 30, 20, 50, 'veg'), P('oil', 5, 3, 12, 'fat', 1), P('cucumber', 100, 50, 150, 'veg')],
    steps: ['Rinse the dal and rice. Pressure-cook the dal with tomato and turmeric (3 whistles) and the rice separately.', 'Temper the oil with mustard, cumin, curry leaves and onion; pour over the dal.', 'Serve with the rice and sliced cucumber.'] },
  { id: 'veg-upma-curd', name: 'Vegetable upma with curd', meals: 'b', cuisine: 'south', mins: 20, parts: [
    P('rava', 50, 30, 90, 'carb'), P('carrot', 40, 20, 60, 'veg'), P('beans', 40, 20, 60, 'veg'), P('peas', 30, 20, 50, 'veg'), P('onion', 30, 20, 50, 'veg'), P('oil', 6, 3, 12, 'fat', 1), P('curd', 150, 100, 250, 'protein')],
    steps: ['Dry-roast the rava until it smells nutty; keep aside.', 'Heat the oil, add mustard, urad dal, curry leaves, onion and the chopped vegetables; cook 5 minutes.', 'Add 2½ times the rava’s volume of hot water with salt, then the rava slowly while stirring; cover and cook 3 minutes.', 'Serve with the curd.'] },
  { id: 'oats-milk-banana', name: 'Oats porridge with milk and banana', meals: 'b', cuisine: 'global', mins: 10, parts: [
    P('oats', 50, 30, 90, 'carb'), P('milk', 250, 150, 400, 'protein'), P('banana', 60, 0, 120, 'carb'), P('almonds', 10, 0, 20, 'fat', 5)],
    steps: ['Simmer the oats in the milk for 5 minutes, stirring.', 'Top with the sliced banana and chopped almonds. No sugar needed.'] },
  { id: 'paneer-bhurji-roti', name: 'Paneer bhurji with phulkas', meals: 'bld', cuisine: 'north', mins: 20, parts: [
    P('paneer', 100, 60, 180, 'protein'), P('onion', 50, 30, 80, 'veg'), P('tomato', 60, 40, 100, 'veg'), P('capsicum', 40, 20, 80, 'veg'), P('oil', 4, 2, 10, 'fat', 1), P('atta', 60, 30, 120, 'carb')],
    steps: ['Knead the atta into a soft dough.', 'Heat the oil, cook the onion, capsicum and tomato with salt, turmeric and garam masala.', 'Crumble in the paneer and cook 2 minutes.', 'Serve with hot phulkas.'] },
  { id: 'chicken-curry-rice', name: 'Chicken curry with rice', meals: 'ld', cuisine: 'south', mins: 35, parts: [
    P('chicken', 150, 100, 250, 'protein'), P('onion', 60, 40, 100, 'veg'), P('tomato', 60, 40, 100, 'veg'), P('ginger_garlic', 10, 5, 15, 'fixed'), P('oil', 8, 4, 15, 'fat', 1), P('rice', 70, 40, 130, 'carb')],
    steps: ['Cook the rice.', 'Heat the oil, brown the onion, add ginger-garlic paste, tomato, salt, turmeric, chilli and coriander powder.', 'Add the chicken pieces and a little water; cover and cook 15–20 minutes until done.', 'Serve with the rice.'] },
  { id: 'curd-rice', name: 'Curd rice with cucumber', meals: 'l', cuisine: 'south', mins: 15, parts: [
    P('rice', 60, 40, 110, 'carb'), P('curd', 200, 150, 350, 'protein'), P('cucumber', 60, 30, 100, 'veg'), P('oil', 3, 2, 6, 'fat', 1), P('peanuts', 0, 0, 20, 'fat', 5)],
    steps: ['Cook the rice soft and let it cool.', 'Mix in the curd, grated cucumber and salt.', 'Temper the oil with mustard, curry leaves, green chilli and the peanuts; pour over.'] },
  { id: 'sprouts-chaat', name: 'Moong sprouts chaat', meals: 'bls', cuisine: 'global', mins: 10, parts: [
    P('moong_whole', 50, 30, 80, 'protein'), P('onion', 30, 20, 50, 'veg'), P('tomato', 50, 30, 80, 'veg'), P('cucumber', 50, 30, 80, 'veg'), P('lemon', 10, 5, 15, 'fixed')],
    steps: ['Soak the moong overnight, drain and leave covered for a day to sprout (or buy sprouts).', 'Steam the sprouts 5 minutes.', 'Toss with the chopped onion, tomato and cucumber, salt, chaat masala and the lemon juice.'] },
  { id: 'besan-chilla-curd', name: 'Besan chilla with curd', meals: 'b', cuisine: 'north', mins: 20, parts: [
    P('besan', 60, 40, 100, 'protein'), P('onion', 30, 20, 50, 'veg'), P('tomato', 30, 20, 50, 'veg'), P('oil', 5, 3, 10, 'fat', 1), P('curd', 150, 100, 250, 'protein')],
    steps: ['Whisk the besan with water into a pouring batter; add onion, tomato, salt, ajwain and green chilli.', 'Spread thin on a hot oiled tawa; cook both sides.', 'Serve with the curd.'] },
  { id: 'fish-curry-rice', name: 'Fish curry with rice', meals: 'ld', cuisine: 'south', mins: 30, parts: [
    P('fish', 150, 100, 250, 'protein'), P('onion', 50, 30, 80, 'veg'), P('tomato', 60, 40, 100, 'veg'), P('oil', 8, 4, 15, 'fat', 1), P('rice', 70, 40, 130, 'carb')],
    steps: ['Cook the rice.', 'Heat the oil, cook the onion and tomato with salt, turmeric, chilli and a little tamarind water.', 'Slide in the fish; simmer 8–10 minutes without stirring hard.', 'Serve with the rice.'] },
  { id: 'rajma-rice', name: 'Rajma with rice', meals: 'ld', cuisine: 'north', mins: 45, parts: [
    P('rajma', 60, 40, 100, 'protein'), P('onion', 50, 30, 80, 'veg'), P('tomato', 80, 50, 120, 'veg'), P('oil', 6, 3, 12, 'fat', 1), P('rice', 60, 30, 110, 'carb')],
    steps: ['Soak the rajma overnight; drain and pressure-cook in fresh water until soft (6–8 whistles).', 'Cook onion and tomato in the oil with ginger, garlic and spices; add the rajma and simmer 10 minutes.', 'Serve with the rice.'] },
  { id: 'yogurt-fruit-bowl', name: 'Hung curd bowl with fruit and seeds', meals: 'bs', cuisine: 'global', mins: 5, parts: [
    P('hung_curd', 150, 100, 250, 'protein'), P('apple', 100, 50, 150, 'carb'), P('chia', 10, 5, 15, 'fat', 5)],
    steps: ['Spoon the hung curd into a bowl.', 'Top with the chopped apple and chia seeds.'] },
  { id: 'tofu-stirfry-rice', name: 'Tofu and vegetable stir-fry with rice', meals: 'ld', cuisine: 'global', mins: 20, parts: [
    P('tofu', 120, 80, 200, 'protein'), P('capsicum', 60, 40, 100, 'veg'), P('onion', 40, 20, 60, 'veg'), P('broccoli', 60, 30, 100, 'veg'), P('oil', 6, 3, 12, 'fat', 1), P('rice', 60, 30, 110, 'carb')],
    steps: ['Cook the rice. Press the tofu dry and cut into cubes.', 'Sear the tofu in the oil until golden; add the vegetables and toss on high heat 4 minutes.', 'Season with salt, pepper and a little soy sauce; serve with the rice.'] },

  // Best (Premium) ------------------------------------------------------------------------------------------------------------
  { id: 'pesarattu-paneer', name: 'Pesarattu with paneer filling', meals: 'b', best: true, cuisine: 'south', mins: 25, parts: [
    P('moong_whole', 60, 40, 100, 'protein'), P('rice', 10, 0, 20, 'carb'), P('paneer', 50, 30, 100, 'protein'), P('onion', 30, 20, 50, 'veg'), P('ginger_garlic', 5, 3, 10, 'fixed'), P('oil', 4, 2, 8, 'fat', 1), P('tomato', 40, 20, 60, 'veg')],
    steps: ['Soak the whole moong and rice for 6–8 hours; grind with ginger, green chilli and salt to a thick batter.', 'Spread thin on a hot tawa, drizzle the oil, sprinkle onion.', 'Fill with crumbled paneer, fold, and serve with a quick tomato chutney.'],
    why: 'Soaking cuts the phytates that block iron and zinc; moong with paneer gives a complete protein.' },
  { id: 'egg-spinach-omelette', name: 'Egg and spinach omelette, roti and orange', meals: 'b', best: true, cuisine: 'global', mins: 15, parts: [
    P('egg', 150, 100, 250, 'protein', 50), P('spinach', 50, 30, 80, 'veg'), P('tomato', 40, 20, 60, 'veg'), P('oil', 4, 2, 8, 'fat', 1), P('atta', 40, 0, 90, 'carb'), P('orange', 120, 80, 180, 'carb')],
    steps: ['Wilt the spinach and tomato in the oil; pour over the beaten eggs and cook folded.', 'Serve with phulkas and the orange.'],
    why: 'Eggs are among the best-used proteins; the orange’s vitamin C helps absorb the iron in the spinach and wheat.' },
  { id: 'chicken-millet-bowl', name: 'Chicken, millet and vegetable bowl with lemon', meals: 'ld', best: true, cuisine: 'global', mins: 30, parts: [
    P('chicken', 150, 100, 250, 'protein'), P('millet', 60, 30, 110, 'carb'), P('broccoli', 80, 40, 120, 'veg'), P('capsicum', 60, 30, 100, 'veg'), P('oil', 6, 3, 12, 'fat', 1), P('lemon', 10, 5, 15, 'fixed')],
    steps: ['Rinse the millet and cook with 2½ times water for 15 minutes.', 'Season the chicken with salt, pepper and garlic; pan-grill in half the oil.', 'Toss the vegetables in the rest of the oil; build the bowl and squeeze over the lemon.'],
    why: 'Chicken’s iron is the easily absorbed kind, and it helps the body take up the millet’s iron too; lemon adds vitamin C.' },
  { id: 'fish-brownrice-lemon', name: 'Grilled fish with brown rice and beans', meals: 'ld', best: true, cuisine: 'south', mins: 30, parts: [
    P('fish', 160, 100, 250, 'protein'), P('brown_rice', 60, 30, 110, 'carb'), P('beans', 100, 60, 150, 'veg'), P('oil', 6, 3, 12, 'fat', 1), P('lemon', 10, 5, 15, 'fixed')],
    steps: ['Soak the brown rice 30 minutes, then cook.', 'Rub the fish with turmeric, chilli, salt and lemon; grill or pan-sear 3–4 minutes a side.', 'Sauté the beans with garlic; serve together.'],
    why: 'Fish gives complete protein, vitamin D, B12 and omega-3 fats.' },
  { id: 'rajma-jeera-rice-salad', name: 'Soaked rajma with jeera rice and onion-lemon salad', meals: 'ld', best: true, cuisine: 'north', mins: 45, parts: [
    P('rajma', 60, 40, 100, 'protein'), P('rice', 55, 30, 100, 'carb'), P('tomato', 80, 50, 120, 'veg'), P('onion', 60, 40, 80, 'veg'), P('oil', 6, 3, 12, 'fat', 1), P('lemon', 10, 5, 15, 'fixed'), P('curd', 100, 0, 200, 'protein')],
    steps: ['Soak the rajma 8–12 hours, throw the water away and pressure-cook in fresh water.', 'Make the gravy with tomato, half the onion and spices; simmer the rajma in it.', 'Cook the rice with cumin. Slice the rest of the onion with lemon and salt.', 'Serve with the curd.'],
    why: 'Soaking and draining removes much of the phytate and gas; lemon’s vitamin C lifts iron uptake; curd and rice complete the protein.' },
  { id: 'sprouts-paneer-salad', name: 'Sprouted moong and paneer salad', meals: 'ls', best: true, cuisine: 'global', mins: 10, parts: [
    P('moong_whole', 40, 25, 60, 'protein'), P('paneer', 60, 30, 100, 'protein'), P('cucumber', 60, 30, 100, 'veg'), P('tomato', 50, 30, 80, 'veg'), P('pumpkin_seeds', 10, 5, 15, 'fat', 5), P('lemon', 10, 5, 15, 'fixed')],
    steps: ['Sprout the moong (soak overnight, then a day covered); steam 5 minutes.', 'Toss with paneer cubes, cucumber, tomato, salt, pepper and lemon; top with the seeds.'],
    why: 'Sprouting raises the protein’s digestibility and vitamin C; paneer makes it a complete protein.' },
  { id: 'dal-palak-brownrice', name: 'Masoor dal palak with brown rice and lemon', meals: 'ld', best: true, cuisine: 'north', mins: 35, parts: [
    P('masoor', 60, 40, 100, 'protein'), P('spinach', 80, 50, 120, 'veg'), P('tomato', 50, 30, 80, 'veg'), P('ghee', 5, 3, 8, 'fat', 1), P('brown_rice', 55, 30, 100, 'carb'), P('lemon', 10, 5, 15, 'fixed')],
    steps: ['Pressure-cook the dal with tomato and turmeric.', 'Stir in the chopped spinach and simmer 3 minutes; temper with ghee, cumin and garlic.', 'Serve with the brown rice; squeeze the lemon just before eating.'],
    why: 'Spinach’s own iron is poorly absorbed; the dal brings more, and lemon’s vitamin C helps the body take it up.' },
  { id: 'overnight-oats-protein', name: 'Overnight oats with hung curd, chia and guava', meals: 'b', best: true, cuisine: 'global', mins: 5, parts: [
    P('oats', 45, 30, 80, 'carb'), P('hung_curd', 150, 100, 250, 'protein'), P('milk', 100, 50, 200, 'protein'), P('chia', 10, 5, 15, 'fat', 5), P('guava', 100, 50, 150, 'carb')],
    steps: ['Mix the oats, hung curd, milk and chia in a jar; refrigerate overnight.', 'Top with chopped guava in the morning.'],
    why: 'Soaking oats overnight in curd lowers phytate; guava is one of the richest vitamin C fruits.' },
  { id: 'tofu-bhurji-roti', name: 'Tofu bhurji with phulkas and capsicum', meals: 'bld', best: true, cuisine: 'north', mins: 20, parts: [
    P('tofu', 150, 100, 220, 'protein'), P('onion', 40, 20, 60, 'veg'), P('tomato', 50, 30, 80, 'veg'), P('capsicum', 50, 30, 80, 'veg'), P('oil', 5, 3, 10, 'fat', 1), P('atta', 50, 30, 100, 'carb'), P('lemon', 10, 5, 15, 'fixed')],
    steps: ['Crumble the tofu. Cook onion, capsicum and tomato in the oil with turmeric and spices.', 'Add the tofu and cook 3 minutes; finish with lemon.', 'Serve with phulkas.'],
    why: 'Soy is the best-used plant protein; vitamin C from capsicum and lemon helps with its iron.' },
  { id: 'egg-curry-millet', name: 'Egg curry with foxtail millet', meals: 'ld', best: true, cuisine: 'south', mins: 30, parts: [
    P('egg', 150, 100, 250, 'protein', 50), P('onion', 50, 30, 80, 'veg'), P('tomato', 70, 40, 100, 'veg'), P('oil', 6, 3, 12, 'fat', 1), P('millet', 60, 30, 110, 'carb')],
    steps: ['Boil the eggs 10 minutes, peel and score them.', 'Make an onion-tomato gravy in the oil with ginger, garlic and spices; simmer the eggs in it 5 minutes.', 'Serve with the cooked millet.'] },
  { id: 'mutton-stew-rice', name: 'Mutton and vegetable stew with rice', meals: 'ld', best: true, cuisine: 'south', mins: 50, parts: [
    P('mutton', 120, 80, 200, 'protein'), P('onion', 40, 30, 60, 'veg'), P('carrot', 50, 30, 80, 'veg'), P('beans', 50, 30, 80, 'veg'), P('oil', 5, 3, 10, 'fat', 1), P('rice', 60, 30, 110, 'carb')],
    steps: ['Pressure-cook the mutton with onion, ginger, garlic, whole spices and water (5–6 whistles).', 'Add the vegetables and simmer until tender.', 'Serve with the rice.'],
    why: 'Lean mutton gives the best-absorbed iron, zinc and B12; keep red meat to once or twice a week.' },
  { id: 'ragi-urad-dosa', name: 'Fermented ragi dosa with curd and tomato chutney', meals: 'b', best: true, cuisine: 'south', mins: 20, parts: [
    P('ragi', 50, 30, 90, 'carb'), P('urad', 25, 15, 40, 'protein'), P('oil', 5, 3, 10, 'fat', 1), P('curd', 150, 100, 250, 'protein'), P('tomato', 60, 30, 80, 'veg')],
    steps: ['Soak the urad 4 hours and grind; mix with the ragi flour, salt and water; ferment overnight.', 'Spread on a hot tawa with the oil; cook until crisp.', 'Serve with the curd and a quick tomato chutney.'],
    why: 'Fermentation breaks down phytate, so more of ragi’s calcium and iron is absorbed.' },
  { id: 'prawn-stirfry-rice', name: 'Prawn and vegetable stir-fry with rice', meals: 'ld', best: true, cuisine: 'global', mins: 20, parts: [
    P('prawns', 150, 100, 220, 'protein'), P('capsicum', 60, 40, 100, 'veg'), P('beans', 60, 40, 100, 'veg'), P('ginger_garlic', 10, 5, 15, 'fixed'), P('oil', 6, 3, 12, 'fat', 1), P('rice', 60, 30, 110, 'carb'), P('lemon', 10, 5, 15, 'fixed')],
    steps: ['Cook the rice.', 'Sear the prawns in hot oil with ginger and garlic 2 minutes; add the vegetables and toss 3 minutes.', 'Season and finish with lemon.'] },
  { id: 'protein-lassi', name: 'Protein lassi with banana and seeds', meals: 'bs', best: true, cuisine: 'north', mins: 5, parts: [
    P('curd', 200, 150, 300, 'protein'), P('whey', 0, 0, 30, 'protein', 5), P('banana', 60, 0, 120, 'carb'), P('pumpkin_seeds', 10, 0, 15, 'fat', 5)],
    steps: ['Blend the curd, whey (if you use it), banana and a pinch of cardamom with ice.', 'Top with the seeds.'] },
  { id: 'soya-pulao-raita', name: 'Soya chunk pulao with raita', meals: 'ld', best: true, cuisine: 'north', mins: 30, parts: [
    P('soya', 30, 20, 50, 'protein'), P('rice', 60, 30, 110, 'carb'), P('peas', 40, 20, 60, 'veg'), P('onion', 40, 20, 60, 'veg'), P('oil', 6, 3, 10, 'fat', 1), P('curd', 150, 100, 250, 'protein'), P('cucumber', 50, 30, 80, 'veg')],
    steps: ['Soak the soya chunks in hot water 10 minutes and squeeze dry.', 'Cook onion and whole spices in the oil, add the soya, peas and rinsed rice with 2 cups water; pressure-cook 2 whistles.', 'Serve with cucumber raita.'],
    why: 'Soya chunks are the cheapest complete plant protein; one serving a day is plenty for men.' },
  { id: 'paneer-tikka-roti', name: 'Paneer tikka with grilled vegetables and phulkas', meals: 'ld', best: true, cuisine: 'north', mins: 30, parts: [
    P('paneer', 120, 80, 180, 'protein'), P('hung_curd', 50, 30, 80, 'protein'), P('capsicum', 60, 40, 100, 'veg'), P('onion', 50, 30, 80, 'veg'), P('oil', 4, 2, 8, 'fat', 1), P('atta', 60, 30, 110, 'carb'), P('lemon', 10, 5, 15, 'fixed')],
    steps: ['Marinate paneer, capsicum and onion in the hung curd with ginger, garlic, chilli, garam masala, salt and lemon for 20 minutes.', 'Grill or pan-roast with the oil until charred.', 'Serve with phulkas.'] },
]

export const ingTags = (r: Recipe) => new Set(r.parts.filter((p) => p.max > 0).flatMap((p) => ING[p.ing].tags ?? []))

export type Eats = 'anything' | 'nonveg' | 'pescatarian' | 'egg' | 'veg' | 'vegan' | 'jain' | 'halal'
const eatsOut = (tags: Set<string>, eats: Eats) => {
  const meaty = tags.has('meat') || tags.has('fish') || tags.has('shellfish')
  if (eats === 'pescatarian' && tags.has('meat')) return true
  if (['egg', 'veg', 'vegan', 'jain'].includes(eats) && meaty) return true
  if (['veg', 'vegan', 'jain'].includes(eats) && tags.has('egg')) return true
  if (eats === 'vegan' && tags.has('dairy')) return true
  if (eats === 'jain' && tags.has('root')) return true
  return false
}
/** Can this person eat it (how they eat, the safety rules, what they avoid)? Null when not; otherwise the optional
 *  ingredients to leave out (peanuts for a peanut allergy, say). */
export function recipeFit(r: Recipe, eats: Eats, g: Guard | null): Set<number> | null {
  const off = new Set<number>()
  let fail = false
  r.parts.forEach((p, i) => {
    const x = ING[p.ing]
    const no = eatsOut(new Set(x.tags ?? []), eats) || (!!g && !allowed({ name: x.name, tags: x.tags ?? [] }, g))
    if (no) { if (p.min > 0) fail = true; else off.add(i) }
  })
  if (!fail && g && !allowed({ name: r.name, tags: r.parts.filter((_, i) => !off.has(i) && r.parts[i].min > 0).flatMap((p) => ING[p.ing].tags ?? []) }, g)) fail = true
  return fail ? null : off
}
const asFoods = (r: Recipe) => [{ name: r.name, tags: [...ingTags(r)] }, ...r.parts.map((p) => ({ name: ING[p.ing].name, tags: ING[p.ing].tags ?? [] }))]

export interface MealTarget { kcal: number; protein: number; carbs: number; fats: number }
export interface MadeLine { ing: string; name: string; grams: number; label: string; kcal: number; protein: number; carbs: number; fats: number; fibre: number }
export interface Made { recipe: Recipe; lines: MadeLine[]; kcal: number; protein: number; carbs: number; fats: number; fibre: number; score: number }
const r1 = (n: number) => Math.round(n * 10) / 10

/** Weigh each ingredient (within sensible amounts) so the recipe comes as near the meal's calories and macros as it can. */
export function weigh(r: Recipe, t: MealTarget, off: Set<number> = new Set()): Made {
  const g = r.parts.map((p, i) => (off.has(i) ? 0 : p.g))
  const tot = () => r.parts.reduce((a, p, i) => {
    const x = ING[p.ing], k = g[i] / 100
    return { kcal: a.kcal + x.kcal * k, p: a.p + x.p * k, c: a.c + x.c * k, f: a.f + x.f * k, fi: a.fi + x.fi * k }
  }, { kcal: 0, p: 0, c: 0, f: 0, fi: 0 })
  const rel = (v: number, w: number) => (v - w) / Math.max(1, w)
  const err = () => {
    const x = tot(), rp = rel(x.p, t.protein)
    return 5 * rel(x.kcal, t.kcal) ** 2 + (rp < 0 ? 3 * rp * rp : 2 * Math.max(0, rp - 0.05) ** 2) + rel(x.c, t.carbs) ** 2 + 1.2 * rel(x.f, t.fats) ** 2
  }
  let best = err()
  for (let it = 0; it < 200; it++) {
    let moved = false
    r.parts.forEach((p, i) => {
      if (p.role === 'fixed' || off.has(i)) return
      const step = p.step ?? (p.role === 'fat' ? 1 : 5)
      for (const dir of [1, -1]) {
        const v = g[i] + dir * step
        if (v < p.min || v > p.max) continue
        const keep = g[i]; g[i] = v
        const e = err()
        if (e < best - 1e-9) { best = e; moved = true; return }
        g[i] = keep
      }
    })
    if (!moved) break
  }
  const lines: MadeLine[] = r.parts.map((p, i) => {
    const x = ING[p.ing], k = g[i] / 100
    const n = x.piece ? Math.round(g[i] / x.piece.g) : 0
    return { ing: p.ing, name: x.name, grams: g[i], label: x.piece && n > 0 ? `${n} ${n === 1 ? x.piece.one : x.piece.many} (${g[i]} g)` : `${g[i]} g`,
      kcal: Math.round(x.kcal * k), protein: r1(x.p * k), carbs: r1(x.c * k), fats: r1(x.f * k), fibre: r1(x.fi * k) }
  }).filter((l) => l.grams > 0)
  const s = tot()
  return { recipe: r, lines, kcal: Math.round(s.kcal), protein: r1(s.p), carbs: r1(s.c), fats: r1(s.f), fibre: r1(s.fi), score: best }
}

/** Recipes for a meal: basic ones on the free app; Premium ranks the best first, by how near they come, protein quality,
 *  their blood report and likes. */
export function recipesFor(meal: 'b' | 'l' | 'd' | 's', t: MealTarget, o: { eats: Eats; guard: Guard | null; premium: boolean; cuisines?: string[]; prefer?: string[] }): Made[] {
  const list = RECIPES.filter((r) => r.meals.includes(meal) && (o.premium || !r.best)).map((r) => ({ r, off: recipeFit(r, o.eats, o.guard) })).filter((x) => x.off)
  return list.map(({ r, off }) => {
    const m = weigh(r, t, off!)
    let s = m.score
    if (o.premium) {
      const q = r.parts.filter((p) => p.role === 'protein').reduce((a, p) => a + proteinQuality({ name: ING[p.ing].name, tags: ING[p.ing].tags }) * ING[p.ing].p * p.g, 0)
        / Math.max(1, r.parts.filter((p) => p.role === 'protein').reduce((a, p) => a + ING[p.ing].p * p.g, 0))
      s -= q * 0.08 + (r.best ? 0.03 : 0)
      if (o.guard) s -= (asFoods(r).reduce((a, f) => a * favour(f, o.guard!), 1) - 1) * 0.04
      if (o.guard?.likes.some((l) => asFoods(r).some((f) => matches(f, l)))) s -= 0.05
      if (o.cuisines?.length && r.cuisine !== 'global' && !o.cuisines.includes(r.cuisine)) s += 0.04
    }
    // Recipes with the meal's own foods (chicken, dal, rice …) first.
    if (o.prefer?.length) {
      const words = o.prefer.join(' ').toLowerCase()
      const hits = r.parts.filter((p) => { const w = ING[p.ing].name.split(/[,(]/)[0].trim().toLowerCase().split(' ')[0]; return w.length > 2 && words.includes(w) }).length
      s -= hits * 0.05
    }
    return { ...m, score: s }
  }).sort((a, b) => a.score - b.score)
}

// Building a recipe from the foods someone has (part 52) -------------------------------------------------------------------------
type Kind = 'meat' | 'fish' | 'egg' | 'dairy' | 'soy' | 'pulse' | 'grain' | 'flour' | 'veg' | 'fruit' | 'fat' | 'nut' | 'extra' | 'drink' | 'powder'
const KIND: Record<keyof typeof ING, Kind> = {
  rice: 'grain', brown_rice: 'grain', millet: 'grain', atta: 'flour', oats: 'grain', besan: 'flour', ragi: 'flour', rava: 'grain',
  moong_dal: 'pulse', moong_whole: 'pulse', masoor: 'pulse', toor: 'pulse', urad: 'pulse', rajma: 'pulse', chana: 'pulse', soya: 'soy',
  paneer: 'dairy', tofu: 'soy', egg: 'egg', egg_white: 'egg', chicken: 'meat', fish: 'fish', prawns: 'fish', mutton: 'meat',
  curd: 'dairy', hung_curd: 'dairy', milk: 'drink', whey: 'powder', oil: 'fat', ghee: 'fat', peanuts: 'nut', almonds: 'nut', chia: 'nut', pumpkin_seeds: 'nut',
  onion: 'veg', tomato: 'veg', spinach: 'veg', capsicum: 'veg', carrot: 'veg', beans: 'veg', peas: 'veg', cucumber: 'veg', broccoli: 'veg',
  ginger_garlic: 'extra', lemon: 'extra', amla: 'extra', banana: 'fruit', apple: 'fruit', guava: 'fruit', orange: 'fruit', berries: 'fruit',
}
/** The foods to build from, grouped for the picker. */
export const BUILD_GROUPS: { id: string; ings: (keyof typeof ING)[] }[] = [
  { id: 'protein', ings: ['chicken', 'fish', 'prawns', 'mutton', 'egg', 'egg_white', 'paneer', 'tofu', 'soya', 'curd', 'hung_curd', 'milk', 'whey'] },
  { id: 'pulses', ings: ['moong_dal', 'moong_whole', 'masoor', 'toor', 'urad', 'rajma', 'chana', 'besan'] },
  { id: 'grains', ings: ['rice', 'brown_rice', 'millet', 'atta', 'oats', 'ragi', 'rava'] },
  { id: 'veg', ings: ['onion', 'tomato', 'spinach', 'capsicum', 'carrot', 'beans', 'peas', 'cucumber', 'broccoli'] },
  { id: 'fruit', ings: ['banana', 'apple', 'guava', 'orange', 'berries'] },
  { id: 'fats', ings: ['oil', 'ghee', 'peanuts', 'almonds', 'chia', 'pumpkin_seeds'] },
  { id: 'extras', ings: ['ginger_garlic', 'lemon', 'amla'] },
]
/** Can this person use this food (how they eat, their health rules)? */
export function ingOk(id: keyof typeof ING, eats: Eats, g: Guard | null) {
  const x = ING[id]
  return !eatsOut(new Set(x.tags ?? []), eats) && (!g || allowed({ name: x.name, tags: x.tags ?? [] }, g))
}
const START: Record<Kind, [number, number, number, Role]> = {   // grams to start, least, most, role
  meat: [150, 60, 300, 'protein'], fish: [150, 60, 300, 'protein'], egg: [100, 50, 300, 'protein'], dairy: [100, 30, 300, 'protein'], soy: [100, 20, 250, 'protein'],
  pulse: [50, 20, 120, 'protein'], powder: [30, 10, 45, 'protein'], drink: [200, 100, 400, 'protein'], grain: [60, 20, 180, 'carb'], flour: [60, 20, 150, 'carb'],
  fruit: [100, 50, 200, 'carb'], veg: [60, 30, 200, 'veg'], fat: [5, 2, 20, 'fat'], nut: [10, 0, 30, 'fat'], extra: [10, 5, 15, 'fixed'],
}
/** A recipe from the foods chosen, weighed to the gram for the meal, with a method from what each food is. */
export function buildRecipe(ids: (keyof typeof ING)[], t: MealTarget): Made | null {
  const list = [...new Set(ids)].slice(0, 8)
  // A meal needs a food to build on, not only oil, nuts or lemon.
  if (!list.some((id) => !['fat', 'nut', 'extra'].includes(KIND[id]))) return null
  const parts: Part[] = list.map((id) => {
    const k = KIND[id]
    const [g, min, max, role] = START[k]
    const piece = ING[id].piece
    return P(id, piece ? Math.max(piece.g, Math.round(g / piece.g) * piece.g) : g, piece ? piece.g : min, max, role, piece ? piece.g : role === 'fat' ? 1 : 5)
  })
  const has = (k: Kind) => list.some((id) => KIND[id] === k)
  const name = (id: keyof typeof ING) => ING[id].name.split(/[,(]/)[0].trim().toLowerCase()
  const main = list.filter((id) => ['meat', 'fish', 'egg', 'dairy', 'soy', 'pulse'].includes(KIND[id])).map(name)
  const base = list.filter((id) => ['grain', 'flour'].includes(KIND[id])).map(name)
  const title = [...main, ...base].slice(0, 3)
  const steps: string[] = []
  const pulses = list.filter((id) => KIND[id] === 'pulse' && id !== 'besan')
  if (pulses.some((id) => ['rajma', 'chana', 'moong_whole', 'urad'].includes(id))) steps.push(`Soak the ${pulses.filter((id) => ['rajma', 'chana', 'moong_whole', 'urad'].includes(id)).map(name).join(' and ')} 6–8 hours and throw the water away (less gas, more minerals absorbed).`)
  if (pulses.length) steps.push(`Pressure-cook the ${pulses.map(name).join(' and ')} with turmeric until soft.`)
  for (const id of list.filter((x) => KIND[x] === 'grain')) steps.push(id === 'oats' ? 'Cook the oats in water (or the milk) for 5 minutes.' : id === 'rava' ? 'Dry-roast the rava, then cook it in 2½ times its volume of hot water.' : `Rinse and cook the ${name(id)} in about 2½ times water.`)
  for (const id of list.filter((x) => KIND[x] === 'flour')) steps.push(id === 'atta' ? 'Knead the atta with water and make phulkas.' : id === 'besan' ? 'Whisk the besan into a batter and make thin chillas on a hot tawa.' : id === 'ragi' ? 'Cook the ragi flour in boiling water, stirring, into mudde, or make a dosa batter.' : `Cook the ${name(id)}.`)
  const fat = list.find((x) => x === 'oil' || x === 'ghee')
  const veg = list.filter((x) => KIND[x] === 'veg' || x === 'ginger_garlic')
  if (veg.length) steps.push(`Heat ${fat ? `the ${name(fat)}` : 'a pan'}, add ${veg.map(name).join(', ')} with salt and spices, and cook 4–5 minutes.`)
  for (const id of list.filter((x) => ['meat', 'fish'].includes(KIND[x]))) steps.push(`Add the ${name(id)} and cook through (${KIND[id] === 'meat' ? '15–20' : '6–8'} minutes) until no longer pink inside.`)
  for (const id of list.filter((x) => KIND[x] === 'egg')) steps.push(`Cook the ${name(id)} (scrambled, boiled or as an omelette) until set.`)
  for (const id of list.filter((x) => x === 'paneer' || x === 'tofu' || x === 'soya')) steps.push(id === 'soya' ? 'Soak the soya chunks in hot water 10 minutes, squeeze dry and cook them in.' : `Add the ${name(id)} and cook 2–3 minutes.`)
  for (const id of list.filter((x) => ['dairy', 'drink', 'powder', 'fruit', 'nut'].includes(KIND[x]) && x !== 'paneer')) steps.push(KIND[id] === 'powder' ? `Mix the ${name(id)} in water or the milk.` : `Serve with the ${name(id)}.`)
  if (list.includes('lemon') || list.includes('amla')) steps.push('Finish with lemon or amla: their vitamin C helps the body take up iron.')
  const r: Recipe = { id: `own-${list.join('-')}`, name: title.length ? `${title.map((x, i) => (i === 0 ? x[0].toUpperCase() + x.slice(1) : x)).join(', ')}${has('veg') ? ' and vegetables' : ''}` : 'Your recipe',
    meals: 'blds', cuisine: 'global', mins: 25, parts, steps }
  return weigh(r, t)
}
