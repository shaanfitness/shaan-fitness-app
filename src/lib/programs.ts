import type { Equip, LibExercise } from '../data/exercises'
import type { GoalCode, LevelCode, PlanItem } from './library'

// Training styles with their own sessions (Hyrox, CrossFit, hybrid, powerlifting, calisthenics ...). Each style is a few
// day templates made of blocks (warm-up, strength, metcon, intervals ...); each slot lists exercises best first, and the
// first one the person can do with their equipment and level is used, so the same plan works in a full gym, a CrossFit
// box, at home or with nothing. Goals without a template here use the body-part split in library.ts.

interface Slot {
  /** Exercise ids, best first; the rest are stand-ins when the equipment or level isn't there. */ p: string[]
  sets?: number; reps?: number; secs?: number; mins?: number; rest?: number; note?: string; tempo?: string
  /** Always the first one they can do (a Hyrox station), not rotated for variety. */ fixed?: boolean
  /** May be one level above theirs (stations and conditioning, done lighter). */ lenient?: boolean
  /** A Hyrox station: a stand-in says what it replaces. */ station?: boolean
}
interface Block { name: string; rounds?: number; slots: Slot[] }
type Day = (v: number) => Block[]

const S = (p: string[], o: Omit<Slot, 'p'> = {}): Slot => ({ p, ...o })
const RANK = { beginner: 0, intermediate: 1, advanced: 2 } as const
const levelRank = (l: LevelCode) => RANK[l.toLowerCase() as keyof typeof RANK] ?? 1
const scale = (l: LevelCode) => (l === 'Beginner' ? 0.75 : l === 'Advanced' ? 1.25 : 1)
const typeName = (e: LibExercise) => (e.type === 'cardio' || e.type === 'hiit' || e.type === 'plyometric' ? 'Cardio'
  : e.type === 'stretch' || e.type === 'mobility' ? 'Stretching' : e.type === 'yoga' ? 'Yoga' : e.equip.length ? 'Weight Training' : 'Free Body')

// Stand-in lists -----------------------------------------------------------------------------------------------------------
const RUN = ['run', 'treadmill-run', 'air-bike', 'rowing-machine', 'exercise-bike', 'ski-erg', 'stair-climber', 'run-in-place']
const ROW = ['rowing-machine', 'air-bike', 'ski-erg', 'exercise-bike', 'burpee', 'jumping-jack']
const SKI = ['ski-erg', 'band-straight-arm-pulldown', 'straight-arm-pulldown', 'battle-ropes', 'burpee']
const SLED_PUSH = ['sled-push', 'wall-drive']
const SLED_PULL = ['sled-pull', 'ring-row', 'seated-cable-row', 'band-row', 'dumbbell-row', 'inverted-row', 'superman']
const BBJ = ['burpee-broad-jump', 'burpee', 'broad-jump']
const CARRY = ['farmers-walk', 'kettlebell-farmers-carry', 'sandbag-carry', 'bear-crawl']
const LUNGE = ['sandbag-lunge', 'walking-lunge', 'forward-lunge', 'reverse-lunge', 'split-squat']
const WALLBALL = ['wall-ball', 'dumbbell-thruster', 'thruster', 'medicine-ball-slam', 'jump-squat', 'bodyweight-squat']
const SQUAT = ['back-squat', 'front-squat', 'goblet-squat', 'leg-press', 'bulgarian-split-squat', 'split-squat', 'bodyweight-squat']
const CARRY_ANY = ['kettlebell-farmers-carry', 'farmers-walk', 'sandbag-carry', 'bear-crawl']
const HINGE = ['deadlift', 'romanian-deadlift', 'dumbbell-rdl', 'kettlebell-deadlift', 'single-leg-rdl', 'glute-bridge']
const PUSH_H = ['barbell-bench-press', 'dumbbell-bench-press', 'chest-press-machine', 'push-up', 'knee-push-up']
const PUSH_V = ['overhead-press', 'dumbbell-shoulder-press', 'kettlebell-press', 'landmine-press', 'machine-shoulder-press', 'pike-push-up', 'push-up']
const PULL_V = ['pull-up', 'chin-up', 'lat-pulldown', 'assisted-pull-up', 'ring-row', 'inverted-row', 'band-straight-arm-pulldown', 'band-row', 'superman']
const PULL_H = ['barbell-row', 'dumbbell-row', 'seated-cable-row', 'one-arm-dumbbell-row', 'ring-row', 'inverted-row', 'band-row', 'superman']
const CORE = ['hanging-leg-raise', 'ab-wheel-rollout', 'hollow-hold', 'plank', 'dead-bug', 'side-plank', 'russian-twist', 'bird-dog', 'bicycle-crunch']
const CLEAN = ['power-clean', 'hang-power-clean', 'kettlebell-clean', 'dumbbell-snatch', 'kettlebell-swing', 'jump-squat']
const SWING = ['kettlebell-swing', 'dumbbell-snatch', 'medicine-ball-slam', 'dumbbell-rdl', 'glute-bridge']
const JUMP = ['box-jump', 'broad-jump', 'jump-squat', 'skater-jump', 'step-up']
const ENGINE = ['air-bike', 'rowing-machine', 'ski-erg', 'sprint', 'jump-rope', 'burpee', 'high-knees']
const ROPE = ['double-under', 'jump-rope', 'jumping-jack']
const DIP = ['ring-dip', 'chest-dip', 'bench-dip', 'diamond-push-up', 'push-up', 'knee-push-up']
const T2B = ['toes-to-bar', 'hanging-leg-raise', 'v-up', 'leg-raise', 'reverse-crunch']
const LOW_CARDIO = ['exercise-bike', 'stair-climber', 'rowing-machine', 'brisk-walk', 'treadmill-run']
const STRETCH_HIPS = ['hip-flexor-stretch', 'figure-four', 'butterfly-stretch', 'hamstring-stretch', 'quad-stretch', 'calf-stretch', 'childs-pose', 'downward-dog']
const STRETCH_UPPER = ['chest-stretch', 'cross-body-shoulder', 'triceps-stretch', 'cat-cow', 'seated-twist', 'neck-stretch', 'cobra', 'childs-pose']

