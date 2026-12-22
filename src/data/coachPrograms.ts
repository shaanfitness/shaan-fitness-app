// Coach programs (part 74): multi-week plans written by the head coach, sent from the coach app to one client, with the
// rules that move them on. The text follows Sabir's two coach guides of 22 Dec 2026:
//   * 8-Week Female Fat-Loss Training Programme (complete coach edition): six training days and a rest day, 8 weeks.
//   * Phase 1 Aesthetic Physique Development (weeks 1–6): Monday to Sunday, the first 6 weeks of a 12-week plan.
// What the client does on a day comes from here; how much (sets, reps, kg, seconds, rounds) comes from the rules engine
// (src/lib/coachEngine.ts) and what they logged before. Exercises name a library move (src/data/exercises.json) for the
// moving figure and the how-to.

export type Measure = 'reps' | 'secs' | 'metres' | 'mins'
/** The kit an exercise is loaded with: decides the smallest step a load goes up by. bw: bodyweight, no kg. */
export type Kit = 'db' | 'bb' | 'ez' | 'kb' | 'cable' | 'machine' | 'plate' | 'sled' | 'bw'
export type Role = 'compound' | 'secondary' | 'isolation' | 'core' | 'cardio' | 'mobility'

export interface PItem {
  /** Unique in the program (logs are filed under it). */ key: string
  name: string
  /** The library move for the figure and how-to. */ lib?: string
  /** Other library moves the coach may choose instead (variations), the first being the default. */ alts?: string[]
  measure: Measure
  /** Working sets: a number, or a range the engine picks from (low in weeks 1–2 and for beginners). */ sets: number | [number, number]
  /** Reps, seconds, metres or minutes: the bottom and top of the range. */ lo: number; hi: number
  each?: 'leg' | 'side'
  /** Seconds of rest after the set (for the second move of a pair: after the pair). */ rest?: [number, number]
  /** A superset pair ('A', 'B' …): the first move, then the second with only the time to change stations, then rest. */ pair?: string
  /** Takes kg, with this kit's steps. */ kit?: Kit
  body: 'upper' | 'lower' | 'core' | 'full'
  role: Role
  cue: string
  /** For a beginner (Day 1 conditioning): fewer sets, a shorter range, or may be left out. */
  beginner?: { sets?: number; lo?: number; hi?: number; mayOmit?: string }
  /** Can take the Week 4 optional extra set / the Week 5 partial-rep finisher / is the first thing removed when a session runs over time. */
  extraSet?: boolean; partials?: boolean; dropFirst?: boolean
  /** Comes out when the client's legs are still sore (Tuesday's step-ups and squats). */ soreLegsOut?: boolean
  intensity?: string
  note?: string
}

export interface HiitStation { name: string; lib?: string; secs: number; cue: string }
export interface HiitLevel {
  /** What the client sees: "Easy cardio instead", "Short intervals", "2 rounds" … */ name: string
  rounds: number
  stations: HiitStation[]
  /** Recovery after each round (a walk) or after each effort (on the bike). */ recovery: { name: string; lib?: string; secs: number; after: 'round' | 'each' }
  /** Instead of intervals: easy cardio for these minutes. */ easy?: { name: string; lib?: string; lo: number; hi: number; cue: string }
}
export interface HiitSpec {
  warmup: string; finish: string; rule: string
  levels: HiitLevel[]
  /** The highest level each week allows: [not used to intervals, used to intervals]. Index 0 is Week 1. */ max: [number, number][]
}

export interface PDay {
  n: number
  title: string
  kind: 'strength' | 'conditioning' | 'mobility' | 'hiit' | 'rest'
  goal: string
  minutes: [number, number]
  /** A time cap in minutes (Phase 1: 60). */ cap?: number
  warmup?: string
  cooldown?: string
  items: PItem[]
  notes: string[]
  hiit?: HiitSpec
  /** Waits for the coach to confirm the client's cardio clearance (Phase 1 Saturday HIIT). */ gate?: 'cardio'
  /** Optional: the client may skip it with no change to the plan. */ optional?: boolean
}

export interface PWeek {
  n: number
  title: string
  /** Reps in reserve for working sets: the lowest allowed and the highest (3–4 means finish with 3 or 4 good reps left). */ rir: [number, number]
  /** Isolation moves in this week, when different (Phase 1 Week 5: 1–2). */ rirIso?: [number, number]
  /** May loads go up this week: hold (no), earned (when every set reached the top at the target), minimal (earned, the smallest step only). */
  loads: 'hold' | 'earned' | 'minimal'
  /** Where reps start this week for a new exercise. */ start?: 'low' | 'lowmid'
  /** Accessory pairs as straight sets (learning), the first pair only, or every pair. */ supersets: 'straight' | 'first' | 'all'
  /** The Week 4 optional extra set, and the Week 5 partial-rep finisher, may be used from this week. */ extraSet?: boolean; partials?: boolean
  /** A coach review falls at the end of this week. */ review?: 'mid' | 'end'
  /** Measurements to take this week. */ measure?: ('weight' | 'waist')[]
  strength: string; superset: string; check: string
}

export interface CoachProgram {
  code: 'ffl8' | 'aes6'
  name: string
  short: string
  goal: string
  /** For the client: what this block is for, in one or two lines. */ intro: string
  weeks: PWeek[]
  days: PDay[]
  /** Day 1 is a Monday (the days are weekdays). */ mondayStart?: boolean
  /** Load steps as a share of the load, at least the kit's step: upper and lower body. */ step: { upper: number; lower: number }
  /** When the next step is too big a jump (more than this share), build reps first (Phase 1 rule). */ bigJump: number
  /** Weekly body weight (Monday) and waist on the review weeks. */ trackWeight?: boolean
  /** The rules the coach works by, as written. */ rules: { title: string; body: string }[]
  /** What the client reads before the first session. */ forClient: string[]
  safety: string[]
  /** The end-of-block review. */ review: string[]
  next: string
}

// ---------------------------------------------------------------------------------------------------------------------
// 8-week Female Fat-Loss Training Programme
// ---------------------------------------------------------------------------------------------------------------------
const WARM_STRENGTH = '5–8 min easy cardio, 3–5 min dynamic mobility, then 1–3 lighter rehearsal sets of the first main lift (not counted as working sets).'
const COOL = '3–5 min easy movement and comfortable breathing. Stretch only if it feels good; never force it.'

