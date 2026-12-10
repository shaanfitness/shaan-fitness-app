import type { Guard } from './nutrition'

// Supplements a coach can add to a diet (part 52), with the usual dose and timing, which ones the client's brief points to
// (a low blood-test value, how they eat, a medicine), and which ones their health rules out or need a doctor's OK for.
// The doctor's prescription always wins over these general doses.

export interface Supp { id: string; name: string; dose: string; when: string }
export const SUPPS: Supp[] = [
  { id: 'whey', name: 'Whey protein', dose: '1 scoop (about 25 g protein)', when: 'After training, or with breakfast' },
  { id: 'plant', name: 'Plant protein (pea or soy)', dose: '1 scoop (about 25 g protein)', when: 'After training, or with breakfast' },
  { id: 'creatine', name: 'Creatine monohydrate', dose: '3–5 g a day', when: 'Any time, every day, with water' },
  { id: 'vitd', name: 'Vitamin D3', dose: '1,000–2,000 IU a day, or as the doctor prescribes', when: 'With a meal that has some fat' },
  { id: 'b12', name: 'Vitamin B12', dose: '500–1,000 mcg a day', when: 'Morning' },
  { id: 'omega3', name: 'Omega-3 (fish oil or algae oil)', dose: '1–2 g of EPA + DHA a day', when: 'With lunch or dinner' },
  { id: 'iron', name: 'Iron', dose: 'As the doctor prescribes', when: 'Empty stomach with lemon water; 2 hours from tea, coffee, milk or calcium' },
  { id: 'calcium', name: 'Calcium', dose: '500 mg', when: 'With dinner; away from iron and thyroid tablets' },
  { id: 'magnesium', name: 'Magnesium glycinate', dose: '200–300 mg', when: 'At night' },
  { id: 'multi', name: 'Multivitamin', dose: '1 a day', when: 'With breakfast' },
  { id: 'electrolytes', name: 'Electrolytes', dose: '1 serving in 500 ml water', when: 'During long or hot sessions' },
  { id: 'caffeine', name: 'Caffeine before training', dose: 'Up to 200 mg (a strong coffee)', when: '30–45 minutes before training, not after 4 PM' },
]

const milk = (g: Guard) => g.allergies.some((a) => /milk|dairy|whey|lactose/.test(a)) || g.conditions.has('lactose')
/** Why the brief points to this supplement, if it does. */
export function suggestion(id: string, g: Guard, eats: string): string | null {
  const veg = ['veg', 'vegan', 'jain'].includes(eats)
  switch (id) {
    case 'vitd': return g.labs.has('vit_d') ? 'vitamin D is low in the blood test' : null
    case 'b12': return g.labs.has('b12') ? 'B12 is low in the blood test' : veg ? 'vegetarian food has little B12' : g.medicines.has('metformin') || g.medicines.has('acid') ? 'their medicine lowers B12' : null
    case 'iron': return g.labs.has('hb') || g.labs.has('ferritin') || g.conditions.has('anaemia') ? 'haemoglobin or ferritin is low' : null
    case 'calcium': return g.labs.has('calcium') || g.conditions.has('osteoporosis') ? 'bones need calcium (osteoporosis or a low test)' : null
    case 'omega3': return g.conditions.has('high_cholesterol') || g.conditions.has('heart') ? 'helps triglycerides' : eats !== 'nonveg' && eats !== 'anything' && eats !== 'pescatarian' ? 'little fish in their food' : null
    case 'whey': return !milk(g) && !g.conditions.has('kidney') ? 'easiest way to reach the protein target' : null
    case 'plant': return milk(g) && !g.conditions.has('kidney') ? 'protein without milk' : null
    case 'creatine': return !g.conditions.has('kidney') && g.special !== 'pregnant' ? 'more strength and muscle from training' : null
    default: return null
  }
}

/** Whether their health rules it out (critical) or it needs care (warning). */
export function suppCare(id: string, g: Guard): { level: 'critical' | 'warning'; text: string } | null {
  const preg = g.special === 'pregnant' || g.special === 'breastfeeding' || g.conditions.has('pregnancy')
  if (id === 'whey' && milk(g)) return { level: 'critical', text: 'milk allergy or lactose: use plant protein' }
  if ((id === 'whey' || id === 'plant') && g.conditions.has('kidney')) return { level: 'critical', text: 'kidney disease: only with the doctor’s OK' }
  if (id === 'plant' && g.allergies.some((a) => /soy/.test(a))) return { level: 'critical', text: 'soy allergy: use pea protein only' }
  if (id === 'creatine' && (g.conditions.has('kidney') || preg)) return { level: 'critical', text: 'not with kidney disease, pregnancy or breastfeeding' }
  if (id === 'caffeine' && (g.conditions.has('hypertension') || g.conditions.has('heart') || preg)) return { level: 'critical', text: 'not with high blood pressure, a heart condition or pregnancy' }
  if (id === 'electrolytes' && (g.conditions.has('hypertension') || g.conditions.has('kidney'))) return { level: 'warning', text: 'salt and potassium: check with their doctor (BP or kidney)' }
  if (id === 'omega3' && g.medicines.has('blood_thinner')) return { level: 'warning', text: 'with a blood thinner, only with the doctor’s OK' }
  if (id === 'iron' && !(g.labs.has('hb') || g.labs.has('ferritin') || g.conditions.has('anaemia'))) return { level: 'warning', text: 'iron only when a blood test shows it is low' }
  if (id === 'calcium' && g.conditions.has('kidney_stones')) return { level: 'warning', text: 'kidney stones: calcium tablets only with the doctor’s OK' }
  if (id === 'vitd' && g.conditions.has('kidney_stones')) return { level: 'warning', text: 'kidney stones: check the dose with their doctor' }
  if (preg && !['vitd', 'iron', 'calcium', 'omega3', 'multi'].includes(id)) return { level: 'warning', text: 'pregnancy: only with the doctor’s OK' }
  if (g.medicines.has('thyroxine') && (id === 'calcium' || id === 'iron')) return { level: 'warning', text: 'keep 4 hours from the thyroid tablet' }
  return null
}