// Lists where the order is the point (machine, then the closest stand-in), never shuffled.
const FIXED = new Set<string[]>([RUN, ROW, SKI, SLED_PUSH, SLED_PULL, BBJ, CARRY, WALLBALL, LOW_CARDIO, ROPE])
const REPEAT_OK = new Set<string[]>([RUN, ROW])

// Blocks used by many styles.
const warm = (kind: 'run' | 'lift' | 'upper' | 'gentle'): Block => ({
  name: 'Warm-up',
  slots: kind === 'run' ? [S(['leg-swings'], { sets: 1, secs: 45, rest: 0 }), S(['high-knees', 'butt-kicks'], { sets: 1, secs: 40, rest: 0 }), S(['worlds-greatest-stretch'], { sets: 1, secs: 45, rest: 0 })]
    : kind === 'upper' ? [S(['arm-circles'], { sets: 1, secs: 40, rest: 0 }), S(['band-pull-apart', 'cat-cow'], { sets: 1, reps: 15, rest: 0 }), S(['jumping-jack', 'high-knees'], { sets: 1, secs: 45, rest: 0 })]
      : kind === 'gentle' ? [S(['arm-circles'], { sets: 1, secs: 40, rest: 0 }), S(['cat-cow'], { sets: 1, secs: 40, rest: 0 })]
        : [S(['jumping-jack', 'high-knees', 'run-in-place'], { sets: 1, secs: 45, rest: 0 }), S(['worlds-greatest-stretch'], { sets: 1, secs: 45, rest: 0 }), S(['leg-swings', 'arm-circles'], { sets: 1, secs: 30, rest: 0 })],
})
const coolDown = (which: 'hips' | 'upper'): Block => {
  const list = which === 'hips' ? STRETCH_HIPS : STRETCH_UPPER
  return { name: 'Cool-down', slots: [0, 1, 2].map((i) => S([...list.slice(i * 2), ...list], { sets: 1, secs: 40, rest: 0 })) }
}

// Hyrox: the eight stations, each with its race distance and a training dose.
const STATIONS: [string[], Omit<Slot, 'p'>][] = [
  [SKI, { mins: 2, note: 'SkiErg 500 m (race: 1,000 m)' }],
  [SLED_PUSH, { secs: 45, note: 'Sled push 25 m (race: 50 m)' }],
  [SLED_PULL, { secs: 45, note: 'Sled pull 25 m (race: 50 m)' }],
  [BBJ, { reps: 10, note: 'Burpee broad jumps 40 m (race: 80 m)' }],
  [ROW, { mins: 2, note: 'Row 500 m (race: 1,000 m)' }],
  [CARRY, { secs: 60, note: 'Farmer’s carry 100 m (race: 200 m)' }],
  [LUNGE, { reps: 20, note: 'Sandbag lunges 50 m (race: 100 m)' }],
  [WALLBALL, { reps: 25, note: 'Wall balls 25 (race: 100)' }],
]
const station = (i: number): Slot => S(STATIONS[i % 8][0], { ...STATIONS[i % 8][1], fixed: true, lenient: true, station: true })

