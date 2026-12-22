// The exercise figure: a body drawn as rounded strokes, posed by angles (or by where a hand or foot must be, solved with
// two-bone IK so planted feet and hands never slide), animated between key poses. Original artwork, all code: nothing
// to download and nothing stored.
//
// Angles are absolute, in degrees: 0 points down, 90 points the way the figure faces (right), 180 points up, -90 back.
// Side view by default; 'front' faces the viewer (arms and legs mirror left and right).

export type Limb = [number, number] | { x: number; y: number; s?: number }
export interface Pose {
  /** Hip. */ x: number; y: number
  /** Torso, hip → shoulder (180 = upright). */ t: number
  /** Head (default: in line with the torso). */ h?: number
  /** Arms near and far, legs near and far: [upper, lower] angles, or the point the hand or ankle reaches (s: which way the elbow or knee bends). */
  an: Limb; af: Limb; ln: Limb; lf: Limb
  /** Foot angles, near and far (default 90: flat, toes forward). */ fn?: number; ff?: number
  /** Free numbers for props (a cable's anchor, a rope's turn …); lift raises the shoulders (a shrug). */ p?: Record<string, number>
  /** Arm angles are relative to the torso (as if it were upright): for loads held at the chest or on the back. */ rel?: boolean
}
export interface Frame { pose: Pose; ms: number; hold?: number }
export type Muscle = 'chest' | 'back' | 'lats' | 'traps' | 'shoulders' | 'biceps' | 'triceps' | 'forearms' | 'abs' | 'obliques' | 'lowerback'
  | 'glutes' | 'quads' | 'hamstrings' | 'adductors' | 'abductors' | 'calves' | 'neck' | 'hipflexors' | 'cardio'
export type PropKind = 'db' | 'bb' | 'bbBack' | 'bbFront' | 'kb' | 'mb' | 'plate' | 'band' | 'cable' | 'bench' | 'bar' | 'box' | 'ball' | 'rope'
  | 'mat' | 'roller' | 'treadmill' | 'bike' | 'rower' | 'sled' | 'pad' | 'wall' | 'rack' | 'dipbars' | 'ropes' | 'wheel' | 'trx' | 'landmine' | 'stepper' | 'bag' | 'ski' | 'sledx' | 'elliptical' | 'hack'
export interface Prop { k: PropKind; [key: string]: number | string | undefined }
export interface Move { view?: 'side' | 'front'; frames: Frame[]; props?: Prop[]; floor?: boolean }

export const L = { torso: 46, head: 18, headR: 10, ua: 27, fa: 25, th: 38, sh: 37, ft: 12, shoulderW: 13, hipW: 8 }
export const GROUND = 186
const R = Math.PI / 180
export const dir = (deg: number) => [Math.sin(deg * R), Math.cos(deg * R)] as const
const ang = (dx: number, dy: number) => Math.atan2(dx, dy) / R
type P = [number, number]
const add = (p: P, len: number, deg: number): P => { const [s, c] = dir(deg); return [p[0] + len * s, p[1] + len * c] }

/** Two bones from root to target: the first bone's angle and the second's. s = +1 bends the joint forward. */
export function ik(root: P, target: P, l1: number, l2: number, s = 1): [number, number] {
  const dx = target[0] - root[0], dy = target[1] - root[1]
  const d = Math.min(l1 + l2 - 0.01, Math.max(Math.abs(l1 - l2) + 0.01, Math.hypot(dx, dy)))
  const phi = ang(dx, dy)
  const a = Math.acos(Math.max(-1, Math.min(1, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)))) / R
  const t1 = phi + s * a
  const j = add(root, l1, t1)
  return [t1, ang(target[0] - j[0], target[1] - j[1])]
}

export interface Body {
  hip: P; sh: P; head: P; headDeg: number
  arms: { s: P; e: P; w: P }[]   // near, far
  legs: { h: P; k: P; a: P; toe: P; heel: P }[]
  view: 'side' | 'front'
}

/** mirror: the figure's left side seen from the front, its angles mirrored about the torso (axis = torso angle). */
const limb = (root: P, l: Limb, l1: number, l2: number, defS: number, mirror: number | null): [P, P] => {
  let a1: number, a2: number
  if (Array.isArray(l)) [a1, a2] = mirror !== null ? [2 * mirror - l[0], 2 * mirror - l[1]] : l
  else [a1, a2] = ik(root, [l.x, l.y], l1, l2, l.s ?? defS)
  const j = add(root, l1, a1)
  return [j, add(j, l2, a2)]
}

