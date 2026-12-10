// Checks the workout maker for every goal, level, number of days and equipment kit: each exercise exists and can be done
// with the kit, no day is empty or repeats an exercise, and the Hyrox stations and their stand-ins come out as expected.
// Run: npx esbuild scripts/check-goals.ts --bundle --platform=node --format=esm --outfile=/tmp/check-goals.mjs && node /tmp/check-goals.mjs
import { EXERCISES } from '../src/data/exercises'
import { GOALS, KIT_PRESETS, canDo, kitTags, makeSession, makeWeek, makeWeekGoals, type GoalCode, type KitId, type LevelCode } from '../src/lib/library'
import { programIds } from '../src/lib/programs'

const fails: string[] = []
const ids = new Set(EXERCISES.map((e) => e.id))
for (const id of programIds()) if (!ids.has(id)) fails.push(`unknown exercise in a template: ${id}`)

const KITS: Record<string, KitId[]> = { ...KIT_PRESETS, nothing: [], dumbbells: ['dumbbell'], kettlebell: ['kettlebell', 'run'] }
const LEVELS: LevelCode[] = ['Beginner', 'Intermediate', 'Advanced']
let weeks = 0
for (const goal of GOALS) for (const [kitName, kit] of Object.entries(KITS)) for (const level of LEVELS) for (const days of [2, 3, 4, 5, 6]) {
  const tags = kitTags(kit)
  const week = makeWeek(EXERCISES, goal, level, days, tags, 42)
  weeks++
  const where = `${goal}/${kitName}/${level}/${days}d`
  for (let d = 1; d <= days; d++) {
    const items = week.filter((i) => i.day === d)
    const main = items.filter((i) => i.block !== 'Warm-up' && i.block !== 'Cool-down')
    if (main.length < 2 && !(main.length === 1 && main[0].time_unit === 'mins')) fails.push(`${where}: day ${d} has ${main.length} exercises`)
    const keys = items.filter((i) => i.exercise_type !== 'Cardio' || i.time_unit !== 'mins').map((i) => i.library_key)
    if (new Set(keys).size !== keys.length) fails.push(`${where}: day ${d} repeats ${keys.filter((k, j) => keys.indexOf(k) !== j).join(', ')}`)
  }
  for (const i of week) {
    const e = EXERCISES.find((x) => x.id === i.library_key)
    if (!e) { fails.push(`${where}: ${i.exercise_name} not in the library`); continue }
    if (!canDo(e, tags)) fails.push(`${where}: ${e.id} needs ${e.equip.join('+')}`)
    if (!i.sets || i.sets < 1) fails.push(`${where}: ${e.id} has no sets`)
    if (i.reps == null && i.time == null) fails.push(`${where}: ${e.id} has no reps or time`)
  }
}
// Hyrox in a full gym uses the real stations; with nothing, the stand-ins.
const names = (goal: GoalCode, kit: KitId[], days = 4) => new Set(makeWeek(EXERCISES, goal, 'Intermediate', days, kitTags(kit), 7).map((i) => i.library_key))
const gymHyrox = names('hyrox', KIT_PRESETS.gym)
for (const id of ['run', 'ski-erg', 'sled-push', 'sled-pull', 'burpee-broad-jump', 'rowing-machine', 'farmers-walk', 'wall-ball']) if (!gymHyrox.has(id)) fails.push(`hyrox in a full gym lacks ${id}`)
const bareHyrox = names('hyrox', KIT_PRESETS.none)
for (const id of ['run', 'wall-drive', 'burpee-broad-jump']) if (!bareHyrox.has(id)) fails.push(`hyrox with no equipment lacks ${id}`)
for (const id of ['ski-erg', 'sled-push', 'wall-ball']) if (bareHyrox.has(id)) fails.push(`hyrox with no equipment has ${id}`)
const cf = names('crossfit', KIT_PRESETS.box, 5)
for (const id of ['back-squat', 'thruster', 'pull-up', 'wall-ball']) if (!cf.has(id)) fails.push(`crossfit in a box lacks ${id}`)
const low = makeWeek(EXERCISES, 'lowimpact', 'Intermediate', 4, kitTags(KIT_PRESETS.gym), 3)
for (const i of low) if (/jump|burpee|sprint/.test(i.library_key ?? '')) fails.push(`low impact has ${i.library_key}`)
// Train now: a session for each style fits roughly in the time.
// Two or three goals together (part 52): every day has work, nothing repeats, everything fits the kit.
const MIXES: GoalCode[][] = [['recomp', 'strength'], ['fat', 'mobility'], ['muscle', 'core'], ['hyrox', 'strength', 'mobility'], ['recomp', 'running', 'core'], ['glutes', 'fat'], ['powerlifting', 'hybrid'], ['ageing', 'mobility', 'core']]
let mixes = 0
for (const gs of MIXES) for (const [kitName, kit] of Object.entries(KITS)) for (const level of LEVELS) for (const days of [3, 4, 5]) {
  const tags = kitTags(kit)
  const week = makeWeekGoals(EXERCISES, gs, level, days, tags, 7)
  mixes++
  const where = `${gs.join('+')}/${kitName}/${level}/${days}d`
  for (let d = 1; d <= days; d++) {
    const items = week.filter((i) => i.day === d)
    const main = items.filter((i) => i.block !== 'Warm-up' && i.block !== 'Cool-down')
    if (main.length < 2 && !(main.length === 1 && main[0].time_unit === 'mins')) fails.push(`${where}: day ${d} has ${main.length} exercises`)
    const keys = items.filter((i) => i.exercise_type !== 'Cardio' || i.time_unit !== 'mins').map((i) => i.library_key)
    if (new Set(keys).size !== keys.length) fails.push(`${where}: day ${d} repeats ${keys.filter((k, j) => keys.indexOf(k) !== j).join(', ')}`)
  }
  for (const i of week) { const e = EXERCISES.find((x) => x.id === i.library_key); if (!e || !canDo(e, tags)) fails.push(`${where}: ${i.exercise_name} doesn't fit`) }
}
console.log(`${mixes} mixed-goal weeks checked`)

for (const goal of GOALS) {
  const s = makeSession(EXERCISES, { focus: 'full', minutes: 30, goal, level: 'Intermediate', tags: kitTags(KIT_PRESETS.gym), seed: 5 })
  if (s.length < 3) fails.push(`train now ${goal}: ${s.length} exercises`)
}
console.log(`${weeks} weeks checked, ${GOALS.length} goals; ${fails.length} problems`)
for (const f of [...new Set(fails)]) console.log(' -', f)
process.exit(fails.length ? 1 : 0)
