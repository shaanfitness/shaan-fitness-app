import type { LibExercise } from '../data/exercises'
import type { Food } from '../db/training'

// The coach studio's rules (part 48): what a client's injuries and health conditions rule out or change in a workout,
// what their blood report says, and what that means for their diet. Plain rules a coach can read and override; they
// guide, they don't diagnose.

export type Severity = 'mild' | 'moderate' | 'severe'
export interface Injury { area: string; side?: string; severity: Severity; since?: string; notes?: string
  /** Set for a limit from their doctor, physiotherapist or dietitian (part 96): these moves stay out until it's lifted. */ limit?: { avoid: Avoid[]; by: string } }
export interface Lab { value: number | null; on?: string }
export interface Brief {
  assessment: Record<string, string | number | null>
  injuries: Injury[]
  conditions: string[]
  labs: Record<string, Lab>
  habits: Record<string, string | number | null>
  notes: string | null
  updated_at?: string
  /** From the client's own health check (part 51). */
  medicines?: string[]; allergies?: string[]; dislikes?: string[]; likes?: string[]; food_notes?: string | null
  answers?: Record<string, boolean | string>; risk?: 'low' | 'moderate' | 'high' | null; checked_at?: string | null
}
export const EMPTY_BRIEF: Brief = { assessment: {}, injuries: [], conditions: [], labs: {}, habits: {}, notes: null }

export const AREAS: { id: string; label: string }[] = [
  { id: 'knee', label: 'Knee' }, { id: 'lower_back', label: 'Lower back' }, { id: 'shoulder', label: 'Shoulder' }, { id: 'neck', label: 'Neck' },
  { id: 'wrist', label: 'Wrist or elbow' }, { id: 'ankle', label: 'Ankle or foot' }, { id: 'hip', label: 'Hip' }, { id: 'upper_back', label: 'Upper back' },
]
export type ConditionGroup = 'heart' | 'metabolic' | 'hormones' | 'spine' | 'joints' | 'other'
export const CONDITION_GROUPS: ConditionGroup[] = ['heart', 'metabolic', 'hormones', 'spine', 'joints', 'other']
export const CONDITIONS: { id: string; label: string; group: ConditionGroup }[] = [
  { id: 'hypertension', label: 'High blood pressure', group: 'heart' }, { id: 'heart', label: 'Heart condition', group: 'heart' },
  { id: 'diabetes', label: 'Diabetes', group: 'metabolic' }, { id: 'prediabetes', label: 'Prediabetes', group: 'metabolic' },
  { id: 'high_cholesterol', label: 'High cholesterol', group: 'metabolic' }, { id: 'fatty_liver', label: 'Fatty liver', group: 'metabolic' },
  { id: 'gout', label: 'Gout or high uric acid', group: 'metabolic' }, { id: 'kidney', label: 'Kidney condition', group: 'metabolic' },
  { id: 'hypothyroid', label: 'Hypothyroid', group: 'hormones' }, { id: 'hyperthyroid', label: 'Hyperthyroid', group: 'hormones' },
  { id: 'pcos', label: 'PCOS', group: 'hormones' }, { id: 'pregnancy', label: 'Pregnant', group: 'hormones' }, { id: 'postpartum', label: 'Postpartum', group: 'hormones' },
  { id: 'cervical_spondylosis', label: 'Cervical spondylosis (neck)', group: 'spine' }, { id: 'lumbar_spondylosis', label: 'Lumbar spondylosis (lower back)', group: 'spine' },
  { id: 'disc_herniation', label: 'Slipped or bulging disc', group: 'spine' }, { id: 'sciatica', label: 'Sciatica', group: 'spine' },
  { id: 'ankylosing_spondylitis', label: 'Ankylosing spondylitis', group: 'spine' }, { id: 'scoliosis', label: 'Scoliosis', group: 'spine' },
  { id: 'osteoarthritis_knee', label: 'Knee osteoarthritis', group: 'joints' }, { id: 'osteoarthritis_hip', label: 'Hip osteoarthritis', group: 'joints' },
  { id: 'rheumatoid_arthritis', label: 'Rheumatoid arthritis', group: 'joints' }, { id: 'arthritis', label: 'Arthritis (other)', group: 'joints' },
  { id: 'osteoporosis', label: 'Osteoporosis', group: 'joints' }, { id: 'frozen_shoulder', label: 'Frozen shoulder', group: 'joints' },
  { id: 'asthma', label: 'Asthma', group: 'other' }, { id: 'hernia', label: 'Hernia', group: 'other' }, { id: 'vertigo', label: 'Vertigo or balance problems', group: 'other' },
  { id: 'recent_surgery', label: 'Surgery in the last 6 months', group: 'other' }, { id: 'anaemia', label: 'Anaemia', group: 'other' },
  { id: 'kidney_stones', label: 'Kidney stones', group: 'other' }, { id: 'lactose', label: 'Lactose intolerant', group: 'other' },
  { id: 'celiac', label: 'Gluten intolerant (celiac)', group: 'other' }, { id: 'acidity', label: 'Acidity or IBS', group: 'other' },
]
export const conditionLabel = (id: string) => CONDITIONS.find((c) => c.id === id)?.label ?? id