const PROGRAMS: Partial<Record<GoalCode, Day[]>> = {
  hyrox: [
    (v) => [warm('run'), { name: 'Hyrox intervals · 4 rounds', rounds: 4, slots: [S(RUN, { mins: 5, rest: 0, note: '1 km at race pace', fixed: true }), station(v * 2), station(v * 2 + 1)] }],
    (v) => [warm('lift'),
      { name: 'Strength', slots: [S(LUNGE, { sets: 4, reps: 12, rest: 90, lenient: true }), S(HINGE, { sets: 4, reps: 8, rest: 120 }), S(PUSH_V, { sets: 3, reps: 10, rest: 90 }), S(PULL_H, { sets: 3, reps: 10, rest: 90 })] },
      { name: 'Station work · 3 rounds', rounds: 3, slots: [station(3 + v * 2), station(5 + v * 2), station(7 + v * 2)] }],
    () => [warm('run'), { name: 'Engine · 6 rounds: 3 min hard, 1 min easy', rounds: 6, slots: [S(RUN, { mins: 3, rest: 60, note: 'Hard: you can say only a few words' })] },
      { name: 'Core', slots: [S(CORE, { sets: 3, secs: 40, rest: 30 }), S(['side-plank', 'russian-twist', 'dead-bug'], { sets: 3, secs: 30, rest: 30 })] }],
    () => [warm('run'), { name: 'Half race · for time', slots: [0, 1, 2, 3].flatMap((i) => [S(RUN, { sets: 1, mins: 5, rest: 0, note: '1 km', fixed: true }), { ...station(i * 2), sets: 1 }]) }],
  ],
  crossfit: [
    () => [warm('lift'), { name: 'Strength · 5 × 5', slots: [S(SQUAT, { sets: 5, reps: 5, rest: 150, note: 'Build to a heavy 5' })] },
      { name: 'Metcon · AMRAP 12 min', slots: [S(['thruster', 'dumbbell-thruster', 'wall-ball', 'jump-squat'], { sets: 1, reps: 9, lenient: true, note: 'As many rounds as you can' }), S(PULL_V, { sets: 1, reps: 9, lenient: true }), S(['box-jump', 'burpee', 'jump-squat'], { sets: 1, reps: 9, lenient: true })] }],
    () => [warm('lift'), { name: 'Olympic lifting · 6 × 3', slots: [S(CLEAN, { sets: 6, reps: 3, rest: 120, note: 'Smooth and fast, not heavy' })] },
      { name: 'Metcon · for time 21-15-9', slots: [S(WALLBALL, { sets: 3, reps: 15, rest: 0, note: '21, 15, 9 reps', lenient: true }), S(SWING, { sets: 3, reps: 15, rest: 0, note: '21, 15, 9 reps', lenient: true })] }],
    () => [warm('upper'), { name: 'Gymnastics · EMOM 12 min', slots: [S(PULL_V, { sets: 6, reps: 6, rest: 0, note: 'Odd minutes', lenient: true }), S(DIP, { sets: 6, reps: 10, rest: 0, note: 'Even minutes', lenient: true })] },
      { name: 'Metcon · 5 rounds for time', rounds: 5, slots: [S(ROW, { secs: 60, rest: 0, note: '250 m row or 12 calories', lenient: true }), S(T2B, { reps: 10, rest: 0, lenient: true }), S(['push-up', 'knee-push-up'], { reps: 15, rest: 0 })] }],
    () => [warm('lift'), { name: 'Strength · 5 × 3', slots: [S(HINGE, { sets: 5, reps: 3, rest: 150, note: 'Heavy, perfect form' })] },
      { name: 'Metcon · EMOM 10 min', slots: [S(ENGINE, { sets: 10, secs: 30, rest: 30, note: 'Hard for 30 s each minute', lenient: true })] }],
    () => [warm('run'), { name: 'Metcon · AMRAP 20 min', slots: [S(RUN, { sets: 1, mins: 2, note: '400 m', lenient: true }), S(SWING, { sets: 1, reps: 15, lenient: true }), S(PULL_V, { sets: 1, reps: 10, lenient: true }), S(ROPE, { sets: 1, secs: 60, lenient: true })] }],
  ],
  hybrid: [
    () => [warm('lift'), { name: 'Strength', slots: [S(SQUAT, { sets: 4, reps: 6, rest: 150 }), S(HINGE, { sets: 3, reps: 8, rest: 120 }), S(LUNGE, { sets: 3, reps: 10, rest: 90 }), S(CORE, { sets: 3, secs: 40, rest: 30 })] },
      { name: 'Run · 4 × 400 m', rounds: 4, slots: [S(RUN, { mins: 2, rest: 90, note: '400 m fast, walk 90 s' })] }],
    () => [warm('run'), { name: 'Intervals · 6 rounds', rounds: 6, slots: [S(RUN, { mins: 3, rest: 90, note: 'Hard: you can say only a few words' })] },
      { name: 'Core', slots: [S(CORE, { sets: 3, secs: 40, rest: 30 })] }],
    () => [warm('upper'), { name: 'Strength', slots: [S(PUSH_H, { sets: 4, reps: 6, rest: 150 }), S(PULL_V, { sets: 4, reps: 6, rest: 120 }), S(PUSH_V, { sets: 3, reps: 8, rest: 90 }), S(PULL_H, { sets: 3, reps: 10, rest: 90 })] },
      { name: 'Zone 2', slots: [S(['rowing-machine', 'exercise-bike', 'run', 'air-bike', 'treadmill-run', 'brisk-walk'], { sets: 1, mins: 20, note: 'Easy: you can talk the whole time' })] }],
    () => [warm('run'), { name: 'Long easy run', slots: [S(RUN, { sets: 1, mins: 40, note: 'Easy and steady' })] }, coolDown('hips')],
    () => [warm('lift'), { name: 'Power', slots: [S(JUMP, { sets: 4, reps: 5, rest: 90 }), S(CLEAN, { sets: 4, reps: 3, rest: 120 })] },
      { name: 'Tempo run', slots: [S(RUN, { sets: 1, mins: 20, note: 'Comfortably hard' })] }],
  ],
  athletic: [
    () => [warm('run'), { name: 'Speed · 6 sprints', rounds: 6, slots: [S(['sprint', 'high-knees'], { secs: 15, rest: 60 })] },
      { name: 'Power', slots: [S(JUMP, { sets: 4, reps: 5, rest: 90 }), S(['medicine-ball-slam', 'kettlebell-swing', 'dumbbell-snatch', 'jump-squat'], { sets: 3, reps: 8, rest: 60 })] },
      { name: 'Strength', slots: [S(SQUAT, { sets: 4, reps: 5, rest: 150 }), S(HINGE, { sets: 3, reps: 6, rest: 120 })] }],
    () => [warm('run'), { name: 'Agility · 4 rounds', rounds: 4, slots: [S(['skater-jump'], { secs: 30, rest: 15 }), S(['sprint', 'high-knees'], { secs: 15, rest: 45, note: 'Shuttle 5-10-5' })] },
      { name: 'Strength', slots: [S(PUSH_H, { sets: 4, reps: 6, rest: 120 }), S(PULL_V, { sets: 4, reps: 6, rest: 120 }), S(['cable-woodchop', 'russian-twist', 'side-plank'], { sets: 3, reps: 10, rest: 45 })] }],
    () => [warm('lift'), { name: 'Single leg', slots: [S(['bulgarian-split-squat', 'split-squat', 'step-up'], { sets: 4, reps: 8, rest: 90 }), S(['single-leg-rdl', 'dumbbell-rdl'], { sets: 3, reps: 8, rest: 90 }),
      S(JUMP, { sets: 3, reps: 5, rest: 90 }), S(['calf-raise'], { sets: 3, reps: 15, rest: 45 })] }, { name: 'Core', slots: [S(CORE, { sets: 3, secs: 40, rest: 30 })] }],
  ],
  powerlifting: [
    () => [warm('lift'), { name: 'Squat', slots: [S(['back-squat', 'front-squat', 'goblet-squat', 'leg-press', 'bulgarian-split-squat', 'split-squat', 'bodyweight-squat'], { sets: 5, reps: 5, rest: 180, note: 'Work up to about 80% of your best' })] },
      { name: 'Accessories', slots: [S(['leg-press', 'bulgarian-split-squat', 'split-squat'], { sets: 3, reps: 8, rest: 90 }), S(['romanian-deadlift', 'dumbbell-rdl'], { sets: 3, reps: 8, rest: 90 }), S(['plank', 'ab-wheel-rollout'], { sets: 3, secs: 45, rest: 45 })] }],
    () => [warm('upper'), { name: 'Bench press', slots: [S(['barbell-bench-press', 'dumbbell-bench-press', 'push-up'], { sets: 5, reps: 5, rest: 180, note: 'Work up to about 80% of your best' })] },
      { name: 'Accessories', slots: [S(['incline-dumbbell-press', 'incline-barbell-press', 'decline-push-up'], { sets: 3, reps: 8, rest: 90 }), S(['barbell-row', 'dumbbell-row'], { sets: 4, reps: 8, rest: 90 }),
        S(['close-grip-bench-press', 'skull-crusher', 'triceps-pushdown', 'diamond-push-up'], { sets: 3, reps: 10, rest: 75 }), S(['face-pull', 'band-pull-apart', 'rear-delt-fly'], { sets: 3, reps: 15, rest: 45 })] }],
    () => [warm('lift'), { name: 'Deadlift', slots: [S(['deadlift', 'romanian-deadlift', 'kettlebell-deadlift', 'dumbbell-rdl', 'single-leg-rdl'], { sets: 5, reps: 3, rest: 180, note: 'Work up to about 85% of your best' })] },
      { name: 'Accessories', slots: [S(['front-squat', 'goblet-squat', 'split-squat'], { sets: 3, reps: 5, rest: 120 }), S(PULL_V, { sets: 4, reps: 6, rest: 90 }), S(['back-extension', 'good-morning', 'superman'], { sets: 3, reps: 12, rest: 60 }), S(T2B, { sets: 3, reps: 10, rest: 45 })] }],
    () => [warm('lift'), { name: 'Volume', slots: [S(['back-squat', 'goblet-squat', 'bodyweight-squat'], { sets: 4, reps: 4, rest: 150, note: 'Pause 2 s at the bottom' }), S(['close-grip-bench-press', 'barbell-bench-press', 'dumbbell-bench-press', 'diamond-push-up'], { sets: 4, reps: 6, rest: 120 }),
      S(['good-morning', 'romanian-deadlift', 'dumbbell-rdl', 'single-leg-rdl'], { sets: 3, reps: 8, rest: 90 }), S(PULL_H, { sets: 3, reps: 10, rest: 75 })] }],
  ],
  olympic: [
    () => [warm('lift'), { name: 'Snatch · technique', slots: [S(['snatch', 'dumbbell-snatch', 'kettlebell-snatch', 'jump-squat'], { sets: 6, reps: 2, rest: 120, note: 'Light and fast; quality over weight' }), S(['overhead-squat', 'front-squat', 'goblet-squat', 'bodyweight-squat'], { sets: 4, reps: 3, rest: 120 })] },
      { name: 'Strength', slots: [S(['romanian-deadlift', 'deadlift', 'dumbbell-rdl', 'single-leg-rdl'], { sets: 3, reps: 5, rest: 120 }), S(CORE, { sets: 3, secs: 40, rest: 30 })] }],
    () => [warm('lift'), { name: 'Clean and jerk', slots: [S(['clean-and-jerk', 'power-clean', 'hang-power-clean', 'kettlebell-clean', 'dumbbell-snatch', 'broad-jump'], { sets: 6, reps: 2, rest: 150 }), S(['front-squat', 'back-squat', 'goblet-squat', 'bulgarian-split-squat', 'split-squat'], { sets: 5, reps: 3, rest: 150 })] },
      { name: 'Overhead', slots: [S(['push-press', 'overhead-press', 'dumbbell-shoulder-press', 'kettlebell-press', 'pike-push-up'], { sets: 4, reps: 3, rest: 120 })] }],
    () => [warm('lift'), { name: 'Pulls and squats', slots: [S(['power-clean', 'hang-power-clean', 'kettlebell-clean', 'dumbbell-snatch', 'jump-squat'], { sets: 5, reps: 3, rest: 120 }), S(['hang-power-clean', 'kettlebell-swing', 'broad-jump'], { sets: 4, reps: 3, rest: 120 }),
      S(['back-squat', 'front-squat', 'goblet-squat', 'split-squat', 'bodyweight-squat'], { sets: 5, reps: 5, rest: 150 }), S(PULL_V, { sets: 3, reps: 8, rest: 90 })] }],
  ],
  calisthenics: [
    () => [warm('upper'), { name: 'Push', slots: [S(['diamond-push-up', 'decline-push-up', 'push-up', 'incline-push-up', 'knee-push-up'], { sets: 4, reps: 10, rest: 75 }), S(DIP, { sets: 4, reps: 8, rest: 90 }),
      S(['pike-push-up', 'push-up'], { sets: 3, reps: 8, rest: 75 }), S(['hollow-hold', 'plank'], { sets: 3, secs: 30, rest: 30 })] }],
    () => [warm('upper'), { name: 'Pull', slots: [S(['pull-up', 'chin-up', 'ring-row', 'inverted-row', 'band-row', 'superman'], { sets: 5, reps: 5, rest: 120 }), S(['inverted-row', 'ring-row', 'band-row', 'superman'], { sets: 3, reps: 10, rest: 75 }),
      S(T2B, { sets: 3, reps: 8, rest: 60 }), S(['superman', 'back-extension'], { sets: 3, reps: 12, rest: 45 })] }],
    () => [warm('lift'), { name: 'Legs and core', slots: [S(['pistol-squat', 'bulgarian-split-squat', 'split-squat', 'bodyweight-squat'], { sets: 4, reps: 6, rest: 90 }), S(['jump-squat', 'skater-jump', 'bodyweight-squat'], { sets: 3, reps: 10, rest: 60 }),
      S(['forward-lunge', 'reverse-lunge'], { sets: 3, reps: 12, rest: 60 }), S(['single-leg-bridge', 'glute-bridge'], { sets: 3, reps: 12, rest: 45 }), S(['v-up', 'leg-raise', 'side-plank'], { sets: 3, reps: 12, rest: 45 })] }],
  ],
  glutes: [
    () => [warm('lift'), { name: 'Glutes', slots: [S(['hip-thrust', 'single-leg-bridge', 'glute-bridge'], { sets: 4, reps: 10, rest: 90 }), S(['romanian-deadlift', 'dumbbell-rdl', 'kettlebell-deadlift', 'single-leg-rdl'], { sets: 3, reps: 10, rest: 90 }),
      S(['bulgarian-split-squat', 'reverse-lunge', 'split-squat'], { sets: 3, reps: 10, rest: 75 }), S(['cable-glute-kickback', 'hip-abduction-machine', 'side-lunge'], { sets: 3, reps: 15, rest: 45 })] }],
    () => [warm('upper'), { name: 'Upper body', slots: [S(PULL_V, { sets: 3, reps: 10, rest: 75 }), S(PUSH_H, { sets: 3, reps: 10, rest: 75 }), S(PUSH_V, { sets: 3, reps: 10, rest: 75 }), S(PULL_H, { sets: 3, reps: 12, rest: 60 })] },
      { name: 'Core', slots: [S(CORE, { sets: 3, secs: 40, rest: 30 })] }],
    () => [warm('lift'), { name: 'Legs', slots: [S(['sumo-squat', 'goblet-squat', 'back-squat', 'bodyweight-squat'], { sets: 4, reps: 12, rest: 75 }), S(['step-up', 'walking-lunge', 'forward-lunge'], { sets: 3, reps: 12, rest: 60 }),
      S(['glute-bridge', 'single-leg-bridge'], { sets: 3, reps: 20, rest: 45 }), S(['side-lunge', 'hip-abduction-machine'], { sets: 3, reps: 15, rest: 45 }), S(['calf-raise'], { sets: 3, reps: 15, rest: 45 })] }],
  ],
  hiit: [
    (v) => [warm('lift'), { name: 'Circuit · 4 rounds, 40 s on, 20 s off', rounds: 4, slots: [S(v % 2 ? ['skater-jump', 'jump-squat'] : ['jump-squat', 'skater-jump'], { secs: 40, rest: 20 }), S(['push-up', 'knee-push-up'], { secs: 40, rest: 20 }),
      S(['mountain-climber'], { secs: 40, rest: 20 }), S(['kettlebell-swing', 'dumbbell-thruster', 'reverse-lunge'], { secs: 40, rest: 20 }), S(['burpee', 'air-bike', 'high-knees'], { secs: 40, rest: 60 })] },
      { name: 'Finisher', slots: [S(['plank', 'hollow-hold'], { sets: 2, secs: 45, rest: 15 })] }],
    () => [warm('run'), { name: 'Intervals · 10 rounds, 30 s hard, 30 s easy', rounds: 10, slots: [S(['air-bike', 'rowing-machine', 'sprint', 'ski-erg', 'jump-rope', 'high-knees'], { secs: 30, rest: 30, lenient: true })] },
      { name: 'Core circuit · 3 rounds', rounds: 3, slots: [S(['bicycle-crunch', 'russian-twist'], { secs: 30, rest: 10 }), S(['dead-bug', 'bird-dog'], { secs: 30, rest: 10 }), S(['side-plank', 'plank'], { secs: 30, rest: 30 })] }],
    () => [warm('lift'), { name: 'Tabata · 4 moves, 8 × 20 s on, 10 s off', slots: [S(['burpee', 'jumping-jack'], { sets: 8, secs: 20, rest: 10 }), S(['bodyweight-squat', 'jump-squat'], { sets: 8, secs: 20, rest: 10 }),
      S(['mountain-climber'], { sets: 8, secs: 20, rest: 10 }), S(['battle-ropes', 'medicine-ball-slam', 'high-knees'], { sets: 8, secs: 20, rest: 10, lenient: true })] }],
  ],
  running: [
    () => [warm('run'), { name: 'Intervals · 6 × 400 m', rounds: 6, slots: [S(RUN, { mins: 2, rest: 90, note: '400 m hard, walk 90 s' })] },
      { name: 'Runner strength', slots: [S(['single-leg-rdl', 'dumbbell-rdl'], { sets: 3, reps: 8, rest: 60 }), S(['calf-raise'], { sets: 3, reps: 15, rest: 45 }), S(['side-plank', 'plank'], { sets: 3, secs: 30, rest: 30 })] }],
    () => [warm('run'), { name: 'Tempo run', slots: [S(RUN, { sets: 1, mins: 25, note: 'Comfortably hard, steady' })] }, { name: 'Core', slots: [S(CORE, { sets: 3, secs: 40, rest: 30 })] }],
    () => [warm('lift'), { name: 'Strength for runners', slots: [S(['bulgarian-split-squat', 'split-squat', 'reverse-lunge'], { sets: 3, reps: 8, rest: 75 }), S(['step-up', 'forward-lunge'], { sets: 3, reps: 10, rest: 60 }),
      S(['hip-thrust', 'glute-bridge', 'single-leg-bridge'], { sets: 3, reps: 12, rest: 60 }), S(['calf-raise'], { sets: 3, reps: 15, rest: 45 }), S(['dead-bug', 'bird-dog'], { sets: 3, reps: 10, rest: 30 })] }],
    () => [warm('run'), { name: 'Long easy run', slots: [S(RUN, { sets: 1, mins: 45, note: 'Easy: you can talk the whole time' })] }, coolDown('hips')],
    () => [warm('run'), { name: 'Easy run and strides', slots: [S(RUN, { sets: 1, mins: 25, note: 'Easy' }), S(['sprint', 'high-knees'], { sets: 6, secs: 15, rest: 45, note: 'Strides: fast and relaxed' })] }],
  ],
  boxing: [
    () => [warm('upper'), { name: 'Rounds · 3 min on, 1 min rest', rounds: 5, slots: [S(['shadow-boxing'], { mins: 3, rest: 60, note: 'Jab, cross, hook, move your feet' })] },
      { name: 'Conditioning · 3 rounds', rounds: 3, slots: [S(['jump-rope', 'high-knees'], { secs: 60, rest: 10 }), S(['burpee'], { secs: 30, rest: 10 }), S(['battle-ropes', 'mountain-climber'], { secs: 30, rest: 10 }), S(['push-up', 'knee-push-up'], { reps: 15, rest: 45 })] },
      { name: 'Core', slots: [S(['russian-twist', 'bicycle-crunch'], { sets: 3, reps: 20, rest: 30 })] }],
    () => [warm('upper'), { name: 'Power', slots: [S(['medicine-ball-slam', 'kettlebell-swing', 'jump-squat'], { sets: 4, reps: 10, rest: 60 }), S(['push-up', 'dumbbell-bench-press'], { sets: 4, reps: 12, rest: 60 }),
      S(PULL_H, { sets: 3, reps: 12, rest: 60 }), S(['cable-woodchop', 'russian-twist'], { sets: 3, reps: 12, rest: 45 })] },
      { name: 'Rounds · 2 min on, 1 min rest', rounds: 4, slots: [S(['shadow-boxing'], { mins: 2, rest: 60 })] }],
  ],
  kettlebell: [
    () => [warm('lift'), { name: 'Strength', slots: [S(['goblet-squat', 'sumo-squat', 'bodyweight-squat'], { sets: 5, reps: 8, rest: 90 }), S(['kettlebell-press', 'dumbbell-shoulder-press', 'pike-push-up'], { sets: 5, reps: 6, rest: 90 }),
      S(['kettlebell-deadlift', 'dumbbell-rdl', 'single-leg-rdl'], { sets: 4, reps: 10, rest: 75 }), S(['turkish-get-up', 'side-plank'], { sets: 3, reps: 2, rest: 60, note: 'Each side' })] }],
    () => [warm('lift'), { name: 'Swings · EMOM 12 min', slots: [S(['kettlebell-swing', 'dumbbell-snatch', 'glute-bridge'], { sets: 6, reps: 15, rest: 0, note: 'Odd minutes' }), S(['kettlebell-clean', 'devil-press', 'push-up', 'knee-push-up'], { sets: 6, reps: 8, rest: 0, note: 'Even minutes' })] },
      { name: 'Carry', slots: [S(CARRY_ANY, { sets: 4, secs: 40, rest: 60 })] }],
    () => [warm('lift'), { name: 'Complex · 5 rounds', rounds: 5, slots: [S(['kettlebell-clean', 'dumbbell-snatch', 'burpee'], { reps: 5, rest: 0 }), S(['kettlebell-press', 'dumbbell-shoulder-press', 'pike-push-up'], { reps: 5, rest: 0 }),
      S(['goblet-squat', 'bodyweight-squat'], { reps: 5, rest: 0 }), S(['kettlebell-swing', 'dumbbell-rdl', 'glute-bridge'], { reps: 10, rest: 90 })] },
      { name: 'Snatch', slots: [S(['kettlebell-snatch', 'dumbbell-snatch', 'jump-squat'], { sets: 4, reps: 6, rest: 60, note: 'Each arm', lenient: true })] }],
  ],
  mobility: [
    () => [{ name: 'Hips and legs · 2 rounds', rounds: 2, slots: STRETCH_HIPS.map((id) => S([id], { secs: 45, rest: 10 })) }],
    () => [{ name: 'Spine and shoulders · 2 rounds', rounds: 2, slots: [...STRETCH_UPPER, 'arm-circles'].map((id) => S([id], { secs: 45, rest: 10 })) }],
    () => [{ name: 'Flow · 3 rounds', rounds: 3, slots: ['sun-salutation', 'worlds-greatest-stretch', 'downward-dog', 'warrior-one', 'warrior-two', 'tree-pose', 'bridge-pose', 'childs-pose'].map((id) => S([id], { secs: 40, rest: 10 })) },
      { name: 'Release', slots: [S(['foam-roll-quads', 'quad-stretch'], { sets: 1, secs: 60, rest: 0 }), S(['foam-roll-back', 'cat-cow'], { sets: 1, secs: 60, rest: 0 })] }],
  ],
  core: [
    () => [warm('lift'), { name: 'Core circuit · 3 rounds', rounds: 3, slots: [S(['ab-wheel-rollout', 'plank', 'high-plank'], { secs: 40, rest: 15 }), S(['cable-woodchop', 'russian-twist'], { reps: 12, rest: 15 }),
      S(['hanging-leg-raise', 'reverse-crunch', 'leg-raise'], { reps: 12, rest: 15 }), S(['back-extension', 'superman', 'bird-dog'], { reps: 12, rest: 15 }), S(['side-plank'], { secs: 30, rest: 45 })] },
      { name: 'Posture', slots: [S(['face-pull', 'band-pull-apart', 'rear-delt-fly'], { sets: 3, reps: 15, rest: 45 }), S(['glute-bridge', 'hip-thrust'], { sets: 3, reps: 15, rest: 45 })] }],
    () => [warm('gentle'), { name: 'Core circuit · 3 rounds', rounds: 3, slots: [S(['dead-bug'], { reps: 10, rest: 15 }), S(['hollow-hold', 'plank'], { secs: 30, rest: 15 }), S(['bicycle-crunch', 'crunch'], { reps: 20, rest: 15 }),
      S(['bird-dog'], { reps: 10, rest: 15 }), S(['v-up', 'flutter-kicks'], { reps: 12, rest: 45 })] }, coolDown('upper')],
  ],
  ageing: [
    () => [warm('gentle'), { name: 'Strength', slots: [S(['sit-to-stand', 'bodyweight-squat'], { sets: 3, reps: 10, rest: 60 }), S(['incline-push-up', 'knee-push-up'], { sets: 3, reps: 10, rest: 60 }),
      S(['band-row', 'ring-row', 'dumbbell-row', 'seated-cable-row'], { sets: 3, reps: 12, rest: 60 }), S(['step-up', 'split-squat'], { sets: 2, reps: 8, rest: 60 }), S(['glute-bridge'], { sets: 2, reps: 12, rest: 45 })] },
      { name: 'Balance', slots: [S(['tree-pose'], { sets: 2, secs: 30, rest: 15, note: 'Hold a wall if you need to' }), S(['bird-dog'], { sets: 2, reps: 8, rest: 15 })] },
      { name: 'Walk', slots: [S(['brisk-walk', 'exercise-bike', 'treadmill-run'], { sets: 1, mins: 15, note: 'Easy, steady pace' })] }],
    () => [warm('gentle'), { name: 'Move well', slots: [S(['calf-raise'], { sets: 2, reps: 12, rest: 45 }), S(['dumbbell-shoulder-press', 'band-lateral-raise', 'arm-circles'], { sets: 2, reps: 10, rest: 45 }),
      S(['dead-bug', 'bird-dog'], { sets: 2, reps: 8, rest: 30 }), S(['side-lunge', 'split-squat'], { sets: 2, reps: 8, rest: 45 })] },
      { name: 'Stretch', slots: [S(['hamstring-stretch'], { sets: 1, secs: 40, rest: 0 }), S(['chest-stretch'], { sets: 1, secs: 40, rest: 0 }), S(['calf-stretch'], { sets: 1, secs: 40, rest: 0 })] },
      { name: 'Walk', slots: [S(['brisk-walk', 'exercise-bike', 'stair-climber'], { sets: 1, mins: 20, note: 'Easy, steady pace' })] }],
  ],
  toning: [
    () => [warm('lift'), { name: 'Superset A · 3 rounds', rounds: 3, slots: [S(['goblet-squat', 'sumo-squat', 'bodyweight-squat'], { reps: 15, rest: 0 }), S(['push-up', 'dumbbell-bench-press', 'knee-push-up'], { reps: 12, rest: 60 })] },
      { name: 'Superset B · 3 rounds', rounds: 3, slots: [S(['dumbbell-rdl', 'kettlebell-deadlift', 'glute-bridge'], { reps: 15, rest: 0 }), S(['dumbbell-row', 'band-row', 'ring-row', 'inverted-row'], { reps: 12, rest: 60 })] },
      { name: 'Superset C · 3 rounds', rounds: 3, slots: [S(['reverse-lunge', 'forward-lunge'], { reps: 12, rest: 0 }), S(['lateral-raise', 'band-lateral-raise', 'pike-push-up'], { reps: 15, rest: 60 })] },
      { name: 'Finisher', slots: [S(LOW_CARDIO.concat(['jump-rope', 'jumping-jack']), { sets: 1, mins: 10, note: 'Steady' })] }],
    () => [warm('upper'), { name: 'Arms and shoulders · 3 rounds', rounds: 3, slots: [S(['dumbbell-curl', 'band-curl', 'cable-curl'], { reps: 15, rest: 0 }), S(['triceps-kickback', 'band-pushdown', 'bench-dip'], { reps: 15, rest: 0 }),
      S(['dumbbell-shoulder-press', 'pike-push-up'], { reps: 12, rest: 60 })] },
      { name: 'Core · 3 rounds', rounds: 3, slots: [S(['bicycle-crunch'], { reps: 20, rest: 0 }), S(['plank'], { secs: 40, rest: 45 })] },
      { name: 'Finisher', slots: [S(['stair-climber', 'brisk-walk', 'exercise-bike', 'jumping-jack'], { sets: 1, mins: 12, note: 'Steady' })] }],
  ],
}