const FFL_HIIT: HiitSpec = {
  warmup: '5–7 min easy bike or treadmill, then 2–3 min gentle dynamic movement and one easy rehearsal of each move.',
  finish: '3–5 min easy walking.',
  rule: 'Hard but controlled, never all-out. Rest 60–90 s between rounds if you need it. Your breathing should settle in the recovery walk.',
  levels: [
    { name: 'Easy cardio today', rounds: 0, stations: [], recovery: { name: 'Easy walk', lib: 'brisk-walk', secs: 0, after: 'round' },
      easy: { name: 'Easy-to-moderate cardio (bike or treadmill)', lib: 'exercise-bike', lo: 15, hi: 25, cue: 'Easy to moderate: you can talk in short sentences.' } },
    { name: 'Short intervals', rounds: 2, recovery: { name: 'Recovery walk', lib: 'brisk-walk', secs: 90, after: 'round' }, stations: [
      { name: 'Stationary bike', lib: 'exercise-bike', secs: 15, cue: 'Fast, controlled cadence; resistance lets you pedal smoothly.' },
      { name: 'Bodyweight squat', lib: 'bodyweight-squat', secs: 15, cue: 'Comfortable depth, controlled reps. A box squat is fine.' },
      { name: 'Battle ropes', lib: 'battle-ropes', secs: 10, cue: 'Short waves, shoulders relaxed, keep your posture.' },
      { name: 'Step-ups', lib: 'step-up', secs: 15, cue: 'Low step, alternate legs, hold support if you need it.' },
      { name: 'Mountain climbers', lib: 'mountain-climber', secs: 10, cue: 'Hands on a bench for a low-impact version; trunk steady.' },
    ] },
    { name: '2 rounds', rounds: 2, recovery: { name: 'Recovery walk', lib: 'brisk-walk', secs: 90, after: 'round' }, stations: [
      { name: 'Stationary bike', lib: 'exercise-bike', secs: 20, cue: 'Fast, controlled cadence; resistance lets you pedal smoothly.' },
      { name: 'Bodyweight squat', lib: 'bodyweight-squat', secs: 30, cue: 'Comfortable depth, controlled reps. A box squat is fine.' },
      { name: 'Battle ropes', lib: 'battle-ropes', secs: 20, cue: 'Short waves, shoulders relaxed, keep your posture.' },
      { name: 'Step-ups', lib: 'step-up', secs: 30, cue: 'Low step, alternate legs, hold support if you need it.' },
      { name: 'Mountain climbers', lib: 'mountain-climber', secs: 20, cue: 'Hands on a bench for a low-impact version; trunk steady.' },
    ] },
    { name: '3 rounds', rounds: 3, recovery: { name: 'Recovery walk', lib: 'brisk-walk', secs: 90, after: 'round' }, stations: [
      { name: 'Stationary bike', lib: 'exercise-bike', secs: 20, cue: 'Fast, controlled cadence; resistance lets you pedal smoothly.' },
      { name: 'Bodyweight squat', lib: 'bodyweight-squat', secs: 30, cue: 'Comfortable depth, controlled reps. A box squat is fine.' },
      { name: 'Battle ropes', lib: 'battle-ropes', secs: 20, cue: 'Short waves, shoulders relaxed, keep your posture.' },
      { name: 'Step-ups', lib: 'step-up', secs: 30, cue: 'Low step, alternate legs, hold support if you need it.' },
      { name: 'Mountain climbers', lib: 'mountain-climber', secs: 20, cue: 'Hands on a bench for a low-impact version; trunk steady.' },
    ] },
  ],
  // Weeks 1–2: 2 rounds only if used to intervals, otherwise easy cardio (Week 1) and short intervals (Week 2). Weeks 3–4:
  // 2 rounds. Weeks 5–8: up to 3 rounds, only when they recover well and keep their form.
  max: [[0, 2], [1, 2], [2, 2], [2, 2], [3, 3], [3, 3], [3, 3], [3, 3]],
}