// Blood report ------------------------------------------------------------------------------------------------------------
export interface Marker { id: string; label: string; unit: string; low?: number; high?: number; lowF?: number; highF?: number; lowText?: string; highText?: string }
export const MARKERS: Marker[] = [
  { id: 'hb', label: 'Haemoglobin', unit: 'g/dL', low: 13, lowF: 12, lowText: 'Low (anaemia)' },
  { id: 'ferritin', label: 'Ferritin', unit: 'ng/mL', low: 30, lowText: 'Low iron stores' },
  { id: 'vit_d', label: 'Vitamin D', unit: 'ng/mL', low: 30, lowText: 'Low' },
  { id: 'b12', label: 'Vitamin B12', unit: 'pg/mL', low: 200, lowText: 'Low' },
  { id: 'calcium', label: 'Calcium', unit: 'mg/dL', low: 8.5, high: 10.5 },
  { id: 'hba1c', label: 'HbA1c', unit: '%', high: 5.7, highText: 'Raised (5.7–6.4 prediabetes, 6.5+ diabetes range)' },
  { id: 'fbs', label: 'Fasting sugar', unit: 'mg/dL', high: 100, highText: 'Raised' },
  { id: 'tsh', label: 'TSH', unit: 'mIU/L', low: 0.4, high: 4.5 },
  { id: 'chol', label: 'Total cholesterol', unit: 'mg/dL', high: 200 },
  { id: 'ldl', label: 'LDL', unit: 'mg/dL', high: 130 },
  { id: 'hdl', label: 'HDL', unit: 'mg/dL', low: 40, lowF: 50 },
  { id: 'tg', label: 'Triglycerides', unit: 'mg/dL', high: 150 },
  { id: 'creatinine', label: 'Creatinine', unit: 'mg/dL', high: 1.3, highF: 1.1 },
  { id: 'uric', label: 'Uric acid', unit: 'mg/dL', high: 7, highF: 6 },
]
export interface Flag { id: string; label: string; value: number; unit: string; state: 'low' | 'high'; text: string }
export function labFlags(labs: Record<string, Lab>, sex: 'male' | 'female' | 'other' = 'male'): Flag[] {
  const out: Flag[] = []
  for (const m of MARKERS) {
    const v = labs[m.id]?.value
    if (v == null || Number.isNaN(Number(v))) continue
    const low = sex === 'female' ? (m.lowF ?? m.low) : m.low
    const high = sex === 'female' ? (m.highF ?? m.high) : m.high
    if (low != null && v < low) out.push({ id: m.id, label: m.label, value: v, unit: m.unit, state: 'low', text: m.lowText ?? 'Low' })
    else if (high != null && v >= high) out.push({ id: m.id, label: m.label, value: v, unit: m.unit, state: 'high', text: m.highText ?? 'High' })
  }
  return out
}
/** Conditions read from the blood report, added to what the coach ticked. */
export function allConditions(b: Brief, sex: 'male' | 'female' | 'other' = 'male') {
  const set = new Set(b.conditions)
  const f = new Map(labFlags(b.labs, sex).map((x) => [x.id, x]))
  const hba1c = b.labs.hba1c?.value
  if (hba1c != null && hba1c >= 6.5) set.add('diabetes'); else if (f.has('hba1c') || f.has('fbs')) set.add('prediabetes')
  if (f.has('ldl') || f.has('chol') || f.has('tg')) set.add('high_cholesterol')
  if (f.has('uric')) set.add('gout')
  if (f.has('creatinine')) set.add('kidney')
  if (f.get('tsh')?.state === 'high') set.add('hypothyroid')
  if (f.get('tsh')?.state === 'low') set.add('hyperthyroid')
  if (f.has('hb')) set.add('anaemia')
  // A "yes" in the client's medical questions counts too.
  const a = b.answers ?? {}
  if (a.heart === true) set.add('heart')
  if (a.high_bp === true) set.add('hypertension')
  if (a.diabetes === true) set.add('diabetes')
  if (a.asthma === true) set.add('asthma')
  if (a.pregnant === true) set.add('pregnancy')
  if (a.surgery === true) set.add('recent_surgery')
  return set
}

