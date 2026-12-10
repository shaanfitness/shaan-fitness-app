import type { Food } from '../db/training'
import { foodRules, matches, proteinQuality, type Guard } from './nutrition'

// The diet assistant (part 51): the client types what they want ("I'm allergic to prawns", "no brinjal", "I love paneer",
// "swap rice for millet", "more protein", "can I eat mango?") and the assistant changes their own diet to match, saves
// their food notes for the coach, and answers from the same health rules. It is built-in rules, not an online AI, so it
// understands plain requests like these; anything else is kept as a note for their coach.

export type Ask =
  | { kind: 'allergy'; words: string[] }
  | { kind: 'dislike'; words: string[] }
  | { kind: 'like'; words: string[] }
  | { kind: 'swap'; from: string; to: string | null }
  | { kind: 'more_protein' } | { kind: 'less_carbs' } | { kind: 'less_oil' }
  | { kind: 'question'; words: string[] }
  | { kind: 'note'; text: string }

const split = (s: string) => s.split(/,|\band\b|\bor\b|&|\//i).map((x) => x.replace(/\b(any|some|the|a|an|eating|eat|food|foods|items?|please|anymore|daily|every ?day)\b/gi, '').replace(/[.!?]/g, '').trim().toLowerCase()).filter((x) => x.length >= 2 && x.length <= 40)

/** What the client is asking for, in plain words (English, with a few common Telugu-English ways of saying it). */
export function parse(text: string): Ask[] {
  const s = text.trim()
  if (!s) return []
  let m: RegExpMatchArray | null
  if ((m = s.match(/(?:allergic to|allergy (?:to|for|from)?|allergies?:?)\s+(.+)/i))) return [{ kind: 'allergy', words: split(m[1]) }]
  if ((m = s.match(/(?:swap|replace|change)\s+(.+?)\s+(?:with|for|to|into)\s+(.+)/i))) return [{ kind: 'swap', from: split(m[1])[0] ?? m[1].toLowerCase(), to: split(m[2])[0] ?? m[2].toLowerCase() }]
  if ((m = s.match(/(?:instead of)\s+(.+?)\s*,?\s*(?:give|have|use|put)?\s*(.+)?$/i)) && m[2]) return [{ kind: 'swap', from: split(m[1])[0] ?? m[1], to: split(m[2])[0] ?? m[2] }]
  if ((m = s.match(/(?:swap|replace|change)\s+(?:the\s+)?(.+)/i))) return [{ kind: 'swap', from: split(m[1])[0] ?? m[1].toLowerCase(), to: null }]
  if (/more protein|protein (?:is )?(?:low|less)|increase protein|need protein/i.test(s)) return [{ kind: 'more_protein' }]
  if (/less carbs?|fewer carbs?|low carbs?|reduce carbs?|less rice/i.test(s)) return [{ kind: 'less_carbs' }]
  if (/less oil|less fat|low fat|reduce oil|no ghee/i.test(s)) return [{ kind: 'less_oil' }]
  if ((m = s.match(/(?:can i (?:eat|have|take)|is|are|should i (?:eat|have))\s+(.+?)(?:\s+(?:good|bad|ok|okay|safe|healthy|fine|allowed)(?: for me)?)?\s*\??$/i)) && /\?|^can i|^is |^are |^should/i.test(s))
    return [{ kind: 'question', words: split(m[1]) }]
  if ((m = s.match(/(?:why)\s+(.+)/i))) return [{ kind: 'question', words: split(m[1]) }]
  if ((m = s.match(/(?:i (?:don'?t|do not|dont|never|can'?t|cannot) (?:like|eat|want|have|take|stand)|i hate|no more|not interested in|remove|avoid|without|skip|no)\s+(.+)/i))) return [{ kind: 'dislike', words: split(m[1]) }]
  if ((m = s.match(/(?:i (?:like|love|prefer|enjoy|want)|add|include|more|give me)\s+(.+)/i))) return [{ kind: 'like', words: split(m[1]) }]
  return [{ kind: 'note', text: s.slice(0, 300) }]
}

/** The foods a word names, from the food list (exact name first, then any that contain it). */
export function foodsNamed(foods: Food[], word: string): Food[] {
  const w = word.toLowerCase()
  const exact = foods.filter((f) => f.name.toLowerCase() === w)
  if (exact.length) return exact
  return foods.filter((f) => matches(f, w)).slice(0, 8)
}

/** The answer to "can I eat X?" for this person, from the health rules. */
export function answer(foods: Food[], words: string[], g: Guard): { food: string; ok: boolean; lines: string[] }[] {
  const out: { food: string; ok: boolean; lines: string[] }[] = []
  for (const w of words) {
    const f = foodsNamed(foods, w)[0] ?? { name: w } as Food
    const rules = foodRules(f, g).filter((r) => !r.code.startsWith('dislike:'))
    const q = proteinQuality(f)
    const lines = rules.map((r) => r.text)
    if (!rules.length && Number(f.protein) > 5 && q < 0.7) lines.push('Fine to eat; its protein is used less well by the body than eggs, dairy, fish, meat or soy, so don’t count on it for protein.')
    out.push({ food: f.name, ok: !rules.some((r) => r.level !== 'tip'), lines })
  }
  return out
}