export const FEMALE_FAT_LOSS: CoachProgram = {
  code: 'ffl8',
  name: '8-Week Female Fat Loss',
  short: 'Fat loss · 8 weeks',
  goal: 'Build strength, improve conditioning, keep muscle and build a steady training habit.',
  intro: 'Six training days and a rest day, for 8 weeks. Strength three times a week, conditioning, mobility and intervals between. Your coach moves you on when your sets show you’re ready.',
  step: { upper: 0.02, lower: 0.025 },
  bigJump: 0.25,
  weeks: [
    { n: 1, title: 'Baseline and technique', rir: [3, 4], loads: 'hold', start: 'low', supersets: 'straight',
      strength: 'Light, safe loads: finish every set with 3–4 good reps left. Start at the bottom of each rep range and record every set.',
      superset: 'Accessory pairs are done as straight sets while you learn them. Day 5 is easy cardio unless you’re used to intervals.',
      check: 'Technique, pain, confidence and recovery recorded.' },
    { n: 2, title: 'Repeat and settle', rir: [3, 3], loads: 'hold', supersets: 'first',
      strength: 'Same loads as Week 1. Add one rep where your form stays steady. Aim to finish with about 3 reps left.',
      superset: 'The first superset pair of each day comes in, if the changeover feels safe. Conditioning stays controlled.',
      check: 'Reps and reps-left compared with Week 1.' },
    { n: 3, title: 'Build repeatable volume', rir: [2, 3], loads: 'earned', supersets: 'all',
      strength: 'Add reps within each range. A load goes up only when every set already reached the top of the range with good form.',
      superset: 'All the listed supersets, while quality stays high. Day 5: 2 rounds.',
      check: 'Soreness and full sessions checked.' },
    { n: 4, title: 'Consolidate and review', rir: [2, 3], loads: 'minimal', supersets: 'all', review: 'mid',
      strength: 'Keep loads or move up by the smallest step. Finish with 2–3 reps left. No testing maxes.',
      superset: 'Same pairs, no extra rounds. A set comes off on days you’re carrying fatigue.',
      check: 'Your coach reviews technique, attendance, energy, recovery and performance.' },
    { n: 5, title: 'Progress when earned', rir: [2, 3], loads: 'earned', supersets: 'all',
      strength: 'When every set reaches the top of the range at 2–3 reps left, the load goes up by the smallest step and reps start again at the bottom.',
      superset: 'Supersets stay. Day 5 can reach 3 rounds, only if you recovered well and kept your form.',
      check: 'Load increases and reps-left checked.' },
    { n: 6, title: 'Keep building gradually', rir: [2, 3], loads: 'earned', supersets: 'all',
      strength: 'Add reps or a small load, never both on the same exercise in one session.',
      superset: 'No extra superset rounds. Enough rest. Intervals swap for easy cardio if recovery dips.',
      check: 'Watching for falling reps, technique or motivation.' },
    { n: 7, title: 'Quality at a steady workload', rir: [2, 3], loads: 'minimal', supersets: 'all',
      strength: 'Keep loads or progress gently, 2–3 reps left. No forced reps, drop sets or training to failure.',
      superset: 'Same pairs and rounds. No extra intensity.',
      check: 'Confirming the weekly schedule suits you.' },
    { n: 8, title: 'Consolidate and reassess', rir: [2, 3], loads: 'hold', supersets: 'all', review: 'end', measure: ['weight', 'waist'],
      strength: 'Strict technique, no max testing. Your best repeatable working sets are recorded and compared with Week 1.',
      superset: 'Conditioning stays the same or a little less if you’re tired. No last-week challenge session.',
      check: 'Your coach reassesses and decides the next block: progress, adjust or repeat.' },
  ],
  days: [
    { n: 1, title: 'Cardio + Conditioning', kind: 'conditioning', minutes: [35, 55],
      goal: 'Build your aerobic base and work capacity without taking anything from the next strength day. Controlled effort: recover between stations.',
      warmup: 'The first two machines are your warm-up.', cooldown: 'The easy walk at the end is your cool-down.',
      notes: ['Beginners: 2 rounds of each station, ropes 15–20 s, and no sled if your posture can’t hold. No extra rounds.'],
      items: [
        { key: 'f1-walk', name: 'Treadmill brisk walk', lib: 'brisk-walk', measure: 'mins', sets: 1, lo: 5, hi: 5, body: 'full', role: 'cardio', intensity: 'Easy to moderate',
          cue: 'Easy-to-moderate pace, tall posture. You can speak in short sentences.' },
        { key: 'f1-bike', name: 'Stationary bike', lib: 'exercise-bike', measure: 'mins', sets: 1, lo: 5, hi: 5, body: 'full', role: 'cardio', intensity: 'Light to moderate',
          cue: 'Smooth cadence, light-to-moderate resistance.' },
        { key: 'f1-ropes', name: 'Battle ropes', lib: 'battle-ropes', measure: 'secs', sets: 3, lo: 20, hi: 30, rest: [40, 60], body: 'full', role: 'cardio',
          cue: 'Short, controlled waves, knees soft. Stop before your posture slumps.', beginner: { sets: 2, lo: 15, hi: 20 } },
        { key: 'f1-kbdl', name: 'Kettlebell deadlift', lib: 'kettlebell-deadlift', measure: 'reps', sets: [2, 3], lo: 10, hi: 12, rest: [60, 60], kit: 'kb', body: 'lower', role: 'secondary',
          cue: 'Hinge from the hips, back neutral, kettlebell close to your body. Light load.', beginner: { sets: 2 } },
        { key: 'f1-step', name: 'Step-ups', lib: 'step-up', measure: 'reps', sets: [2, 3], lo: 10, hi: 10, each: 'leg', rest: [45, 60], kit: 'bw', body: 'lower', role: 'secondary',
          cue: 'Low step to start, whole foot on the step, lower with control. Hold the rail if you need to.', beginner: { sets: 2 } },
        { key: 'f1-sled', name: 'Sled push', lib: 'sled-push', measure: 'metres', sets: 3, lo: 15, hi: 20, rest: [60, 90], kit: 'sled', body: 'full', role: 'cardio',
          cue: 'Moderate load, steady steps. Don’t sprint or round your back.', beginner: { sets: 2, mayOmit: 'Leave the sled out if you can’t keep your posture.' } },
        { key: 'f1-carry', name: 'Farmer’s carry', lib: 'farmers-walk', measure: 'metres', sets: 3, lo: 20, hi: 30, rest: [45, 60], kit: 'db', body: 'full', role: 'cardio',
          cue: 'Tall posture, ribs over hips, controlled walk. Dumbbells you can manage.', beginner: { sets: 2 } },
        { key: 'f1-ellip', name: 'Elliptical', lib: 'elliptical', measure: 'mins', sets: 1, lo: 8, hi: 10, body: 'full', role: 'cardio', intensity: 'Steady, moderate',
          cue: 'Steady, moderate pace. Lower the resistance if your form or breathing slips.' },
        { key: 'f1-easy', name: 'Easy walk', lib: 'brisk-walk', measure: 'mins', sets: 1, lo: 3, hi: 5, body: 'full', role: 'cardio', intensity: 'Easy',
          cue: 'Slow the pace bit by bit and let your breathing settle.' },
      ] },
    { n: 2, title: 'Full Body A', kind: 'strength', minutes: [45, 70], warmup: WARM_STRENGTH, cooldown: COOL,
      goal: 'Full-body strength foundations. The main lifts are straight sets; only the accessory pairs are supersets.',
      notes: ['Supersets: A1/A2 3 rounds, B1/B2 2 rounds. No full rest between A1 and A2: rest after the pair.'],
      items: [
        { key: 'f2-squat', name: 'Squat', lib: 'back-squat', alts: ['back-squat', 'hack-squat', 'goblet-squat'], measure: 'reps', sets: 3, lo: 8, hi: 12, rest: [90, 120], kit: 'bb', body: 'lower', role: 'compound',
          cue: 'The variation you control best (Smith, barbell or hack). Brace, feet steady, and only as deep as stays pain-free.' },
        { key: 'f2-press', name: 'Dumbbell chest press', lib: 'dumbbell-bench-press', measure: 'reps', sets: 3, lo: 8, hi: 12, pair: 'A', kit: 'db', body: 'upper', role: 'secondary',
          cue: 'Shoulder blades supported, wrists over elbows, lower with control.' },
        { key: 'f2-pulldown', name: 'Lat pulldown', lib: 'lat-pulldown', measure: 'reps', sets: 3, lo: 8, hi: 12, pair: 'A', rest: [60, 90], kit: 'cable', body: 'upper', role: 'secondary',
          cue: 'Pull towards your upper chest. No swinging or shrugging.' },
        { key: 'f2-thrust', name: 'Hip thrust', lib: 'hip-thrust', measure: 'reps', sets: 3, lo: 10, hi: 15, rest: [90, 90], kit: 'bb', body: 'lower', role: 'compound',
          cue: 'Ribs down. Finish with your glutes, not by arching your lower back.' },
        { key: 'f2-ohp', name: 'Dumbbell shoulder press', lib: 'dumbbell-shoulder-press', measure: 'reps', sets: 2, lo: 8, hi: 12, rest: [60, 90], kit: 'db', body: 'upper', role: 'secondary',
          cue: 'A comfortable range. Don’t arch your lower back.' },
        { key: 'f2-curl', name: 'Dumbbell biceps curl', lib: 'dumbbell-curl', measure: 'reps', sets: 2, lo: 10, hi: 15, pair: 'B', kit: 'db', body: 'upper', role: 'isolation',
          cue: 'Elbows stay by your sides. No body swing.' },
        { key: 'f2-pushdown', name: 'Cable triceps pushdown', lib: 'triceps-pushdown', measure: 'reps', sets: 2, lo: 10, hi: 15, pair: 'B', rest: [60, 90], kit: 'cable', body: 'upper', role: 'isolation',
          cue: 'Elbows by your sides, then a full, controlled straightening.' },
        { key: 'f2-plank', name: 'Plank', lib: 'plank', measure: 'secs', sets: 2, lo: 20, hi: 45, rest: [45, 60], kit: 'bw', body: 'core', role: 'core',
          cue: 'One straight line. Stop before your hips sag or your lower back arches.' },
      ] },
    { n: 3, title: 'Mobility + Core', kind: 'mobility', minutes: [35, 55], warmup: 'Start gently: the first moves are your warm-up.', cooldown: 'The easy walk at the end is your cool-down.',
      goal: 'Comfortable movement, trunk control and recovery. Not a high-intensity workout.',
      notes: ['Easy and restorative: no chasing fatigue.'],
      items: [
        { key: 'f3-catcow', name: 'Cat-cow', lib: 'cat-cow', measure: 'reps', sets: 2, lo: 8, hi: 10, rest: [20, 30], kit: 'bw', body: 'core', role: 'mobility',
          cue: 'Move gently through a comfortable range. No forcing.' },
        { key: 'f3-wgs', name: 'World’s greatest stretch', lib: 'worlds-greatest-stretch', measure: 'reps', sets: [1, 2], lo: 5, hi: 5, each: 'side', rest: [20, 30], kit: 'bw', body: 'full', role: 'mobility',
          cue: 'Shorten the range if your balance or mobility is limited.' },
        { key: 'f3-hipflex', name: 'Hip flexor stretch', lib: 'hip-flexor-stretch', measure: 'secs', sets: 2, lo: 20, hi: 30, each: 'side', rest: [20, 20], kit: 'bw', body: 'lower', role: 'mobility',
          cue: 'Squeeze the back-leg glute lightly. Don’t arch your back.' },
        { key: 'f3-thoracic', name: 'Thoracic rotations', lib: 'thoracic-rotation', measure: 'reps', sets: 2, lo: 8, hi: 8, each: 'side', rest: [20, 20], kit: 'bw', body: 'upper', role: 'mobility',
          cue: 'Turn through your upper back; keep your hips still.' },
        { key: 'f3-ankle', name: 'Ankle mobility rocks', lib: 'ankle-rock', measure: 'reps', sets: 2, lo: 10, hi: 10, each: 'side', rest: [20, 20], kit: 'bw', body: 'lower', role: 'mobility',
          cue: 'Heel stays down; move the knee forward within a comfortable range.' },
        { key: 'f3-deadbug', name: 'Dead bug', lib: 'dead-bug', measure: 'reps', sets: [2, 3], lo: 8, hi: 10, each: 'side', rest: [30, 45], kit: 'bw', body: 'core', role: 'core',
          cue: 'Keep your trunk still. Shorten the lever if your lower back arches.' },
        { key: 'f3-birddog', name: 'Bird dog', lib: 'bird-dog', measure: 'reps', sets: 2, lo: 8, hi: 10, each: 'side', rest: [30, 45], kit: 'bw', body: 'core', role: 'core',
          cue: 'Reach long without twisting your pelvis. Pause briefly.' },
        { key: 'f3-sideplank', name: 'Side plank', lib: 'side-plank', measure: 'secs', sets: 2, lo: 15, hi: 30, each: 'side', rest: [30, 45], kit: 'bw', body: 'core', role: 'core',
          cue: 'Knees-down version if you need it; keep your body in line.' },
        { key: 'f3-bridge', name: 'Glute bridge', lib: 'glute-bridge', measure: 'reps', sets: 2, lo: 12, hi: 15, rest: [30, 45], kit: 'bw', body: 'lower', role: 'core',
          cue: 'Drive through your feet. Finish with your glutes, not a lower-back arch.' },
        { key: 'f3-walk', name: 'Easy treadmill walk', lib: 'brisk-walk', measure: 'mins', sets: 1, lo: 8, hi: 10, body: 'full', role: 'cardio', intensity: 'Comfortable',
          cue: 'Comfortable pace. It should feel restorative.' },
      ] },
    { n: 4, title: 'Full Body B', kind: 'strength', minutes: [45, 70], warmup: WARM_STRENGTH, cooldown: COOL,
      goal: 'Lower body, back and chest with controlled volume. The upper-body push and pull accessories are a superset.',
      notes: ['Supersets: A1/A2 3 rounds, B1/B2 2 rounds. Leg press, RDL and lunges stay straight sets.'],
      items: [
        { key: 'f4-legpress', name: 'Leg press', lib: 'leg-press', measure: 'reps', sets: 3, lo: 10, hi: 12, rest: [90, 120], kit: 'plate', body: 'lower', role: 'compound',
          cue: 'Pelvis supported. Lower only as far as you stay in control; don’t lock your knees hard.' },
        { key: 'f4-rdl', name: 'Dumbbell Romanian deadlift', lib: 'dumbbell-rdl', measure: 'reps', sets: 3, lo: 8, hi: 12, rest: [90, 120], kit: 'db', body: 'lower', role: 'compound',
          cue: 'Soft knees, hips travel back, weights close. Stop at your hamstring range before your back rounds.' },
        { key: 'f4-lunge', name: 'Supported reverse lunge', lib: 'reverse-lunge', alts: ['reverse-lunge', 'walking-lunge'], measure: 'reps', sets: 2, lo: 8, hi: 10, each: 'leg', rest: [60, 90], kit: 'db', body: 'lower', role: 'secondary',
          cue: 'Hold support if your balance is limited. Controlled step, knee in line with your toes.' },
        { key: 'f4-row', name: 'Seated cable row', lib: 'seated-cable-row', measure: 'reps', sets: 3, lo: 8, hi: 12, pair: 'A', kit: 'cable', body: 'upper', role: 'secondary',
          cue: 'Pull towards your body. Don’t lean back or shrug.' },
        { key: 'f4-incline', name: 'Incline dumbbell chest press', lib: 'incline-dumbbell-press', measure: 'reps', sets: 3, lo: 8, hi: 12, pair: 'A', rest: [60, 90], kit: 'db', body: 'upper', role: 'secondary',
          cue: 'Shoulders comfortable, controlled lowering, no bouncing.' },
        { key: 'f4-lateral', name: 'Dumbbell lateral raise', lib: 'lateral-raise', measure: 'reps', sets: 2, lo: 12, hi: 15, pair: 'B', kit: 'db', body: 'upper', role: 'isolation',
          cue: 'Light load. Raise within a pain-free range, no swinging.' },
        { key: 'f4-curl', name: 'Cable biceps curl', lib: 'cable-curl', measure: 'reps', sets: 2, lo: 10, hi: 15, pair: 'B', rest: [60, 90], kit: 'cable', body: 'upper', role: 'isolation',
          cue: 'Elbows steady. Control the lowering.' },
        { key: 'f4-ohext', name: 'Overhead cable triceps extension', lib: 'overhead-triceps-extension', measure: 'reps', sets: 2, lo: 10, hi: 15, rest: [60, 60], kit: 'cable', body: 'upper', role: 'isolation',
          cue: 'A comfortable shoulder range; ribs stay stacked.' },
      ] },
    { n: 5, title: 'HIIT', kind: 'hiit', minutes: [25, 40], hiit: FFL_HIIT,
      goal: 'Interval conditioning. The hardest conditioning day, so it follows how you’re recovering. Not compulsory if you’re not ready.',
      notes: ['Duration and rounds never both go up in the same week. Poor recovery: repeat the last level or swap for 15–25 min easy-to-moderate cardio.'],
      items: [] },
    { n: 6, title: 'Full Body C', kind: 'strength', minutes: [45, 70], warmup: WARM_STRENGTH, cooldown: COOL,
      goal: 'The third strength day: moderate loads and repeatable technique. Every set controlled, never to failure.',
      notes: ['Supersets: A1/A2 3 rounds, B1/B2 2 rounds. Squat, leg curl, hip thrust and shoulder press stay straight sets.'],
      items: [
        { key: 'f6-goblet', name: 'Goblet squat', lib: 'goblet-squat', measure: 'reps', sets: 3, lo: 10, hi: 12, rest: [90, 90], kit: 'db', body: 'lower', role: 'compound',
          cue: 'Hold the weight close, brace, steady pressure through your feet.' },
        { key: 'f6-legcurl', name: 'Seated leg curl', lib: 'seated-leg-curl', measure: 'reps', sets: 3, lo: 10, hi: 15, rest: [60, 90], kit: 'machine', body: 'lower', role: 'isolation',
          cue: 'Control both ways. Keep your hips on the seat.' },
        { key: 'f6-thrust', name: 'Dumbbell or machine hip thrust', lib: 'hip-thrust', measure: 'reps', sets: 3, lo: 10, hi: 15, rest: [90, 90], kit: 'machine', body: 'lower', role: 'compound',
          cue: 'Pause briefly at the top. Don’t over-arch your lower back.' },
        { key: 'f6-pulldown', name: 'Lat pulldown', lib: 'lat-pulldown', measure: 'reps', sets: 3, lo: 10, hi: 12, pair: 'A', kit: 'cable', body: 'upper', role: 'secondary',
          cue: 'No swinging; bring your elbows down towards your sides.' },
        { key: 'f6-chest', name: 'Machine chest press', lib: 'chest-press-machine', measure: 'reps', sets: 3, lo: 10, hi: 12, pair: 'A', rest: [60, 90], kit: 'machine', body: 'upper', role: 'secondary',
          cue: 'Shoulders comfortable, controlled return.' },
        { key: 'f6-ohp', name: 'Seated dumbbell shoulder press', lib: 'dumbbell-shoulder-press', measure: 'reps', sets: 2, lo: 10, hi: 12, rest: [60, 90], kit: 'db', body: 'upper', role: 'secondary',
          cue: 'A back-supported seat if you need it.' },
        { key: 'f6-hammer', name: 'Dumbbell hammer curl', lib: 'hammer-curl', measure: 'reps', sets: 2, lo: 10, hi: 12, pair: 'B', kit: 'db', body: 'upper', role: 'isolation',
          cue: 'Neutral wrists, no swinging.' },
        { key: 'f6-rope', name: 'Rope triceps pushdown', lib: 'triceps-pushdown', measure: 'reps', sets: 2, lo: 10, hi: 12, pair: 'B', rest: [60, 90], kit: 'cable', body: 'upper', role: 'isolation',
          cue: 'Elbows close; control the return.' },
        { key: 'f6-revcrunch', name: 'Reverse crunch', lib: 'reverse-crunch', measure: 'reps', sets: 2, lo: 10, hi: 15, rest: [45, 60], kit: 'bw', body: 'core', role: 'core',
          cue: 'Curl your pelvis up gently. Don’t swing your legs or pull on your neck.' },
      ] },
    { n: 7, title: 'Rest and recovery', kind: 'rest', minutes: [0, 0], items: [],
      goal: 'No workout today. Normal daily activity, good sleep, water and regular meals.',
      notes: ['An easy walk is fine if you feel well.', 'Don’t use today to make up missed hard sessions.'] },
  ],
  rules: [
    { title: 'Frequency', body: '6 planned training days and 1 rest day. They are not six hard days: Day 3 is recovery mobility, and Days 1 and 5 follow fitness and recovery.' },
    { title: 'Effort', body: 'Reps in reserve (RIR): RIR 3 means about three more good reps were possible. Most working sets finish at 2–3 RIR. No forced reps or technique breakdown.' },
    { title: 'Load', body: 'A weight that allows the bottom of the rep range with stable technique at the target RIR. Load, reps and RIR recorded for every working set.' },
    { title: 'Progression', body: 'Double progression: add reps within the range; when every set reaches the top at the target RIR with consistent technique, add the smallest practical load next session and go back to the bottom of the range.' },
    { title: 'Load steps', body: 'About 2–5% for upper-body moves and 2.5–5% for lower-body moves. If the step costs technique or drops reps below the range, go back to the previous load.' },
    { title: 'Supersets', body: 'A1, then straight to A2, then the listed rest: one round. Never superset demanding compound lifts. Split a pair into straight sets if technique slips, breathing won’t settle, performance drops sharply, the setup isn’t safe, or the target RIR can’t be kept.' },
    { title: 'Recovery first', body: 'New, unusually sore, sleeping poorly or performance falling: cut conditioning volume first and/or use a recovery day. Don’t force the six-day schedule.' },
    { title: 'Deload', body: 'Performance down across two sessions, lasting soreness, worse sleep or the RIR target missed: about 25–40% fewer working sets for several sessions and no HIIT, until recovered.' },
    { title: 'Tempo and breathing', body: 'About 2 seconds down, a smooth lift. Breathe continuously and exhale through the effort.' },
  ],
  forClient: [
    'Reps in reserve (RIR): how many more good reps you could have done. 3 left means you stop with three clean reps still in you.',
    'Log the weight, reps and reps-left of every set. The app uses them to move you on: more reps first, then more weight.',
    'Day 7 is rest. Day 3 is easy. Hard days follow how you’ve slept and recovered.',
  ],
  safety: [
    'Stop at once for chest pain or pressure, fainting or nearly fainting, unusual severe breathlessness, new numbness or weakness, or sudden severe pain. Call 112 for chest pain or fainting.',
    'Pain in a move: stop that move. Your coach gives you a pain-free alternative. Never train through sharp or worsening pain.',
    'Pregnancy, postpartum, a medical condition or an injury: your coach checks with a clinician first.',
  ],
  review: ['Compare repeatable working sets with Week 1, movement quality, consistency and recovery.', 'Measurements under the same conditions, if they are part of the plan. Never judge from one weigh-in or one workout.'],
  next: 'After Week 8 your coach decides the next block: progress, adjust or repeat.',
}