const SPLIT_GOALS = new Set<GoalCode>(['fat', 'muscle', 'strength', 'endurance', 'general', 'gain', 'bodybuilding', 'lowimpact'])
/** Does this goal use its own day templates (not the body-part split)? */
export const hasProgram = (g: GoalCode) => !SPLIT_GOALS.has(g) && !!PROGRAMS[g]

export interface ProgramOpts { lib: LibExercise[]; goal: GoalCode; level: LevelCode; days: number; tags: Set<Equip>; seed?: number; firstDay?: number }

/** A week from the style's templates: day i uses template i (round and round), each slot the first exercise they can do. */
export function buildProgram(o: ProgramOpts): (PlanItem & { block: string })[] | null {
  const days = PROGRAMS[o.goal]
  if (!days || SPLIT_GOALS.has(o.goal)) return null
  const byId = new Map(o.lib.map((e) => [e.id, e]))
  const max = levelRank(o.level)
  const k = scale(o.level)
  const out: (PlanItem & { block: string })[] = []
  const usedWeek = new Set<string>()
  for (let i = 0; i < Math.max(1, o.days); i++) {
    const t = ((o.firstDay ?? 0) + i) % days.length
    const v = Math.floor(((o.firstDay ?? 0) + i) / days.length)
    const day = i + 1
    const usedDay = new Set<string>()
    for (const b of days[t](v)) {
      for (const sl of b.slots) {
        const can = sl.p.map((id) => byId.get(id)).filter((e): e is LibExercise => !!e && e.equip.every((x) => o.tags.has(x)))
        let ok = can.filter((e) => RANK[e.level] <= max + (sl.lenient ? 1 : 0))
        if (!ok.length) ok = can.filter((e) => RANK[e.level] <= max + 1)   // nothing at their level with this kit: one step up, done lighter
        if (!ok.length) continue
        // Variety on repeated days, unless the slot is a fixed station; never the same exercise twice in a session.
        const fresh = ok.filter((e) => !usedDay.has(e.id))
        const fixed = sl.fixed || FIXED.has(sl.p)
        // Runs may come back in a session (1 km, station, 1 km …); nothing else is repeated.
        if (!fresh.length && !REPEAT_OK.has(sl.p)) continue
        let e = REPEAT_OK.has(sl.p) ? ok[0] : fresh[0] ?? ok[0]
        // A template's second time in the week uses other moves where there are any.
        if (!fixed && v > 0) e = fresh.find((x) => !usedWeek.has(x.id)) ?? e
        usedDay.add(e.id); usedWeek.add(e.id)
        const warmUp = b.name === 'Warm-up' || b.name === 'Cool-down'
        const nonstop = /AMRAP|EMOM|for time|Tabata|Complex|Superset|Circuit/i.test(b.name)
        const last = sl === b.slots[b.slots.length - 1]
        const rest = sl.rest ?? (warmUp || (sl.mins && !b.rounds) ? 0 : nonstop || b.rounds ? (b.rounds && last ? 60 : 0) : 60)
        const note = sl.station && e.id !== sl.p[0] && sl.note ? `Instead of: ${sl.note}` : sl.note ?? null
        const conditioning = !warmUp && (e.type === 'cardio' || e.type === 'hiit' || e.type === 'plyometric' || !!b.rounds)
        const sets = sl.sets ?? b.rounds ?? 3
        const scaled = warmUp ? sets : b.rounds && !sl.sets ? Math.max(2, Math.round(sets * k)) : Math.min(8, Math.max(1, sets + (o.level === 'Beginner' && sets > 2 ? -1 : o.level === 'Advanced' && sets >= 3 ? 1 : 0)))
        const reps = sl.reps ? (conditioning ? Math.max(3, Math.round(sl.reps * k)) : sl.reps) : null
        const secs = sl.secs ? Math.round((conditioning ? sl.secs * k : sl.secs) / 5) * 5 : null
        const mins = sl.mins ? Math.max(1, Math.round(sl.mins * (sl.mins >= 15 ? k : 1))) : null
        out.push({
          day, exercise_id: null, exercise_name: e.name, exercise_type: typeName(e), body_part: e.part, library_key: e.id,
          sets: scaled, reps: mins || secs ? null : reps ?? (e.dose.secs ? null : 10), time: mins ?? secs ?? (reps ? null : e.dose.secs ?? null),
          time_unit: mins ? 'mins' : 'secs', weight_kg: null, rest_secs: rest, notes: note, block: b.name,
        })
      }
    }
  }
  return out
}

/** Every exercise id the templates name (to check them against the library). */
export const programIds = () => {
  const ids = new Set<string>()
  for (const days of Object.values(PROGRAMS)) for (const d of days ?? []) for (let v = 0; v < 2; v++) for (const b of d(v)) for (const s of b.slots) s.p.forEach((x) => ids.add(x))
  return ids
}
export const templateCount = (g: GoalCode) => PROGRAMS[g]?.length ?? 0