// Workouts ------------------------------------------------------------------------------------------------------------------
const NAME = (e: LibExercise) => `${e.name} ${e.alias.join(' ')}`.toLowerCase()
const JUMPY = (e: LibExercise) => e.type === 'plyometric' || /jump|burpee|skater|bound|hop|skip|sprint|box/.test(NAME(e))
const CRUNCH = (e: LibExercise) => /crunch|sit.?up|v.?up|leg raise|toe touch|bicycle/.test(NAME(e))
const OVERHEAD = (e: LibExercise) => e.anim.m === 'press' || /overhead|military|push press|snatch|jerk|thruster/.test(NAME(e))
const TWIST = (e: LibExercise) => /russian twist|wood ?chop|oblique twist|windmill|landmine twist|bicycle/.test(NAME(e))
const HEADDOWN = (e: LibExercise) => /burpee|get.?up|roll|handstand|headstand|devil press|decline|inversion|sprawl/.test(NAME(e))
const BARBELL = (e: LibExercise) => e.equip.includes('barbell')
/** Heavy load straight down the spine: barbell squats and overhead presses, loaded hinges, Olympic lifts. */
const AXIAL = (e: LibExercise) => e.anim.m === 'olympic' || (BARBELL(e) && (['squat', 'hinge', 'press'].includes(e.anim.m) || OVERHEAD(e))) || /good morning|trap bar|yoke/.test(NAME(e))
const HANGING_CORE = (e: LibExercise) => /leg raise|toes.?to.?bar|knees.?to.?(elbow|chest)|v.?up|hanging|dragon flag/.test(NAME(e))
const sev = (s: Severity) => (s === 'mild' ? 1 : s === 'moderate' ? 2 : 3)

/** What care staff can rule out (care_limits.avoid): the words they pick, and the exercises each one means. */
export const AVOID = {
  overhead: ['Lifting overhead', (e: LibExercise) => OVERHEAD(e) || e.anim.m === 'olympic' || /handstand/.test(NAME(e))],
  jumping: ['Jumping', JUMPY],
  running: ['Running', (e: LibExercise) => /run|jog|sprint|treadmill|high knees/.test(NAME(e))],
  deep_knee: ['Deep knee bends', (e: LibExercise) => ['squat', 'sumoSquat', 'olympic'].includes(e.anim.m) || /squat|leg press|pistol|sissy|wall ball|thruster/.test(NAME(e))],
  lunges: ['Lunges and step-ups', (e: LibExercise) => ['lunge', 'stepUp'].includes(e.anim.m) || /lunge|step.?up|split squat/.test(NAME(e))],
  spine_load: ['Weight on the spine', AXIAL],
  bending: ['Bending under load', (e: LibExercise) => e.anim.m === 'hinge' || e.anim.m === 'olympic' || /deadlift|good morning|bent.?over|barbell row|jefferson/.test(NAME(e))],
  twisting: ['Twisting', TWIST],
  crunches: ['Crunches and sit-ups', CRUNCH],
  hanging: ['Hanging and pull-ups', (e: LibExercise) => e.anim.m === 'pullUp' || HANGING_CORE(e) || /pull.?up|chin.?up|hang/.test(NAME(e))],
  floor_push: ['Push-ups and dips', (e: LibExercise) => ['pushup', 'dip'].includes(e.anim.m) || /push.?up|dip|burpee/.test(NAME(e))],
  grip: ['Heavy gripping', (e: LibExercise) => e.anim.m === 'hinge' || e.anim.m === 'pullUp' || e.anim.m === 'olympic' || /farmer|carry|deadlift|hang|wrist/.test(NAME(e))],
  heavy: ['Barbells', (e: LibExercise) => BARBELL(e) || e.anim.m === 'olympic'],
  hiit: ['Hard intervals', (e: LibExercise) => e.type === 'hiit' || e.type === 'plyometric' || /burpee|sprint|tabata/.test(NAME(e))],
} satisfies Record<string, [string, (e: LibExercise) => boolean]>
export type Avoid = keyof typeof AVOID