// ---------------------------------------------------------------------------------------------------------------------
// Phase 1 — Aesthetic Physique Development (weeks 1–6)
// ---------------------------------------------------------------------------------------------------------------------
const AES_HIIT: HiitSpec = {
  warmup: '5 min easy stationary cycling.',
  finish: '5 min easy cycling.',
  rule: 'The 30-second efforts are moderate-hard but controlled, never maximal sprints. No burpees, jump squats or extra rounds.',
  levels: [
    { name: 'Easy walk or rest today', rounds: 0, stations: [], recovery: { name: 'Easy walk', lib: 'brisk-walk', secs: 0, after: 'round' },
      easy: { name: 'Easy walking (or rest)', lib: 'brisk-walk', lo: 15, hi: 20, cue: 'Easy pace. Resting today is fine too.' } },
    { name: '6 rounds', rounds: 6, recovery: { name: 'Easy pedalling', lib: 'exercise-bike', secs: 90, after: 'each' }, stations: [
      { name: 'Bike: moderate effort', lib: 'exercise-bike', secs: 30, cue: 'Moderate-hard but controlled. Not a sprint.' },
    ] },
  ],
  max: [[1, 1], [1, 1], [1, 1], [1, 1], [1, 1], [1, 1]],
}

export const AESTHETIC_PHASE1: CoachProgram = {
  code: 'aes6',
  name: 'Aesthetic Physique · Phase 1',
  short: 'Physique · Phase 1 · 6 weeks',
  goal: 'Broader-looking shoulders, wider lats, a fuller upper chest, balanced arms and legs, a stronger core and better conditioning, keeping body weight steady.',
  intro: 'Monday to Saturday, 6 weeks: muscle days alternate with cardio and mobility, Saturday intervals only when you’re recovered. Phase 2 is built from your Week 6 review.',
  mondayStart: true,
  step: { upper: 0.02, lower: 0.025 },
  bigJump: 0.1,
  trackWeight: true,
  weeks: [
    { n: 1, title: 'Set the baseline', rir: [3, 3], loads: 'hold', start: 'lowmid', supersets: 'all',
      strength: 'Loads for clean reps in the lower-to-middle part of each range, finishing with 3 reps left. Record every set.',
      superset: 'Listed sets only. No failure and no finishers.', check: 'Every set recorded.' },
    { n: 2, title: 'Add a rep', rir: [2, 3], loads: 'hold', supersets: 'all', review: 'mid', measure: ['waist'],
      strength: 'Same loads. Add about one rep to sets below the top of the range.',
      superset: 'No sets added. The listed supersets stay.', check: 'Your coach reviews at the end of the week.' },
    { n: 3, title: 'Earn the load', rir: [2, 2], loads: 'earned', supersets: 'all',
      strength: 'When every set reaches the top of the range at 2 reps left, the load goes up by the smallest step next time and reps start near the bottom again.',
      superset: 'Same sets, no finishers.', check: 'Loads and reps checked.' },
    { n: 4, title: 'Optional extra set', rir: [2, 2], loads: 'earned', supersets: 'all', extraSet: true, review: 'mid', measure: ['waist'],
      strength: 'Keep going rep by rep, then load. No load increase if technique or reps drop.',
      superset: 'One optional extra set on ONE priority exercise (lateral raise or pulldown), only if recovery and the 60-minute cap allow.',
      check: 'Your coach reviews at the end of the week.' },
    { n: 5, title: 'One finisher', rir: [2, 2], rirIso: [1, 2], loads: 'earned', supersets: 'all', extraSet: true, partials: true,
      strength: 'Keep progressing. Compound loads stay put if fatigue is building. Isolation sets may finish with 1–2 reps left.',
      superset: 'One controlled partial-rep finisher on the final set of ONE isolation exercise only, stopping with 1–2 reps left.',
      check: 'Fatigue watched.' },
    { n: 6, title: 'Consolidate', rir: [2, 2], loads: 'earned', supersets: 'all', extraSet: true, review: 'end', measure: ['weight', 'waist'],
      strength: 'Match or slightly beat Week 5 with the same or better technique. No max testing.',
      superset: 'The optional set comes off if recovery is poor. Loads, reps, body weight trend and waist recorded.',
      check: 'Phase 1 review: your coach builds Phase 2 from it.' },
  ],
  days: [
    { n: 1, title: 'Full Body', kind: 'strength', minutes: [55, 60], cap: 60,
      warmup: '3–4 min easy bike or walk, then 1–2 lighter warm-up sets for the first press and the leg press (not counted as working sets).', cooldown: COOL,
      goal: 'A balanced whole-body session with extra attention to delts and upper-body proportions. Not a race.',
      notes: ['A, B and C are straight sets: rest fully between sets.', 'Supersets D and E: 10–15 s to change, then 60 s rest after the pair, 2 rounds.',
        'Time: warm-up 7 min · A–C 22–25 min · D/E 12–15 min · core 4–5 min · cool-down 5–7 min. Aim for 55–60 min.'],
      items: [
        { key: 'a1-incline', name: 'Incline dumbbell chest press', lib: 'incline-dumbbell-press', measure: 'reps', sets: 2, lo: 10, hi: 12, rest: [90, 90], kit: 'db', body: 'upper', role: 'compound',
          cue: 'Shoulder blades set, lower with control to a comfortable depth, press up over your shoulders.' },
        { key: 'a1-pulldown', name: 'Neutral-grip lat pulldown', lib: 'lat-pulldown', measure: 'reps', sets: 2, lo: 10, hi: 12, rest: [75, 90], kit: 'cable', body: 'upper', role: 'secondary', extraSet: true,
          cue: 'Chest up, pull your elbows down to your sides, control the way up.' },
        { key: 'a1-legpress', name: 'Leg press', lib: 'leg-press', measure: 'reps', sets: 2, lo: 10, hi: 12, rest: [90, 90], kit: 'plate', body: 'lower', role: 'compound',
          cue: 'Lower back supported, lower under control, don’t lock your knees hard.' },
        { key: 'a1-lateral', name: 'Machine lateral raise', lib: 'lateral-raise', measure: 'reps', sets: 2, lo: 12, hi: 15, pair: 'D', kit: 'machine', body: 'upper', role: 'isolation', extraSet: true, partials: true,
          cue: 'Lead with your elbows, raise to shoulder height, slow on the way down.' },
        { key: 'a1-revpec', name: 'Reverse pec deck', lib: 'reverse-pec-deck', measure: 'reps', sets: 2, lo: 12, hi: 15, pair: 'D', rest: [60, 60], kit: 'machine', body: 'upper', role: 'isolation', partials: true,
          cue: 'Arms long, open wide through your rear delts, no shrugging.' },
        { key: 'a1-curl', name: 'Cable biceps curl', lib: 'cable-curl', measure: 'reps', sets: 2, lo: 10, hi: 12, pair: 'E', kit: 'cable', body: 'upper', role: 'isolation',
          cue: 'Elbows still by your sides, full range, control the lowering.' },
        { key: 'a1-rope', name: 'Rope triceps pushdown', lib: 'triceps-pushdown', measure: 'reps', sets: 2, lo: 10, hi: 12, pair: 'E', rest: [60, 60], kit: 'cable', body: 'upper', role: 'isolation',
          cue: 'Elbows close, spread the rope at the bottom, control the return.' },
        { key: 'a1-deadbug', name: 'Dead bug', lib: 'dead-bug', measure: 'reps', sets: 2, lo: 10, hi: 10, each: 'side', rest: [30, 45], kit: 'bw', body: 'core', role: 'core',
          cue: 'Lower back stays down; move slowly, opposite arm and leg.' },
      ] },
    { n: 2, title: 'Cardio + Conditioning', kind: 'conditioning', minutes: [45, 60],
      goal: 'Aerobic base and basic work capacity, without turning it into another leg day.',
      warmup: 'The first 5 minutes are your warm-up.', cooldown: 'Finish with 5 minutes of easy breathing.',
      notes: ['Zone 2: you can speak in full sentences.', 'No sprint intervals in Week 1.', 'Step-ups and squats are movement practice, not a finisher. Sore legs: leave them out and cycle or walk easy.',
        'About 48–50 minutes. Don’t fill spare time with extra hard work.'],
      items: [
        { key: 'a2-warm', name: 'Easy walk or bike', lib: 'exercise-bike', measure: 'mins', sets: 1, lo: 5, hi: 5, body: 'full', role: 'cardio', intensity: 'Easy', cue: 'Easy and relaxed.' },
        { key: 'a2-zone2', name: 'Stationary bike · Zone 2', lib: 'exercise-bike', measure: 'mins', sets: 1, lo: 25, hi: 25, body: 'full', role: 'cardio', intensity: 'Conversational · RPE 3–4/10',
          cue: 'Conversational pace: you can speak in complete sentences. Effort 3–4 out of 10.' },
        { key: 'a2-step', name: 'Low step-ups', lib: 'step-up', measure: 'reps', sets: 2, lo: 10, hi: 10, each: 'leg', rest: [45, 60], kit: 'bw', body: 'lower', role: 'secondary', soreLegsOut: true,
          cue: 'Low step, controlled up and down. Practice, not a finisher.' },
        { key: 'a2-squat', name: 'Bodyweight squat', lib: 'bodyweight-squat', measure: 'reps', sets: 2, lo: 12, hi: 12, rest: [45, 60], kit: 'bw', body: 'lower', role: 'secondary', soreLegsOut: true,
          cue: 'A comfortable range, smooth reps.' },
        { key: 'a2-walk', name: 'Easy walk', lib: 'brisk-walk', measure: 'mins', sets: 1, lo: 5, hi: 5, body: 'full', role: 'cardio', intensity: 'Recovery pace', cue: 'Recovery pace.' },
        { key: 'a2-breathe', name: 'Cool-down breathing', measure: 'mins', sets: 1, lo: 5, hi: 5, body: 'full', role: 'mobility', intensity: 'Easy',
          cue: 'Slow breaths: in through the nose for 4, out for 6.' },
      ] },
    { n: 3, title: 'Upper Body', kind: 'strength', minutes: [55, 60], cap: 60,
      warmup: '5–7 min easy cardio and shoulder mobility, then 1–2 lighter sets of the first press (not counted).', cooldown: COOL,
      goal: 'Upper chest, lat width, upper-back thickness, side and rear delts, and balanced arms.',
      notes: ['A, B, C and E are straight sets. The main press, pulldown and row are never supersetted.', 'Superset D: cable lateral raise, then light partials. Leave the partials out if form breaks or your shoulder complains.',
        'Superset F: preacher curl, then rope pushdown, 10–15 s to change, 60 s rest, 2 rounds.', 'Over time? The D2 partials come out first.'],
      items: [
        { key: 'a3-press', name: 'Incline machine chest press', lib: 'chest-press-machine', measure: 'reps', sets: 3, lo: 8, hi: 12, rest: [90, 90], kit: 'machine', body: 'upper', role: 'compound',
          cue: 'Seat set so the handles meet your upper chest; press up and slightly in, control back.' },
        { key: 'a3-pulldown', name: 'Medium-grip lat pulldown', lib: 'lat-pulldown', measure: 'reps', sets: 3, lo: 8, hi: 12, rest: [90, 90], kit: 'cable', body: 'upper', role: 'compound', extraSet: true,
          cue: 'Hands just outside your shoulders, pull to your upper chest, elbows down and back.' },
        { key: 'a3-tbar', name: 'Chest-supported T-bar row', lib: 'chest-supported-row', measure: 'reps', sets: 2, lo: 10, hi: 12, rest: [75, 90], kit: 'plate', body: 'upper', role: 'secondary',
          cue: 'Chest stays on the pad, pull your elbows back, squeeze your shoulder blades.' },
        { key: 'a3-lateral', name: 'Cable lateral raise', lib: 'cable-lateral-raise', measure: 'reps', sets: 3, lo: 12, hi: 15, pair: 'D', kit: 'cable', body: 'upper', role: 'isolation', extraSet: true, partials: true,
          cue: 'Raise out to the side to shoulder height, slow on the way down.' },
        { key: 'a3-partials', name: 'Dumbbell side lateral partials', lib: 'lateral-raise', measure: 'reps', sets: 2, lo: 12, hi: 15, pair: 'D', rest: [60, 60], kit: 'db', body: 'upper', role: 'isolation', dropFirst: true,
          cue: 'Light dumbbells, short controlled reps in the top half.', note: 'Light and controlled, after the full-range work. Leave them out if form breaks or your shoulder complains.' },
        { key: 'a3-revpec', name: 'Reverse pec deck', lib: 'reverse-pec-deck', measure: 'reps', sets: 2, lo: 12, hi: 15, rest: [60, 60], kit: 'machine', body: 'upper', role: 'isolation', partials: true,
          cue: 'Arms long, open wide through your rear delts, no shrugging.' },
        { key: 'a3-preacher', name: 'EZ-bar preacher curl', lib: 'preacher-curl', measure: 'reps', sets: 2, lo: 10, hi: 12, pair: 'F', kit: 'ez', body: 'upper', role: 'isolation',
          cue: 'Upper arms flat on the pad, full stretch at the bottom without bouncing.' },
        { key: 'a3-rope', name: 'Rope triceps pushdown', lib: 'triceps-pushdown', measure: 'reps', sets: 2, lo: 10, hi: 12, pair: 'F', rest: [60, 60], kit: 'cable', body: 'upper', role: 'isolation',
          cue: 'Elbows close, spread the rope at the bottom, control the return.' },
      ] },
    { n: 4, title: 'Mobility + Core', kind: 'mobility', minutes: [45, 60],
      warmup: '5 min easy warm-up.', cooldown: '5 min breathing and cool-down.',
      goal: 'Usable joint range, trunk control and abdominal strength. Not a high-fatigue workout.',
      notes: ['15–20 min mobility, then 18–22 min core. No extra ab circuits.'],
      items: [
        { key: 'a4-9090', name: '90/90 hip rotation', lib: 'hip-90-90', measure: 'reps', sets: 2, lo: 10, hi: 10, rest: [20, 30], kit: 'bw', body: 'lower', role: 'mobility', cue: 'Move slowly. Don’t force the end range.' },
        { key: 'a4-ankle', name: 'Ankle dorsiflexion mobilisation', lib: 'ankle-rock', measure: 'reps', sets: 2, lo: 12, hi: 12, rest: [20, 30], kit: 'bw', body: 'lower', role: 'mobility', cue: 'Keep your heel down where you can.' },
        { key: 'a4-thoracic', name: 'Thoracic rotation', lib: 'thoracic-rotation', measure: 'reps', sets: 2, lo: 10, hi: 10, rest: [20, 30], kit: 'bw', body: 'upper', role: 'mobility', cue: 'Turn your upper back without forcing your lower back.' },
        { key: 'a4-hipflex', name: 'Hip flexor stretch', lib: 'hip-flexor-stretch', measure: 'secs', sets: 2, lo: 30, hi: 30, rest: [15, 20], kit: 'bw', body: 'lower', role: 'mobility', cue: 'A gentle stretch. Don’t arch your lower back.' },
        { key: 'a4-hamstring', name: 'Hamstring stretch', lib: 'hamstring-stretch', measure: 'secs', sets: 2, lo: 30, hi: 30, rest: [15, 20], kit: 'bw', body: 'lower', role: 'mobility', cue: 'Mild tension only, no bouncing.' },
        { key: 'a4-cablecrunch', name: 'Cable crunch', lib: 'cable-crunch', measure: 'reps', sets: 3, lo: 12, hi: 15, rest: [45, 60], kit: 'cable', body: 'core', role: 'core', cue: 'Curl your ribs down towards your hips; the hips stay still.' },
        { key: 'a4-revcrunch', name: 'Reverse crunch', lib: 'reverse-crunch', measure: 'reps', sets: 2, lo: 12, hi: 15, rest: [45, 45], kit: 'bw', body: 'core', role: 'core', cue: 'Curl your pelvis up, lower slowly, no swinging.' },
        { key: 'a4-pallof', name: 'Pallof press', lib: 'pallof-press', measure: 'reps', sets: 2, lo: 12, hi: 12, each: 'side', rest: [30, 45], kit: 'cable', body: 'core', role: 'core', cue: 'Press straight out and don’t let the cable turn you.' },
        { key: 'a4-deadbug', name: 'Dead bug', lib: 'dead-bug', measure: 'reps', sets: 2, lo: 10, hi: 10, each: 'side', rest: [30, 45], kit: 'bw', body: 'core', role: 'core', cue: 'Lower back stays down; move slowly.' },
        { key: 'a4-sideplank', name: 'Side plank', lib: 'side-plank', measure: 'secs', sets: 2, lo: 30, hi: 30, each: 'side', rest: [30, 45], kit: 'bw', body: 'core', role: 'core', cue: 'A straight line from head to feet, hips up.' },
      ] },
    { n: 5, title: 'Lower Body', kind: 'strength', minutes: [55, 60], cap: 60,
      warmup: '8 min easy cardio and leg mobility, then 1–2 lighter sets of the hack squat (not counted).', cooldown: COOL,
      goal: 'Balanced quads, hamstrings, glutes and calves with one main squat and one hip hinge.',
      notes: ['No supersets: hack squats and RDLs stay straight sets with full recovery.', 'Time: warm-up 8 min · hack squat 12–14 · RDL 10–12 · curl and extension 8–10 · split squat 7–8 · calves 4–5 · cool-down 3–5.'],
      items: [
        { key: 'a5-hack', name: 'Hack squat', lib: 'hack-squat', measure: 'reps', sets: 3, lo: 8, hi: 12, rest: [120, 120], kit: 'plate', body: 'lower', role: 'compound', cue: 'Back flat on the pad, feet steady, lower under control to a pain-free depth.' },
        { key: 'a5-rdl', name: 'Romanian deadlift', lib: 'romanian-deadlift', measure: 'reps', sets: 3, lo: 8, hi: 10, rest: [120, 120], kit: 'bb', body: 'lower', role: 'compound', cue: 'Soft knees, push your hips back, bar close, flat back.' },
        { key: 'a5-legcurl', name: 'Seated leg curl', lib: 'seated-leg-curl', measure: 'reps', sets: 2, lo: 10, hi: 12, rest: [75, 75], kit: 'machine', body: 'lower', role: 'isolation', cue: 'Control both ways; hips stay on the seat.' },
        { key: 'a5-legext', name: 'Leg extension', lib: 'leg-extension', measure: 'reps', sets: 2, lo: 12, hi: 15, rest: [60, 60], kit: 'machine', body: 'lower', role: 'isolation', cue: 'Squeeze at the top for a moment, lower slowly.' },
        { key: 'a5-bss', name: 'Bulgarian split squat', lib: 'bulgarian-split-squat', measure: 'reps', sets: 2, lo: 10, hi: 10, each: 'leg', rest: [90, 90], kit: 'db', body: 'lower', role: 'secondary', cue: 'Most of your weight on the front leg, straight down and up.' },
        { key: 'a5-calf', name: 'Seated calf raise', lib: 'seated-calf-raise', measure: 'reps', sets: 3, lo: 12, hi: 20, rest: [60, 60], kit: 'plate', body: 'lower', role: 'isolation', cue: 'Full stretch at the bottom, pause at the top.' },
      ] },
    { n: 6, title: 'Gym HIIT (optional)', kind: 'hiit', minutes: [20, 25], hiit: AES_HIIT, gate: 'cardio', optional: true,
      goal: 'Optional intervals, only when you’re recovered from Friday.',
      notes: ['Legs still sore or tired after Friday: easy walking or rest instead.', 'Waits for your coach to confirm your cardio clearance.'],
      items: [] },
    { n: 7, title: 'Complete rest', kind: 'rest', minutes: [0, 0], items: [],
      goal: 'Full rest. Sleep, water and good meals.', notes: ['Normal daily movement only.'] },
  ],
  rules: [
    { title: 'RIR', body: 'Reps in reserve: 3 RIR means about three technically sound reps were still possible. Use RIR rather than training to failure.' },
    { title: 'Double progression', body: 'Keep the rep range. First more reps at the same load. Load goes up only after every work set reaches the top of the range at the target RIR with clean technique.' },
    { title: 'Load steps', body: 'The smallest available increment, about 2–5% upper body and 2.5–5% lower body. If the next increment is too large, keep the load and build reps.' },
    { title: 'Sets', body: 'No automatic set additions. Only the optional Week 4 set, if recovery and the 60-minute cap allow.' },
    { title: 'Failure', body: 'No forced reps, assisted reps, drop sets, rest-pause or all-out AMRAPs. Week 5 partials are optional and on one isolation exercise only.' },
    { title: 'Rest', body: 'Main compounds 90–120 s, secondary 75–90 s, isolation 45–75 s, superset changeover 10–15 s then 60 s after the pair.' },
    { title: 'Earned, not forced', body: 'If sleep, soreness, pain or performance gets worse, hold load and volume or remove optional work.' },
    { title: 'Tracking', body: 'Load, reps, RIR and technique for every working set; session time, energy, soreness, pain; sleep and readiness; weekly average body weight; waist every 2–4 weeks. Reviews at the end of Weeks 2 and 4.' },
  ],
  forClient: [
    'Reps in reserve (RIR): how many more clean reps you could have done. Week 1 stops with 3 left; from Week 3 it’s 2 left.',
    'Log weight, reps and reps-left on every set. More reps come first, then more weight, never both at once.',
    'Each session fits in 60 minutes. Saturday intervals only when you’re recovered and your coach has cleared you.',
  ],
  safety: [
    'Use pain-free ranges and the grips your coach approved.',
    'Stop for pain, dizziness, unusual breathlessness, chest discomfort or faintness. Never train through symptoms.',
    'Chest pain, severe breathlessness, fainting, confusion or blue lips: call 112. A resting oxygen (SpO₂) reading of 92% or lower again: get urgent medical help; 93–94% that stays: see a clinician soon.',
  ],
  review: ['Loads and reps on the key exercises.', 'Consistent technique with no symptoms.', 'Recovery and attendance.', 'Waist and body-weight trends.', 'Whether this volume is sustainable.'],
  next: 'Phase 2 is built from the Week 6 review, not simply by adding more work. No specific gain is promised in six weeks.',
}

export const COACH_PROGRAMS: CoachProgram[] = [FEMALE_FAT_LOSS, AESTHETIC_PHASE1]
export const programByCode = (code: string | null | undefined) => COACH_PROGRAMS.find((p) => p.code === code) ?? null
export type ProgramCode = CoachProgram['code']
