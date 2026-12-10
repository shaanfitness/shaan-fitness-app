import data from './exercises.json'

// The app's exercise library (written by scripts/make-exercises.py; figures drawn by src/lib/moves).

export type ExType = 'strength' | 'bodyweight' | 'cardio' | 'hiit' | 'plyometric' | 'core' | 'mobility' | 'stretch' | 'yoga' | 'olympic' | 'kettlebell' | 'machine'
export type Equip = 'dumbbell' | 'barbell' | 'kettlebell' | 'band' | 'pullup_bar' | 'bench' | 'box' | 'cable' | 'machine' | 'medicine_ball' | 'foam_roller'
  | 'ez_bar' | 'jump_rope' | 'treadmill' | 'bike' | 'rower' | 'stepper' | 'dip_bars' | 'battle_ropes' | 'sled' | 'ab_wheel'
  | 'run' | 'skierg' | 'air_bike' | 'sandbag' | 'rings'
export interface LibExercise {
  id: string; name: string; type: ExType; part: string; primary: string[]; secondary: string[]; equip: Equip[]
  level: 'beginner' | 'intermediate' | 'advanced'; anim: { m: string; o: Record<string, string | number | boolean> }
  steps: string[]; cues: string[]; mistakes: string[]; dose: { secs?: number; reps?: number }; alias: string[]
}
export const EXERCISES = data as LibExercise[]