/** Why an exercise is left out for this client, or null when it's fine. */
export function unsafe(e: LibExercise, injuries: Injury[], conditions: Set<string>): string | null {
  const m = e.anim.m
  for (const i of injuries) {
    if (i.limit) {
      const hit = i.limit.avoid.find((a) => AVOID[a]?.[1](e))
      if (hit) return `${AVOID[hit][0].toLowerCase()} (${i.limit.by}’s limit)`
      continue
    }
    const s = sev(i.severity)
    const area = AREAS.find((a) => a.id === i.area)?.label.toLowerCase() ?? i.area
    const why = `${i.side ? `${i.side} ` : ''}${area} (${i.severity})`
    switch (i.area) {
      case 'knee':
        if (JUMPY(e) || m === 'olympic') return why
        if (s >= 2 && (['squat', 'sumoSquat', 'lunge', 'stepUp'].includes(m) || /wall ball|thruster|pistol|sissy|step.?up|lunge|squat jump|hack squat/.test(NAME(e)))) return why
        if (s >= 3 && (e.part === 'Quadriceps' || m === 'machine' && e.part === 'Quadriceps')) return why
        break
      case 'lower_back':
        if (m === 'hinge' || m === 'olympic' || /good morning|deadlift|bent.?over|barbell row/.test(NAME(e))) return why
        if (s >= 2 && (CRUNCH(e) || (m === 'squat' && e.equip.includes('barbell')) || /hack squat/.test(NAME(e)) || (OVERHEAD(e) && e.equip.includes('barbell')))) return why
        if (s >= 3 && (JUMPY(e) || m === 'row' || m === 'lunge')) return why
        break
      case 'shoulder':
        if (OVERHEAD(e) || m === 'dip' || m === 'olympic' || /upright row/.test(NAME(e))) return why
        if (s >= 2 && (['pullUp', 'fly', 'raise'].includes(m) || (m === 'benchPress' && e.equip.includes('barbell')))) return why
        if (s >= 3 && (m === 'pushup' || m === 'benchPress' || e.part === 'Shoulder' || e.part === 'Chest')) return why
        break
      case 'neck':
        if (m === 'olympic' || /shrug|neck/.test(NAME(e)) || CRUNCH(e)) return why
        if (s >= 2 && (OVERHEAD(e) || (m === 'squat' && e.equip.includes('barbell')))) return why
        break
      case 'wrist':
        if (m === 'pushup' || m === 'dip' || m === 'olympic') return why
        if (s >= 2 && (['curl', 'triceps', 'benchPress', 'press'].includes(m) || m === 'plank')) return why
        break
      case 'ankle':
        if (JUMPY(e) || (e.type === 'cardio' && /run|jog|sprint|skip|stair/.test(NAME(e)))) return why
        if (s >= 2 && ['lunge', 'stepUp', 'calfRaise'].includes(m)) return why
        break
      case 'hip':
        if (JUMPY(e) || m === 'olympic' || m === 'sumoSquat') return why
        if (s >= 2 && (m === 'lunge' || m === 'stepUp')) return why
        if (s >= 3 && (m === 'hinge' || m === 'squat')) return why
        break
      case 'upper_back':
        if (m === 'olympic' || (s >= 2 && (AXIAL(e) || /shrug|bent.?over|barbell row/.test(NAME(e))))) return why
        if (s >= 3 && (m === 'row' || m === 'pullUp' || OVERHEAD(e))) return why
        break
    }
  }
  // Spine
  if (conditions.has('disc_herniation') || conditions.has('sciatica')) {
    const why = conditions.has('disc_herniation') ? 'slipped disc' : 'sciatica'
    if (AXIAL(e) || (m === 'hinge' && e.equip.length > 0) || CRUNCH(e) || TWIST(e) || JUMPY(e) || HANGING_CORE(e) || /leg press|hack squat|deadlift|bent.?over|jefferson|toe touch|sit.?up/.test(NAME(e))) return why
  }
  if (conditions.has('lumbar_spondylosis') && (AXIAL(e) || CRUNCH(e) || /bent.?over|barbell row|good morning|hack squat/.test(NAME(e)))) return 'lumbar spondylosis'
  if (conditions.has('cervical_spondylosis') && (m === 'olympic' || CRUNCH(e) || /shrug|neck|handstand|headstand|behind the neck/.test(NAME(e)) || (BARBELL(e) && (m === 'squat' || OVERHEAD(e))))) return 'cervical spondylosis'
  if (conditions.has('ankylosing_spondylitis') && (JUMPY(e) || AXIAL(e))) return 'ankylosing spondylitis'
  if (conditions.has('scoliosis') && AXIAL(e)) return 'scoliosis'
  // Joints
  if (conditions.has('osteoarthritis_knee') && (JUMPY(e) || m === 'olympic' || /pistol|sissy|duck walk|jumping lunge|deep squat|sprint/.test(NAME(e)))) return 'knee osteoarthritis'
  if (conditions.has('osteoarthritis_hip') && (JUMPY(e) || m === 'olympic' || m === 'sumoSquat' || /pistol|cossack|deep squat|sprint/.test(NAME(e)))) return 'hip osteoarthritis'
  if (conditions.has('rheumatoid_arthritis') && (JUMPY(e) || m === 'olympic' || /kipping|muscle.?up/.test(NAME(e)))) return 'rheumatoid arthritis'
  if (conditions.has('frozen_shoulder') && (OVERHEAD(e) || m === 'dip' || m === 'pullUp' || m === 'olympic' || /upright row|muscle.?up|handstand|behind the neck/.test(NAME(e)))) return 'frozen shoulder'
  // Other
  if (conditions.has('hernia') && (m === 'olympic' || AXIAL(e) || CRUNCH(e) || HANGING_CORE(e) || (m === 'hinge' && BARBELL(e)))) return 'hernia'
  if (conditions.has('vertigo') && (JUMPY(e) || HEADDOWN(e) || m === 'olympic')) return 'vertigo'
  if (conditions.has('recent_surgery') && (JUMPY(e) || e.type === 'hiit' || m === 'olympic' || CRUNCH(e) || BARBELL(e) || /sled/.test(NAME(e)))) return 'recent surgery'
  if ((conditions.has('heart') || conditions.has('pregnancy')) && (JUMPY(e) || e.type === 'hiit' || m === 'olympic')) return conditions.has('heart') ? 'heart condition' : 'pregnancy'
  if (conditions.has('hypertension') && m === 'olympic') return 'high blood pressure'
  if ((conditions.has('pregnancy') || conditions.has('postpartum')) && CRUNCH(e)) return conditions.has('pregnancy') ? 'pregnancy' : 'postpartum'
  if (conditions.has('osteoporosis') && (JUMPY(e) || CRUNCH(e) || TWIST(e) || m === 'olympic' || /toe touch|jefferson|good morning/.test(NAME(e)))) return 'osteoporosis'
  if (conditions.has('arthritis') && JUMPY(e)) return 'arthritis'
  return null
}