/** Where every joint is for a pose. */
export function solve(p: Pose, view: 'side' | 'front' = 'side'): Body {
  const hip: P = [p.x, p.y]
  const sh = add(hip, L.torso + (p.p?.lift ?? 0), p.t)
  if (p.rel && view === 'side') {
    const o = p.t - 180
    const r = (l: Limb): Limb => (Array.isArray(l) ? [l[0] + o, l[1] + o] : l)
    p = { ...p, an: r(p.an), af: r(p.af) }
  }
  const headDeg = p.h ?? p.t
  const head = add(sh, L.head, headDeg)
  if (view === 'front') {
    // Across the body: perpendicular to the torso.
    const [s, c] = dir(p.t + 90)
    const shR: P = [sh[0] + s * L.shoulderW, sh[1] + c * L.shoulderW], shL: P = [sh[0] - s * L.shoulderW, sh[1] - c * L.shoulderW]
    const hR: P = [hip[0] + s * L.hipW, hip[1] + c * L.hipW], hL: P = [hip[0] - s * L.hipW, hip[1] - c * L.hipW]
    const [eR, wR] = limb(shR, p.an, L.ua, L.fa, -1, null), [eL, wL] = limb(shL, p.af, L.ua, L.fa, 1, p.t)
    const [kR, aR] = limb(hR, p.ln, L.th, L.sh, 1, null), [kL, aL] = limb(hL, p.lf, L.th, L.sh, -1, p.t)
    const foot = (a: P, side: number): { toe: P; heel: P } => ({ toe: [a[0] + side * 7, a[1] + 2], heel: [a[0] - side * 1, a[1] + 2] })
    return {
      hip, sh, head, headDeg, view,
      arms: [{ s: shR, e: eR, w: wR }, { s: shL, e: eL, w: wL }],
      legs: [{ h: hR, k: kR, a: aR, ...foot(aR, 1) }, { h: hL, k: kL, a: aL, ...foot(aL, -1) }],
    }
  }
  const back: P = [-3, 0]
  const shF: P = [sh[0] + back[0], sh[1]], hipF: P = [hip[0] + back[0], hip[1]]
  const [eN, wN] = limb(sh, p.an, L.ua, L.fa, -1, null), [eF, wF] = limb(shF, p.af, L.ua, L.fa, -1, null)
  const [kN, aN] = limb(hip, p.ln, L.th, L.sh, 1, null), [kF, aF] = limb(hipF, p.lf, L.th, L.sh, 1, null)
  const fn = p.fn ?? 90, ff = p.ff ?? 90
  return {
    hip, sh, head, headDeg, view,
    arms: [{ s: sh, e: eN, w: wN }, { s: shF, e: eF, w: wF }],
    legs: [
      { h: hip, k: kN, a: aN, toe: add(aN, L.ft, fn), heel: add(aN, 3, fn + 180) },
      { h: hipF, k: kF, a: aF, toe: add(aF, L.ft, ff), heel: add(aF, 3, ff + 180) },
    ],
  }
}

// Between poses ------------------------------------------------------------------------------------------------------------
const lerp = (a: number, b: number, t: number) => a + (b - a) * t
const lerpLimb = (a: Limb, b: Limb, t: number): Limb => {
  if (Array.isArray(a) && Array.isArray(b)) return [lerp(a[0], b[0], t), lerp(a[1], b[1], t)]
  if (!Array.isArray(a) && !Array.isArray(b)) return { x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), s: a.s }
  return t < 0.5 ? a : b
}
export function mix(a: Pose, b: Pose, t: number): Pose {
  const p: Record<string, number> = {}
  for (const k of new Set([...Object.keys(a.p ?? {}), ...Object.keys(b.p ?? {})])) p[k] = lerp(a.p?.[k] ?? b.p?.[k] ?? 0, b.p?.[k] ?? a.p?.[k] ?? 0, t)
  return {
    x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), t: lerp(a.t, b.t, t), h: lerp(a.h ?? a.t, b.h ?? b.t, t),
    an: lerpLimb(a.an, b.an, t), af: lerpLimb(a.af, b.af, t), ln: lerpLimb(a.ln, b.ln, t), lf: lerpLimb(a.lf, b.lf, t),
    fn: lerp(a.fn ?? 90, b.fn ?? 90, t), ff: lerp(a.ff ?? 90, b.ff ?? 90, t), p, rel: a.rel,
  }
}
const ease = (t: number) => 0.5 - Math.cos(Math.PI * t) / 2

/** Length of one loop. */
export const loopMs = (m: Move) => m.frames.reduce((s, f) => s + f.ms + (f.hold ?? 0), 0)

/** The pose at a time in the loop (and how far through the loop, 0–1). */
export function poseAt(m: Move, ms: number): { pose: Pose; u: number } {
  const total = loopMs(m)
  let t = ((ms % total) + total) % total
  const u = t / total
  for (let i = 0; i < m.frames.length; i++) {
    const f = m.frames[i]
    if (t < (f.hold ?? 0)) return { pose: f.pose, u }
    t -= f.hold ?? 0
    if (t < f.ms || i === m.frames.length - 1) {
      const next = m.frames[(i + 1) % m.frames.length]
      return { pose: mix(f.pose, next.pose, ease(Math.min(1, t / f.ms))), u }
    }
    t -= f.ms
  }
  return { pose: m.frames[0].pose, u }
}

/** Which body parts light up for a muscle. */
export const MUSCLE_PARTS: Record<Muscle, ('torso' | 'ua' | 'fa' | 'th' | 'sh' | 'delt' | 'neck' | 'hipj')[]> = {
  chest: ['torso'], back: ['torso'], lats: ['torso'], traps: ['neck'], shoulders: ['delt'], biceps: ['ua'], triceps: ['ua'], forearms: ['fa'],
  abs: ['torso'], obliques: ['torso'], lowerback: ['torso'], glutes: ['hipj'], quads: ['th'], hamstrings: ['th'], adductors: ['th'], abductors: ['hipj'],
  calves: ['sh'], neck: ['neck'], hipflexors: ['hipj'], cardio: [],
}