const STRETCHY = (e: LibExercise) => e.type === 'stretch' || e.type === 'mobility' || e.type === 'yoga'
/** The closest safe move for one the client's brief rules out (part 82): the same muscle, the same kind of movement where
 *  there is one, kit the client has, nothing advanced for a beginner. Null when nothing fits: then it's left out. */
export function safeAlternative(e: LibExercise, lib: LibExercise[], injuries: Injury[], conditions: Set<string>,
  o: { avoid?: Set<string>; tags?: Set<string> | null; beginner?: boolean; prefer?: string[] } = {}): LibExercise | null {
  const ok = (x: LibExercise | undefined): x is LibExercise => !!x && x.id !== e.id && !o.avoid?.has(x.id) && !unsafe(x, injuries, conditions)
    && (!o.tags || x.equip.every((q) => o.tags!.has(q))) && (!o.beginner || (x.level !== 'advanced' && x.anim.m !== 'olympic'))
  // The coach's own variations for the move come first.
  for (const id of o.prefer ?? []) { const x = lib.find((y) => y.id === id); if (ok(x)) return x }
  let best: LibExercise | null = null, score = -1
  for (const x of lib) {
    if (x.part !== e.part || STRETCHY(x) !== STRETCHY(e) || !ok(x)) continue
    const s = (x.anim.m === e.anim.m ? 4 : 0) + (x.type === e.type ? 2 : 0) + (x.equip.some((q) => e.equip.includes(q)) ? 1 : 0) + (x.level === e.level ? 1 : 0)
    if (s > score) { score = s; best = x }
  }
  return best
}

/** How the sets change for these conditions, and what the coach should keep in mind. */
export function workoutCare(conditions: Set<string>, injuries: Injury[]): { minReps: number | null; minRest: number | null; maxRpe: number | null; notes: string[] } {
  let minReps: number | null = null; let minRest: number | null = null; let maxRpe: number | null = null
  const notes: string[] = []
  if (conditions.has('hypertension')) { minReps = 10; minRest = 60; maxRpe = 7; notes.push('High blood pressure: no breath-holding (breathe out on the effort), 10–15 reps, effort 7 of 10 at most, no heavy single lifts.') }
  if (conditions.has('heart')) { minReps = 12; minRest = 90; maxRpe = 6; notes.push('Heart condition: only with the doctor’s clearance; easy to moderate effort (6 of 10), long warm-up and cool-down, stop at chest pain, dizziness or unusual breathlessness.') }
  if (conditions.has('diabetes') || conditions.has('prediabetes')) notes.push('Diabetes: check sugar before training if on medicine or insulin, keep a quick snack nearby, and don’t train fasted on insulin.')
  if (conditions.has('pregnancy')) { maxRpe = Math.min(maxRpe ?? 10, 6); notes.push('Pregnancy: doctor’s okay first; nothing lying flat on the back after the first trimester, no jumping or crunches, talk-test effort.') }
  if (conditions.has('postpartum')) notes.push('Postpartum: start with breathing and pelvic floor work; check for a gap in the stomach muscles before core work.')
  if (conditions.has('asthma')) notes.push('Asthma: keep the inhaler nearby, warm up longer, ease off in cold or dusty air.')
  if (conditions.has('osteoporosis')) notes.push('Osteoporosis: steady loaded strength work helps; avoid jumping, twisting under load and rounding the back.')
  if (conditions.has('hypothyroid')) notes.push('Hypothyroid: energy can dip; build volume slowly.')
  if (conditions.has('disc_herniation') || conditions.has('sciatica')) { maxRpe = Math.min(maxRpe ?? 10, 7); notes.push('Disc or sciatica: neutral spine always; core by bird dog, side plank and curl-up; walking helps; no loaded bending or twisting; stop at pain, tingling or numbness down the leg.') }
  if (conditions.has('lumbar_spondylosis')) notes.push('Lumbar spondylosis: brace and keep the back neutral; light hip hinges only; glute and core strength first.')
  if (conditions.has('cervical_spondylosis')) notes.push('Cervical spondylosis: neutral neck, no bar resting on the neck (goblet or front-loaded squats instead); chin tucks and upper-back work.')
  if (conditions.has('ankylosing_spondylitis')) notes.push('Ankylosing spondylitis: daily back-extension and mobility work, posture and breathing drills; low-impact cardio; no heavy load on the spine.')
  if (conditions.has('scoliosis')) notes.push('Scoliosis: one-arm and one-leg work for balance between sides; no heavy bar on the back or overhead.')
  if (conditions.has('osteoarthritis_knee')) notes.push('Knee osteoarthritis: strong thighs and hips protect the knee; partial range that is pain-free; cycling, walking or swimming over running and jumping.')
  if (conditions.has('osteoarthritis_hip')) notes.push('Hip osteoarthritis: hip strength in a pain-free range; no deep or wide squats; low-impact cardio.')
  if (conditions.has('rheumatoid_arthritis')) notes.push('Rheumatoid arthritis: on flare days only gentle mobility; never train a hot or swollen joint; light loads, more reps.')
  if (conditions.has('frozen_shoulder')) notes.push('Frozen shoulder: pain-free range only; pendulums, wall walks and band rotations; nothing overhead.')
  if (conditions.has('hernia')) { maxRpe = Math.min(maxRpe ?? 10, 6); notes.push('Hernia: doctor’s OK first; breathe out on every effort, no breath-holding or heavy straining; no crunches or hanging leg raises.') }
  if (conditions.has('vertigo')) notes.push('Vertigo: no quick head turns or getting up fast from lying down; stand near support; seated and steady moves.')
  if (conditions.has('recent_surgery')) { maxRpe = Math.min(maxRpe ?? 10, 5); minRest = Math.max(minRest ?? 0, 90); notes.push('Recent surgery: only with the surgeon’s clearance; light work, nothing near the operated area.') }
  for (const i of injuries) if (i.severity !== 'mild') notes.push(`${AREAS.find((a) => a.id === i.area)?.label ?? i.area}${i.side ? ` (${i.side})` : ''}: pain-free range only; stop at sharp pain${i.severity === 'severe' ? '; get it checked by a physio or doctor' : ''}.`)
  return { minReps, minRest, maxRpe, notes }
}

/** The exercises left for this client, and the caps for their sets. */
export function safeLibrary(lib: LibExercise[], injuries: Injury[], conditions: Set<string>) {
  return lib.filter((e) => !unsafe(e, injuries, conditions))
}
/** A made item with the care caps applied (warm-ups and stretches as they are). */
export function withCare<T extends { reps: number | null; rest_secs: number | null; rpe?: number | null; block?: string | null; exercise_type?: string | null }>(
  it: T, care: { minReps: number | null; minRest: number | null; maxRpe: number | null },
): T {
  if (/warm|cool|stretch|mobility/i.test(it.block ?? '') || it.exercise_type === 'Stretching') return it
  return {
    ...it,
    reps: it.reps != null && care.minReps != null ? Math.max(it.reps, care.minReps) : it.reps,
    rest_secs: it.rest_secs != null && care.minRest != null ? Math.max(it.rest_secs, care.minRest) : it.rest_secs,
    ...(it.rpe !== undefined ? { rpe: it.rpe != null && care.maxRpe != null ? Math.min(it.rpe, care.maxRpe) : it.rpe } : {}),
  }
}

// Diet ----------------------------------------------------------------------------------------------------------------------
const SALTY = /pickle|papad|achar|chips|namkeen|salted|soy sauce|instant noodle|sausage|bacon|ham\b|salami|cheese spread|processed/i
const RED_MEAT = /mutton|lamb|beef|pork|keema|goat/i
const RICH = /ghee|butter|makhani|cream|malai|coconut milk|fried/i
const PURINE = /liver|kidney|brain|mutton|beef|lamb|prawn|shrimp|crab|sardine|mackerel|anchov|beer/i
/** Foods the conditions rule out of a made diet. */
export function foodOut(f: Food, conditions: Set<string>): boolean {
  const n = f.name
  if ((conditions.has('hypertension') || conditions.has('kidney') || conditions.has('heart')) && SALTY.test(n)) return true
  if ((conditions.has('high_cholesterol') || conditions.has('fatty_liver') || conditions.has('heart')) && (RED_MEAT.test(n) || RICH.test(n))) return true
  if (conditions.has('gout') && PURINE.test(n)) return true
  if (conditions.has('fatty_liver') && /alcohol|beer|wine|whisky/i.test(n)) return true
  return false
}
/** In words, the foods foodOut leaves out for these conditions. */
export function foodOutRules(conditions: Set<string>): string[] {
  const r: string[] = []
  if (conditions.has('hypertension') || conditions.has('kidney') || conditions.has('heart')) r.push('no salty foods (pickles, papad, chips)')
  if (conditions.has('high_cholesterol') || conditions.has('fatty_liver') || conditions.has('heart')) r.push('no red meat or fried and rich foods')
  if (conditions.has('gout')) r.push('no organ meat, shellfish or other high-purine foods')
  if (conditions.has('fatty_liver')) r.push('no alcohol')
  return r
}
/** The diet maker's style and foods to leave out, and the coach's notes, from the conditions and the blood report. */
export function dietCare(b: Brief, sex: 'male' | 'female' | 'other', weightKg: number) {
  const c = allConditions(b, sex)
  const flags = labFlags(b.labs, sex)
  const has = (id: string) => flags.some((x) => x.id === id)
  const avoid: string[] = []
  if (c.has('lactose')) avoid.push('dairy')
  if (c.has('celiac')) avoid.push('gluten')
  const lowGi = c.has('diabetes') || c.has('prediabetes') || c.has('pcos')
  const proteinCap = c.has('kidney') ? Math.round(weightKg * 0.8) : null
  const notes: string[] = []
  if (lowGi) notes.push('Low glycaemic: whole grains, dal and vegetables at every meal, no sugar or sweets, fruit whole (not juice), protein with every meal.')
  if (c.has('hypertension')) notes.push('Low salt: no pickles, papad or packaged snacks; under one teaspoon of salt a day in all; plenty of vegetables, fruit and curd.')
  if (c.has('high_cholesterol') || c.has('fatty_liver')) notes.push('Heart-friendly fats: little ghee and butter, no fried food, fish or chicken over red meat, oats, nuts and seeds in small amounts.')
  if (c.has('fatty_liver')) notes.push('Fatty liver: no alcohol, no sugary drinks; steady fat loss helps most.')
  if (c.has('gout')) notes.push('Uric acid: no organ meat, red meat or shellfish; plenty of water (3 litres or more); limit alcohol.')
  if (c.has('kidney')) notes.push(`Kidney: protein kept to about ${proteinCap} g a day, low salt, and only with the doctor’s guidance.`)
  if (c.has('hypothyroid')) notes.push('Hypothyroid: take the thyroid tablet on an empty stomach, 30–60 minutes before tea, coffee or food.')
  if (c.has('pcos')) notes.push('PCOS: protein and fibre at every meal; regular meal times; strength training helps.')
  if (c.has('acidity')) notes.push('Acidity: smaller meals, dinner 2–3 hours before bed, go easy on spice, tea and coffee.')
  if (has('hb') || has('ferritin')) notes.push('Iron: spinach, rajma, chana, dates, ragi, eggs and meat, with a vitamin C food (lemon, amla, orange); tea and coffee an hour away from meals.')
  if (has('vit_d')) notes.push('Vitamin D: 15–20 minutes of morning sun on arms and face; eggs, fish and fortified milk. Ask the doctor about a supplement.')
  if (has('b12')) notes.push('Vitamin B12: curd, milk, paneer, eggs, fish or chicken every day. Vegetarians often need a supplement; ask the doctor.')
  if (has('calcium')) notes.push('Calcium: milk, curd, paneer, ragi and sesame every day.')
  return { conditions: c, avoid, style: lowGi ? ('lowgi' as const) : null, proteinCap, notes }
}

export const bmiOf = (kg?: number | null, cm?: number | null) => (kg && cm ? Math.round((kg / (cm / 100) ** 2) * 10) / 10 : null)
export const bmiBand = (b: number) => (b < 18.5 ? 'Underweight' : b < 23 ? 'Healthy' : b < 25 ? 'Overweight' : b < 30 ? 'Obese (class 1)' : 'Obese (class 2+)')   // Asian bands
