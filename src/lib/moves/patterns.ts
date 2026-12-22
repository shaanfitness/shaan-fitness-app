import { GROUND, type Frame, type Limb, type Move, type Pose, type Prop } from './rig'

// Movement patterns: each makes the key poses for a kind of movement, with options for the load and the variation.
// Side view faces right; hip x = 120 standing. Ankles at G when standing on the floor.

const G = GROUND - 3
type O = Record<string, string | number | boolean | undefined>
const fr = (pose: Pose, ms = 900, hold = 0): Frame => ({ pose, ms, hold })
const feet = (x = 120): Pick<Pose, 'ln' | 'lf'> => ({ ln: { x: x + 4, y: G }, lf: { x: x + 1, y: G } })
export const stand = (x = 120, extra: Partial<Pose> = {}): Pose => ({ x, y: 108, t: 180, an: [3, 0], af: [-3, 0], ...feet(x), ...extra })
const frontStand = (extra: Partial<Pose> = {}): Pose => ({ x: 120, y: 108, t: 180, an: [5, 4], af: [5, 4], ln: { x: 129, y: G }, lf: { x: 111, y: G }, ...extra })
const sym = (a: Limb) => ({ an: a, af: a })
const T = (x: number, y: number, s?: number): Limb => ({ x, y, s })

/** Arms holding a load, for a torso-relative pose. */
const HOLD: Record<string, [number, number]> = {
  goblet: [16, 160], back: [-50, 175], front: [95, -95], chest: [20, 150], hang: [0, 0], overhead: [178, 180], forward: [90, 90],
}
const loadProps = (load?: string | number | boolean): Prop[] =>
  load === 'back' ? [{ k: 'bbBack' }] : load === 'front' ? [{ k: 'bbFront' }] : load === 'bb' ? [{ k: 'bb' }] : load === 'db' ? [{ k: 'db' }]
    : load === 'kb' || load === 'goblet' ? [{ k: 'kb' }] : load === 'mb' ? [{ k: 'mb' }] : load === 'plate' ? [{ k: 'plate' }]
    : load === 'bag' ? [{ k: 'bag', at: 'sh' }] : []

// Legs -------------------------------------------------------------------------------------------------------------------------
export function squat(o: O = {}): Move {
  const load = (o.load as string) ?? 'none'
  const rel = ['goblet', 'kb', 'back', 'front', 'mb', 'plate'].includes(load)
  const hold = load === 'back' ? HOLD.back : load === 'front' ? HOLD.front : rel ? HOLD.goblet : null
  const top: Pose = { x: 120, y: 108, t: 179, ...feet(), rel, ...(hold ? sym(hold) : load === 'db' ? { an: [0, 0], af: [0, 0] } : o.arms === 'up' ? sym([178, 180]) : { an: [10, 14], af: [6, 10] }) }
  const deep = Number(o.depth ?? 1)
  const bottom: Pose = {
    ...top, x: 120 - 20 * deep, y: 108 + 38 * deep, t: 180 - 42 * deep, h: 162,
    ...(hold ? sym(hold) : load === 'db' ? { an: [0, 0], af: [0, 0] } : o.arms === 'up' ? sym([168, 172]) : { an: [86, 90], af: [82, 88] }),
  }
  const props = loadProps(load === 'goblet' ? 'kb' : load)
  if (o.wall) {
    const ws: Pose = { x: 90, y: 146, t: 180, h: 180, an: [4, 2], af: [2, 0], ln: T(128, G), lf: T(125, G) }
    return { frames: [fr(ws, 1600), fr({ ...ws, y: 147.5 }, 1600)], props: [{ k: 'wall', x: 80 }] }
  }
  if (o.hold) return { frames: [fr(bottom, 1600), fr({ ...bottom, y: bottom.y + 1.5 }, 1600)], props }
  if (o.pistol) {
    // One leg: the other held out straight in front, arms forward to balance.
    const up: Pose = { x: 120, y: 108, t: 180, an: [80, 86], af: [76, 82], ln: { x: 124, y: G }, lf: [70, 80], ff: 60 }
    const low: Pose = { ...up, x: 104, y: 150, t: 146, h: 160, ln: { x: 124, y: G, s: 1 }, lf: [88, 90], an: [96, 96], af: [92, 92] }
    return { frames: [fr(up, 1000, 200), fr(low, 1100, 150)] }
  }
  if (o.chair) {
    const sit: Pose = { ...bottom, x: 92, y: 146, t: 160, h: 170, an: [80, 86], af: [76, 82] }
    return { frames: [fr({ ...top, an: [80, 86], af: [76, 82] }, 1000, 200), fr(sit, 1000, 300)], props: [{ k: 'bench', x: 58, y: 150, w: 44, back: 46, a: 186 }] }
  }
  const frames = [fr(top, 1100, 250), fr(bottom, 900, 120)]
  if (o.jump) {
    const air: Pose = { ...top, y: 92, ln: { x: 124, y: G - 18 }, lf: { x: 121, y: G - 16 }, fn: 35, ff: 35, an: [150, 160], af: [146, 156] }
    return { frames: [fr(top, 500, 100), fr(bottom, 380), fr(air, 380), fr({ ...bottom, y: bottom.y - 10, x: bottom.x + 4, t: 150 }, 420)], props }
  }
  return { frames, props }
}

export function sumoSquat(o: O = {}): Move {
  const top = frontStand({ ln: T(146, G), lf: T(94, G), ...sym(o.load ? [-22, 22] : [10, 12]) })
  const bot: Pose = { ...top, y: 140, ln: T(146, G, 1), lf: T(94, G, 1), ...sym(o.load ? [-25, 25] : [60, 150]) }
  return { view: 'front', frames: [fr(top, 1000, 200), fr(bot, 900, 100)], props: o.load === 'kb' ? [] : [] }
}

export function hinge(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'deadlift'
  const load = (o.load as string) ?? 'bb'
  const top: Pose = { x: 120, y: 108, t: 179, an: [0, 0], af: [0, 0], ...feet() }
  if (kind === 'swing') {
    const back: Pose = { x: 100, y: 126, t: 128, h: 150, an: [-28, -30], af: [-30, -32], ...feet() }
    const up: Pose = { x: 122, y: 108, t: 181, an: [92, 92], af: [90, 90], ...feet() }
    return { frames: [fr(back, 520), fr(up, 480, 80)], props: [{ k: load === 'db' ? 'db' : 'kb' }] }
  }
  if (kind === 'goodmorning') {
    const t2: Pose = { ...top, rel: true, ...sym(HOLD.back) }
    return { frames: [fr(t2, 1100, 200), fr({ ...t2, x: 100, y: 112, t: 98, h: 118 }, 1000, 100)], props: [{ k: 'bbBack' }] }
  }
  if (kind === 'kickback') {
    const st: Pose = { ...stand(), t: 168, h: 172, an: T(150, 110, -1), af: T(147, 111, -1) }
    return { frames: [fr({ ...st, lf: [-6, -10] }, 700, 100), fr({ ...st, lf: [-62, -50], ff: 0 }, 700, 300)], props: [{ k: 'cable', x: 40, y: 176, colX: 30, hand: 'far' }] }
  }
  if (kind === 'single') {
    const b: Pose = { x: 112, y: 110, t: 98, h: 112, an: [0, 0], af: [0, 0], ln: T(124, G), lf: [-84, -86], ff: -10 }
    return { frames: [fr(top, 1100, 200), fr(b, 1000, 150)], props: loadProps(load) }
  }
  if (kind === 'rdl' || kind === 'stiff') {
    const b: Pose = { x: 101, y: 114, t: 100, h: 118, an: [0, 0], af: [0, 0], ...feet() }
    return { frames: [fr(top, 1200, 200), fr(b, 1000, 120)], props: loadProps(load) }
  }
  if (kind === 'sumo') {
    const t2 = frontStand({ ln: T(150, G), lf: T(90, G), ...sym([-6, -4]) })
    return { view: 'front', frames: [fr(t2, 1000, 200), fr({ ...t2, y: 136, t: 180, ...sym([-4, -2]) }, 1000, 150)], props: [{ k: load === 'kb' ? 'kb' : 'bb' }] }
  }
  // Deadlift from the floor.
  const b: Pose = { x: 94, y: 134, t: 114, h: 140, an: [0, 0], af: [0, 0], ...feet() }
  return { frames: [fr(b, 1000, 250), fr(top, 1000, 300)], props: loadProps(load) }
}

export function lunge(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'split'
  const load = o.load as string | undefined
  const arms = load === 'db' ? { an: [0, 0] as Limb, af: [0, 0] as Limb } : load === 'goblet' || load === 'kb' ? { rel: true, ...sym(HOLD.goblet) } : load === 'back' || load === 'bag' ? { rel: true, ...sym(HOLD.back) } : { an: [8, 6] as Limb, af: [-6, -4] as Limb }
  const props = loadProps(load === 'goblet' ? 'kb' : load)
  if (kind === 'side') {
    const t2 = frontStand({ ln: T(160, G), lf: T(80, G), ...sym([10, 12]) })
    const b: Pose = { ...t2, x: 140, y: 140, t: 184, ln: T(160, G, 1), lf: T(80, G), ...sym([40, 150]) }
    const b2: Pose = { ...t2, x: 100, y: 140, t: 176, ln: T(160, G), lf: T(80, G, 1), ...sym([40, 150]) }
    return { view: 'front', frames: [fr(t2, 700, 100), fr(b, 700, 150), fr(t2, 700, 100), fr(b2, 700, 150)] }
  }
  const front = 148, back = kind === 'bulgarian' ? 74 : 92
  const backY = kind === 'bulgarian' ? 146 : G - 4
  const top: Pose = { x: 118, y: kind === 'bulgarian' ? 112 : 110, t: 180, ...arms, ln: T(front, G), lf: T(back, backY), ff: kind === 'bulgarian' ? -60 : 25 }
  const bot: Pose = { ...top, y: kind === 'bulgarian' ? 140 : 140, x: kind === 'bulgarian' ? 116 : 118, h: 182 }
  const benchProp: Prop[] = kind === 'bulgarian' ? [{ k: 'bench', x: 30, y: 148, w: 50 }] : []
  if (kind === 'forward' || kind === 'walking' || kind === 'reverse') {
    const st: Pose = { ...stand(kind === 'reverse' ? 136 : 110), ...arms }
    const step: Pose = kind === 'reverse'
      ? { ...st, x: 132, y: 106, lf: T(110, G - 14), ff: 40 }
      : { ...st, x: 116, y: 106, ln: T(138, G - 16) }
    return { frames: [fr(st, 500, 150), fr(step, 450), fr({ ...bot, x: kind === 'reverse' ? 130 : 118, ln: T(kind === 'reverse' ? 154 : front, G), lf: T(kind === 'reverse' ? 98 : back, G - 4) }, 800, 150), fr(step, 500)], props }
  }
  if (kind === 'warrior') {
    const w: Pose = { ...top, x: 116, y: 136, t: 182, h: 184, ...sym([178, 180]), ff: 50 }
    return { frames: [fr(w, 1800), fr({ ...w, y: 137.5 }, 1800)], props }
  }
  return { frames: [fr(top, 1000, 200), fr(bot, 900, 120)], props: [...props, ...benchProp] }
}

export function stepUp(o: O = {}): Move {
  const box: Prop = { k: 'box', x: 134, y: 146, w: 50 }
  const a: Pose = { x: 122, y: 108, t: 176, an: [0, 0], af: [0, 0], ln: T(152, 143), lf: T(122, G) }
  const b: Pose = { x: 150, y: 70, t: 181, an: [0, 0], af: [0, 0], ln: T(154, 143), lf: T(150, 136), ff: 60 }
  if (o.kind === 'box') {
    const sq: Pose = { x: 100, y: 140, t: 140, h: 160, an: [-30, -20], af: [-30, -20], ln: T(114, G), lf: T(111, G) }
    const air: Pose = { x: 132, y: 84, t: 172, an: [140, 150], af: [136, 146], ln: T(150, 128), lf: T(146, 130), fn: 50, ff: 50 }
    const land: Pose = { x: 144, y: 96, t: 160, an: [70, 80], af: [66, 76], ln: T(160, 143), lf: T(157, 143) }
    return { frames: [fr({ ...stand(110), an: [10, 10], af: [8, 8] }, 450), fr(sq, 320), fr(air, 300), fr(land, 450, 200), fr({ ...land, y: 70, t: 180, x: 156, an: [3, 0], af: [-3, 0] }, 600, 200)], props: [box] }
  }
  return { frames: [fr(a, 900, 150), fr(b, 900, 200)], props: [box, ...loadProps(o.load as string)] }
}

export function bridge(o: O = {}): Move {
  const thrust = o.kind === 'thrust'
  const single = o.kind === 'single'
  const sx = thrust ? 70 : 66, sy = thrust ? 150 : 178
  const down: Pose = { x: thrust ? 110 : 112, y: thrust ? 166 : 178, t: thrust ? -70 : -90, h: thrust ? -100 : -92, an: [92, 90], af: [96, 92], ln: T(150, G), lf: single ? [92, 96] : T(147, G) }
  const upHip = thrust ? [114, 142] : [110, 157]
  const ang = Math.atan2(sx - upHip[0], sy - upHip[1]) * 180 / Math.PI
  const up: Pose = { ...down, x: upHip[0], y: upHip[1], t: ang, h: thrust ? -110 : -92, lf: single ? [96, 100] : T(147, G) }
  const props: Prop[] = thrust ? [{ k: 'bench', x: 20, y: 148, w: 56 }, { k: 'plate' as const }] : [{ k: 'mat', x: 40, w: 140 }]
  if (thrust) { down.an = { x: upHip[0] + 2, y: down.y - 6, s: 1 }; down.af = down.an; up.an = { x: upHip[0] + 2, y: upHip[1] - 8, s: 1 }; up.af = up.an }
  return { frames: [fr(down, 900, 150), fr(up, 800, 400)], props: thrust ? [{ k: 'bench', x: 20, y: 148, w: 56 }, { k: 'bb' }] : props }
}

export function calfRaise(o: O = {}): Move {
  if (o.seated) {
    const a: Pose = { x: 104, y: 146, t: 182, an: [20, 70], af: [20, 70], ln: T(142, G), lf: T(139, G) }
    return { frames: [fr(a, 700, 100), fr({ ...a, ln: T(142, G - 9), lf: T(139, G - 9), fn: 48, ff: 48 }, 700, 300)], props: [{ k: 'bench', x: 70, y: 152, w: 60 }, { k: 'pad', at: 'thigh', dx: -6, dy: -8 }] }
  }
  const a = stand(120, o.load === 'db' ? { an: [0, 0], af: [0, 0] } : {})
  return { frames: [fr(a, 700, 120), fr({ ...a, y: 99, ln: T(124, G - 9), lf: T(121, G - 9), fn: 48, ff: 48 }, 700, 350)], props: loadProps(o.load as string) }
}

// Push ---------------------------------------------------------------------------------------------------------------------------
/** A straight body from the feet: the hip and torso angle for a shoulder point. */
function plankLine(ankle: [number, number], t: number, kneeDown = false) {
  const rad = (t * Math.PI) / 180
  const legLen = kneeDown ? 38 : 75
  const hip: [number, number] = [ankle[0] + legLen * Math.sin(rad), ankle[1] + legLen * Math.cos(rad)]
  return hip
}
export function pushup(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'standard'
  const handY = kind === 'incline' ? 147 : 183
  const handX = 155
  const ankle: [number, number] = kind === 'decline' ? [40, 140] : [42, 178]
  const make = (shoulderY: number, kneeDown = false): Pose => {
    // Find the torso angle that puts the shoulder at this height over a straight line from the feet (or knees).
    const base: [number, number] = kneeDown ? [78, 180] : ankle
    const len = (kneeDown ? 38 : 75) + 46
    const dy = shoulderY - base[1], dx = Math.sqrt(Math.max(1, len * len - dy * dy))
    const t = (Math.atan2(dx, dy) * 180) / Math.PI
    const hip = plankLine(base, t, kneeDown)
    const tilt = kind === 'diamond' ? -4 : 0
    return {
      x: hip[0], y: hip[1], t, h: t - 8, an: T(handX + tilt, handY, -1), af: T(handX - 3 + tilt, handY, -1),
      ln: kneeDown ? [t + 180, -120] : [t + 180, t + 180], lf: kneeDown ? [t + 180, -120] : [t + 180, t + 180], fn: kneeDown ? -150 : 12, ff: kneeDown ? -150 : 12,
    }
  }
  const knee = kind === 'knee'
  const topY = handY - 50, botY = handY - (kind === 'incline' ? 22 : 15)
  const props: Prop[] = kind === 'incline' ? [{ k: 'bench', x: 132, y: 150, w: 60 }] : kind === 'decline' ? [{ k: 'box', x: 18, y: 146, w: 40 }] : []
  if (kind === 'pike') {
    const up: Pose = { x: 102, y: 104, t: 48, h: 20, an: T(150, G, -1), af: T(147, G, -1), ln: T(60, G), lf: T(57, G), fn: 70, ff: 70 }
    return { frames: [fr(up, 900, 150), fr({ ...up, y: 112, t: 30, h: 10 }, 800, 100)], props }
  }
  return { frames: [fr(make(topY, knee), 900, 150), fr(make(botY, knee), 800, 80)], props }
}

export function plank(o: O = {}): Move {
  if (o.kind === 'side') {
    const p: Pose = { x: 110.5, y: 156, t: 108, h: 112, an: [182, 180], af: T(168, 181, 1), ln: [-72, -72], lf: [-72, -72] }
    return { view: 'front', frames: [fr(p, 1600), fr({ ...p, y: 153, t: 106 }, 1600)], props: [{ k: 'mat', x: 20, w: 190 }] }
  }
  if (o.kind === 'high') {
    const p: Pose = { x: 110, y: 151, t: 112, h: 104, an: T(155, G, -1), af: T(152, G, -1), ln: [-68, -68], lf: [-68, -68], fn: 12, ff: 12 }
    return { frames: [fr(p, 1600), fr({ ...p, y: 150 }, 1600)] }
  }
  const p: Pose = { x: 105, y: 162, t: 100, h: 96, an: [0, 90], af: [0, 90], ln: [-80, -80], lf: [-80, -80], fn: 10, ff: 10 }
  return { frames: [fr(p, 1600), fr({ ...p, y: 160.5 }, 1600)], props: [{ k: 'mat', x: 20, w: 180 }] }
}

export function benchPress(o: O = {}): Move {
  const incline = Number(o.incline ?? 0)
  const load = (o.load as string) ?? 'bb'
  const t = -90 - incline
  const hip: [number, number] = incline > 0 ? [112, 140] : incline < 0 ? [110, 136] : [112, 143]
  const rad = (t * Math.PI) / 180
  const sh: [number, number] = [hip[0] + 46 * Math.sin(rad), hip[1] + 46 * Math.cos(rad)]
  const up = 180 - incline * 0.3
  const lie: Pose = { x: hip[0], y: hip[1], t, h: t - 4, an: [up, up], af: [up - 2, up - 2], ln: T(152, G), lf: T(148, G) }
  const lowY = sh[1] - (o.close ? 14 : 12)
  const low: Pose = { ...lie, an: T(sh[0] + (o.close ? 9 : 6), lowY, -1), af: T(sh[0] + 4, lowY + 1, -1) }
  const bench: Prop = incline > 0 ? { k: 'bench', x: 100, y: 150, w: 44, back: 74, a: t } : incline < 0 ? { k: 'bench', x: 46, y: 146, w: 96 } : { k: 'bench', x: 44, y: 150, w: 96 }
  if (o.machine) {
    const seat: Pose = { x: 104, y: 146, t: 182, h: 182, ln: T(146, G), lf: T(143, G), an: T(118, 100, -1), af: T(115, 101, -1) }
    return { frames: [fr(seat, 900, 120), fr({ ...seat, an: [92, 92], af: [90, 90] }, 800, 200)], props: [{ k: 'bench', x: 72, y: 152, w: 56, back: 60 }] }
  }
  return { frames: [fr(lie, 1000, 200), fr(low, 900, 120)], props: [bench, { k: load === 'db' ? 'db' : 'bb' }] }
}

export function fly(o: O = {}): Move {
  // From the front: arms open wide, then hug in.
  const kind = (o.kind as string) ?? 'fly'
  const open = frontStand({ ...sym([84, 98]) })
  const shut: Pose = { ...open, an: T(124, 92, 1), af: T(116, 92, -1) }
  if (kind === 'db') {
    // Lying on a bench, seen from above: arms open out to the sides, then hug together over the chest.
    const lie: Pose = { x: 150, y: 100, t: -90, h: -90, an: [8, 14], af: [8, 14], ln: [88, 90], lf: [88, 90] }
    return { view: 'front', floor: false, frames: [fr(lie, 1000, 150), fr({ ...lie, an: T(112, 104, 1), af: T(112, 96, 1) }, 900, 250)], props: [{ k: 'bench', top: 1, x: 70, y: 100, w: 110 }, { k: 'db' }] }
  }
  const props: Prop[] = kind === 'cable' ? [{ k: 'cable', x: 214, y: 34, colX: 220, hand: 'near' }, { k: 'cable', x: 26, y: 34, colX: 20, hand: 'far' }] : []
  if (kind === 'reverse' || kind === 'pullapart') {
    return { view: 'front', frames: [fr(shut, 800, 100), fr({ ...open, an: [88, 92], af: [88, 92] }, 800, 250)], props: kind === 'pullapart' ? [] : [{ k: 'db' }] }
  }
  return { view: 'front', frames: [fr(open, 1000, 150), fr(shut, 900, 250)], props }
}

export function press(o: O = {}): Move {
  const load = (o.load as string) ?? 'bb'
  const seated = !!o.seated
  const base: Pose = seated ? { x: 104, y: 146, t: 180, ln: T(144, G), lf: T(141, G), an: [0, 0], af: [0, 0] } : { ...stand(), an: [0, 0], af: [0, 0] }
  const rack: Pose = { ...base, rel: true, ...sym(HOLD.front) }
  const top: Pose = { ...base, rel: true, h: 182, ...sym([178, 180]) }
  const props: Prop[] = [...(seated ? [{ k: 'bench' as const, x: 72, y: 152, w: 56, back: 56 }] : []), { k: load === 'db' ? 'db' : load === 'kb' ? 'kb' : 'bb' }]
  if (o.thruster && load === 'db') {
    const rackDb: Pose = { ...base, rel: true, ...sym(HOLD.front) }
    const botDb: Pose = { ...rackDb, x: 100, y: 146, t: 138, h: 160 }
    return { frames: [fr(rackDb, 600, 100), fr(botDb, 700, 100), fr(rackDb, 450), fr({ ...base, rel: true, h: 182, ...sym([178, 180]) }, 450, 250)], props: [{ k: 'db' }] }
  }
  if (load === 'db' || load === 'kb' || o.front) {
    // From the front: hands by the shoulders, then overhead.
    const fb: Pose = seated ? { x: 120, y: 146, t: 180, ln: T(132, G), lf: T(108, G), an: [90, 178], af: [90, 178] } : frontStand({ an: [90, 178], af: [90, 178] })
    return { view: 'front', frames: [fr(fb, 900, 120), fr({ ...fb, an: [166, 176], af: [166, 176] }, 800, 200)], props: [{ k: load === 'kb' ? 'kb' : load === 'band' ? 'band' : 'db', anchor: 'feet' }] }
  }
  if (o.push) {
    const dip: Pose = { ...rack, y: 118, x: 118, t: 178 }
    return { frames: [fr(rack, 600, 150), fr(dip, 260), fr({ ...rack, y: 104, ln: T(124, G - 6), lf: T(121, G - 6), fn: 60, ff: 60 }, 240), fr(top, 700, 250)], props }
  }
  if (o.thruster) {
    const bot: Pose = { ...rack, x: 100, y: 146, t: 138, h: 160 }
    return { frames: [fr(rack, 600, 100), fr(bot, 700, 100), fr(rack, 450), fr(top, 450, 250)], props: [{ k: 'bbFront' }] }
  }
  return { frames: [fr(rack, 1000, 200), fr(top, 900, 250)], props: [...props.slice(0, seated ? 1 : 0), { k: 'bb' }] }
}

export function dip(o: O = {}): Move {
  if (o.kind === 'bench') {
    const up: Pose = { x: 104, y: 142, t: 176, h: 180, an: T(92, 148, 1), af: T(90, 148, 1), ln: T(170, G), lf: T(167, G), fn: 100, ff: 100 }
    return { frames: [fr(up, 900, 120), fr({ ...up, y: 168 }, 800, 100)], props: [{ k: 'bench', x: 50, y: 150, w: 60 }] }
  }
  const up: Pose = { x: 116, y: 90, t: 184, an: T(122, 94, -1), af: T(119, 94, -1), ln: [20, -70], lf: [14, -76] }
  return { frames: [fr(up, 900, 150), fr({ ...up, y: 112, t: 200, h: 196 }, 800, 100)], props: [o.straps ? { k: 'trx', x: 124 } : { k: 'dipbars', y: 96, x: 120 }] }
}

// Pull ---------------------------------------------------------------------------------------------------------------------------
export function row(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'bent'
  const load = (o.load as string) ?? 'bb'
  if (kind === 'cable' || kind === 'band' || kind === 'seated') {
    const sit: Pose = { x: 90, y: 172, t: 186, h: 184, ln: T(160, 178), lf: T(157, 178), an: T(150, 128, -1), af: T(147, 129, -1), fn: 120, ff: 120 }
    const pull: Pose = { ...sit, t: 172, an: T(104, 152, -1), af: T(101, 153, -1) }
    const anchor: Prop = kind === 'band' ? { k: 'band', x: 172, y: 178, hand: 'both' } : { k: 'cable', x: 214, y: 168, colX: 222, hand: 'both' }
    return { frames: [fr(sit, 900, 150), fr(pull, 800, 300)], props: [anchor] }
  }
  if (kind === 'inverted') {
    const hang: Pose = { x: 108.6, y: 172.6, t: 95.7, h: 98, an: T(153, 120, -1), af: T(150, 120, -1), ln: T(34, 180), lf: T(32, 180), fn: 160, ff: 160 }
    const top: Pose = { ...hang, x: 102.3, y: 149, t: 114.4, h: 118 }
    return { frames: [fr(hang, 900, 150), fr(top, 800, 250)], props: [o.straps ? { k: 'trx', x: 178 } : { k: 'bar', y: 118, x1: 120, x2: 205 }] }
  }
  if (kind === 'chestsup') {
    // Chest on an incline pad, a T-bar pivoting on the floor in front: arms hang, then elbows drive back.
    const lean: Pose = { x: 98, y: 132, t: 128, h: 120, an: T(138, 154, -1), af: T(135, 155, -1), ln: T(116, G), lf: T(113, G) }
    return { frames: [fr(lean, 900, 120), fr({ ...lean, an: T(114, 118, -1), af: T(111, 119, -1) }, 800, 300)], props: [{ k: 'bench', x: 92, y: 140, w: 18, back: 56, a: 128 }, { k: 'landmine', x: 214 }] }
  }
  if (kind === 'onearm') {
    const p: Pose = { x: 96, y: 120, t: 96, h: 100, an: [0, 0], af: T(142, 155, -1), ln: T(84, G), lf: [2, 90], ff: 180 }
    return { frames: [fr(p, 900, 120), fr({ ...p, an: T(112, 124, -1) }, 800, 300)], props: [{ k: 'bench', x: 60, y: 160, w: 96 }, { k: 'db' }] }
  }
  // Bent over.
  const hinge: Pose = { x: 98, y: 118, t: 106, h: 122, an: [0, 0], af: [0, 0], ...feet() }
  return { frames: [fr(hinge, 900, 120), fr({ ...hinge, an: T(124, 122, -1), af: T(121, 123, -1) }, 800, 300)], props: loadProps(load) }
}

export function pullUp(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'pullup'
  if (kind === 'pulldown' || kind === 'straightarm') {
    const sit: Pose = { x: 110, y: 146, t: 190, h: 186, ln: T(150, G), lf: T(147, G), an: T(116, 52, -1), af: T(113, 52, -1) }
    if (kind === 'straightarm') {
      const st: Pose = { ...stand(108), t: 168, an: [140, 140], af: [138, 138] }
      return { frames: [fr(st, 900, 100), fr({ ...st, an: [6, 6], af: [4, 4] }, 800, 250)], props: [o.band ? { k: 'band', x: 176, y: 40, hand: 'both' } : { k: 'cable', x: 176, y: 30, colX: 186, hand: 'both' }] }
    }
    return { frames: [fr(sit, 900, 150), fr({ ...sit, t: 194, an: T(116, 106, -1), af: T(113, 107, -1) }, 800, 250)], props: [{ k: 'cable', x: 116, y: 14, colX: 60, hand: 'both' }, { k: 'bench', x: 80, y: 152, w: 56 }, { k: 'pad', at: 'thigh', dx: 2, dy: -9 }] }
  }
  const hang: Pose = { x: 116, y: 128, t: 172, h: 176, an: T(132, 30, -1), af: T(129, 30, -1), ln: [30, -60], lf: [24, -64] }
  const top: Pose = { ...hang, x: 113, y: 86, t: 172, h: 186 }
  if (kind === 'toes') {
    const h2: Pose = { ...hang, y: 112, t: 176, an: T(126, 12, -1), af: T(123, 12, -1), ln: [6, 2], lf: [2, -2] }
    return { frames: [fr(h2, 700, 100), fr({ ...h2, x: 104, t: 196, h: 190, ln: [150, 150], lf: [146, 146], fn: 150, ff: 150 }, 700, 150)], props: [{ k: 'bar', y: 10, x1: 70, x2: 180 }] }
  }
  if (kind === 'knee') {
    const h2: Pose = { ...hang, y: 112, t: 176, an: T(126, 12, -1), af: T(123, 12, -1), ln: [6, -4], lf: [2, -8] }
    return { frames: [fr(h2, 800, 100), fr({ ...h2, ln: [100, 4], lf: [96, 0] }, 700, 200)], props: [{ k: 'bar', y: 10, x1: 70, x2: 180 }] }
  }
  return { frames: [fr(hang, 1000, 200), fr(top, 900, 250)], props: [{ k: 'bar', y: 28, x1: 70, x2: 180 }] }
}

// Arms ---------------------------------------------------------------------------------------------------------------------------
export function curl(o: O = {}): Move {
  const load = (o.load as string) ?? 'db'
  const kind = (o.kind as string) ?? 'standing'
  if (kind === 'preacher') {
    const s: Pose = { x: 100, y: 146, t: 170, h: 175, ln: T(140, G), lf: T(137, G), an: [52, 52], af: [50, 50] }
    return { frames: [fr(s, 1000, 150), fr({ ...s, an: [52, 168], af: [50, 166] }, 800, 250)], props: [{ k: 'bench', x: 112, y: 118, w: 34 }, { k: load === 'ez' || load === 'bb' ? 'bb' : 'db' }] }
  }
  if (kind === 'concentration') {
    const s: Pose = { x: 98, y: 146, t: 142, h: 160, ln: T(146, G), lf: T(126, G), an: [10, 10], af: [10, 40] }
    return { frames: [fr(s, 1000, 150), fr({ ...s, an: [10, 160] }, 800, 250)], props: [{ k: 'bench', x: 66, y: 152, w: 56 }, { k: 'db' }] }
  }
  const a = { ...stand(), an: [4, 4] as Limb, af: [2, 2] as Limb }
  const up = { ...a, an: [8, 152] as Limb, af: [6, 150] as Limb }
  const props: Prop[] = load === 'cable' ? [{ k: 'cable', x: 176, y: 176, colX: 186, hand: 'both' }] : load === 'band' ? [{ k: 'band', anchor: 'feet', hand: 'both' }] : loadProps(load === 'ez' ? 'bb' : load)
  if (o.alternate) return { frames: [fr(a, 700), fr({ ...a, an: up.an }, 700, 150), fr(a, 700), fr({ ...a, af: up.af }, 700, 150)], props }
  return { frames: [fr(a, 900, 120), fr(up, 800, 250)], props }
}

export function triceps(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'pushdown'
  if (kind === 'overhead') {
    const a = { ...stand(), an: [176, 8] as Limb, af: [174, 6] as Limb }
    return { frames: [fr(a, 1000, 150), fr({ ...a, an: [176, 180], af: [174, 178] }, 800, 250)], props: [{ k: (o.load as string) === 'db' ? 'db' : 'db' }] }
  }
  if (kind === 'skull') {
    const lie: Pose = { x: 112, y: 143, t: -90, h: -94, an: [192, 190], af: [190, 188], ln: T(152, G), lf: T(148, G) }
    return { frames: [fr(lie, 900, 150), fr({ ...lie, an: [196, 284], af: [194, 282] }, 900, 120)], props: [{ k: 'bench', x: 44, y: 150, w: 96 }, { k: 'bb' }] }
  }
  if (kind === 'kickback') {
    const h: Pose = { x: 98, y: 118, t: 106, h: 122, an: [-76, 4], af: [-74, 2], ...feet() }
    return { frames: [fr(h, 800, 100), fr({ ...h, an: [-76, -78], af: [-74, -76] }, 700, 300)], props: [{ k: 'db' }] }
  }
  const a = { ...stand(116), t: 176, an: [6, 150] as Limb, af: [4, 148] as Limb }
  const props: Prop[] = kind === 'band' ? [{ k: 'band', x: 150, y: 28, hand: 'both' }] : [{ k: 'cable', x: 146, y: 30, colX: 156, hand: 'both' }]
  return { frames: [fr(a, 800, 100), fr({ ...a, an: [6, 2], af: [4, 0] }, 700, 300)], props }
}

export function raise(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'lateral'
  const load = (o.load as string) ?? 'db'
  const props: Prop[] = load === 'band' ? [{ k: 'band', anchor: 'feet', hand: 'near' }] : load === 'cable' ? [{ k: 'cable', x: 40, y: 176, colX: 30, hand: 'near' }] : load === 'plate' ? [{ k: 'plate' }] : [{ k: 'db' }]
  if (kind === 'front') {
    const a = { ...stand(), an: [6, 6] as Limb, af: [4, 4] as Limb }
    return { frames: [fr(a, 900, 100), fr({ ...a, an: [94, 96], af: [92, 94] }, 800, 250)], props }
  }
  if (kind === 'upright') {
    const a = frontStand({ an: T(124, 150, 1), af: T(116, 150, -1) })
    return { view: 'front', frames: [fr(a, 800, 100), fr({ ...a, an: T(125, 78, 1), af: T(115, 78, -1) }, 800, 250)], props: [{ k: 'bb' }] }
  }
  if (kind === 'shrug') {
    const a = frontStand({ an: [4, 2], af: [4, 2] })
    return { view: 'front', frames: [fr(a, 700, 100), fr({ ...a, p: { lift: 7 } }, 600, 400)], props: [{ k: load === 'bb' ? 'bb' : 'db' }] }
  }
  if (kind === 'y') {
    const a = frontStand({ an: [12, 14], af: [12, 14] })
    return { view: 'front', frames: [fr(a, 900, 100), fr({ ...a, an: [150, 154], af: [150, 154] }, 800, 250)], props }
  }
  const a = frontStand({ an: [6, 10], af: [6, 10] })
  return { view: 'front', frames: [fr(a, 900, 100), fr({ ...a, an: [86, 96], af: [86, 96] }, 800, 250)], props: kind === 'cable' ? [{ k: 'cable', x: 40, y: 176, colX: 30, hand: 'near' }] : props }
}

export function facePull(): Move {
  const a: Pose = { ...stand(112), t: 176, an: [88, 90], af: [86, 88] }
  return { frames: [fr(a, 800, 100), fr({ ...a, an: [104, 196], af: [102, 194] }, 700, 300)], props: [{ k: 'cable', x: 200, y: 70, colX: 210, hand: 'both' }] }
}

// Core -----------------------------------------------------------------------------------------------------------------------------
const supine = (extra: Partial<Pose> = {}): Pose => ({ x: 112, y: 178, t: -90, h: -92, an: [92, 90], af: [94, 92], ln: T(150, G), lf: T(147, G), ...extra })
export function core(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'crunch'
  const mat: Prop = { k: 'mat', x: 30, w: 170 }
  const headArms = { rel: true, an: [160, -120] as Limb, af: [158, -118] as Limb }
  switch (kind) {
    case 'crunch': return { frames: [fr(supine(headArms), 800, 150), fr(supine({ ...headArms, t: -124, h: -138 }), 700, 200)], props: [mat] }
    case 'situp': return { frames: [fr(supine({ rel: true, ...sym([20, 150]) }), 900, 150), fr(supine({ rel: true, ...sym([20, 150]), t: -175, h: -178 }), 900, 150)], props: [mat] }
    case 'legraise': {
      const a = supine({ ln: [94, 94], lf: [92, 92], fn: 175, ff: 175 })
      return { frames: [fr(a, 900, 150), fr({ ...a, ln: [176, 176], lf: [174, 174], fn: 260, ff: 260 }, 900, 150)], props: [mat] }
    }
    case 'reverse': {
      const a = supine({ ln: [176, 90], lf: [174, 88], fn: 175, ff: 175 })
      return { frames: [fr(a, 800, 100), fr({ ...a, y: 174, t: -96, ln: [218, 120], lf: [216, 118] }, 700, 200)], props: [mat] }
    }
    case 'bicycle': {
      const a = supine({ ...headArms, t: -118, h: -128, ln: [150, 98], lf: [104, 100], fn: 175, ff: 175 })
      return { frames: [fr(a, 600, 100), fr({ ...a, ln: [104, 100], lf: [150, 98] }, 600, 100)], props: [mat] }
    }
    case 'flutter': {
      const a = supine({ ln: [100, 100], lf: [112, 112], fn: 175, ff: 175, an: [92, 90], af: [94, 92] })
      return { frames: [fr(a, 300), fr({ ...a, ln: [112, 112], lf: [100, 100] }, 300)], props: [mat] }
    }
    case 'hollow': {
      const a = supine({ t: -104, h: -112, an: [-100, -100], af: [-102, -102], ln: [104, 104], lf: [102, 102], fn: 175, ff: 175 })
      return { frames: [fr(a, 1500), fr({ ...a, ln: [106, 106], lf: [104, 104] }, 1500)], props: [mat] }
    }
    case 'vup': {
      const a = supine({ an: [-90, -90], af: [-92, -92], ln: [92, 92], lf: [90, 90], fn: 175, ff: 175 })
      return { frames: [fr(a, 700, 150), fr({ ...a, y: 180, t: -150, h: -150, an: [150, 150], af: [148, 148], ln: [140, 140], lf: [138, 138] }, 600, 150)], props: [mat] }
    }
    case 'deadbug': {
      const a = supine({ an: [180, 180], af: [178, 178], ln: [180, 90], lf: [178, 88], fn: 175, ff: 175 })
      return { frames: [fr(a, 700, 100), fr({ ...a, an: [-96, -96], lf: [100, 100] }, 800, 200), fr(a, 700, 100), fr({ ...a, af: [-96, -96], ln: [100, 100] }, 800, 200)], props: [mat] }
    }
    case 'birddog': {
      const a: Pose = { x: 96, y: 144, t: 92, h: 96, an: T(146, G, 1), af: T(143, G, 1), ln: T(70, 180, 1), lf: T(67, 180, 1), fn: -150, ff: -150 }
      return { frames: [fr(a, 700, 100), fr({ ...a, an: [92, 92], lf: [-88, -88], ff: -90 }, 800, 300)], props: [mat] }
    }
    case 'twist': {
      const a: Pose = { x: 108, y: 176, t: -150, h: -165, an: T(118, 146, -1), af: T(116, 148, -1), ln: [118, 60], lf: [116, 58] }
      return { frames: [fr(a, 500), fr({ ...a, h: -150, an: T(104, 166, -1), af: T(102, 168, -1) }, 500), fr(a, 500), fr({ ...a, h: -175, an: T(130, 138, -1), af: T(128, 140, -1) }, 500)], props: [mat, ...(o.load === 'mb' ? [{ k: 'mb' as const }] : [])] }
    }
    case 'mountain': {
      const base: Pose = { x: 110, y: 151, t: 112, h: 104, an: T(155, G, -1), af: T(152, G, -1), ln: [-68, -68], lf: [-68, -68], fn: 12, ff: 12 }
      return { frames: [fr({ ...base, ln: [42, -48] }, 260), fr(base, 260), fr({ ...base, lf: [42, -48] }, 260), fr(base, 260)] }
    }
    case 'rollout': {
      const k: Pose = { x: 96, y: 132, t: 150, h: 160, an: T(122, G - 6, -1), af: T(120, G - 6, -1), ln: T(84, 180, 1), lf: T(82, 180, 1), fn: -150, ff: -150 }
      return { frames: [fr(k, 900, 100), fr({ ...k, x: 98, y: 156, t: 102, h: 100, an: T(176, G - 6, -1), af: T(174, G - 6, -1) }, 1000, 150)], props: [{ k: 'wheel' }] }
    }
    case 'toetouch': {
      const a = supine({ ln: [178, 178], lf: [176, 176], fn: 90, ff: 90, an: [178, 178], af: [176, 176] })
      return { frames: [fr(a, 700, 100), fr({ ...a, t: -128, h: -140, an: [150, 150], af: [148, 148] }, 600, 200)], props: [mat] }
    }
    case 'woodchop': {
      const a = frontStand({ ln: T(140, G), lf: T(100, G), an: T(150, 40, 1), af: T(142, 44, -1), t: 186 })
      return { view: 'front', frames: [fr(a, 700, 100), fr({ ...a, t: 176, an: T(108, 140, 1), af: T(100, 138, -1), y: 116 }, 700, 200)], props: [{ k: 'cable', x: 200, y: 20, colX: 210, hand: 'both' }] }
    }
    case 'cablecrunch': {
      const k: Pose = { x: 100, y: 136, t: 178, h: 178, rel: true, ...sym([150, -150]), ln: T(102, 180, 1), lf: T(99, 180, 1), fn: -150, ff: -150 }
      return { frames: [fr(k, 800, 100), fr({ ...k, t: 120, h: 130 }, 700, 300)], props: [{ k: 'cable', x: 118, y: 14, colX: 60, hand: 'both' }] }
    }
    case 'superman': {
      const a: Pose = { x: 104, y: 180, t: 90, h: 92, an: [90, 90], af: [88, 88], ln: [-90, -90], lf: [-88, -88], fn: -175, ff: -175 }
      return { frames: [fr(a, 800, 100), fr({ ...a, t: 100, h: 106, an: [104, 104], af: [102, 102], ln: [-100, -100], lf: [-98, -98] }, 700, 500)], props: [mat] }
    }
    case 'pallof': {
      // Standing side-on to a cable at chest height: press the handle straight out, hold, bring it back. The cable pulls
      // from the side; the body doesn't turn.
      const a: Pose = { ...stand(116), an: T(134, 84, -1), af: T(131, 85, -1) }
      return { frames: [fr(a, 900, 150), fr({ ...a, an: [92, 92], af: [90, 90] }, 900, 700)], props: [{ k: 'cable', x: 104, y: 80, colX: 96, hand: 'both' }] }
    }
    case 'backext': {
      const a: Pose = { x: 112, y: 122, t: 20, h: 10, ...sym([160, -120]), rel: true, ln: T(62, 176), lf: T(59, 176), fn: 0, ff: 0 }
      return { frames: [fr(a, 900, 100), fr({ ...a, t: 124, h: 126 }, 800, 300)], props: [{ k: 'bench', x: 104, y: 128, w: 26 }, { k: 'pad', dx: -2, dy: 8 }] }
    }
  }
  return { frames: [fr(supine(), 1000)] }
}

// Cardio, jumps, full body -----------------------------------------------------------------------------------------------------
export function cardio(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'jack'
  switch (kind) {
    case 'jack': {
      const a = frontStand({ ln: T(125, G), lf: T(115, G), an: [6, 4], af: [6, 4] })
      const b: Pose = { ...a, y: 106, ln: T(150, G), lf: T(90, G), an: [168, 174], af: [168, 174] }
      return { view: 'front', frames: [fr(a, 320, 40), fr(b, 320, 40)] }
    }
    case 'star': {
      const a: Pose = { x: 120, y: 132, t: 176, ln: T(130, G, 1), lf: T(110, G, 1), an: [20, 30], af: [20, 30] }
      const b: Pose = { x: 120, y: 92, t: 180, ln: T(150, G - 18), lf: T(90, G - 18), an: [140, 150], af: [140, 150] }
      return { view: 'front', frames: [fr(a, 380), fr(b, 380, 60)] }
    }
    case 'highknees': case 'run': case 'butt': {
      const butt = kind === 'butt'
      const base: Pose = { x: 120, y: 108, t: kind === 'run' ? 172 : 178, an: [-30, 60], af: [40, 140], ln: T(124, G), lf: [0, 0] }
      const kneeUp: Limb = butt ? [6, -150] : [92, 4]
      const a: Pose = { ...base, ln: T(122, G), lf: kneeUp, an: [40, 140], af: [-30, 60], ff: butt ? -120 : 60 }
      const b: Pose = { ...base, lf: T(119, G), ln: kneeUp, an: [-30, 60], af: [40, 140], fn: butt ? -120 : 60 }
      const props: Prop[] = kind === 'run' && !o.outdoor ? [{ k: 'treadmill', x: 60, w: 130 }] : []
      if (o.walk) {
        const wa: Pose = { ...base, t: 179, an: [-16, -6], af: [16, 30], ln: T(138, G), lf: T(104, G - 4), ff: 40 }
        return { frames: [fr(wa, 520), fr({ ...wa, an: [16, 30], af: [-16, -6], ln: T(104, G - 4), lf: T(138, G), fn: 40, ff: 90 }, 520)] }
      }
      const ms = o.fast ? 190 : 300
      return { frames: [fr(a, ms), fr(b, ms)], props }
    }
    case 'skip': {
      const a: Pose = { ...stand(), an: [16, 70], af: [12, 66] }
      const ms = o.fast ? 170 : 260
      return { frames: [fr(a, ms), fr({ ...a, y: o.fast ? 96 : 100, ln: T(124, G - (o.fast ? 12 : 8)), lf: T(121, G - (o.fast ? 12 : 8)), fn: 50, ff: 50 }, ms)], props: [{ k: 'rope' }] }
    }
    case 'burpee': {
      const st = stand()
      const sq: Pose = { x: 104, y: 146, t: 124, h: 140, an: T(148, G, -1), af: T(145, G, -1), ...feet() }
      const pl: Pose = { x: 110, y: 151, t: 112, h: 104, an: T(155, G, -1), af: T(152, G, -1), ln: [-68, -68], lf: [-68, -68], fn: 12, ff: 12 }
      const jump: Pose = { ...st, y: 92, ln: T(124, G - 16), lf: T(121, G - 16), fn: 40, ff: 40, an: [176, 180], af: [174, 178] }
      if (o.load === 'db') {
        // Devil press: burpee onto the dumbbells, then swing them overhead in one go.
        const hingeDb: Pose = { x: 96, y: 136, t: 116, h: 140, an: [0, 0], af: [0, 0], ...feet() }
        const top: Pose = { ...st, an: [178, 180], af: [176, 178] }
        return { frames: [fr(st, 300), fr(sq, 320), fr(pl, 380, 100), fr(sq, 320), fr(hingeDb, 300), fr(top, 420, 200)], props: [{ k: 'db' }] }
      }
      return { frames: [fr(st, 300), fr(sq, 320), fr(pl, 380, 100), fr(sq, 320), fr(jump, 320)] }
    }
    case 'burpeebroad': {
      // A burpee, then a jump forward, over and over.
      const sq: Pose = { x: 96, y: 146, t: 124, h: 140, an: T(140, G, -1), af: T(137, G, -1), ...feet(92) }
      const pl: Pose = { x: 102, y: 151, t: 112, h: 104, an: T(147, G, -1), af: T(144, G, -1), ln: [-68, -68], lf: [-68, -68], fn: 12, ff: 12 }
      const load: Pose = { x: 70, y: 140, t: 130, h: 150, an: [-40, -30], af: [-42, -32], ln: T(94, G), lf: T(91, G) }
      const air: Pose = { x: 118, y: 104, t: 150, h: 160, an: [130, 140], af: [128, 138], ln: [80, 10], lf: [76, 6] }
      const land: Pose = { x: 150, y: 140, t: 140, h: 156, an: [80, 90], af: [78, 88], ln: T(174, G), lf: T(171, G) }
      return { frames: [fr(sq, 320), fr(pl, 380, 80), fr(sq, 320), fr(load, 260), fr(air, 300), fr(land, 380, 150)] }
    }
    case 'ski': {
      // Ski erg: arms high, then drive the handles down to the thighs with a hip hinge and a soft knee bend.
      const top: Pose = { ...stand(112), an: [150, 160], af: [146, 156] }
      const bottom: Pose = { x: 102, y: 122, t: 136, h: 150, an: [-4, 0], af: [-6, -2], ln: T(118, G), lf: T(115, G) }
      return { frames: [fr(top, 600, 120), fr(bottom, 520, 160)], props: [{ k: 'ski', x: 176 }] }
    }
    case 'sledpull': {
      // Facing the sled, leaning back, pulling the rope in hand over hand.
      const a: Pose = { x: 100, y: 124, t: 202, h: 192, an: T(150, 110, -1), af: [100, 100], ln: T(140, G), lf: T(88, G), fn: 70 }
      return { frames: [fr(a, 380), fr({ ...a, an: [100, 100], af: T(148, 112, -1) }, 380)], props: [{ k: 'sledx', x: 196, rope: 1 }] }
    }
    case 'bike': {
      const cx = 132, cy = 158, r = 13
      const pt = (deg: number): Limb => ({ x: cx + r * Math.sin((deg * Math.PI) / 180), y: cy - r * Math.cos((deg * Math.PI) / 180), s: 1 })
      const base: Pose = { x: 112, y: 116, t: 148, h: 160, an: T(152, 104, -1), af: T(150, 105, -1), ln: pt(0), lf: pt(180), fn: 100, ff: 100 }
      return { frames: [0, 90, 180, 270].map((d) => fr({ ...base, ln: pt(d), lf: pt(d + 180) }, 260)), props: [{ k: 'bike', sx: 112, sy: 118, cx, cy }] }
    }
    case 'elliptical': {
      // Feet on pedals that travel in an oval, hands on the moving handles: near hand forward as the near foot goes back.
      const cx = 124, cy = G - 15, rx = 15, ry = 5
      const pt = (deg: number): Limb => ({ x: cx + rx * Math.cos((deg * Math.PI) / 180), y: cy + ry * Math.sin((deg * Math.PI) / 180), s: 1 })
      const base: Pose = { x: 117, y: 102, t: 178, h: 182, an: T(150, 94, -1), af: T(148, 95, -1), ln: pt(0), lf: pt(180), fn: 96, ff: 96 }
      return {
        frames: [0, 90, 180, 270].map((d) => {
          const c = Math.cos((d * Math.PI) / 180)
          return fr({ ...base, y: 102 - 1.5 * Math.sin((d * Math.PI) / 180), ln: pt(d), lf: pt(d + 180), an: T(150 - 9 * c, 94, -1), af: T(148 + 9 * c, 95, -1) }, 340)
        }),
        props: [{ k: 'elliptical', x: 62, hx: 176, hy: 66 }],
      }
    }
    case 'row': {
      const catchP: Pose = { x: 100, y: 164, t: 140, h: 150, an: T(150, 150, -1), af: T(148, 151, -1), ln: T(150, 172), lf: T(147, 172), fn: 110, ff: 110 }
      const drive: Pose = { x: 70, y: 164, t: 198, h: 192, an: T(76, 140, -1), af: T(73, 141, -1), ln: T(150, 172), lf: T(147, 172), fn: 110, ff: 110 }
      return { frames: [fr(catchP, 500), fr(drive, 700, 100)], props: [{ k: 'rower' }] }
    }
    case 'stairs': {
      const a: Pose = { x: 120, y: 108, t: 172, an: T(150, 104, -1), af: T(148, 105, -1), ln: T(130, 160), lf: T(124, G - 8) }
      return { frames: [fr(a, 450), fr({ ...a, ln: T(130, G - 8), lf: T(124, 160) }, 450)], props: [{ k: 'stepper', x: 84 }] }
    }
    case 'bear': {
      const a: Pose = { x: 100, y: 140, t: 100, h: 104, an: T(146, G, -1), af: T(143, G, -1), ln: T(82, G), lf: T(79, G), fn: 30, ff: 30 }
      return { frames: [fr({ ...a, an: T(154, G, -1), lf: T(86, G) }, 400), fr({ ...a, af: T(152, G, -1), ln: T(88, G) }, 400)] }
    }
    case 'skater': {
      const a = frontStand({ x: 140, y: 126, t: 170, ln: T(146, G, 1), lf: [-30, -60], an: [40, 70], af: [-30, -20] })
      const b = frontStand({ x: 100, y: 126, t: 190, lf: T(94, G, 1), ln: [30, 60], an: [-30, -20], af: [40, 70] })
      return { view: 'front', frames: [fr(a, 420, 120), fr(b, 420, 120)] }
    }
    case 'tuck': {
      const st: Pose = { ...stand(), an: [20, 30], af: [16, 26] }
      const air: Pose = { ...st, y: 84, ln: [120, 0], lf: [116, -4], an: [70, 120], af: [66, 116] }
      return { frames: [fr({ ...st, y: 120, t: 160, x: 112 }, 300), fr(air, 300, 60), fr(st, 300)] }
    }
    case 'broad': {
      const sq: Pose = { x: 70, y: 140, t: 130, h: 150, an: [-40, -30], af: [-42, -32], ln: T(94, G), lf: T(91, G) }
      const air: Pose = { x: 118, y: 104, t: 150, h: 160, an: [130, 140], af: [128, 138], ln: [80, 10], lf: [76, 6] }
      const land: Pose = { x: 150, y: 140, t: 140, h: 156, an: [80, 90], af: [78, 88], ln: T(174, G), lf: T(171, G) }
      return { frames: [fr({ ...stand(80), an: [20, 20], af: [18, 18] }, 300), fr(sq, 300), fr(air, 300), fr(land, 400, 200), fr({ ...stand(160), an: [3, 0], af: [-3, 0] }, 1)] }
    }
    case 'box': return stepUp({ kind: 'box' })
    case 'ropes': {
      const a: Pose = { x: 108, y: 132, t: 160, h: 170, an: [60, 90], af: [40, 70], ln: T(134, G), lf: T(131, G) }
      return { frames: [fr(a, 220), fr({ ...a, an: [40, 70], af: [60, 90] }, 220)], props: [{ k: 'ropes', x: 226 }] }
    }
    case 'box-shadow': case 'boxing': {
      const g: Pose = { x: 116, y: 110, t: 176, h: 178, an: [30, 160], af: [40, 170], ln: T(134, G), lf: T(100, G) }
      return { frames: [fr(g, 300, 100), fr({ ...g, an: [90, 90] }, 180, 60), fr(g, 250, 100), fr({ ...g, t: 172, af: [92, 92] }, 180, 60)] }
    }
    case 'slam': {
      const up: Pose = { ...stand(), y: 104, ln: T(124, G - 4), lf: T(121, G - 4), fn: 70, ff: 70, an: [176, 176], af: [174, 174] }
      const down: Pose = { x: 100, y: 140, t: 126, h: 140, an: [20, 20], af: [18, 18], ...feet() }
      return { frames: [fr(up, 400, 100), fr(down, 300, 200)], props: [{ k: 'mb' }] }
    }
    case 'wallball': {
      const bot: Pose = { x: 100, y: 146, t: 138, h: 160, rel: true, ...sym(HOLD.goblet), ...feet() }
      const top: Pose = { ...stand(), y: 104, ln: T(124, G - 4), lf: T(121, G - 4), fn: 70, ff: 70, an: [168, 172], af: [166, 170] }
      return { frames: [fr(bot, 500, 100), fr(top, 380, 120), fr({ ...stand(), rel: true, ...sym(HOLD.goblet) }, 400)], props: [{ k: 'mb' }] }
    }
    case 'farmer': {
      const a: Pose = { ...stand(), an: [0, 0], af: [0, 0] }
      if (o.load === 'bag') {
        const h: Pose = { ...a, rel: true, ...sym(HOLD.chest) }
        return { frames: [fr({ ...h, ln: T(132, G), lf: [-14, -6], ff: 70 }, 420), fr({ ...h, ln: [-14, -6], lf: T(129, G), fn: 70 }, 420)], props: [{ k: 'bag' }] }
      }
      return { frames: [fr({ ...a, ln: T(132, G), lf: [-14, -6], ff: 70 }, 380), fr({ ...a, ln: [-14, -6], lf: T(129, G), fn: 70 }, 380)], props: [{ k: (o.load as string) === 'kb' ? 'kb' : 'db' }] }
    }
    case 'sled': {
      const a: Pose = { x: 110, y: 126, t: 128, h: 140, an: [96, 110], af: [94, 108], ln: T(128, G), lf: [-50, -30], ff: 30 }
      const props: Prop[] = o.wall ? [{ k: 'wall', x: 192 }] : [{ k: 'sledx', x: 150, tall: 1 }]
      return { frames: [fr(a, o.wall ? 300 : 420), fr({ ...a, lf: T(125, G), ln: [-50, -30], fn: 30 }, o.wall ? 300 : 420)], props }
    }
  }
  return { frames: [fr(stand(), 1000)] }
}

// Olympic and kettlebell ---------------------------------------------------------------------------------------------------------
export function olympic(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'clean'
  const floor: Pose = { x: 94, y: 134, t: 114, h: 140, an: [0, 0], af: [0, 0], ...feet() }
  const ext: Pose = { ...stand(), y: 104, ln: T(124, G - 6), lf: T(121, G - 6), fn: 60, ff: 60, an: [10, 10], af: [8, 8], p: { lift: 5 } }
  const catchFront: Pose = { x: 104, y: 128, t: 160, h: 172, rel: true, ...sym(HOLD.front), ...feet() }
  const tool: Prop[] = [{ k: o.load === 'db' ? 'db' : o.load === 'kb' ? 'kb' : 'bb' }]
  if (kind === 'snatch') {
    const oh: Pose = { x: 100, y: 140, t: 150, h: 170, an: [190, 190], af: [188, 188], ...feet() }
    if (o.load === 'db' || o.load === 'kb') {
      // One arm: from between the feet to straight overhead.
      const low: Pose = { x: 96, y: 136, t: 118, h: 140, an: [0, 0], af: [-3, 0], ...feet() }
      return { frames: [fr(low, 500, 150), fr({ ...ext, af: [-3, 0] }, 280), fr({ ...stand(), y: 112, an: [182, 184], af: [-3, 0], ...feet() }, 700, 350)], props: tool }
    }
    return { frames: [fr(floor, 500, 200), fr(ext, 280), fr(oh, 300, 200), fr({ ...stand(), an: [180, 182], af: [178, 180] }, 700, 400)], props: tool }
  }
  if (kind === 'hang') {
    const hang: Pose = { x: 104, y: 118, t: 150, h: 160, an: [0, 0], af: [0, 0], ...feet() }
    return { frames: [fr({ ...stand(), an: [0, 0], af: [0, 0] }, 500, 150), fr(hang, 400, 100), fr(ext, 260), fr(catchFront, 300, 150), fr({ ...stand(), rel: true, ...sym(HOLD.front) }, 600, 400)], props: [{ k: 'bb' }] }
  }
  if (kind === 'jerk') {
    const rackP: Pose = { ...stand(), rel: true, ...sym(HOLD.front) }
    const split: Pose = { x: 118, y: 120, t: 180, h: 182, an: [180, 182], af: [178, 180], ln: T(150, G), lf: T(88, G - 4), ff: 30 }
    return { frames: [fr(floor, 500, 200), fr(ext, 280), fr(catchFront, 300, 150), fr(rackP, 500, 200), fr({ ...rackP, y: 116 }, 240), fr(split, 300, 300), fr({ ...stand(), an: [180, 182], af: [178, 180] }, 600, 300)], props: [{ k: 'bb' }] }
  }
  if (kind === 'kbclean') {
    const sw: Pose = { x: 104, y: 124, t: 136, h: 150, an: [-20, -20], af: [-22, -22], ...feet() }
    return { frames: [fr(sw, 500, 100), fr({ ...stand(), rel: true, an: [20, 160], af: [-3, 0] }, 450, 400)], props: [{ k: 'kb' }] }
  }
  return { frames: [fr(floor, 500, 200), fr(ext, 280), fr(catchFront, 300, 150), fr({ ...stand(), rel: true, ...sym(HOLD.front) }, 600, 400)], props: [{ k: 'bb' }] }
}

// Machines ------------------------------------------------------------------------------------------------------------------------
export function machine(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'legpress'
  switch (kind) {
    case 'legpress': {
      const sit: Pose = { x: 86, y: 150, t: -124, h: -126, an: [40, 60], af: [38, 58], ln: T(152, 112, 1), lf: T(149, 113, 1), fn: 145, ff: 145 }
      return { frames: [fr({ ...sit, ln: T(122, 132, 1), lf: T(119, 133, 1) }, 1000, 150), fr(sit, 900, 150)], props: [{ k: 'bench', x: 70, y: 156, w: 40, back: 64, a: -124 }, { k: 'sled', a: 125 }] }
    }
    case 'legext': {
      const s: Pose = { x: 104, y: 146, t: 186, h: 184, an: [10, 30], af: [10, 30], ln: [92, 2], lf: [90, 0] }
      return { frames: [fr(s, 800, 100), fr({ ...s, ln: [92, 92], lf: [90, 90] }, 700, 300)], props: [{ k: 'bench', x: 70, y: 152, w: 56, back: 58, a: 186 }, { k: 'pad', dx: 2, dy: 4 }] }
    }
    case 'hack': {
      // Leaning back on the sled's pad at 45°, feet on the platform: the hips travel down the rail, knees towards the chest.
      const t = 225
      const up: Pose = { x: 116, y: 120, t, h: t - 4, an: T(97, 98, -1), af: T(95, 99, -1), ln: T(166, G - 12), lf: T(163, G - 11), fn: 140, ff: 140 }
      const down: Pose = { ...up, x: 138, y: 142, an: T(119, 120, -1), af: T(117, 121, -1) }
      return { frames: [fr(up, 1000, 200), fr(down, 1000, 120)], props: [{ k: 'hack' }] }
    }
    case 'seatcurl': {
      // Seated, a pad on top of the thighs and one behind the ankles: legs straight out, then curl the heels down and under.
      const s: Pose = { x: 104, y: 146, t: 184, h: 184, an: [14, 40], af: [12, 38], ln: [92, 92], lf: [90, 90] }
      return { frames: [fr(s, 800, 100), fr({ ...s, ln: [92, -14], lf: [90, -16] }, 800, 300)], props: [{ k: 'bench', x: 70, y: 152, w: 56, back: 58, a: 186 }, { k: 'pad', at: 'thigh', dx: -9, dy: -8 }, { k: 'pad', dx: -2, dy: 7 }] }
    }
    case 'legcurl': {
      const p: Pose = { x: 96, y: 142, t: 90, h: 96, an: [20, 90], af: [18, 88], ln: [-90, -90], lf: [-88, -88], fn: -175, ff: -175 }
      return { frames: [fr(p, 800, 100), fr({ ...p, ln: [-90, 160], lf: [-88, 158] }, 700, 300)], props: [{ k: 'bench', x: 40, y: 150, w: 120 }, { k: 'pad', dx: -2, dy: -6 }] }
    }
    case 'abduction': {
      const s: Pose = { x: 120, y: 140, t: 180, ln: T(126, G - 2), lf: T(114, G - 2), an: [10, 10], af: [10, 10] }
      return { view: 'front', frames: [fr(s, 800, 100), fr({ ...s, ln: T(144, G - 4), lf: T(96, G - 4) }, 700, 300)] }
    }
    case 'pecdeck': return fly({ kind: 'fly' })
    case 'calf': return calfRaise({ seated: true })
  }
  return { frames: [fr(stand(), 1000)] }
}

// Stretching, mobility, yoga --------------------------------------------------------------------------------------------------------
const breathe = (p: Pose, d: Partial<Pose>, ms = 1800): Move['frames'] => [fr(p, ms), fr({ ...p, ...d }, ms)]
export function stretch(o: O = {}): Move {
  const kind = (o.kind as string) ?? 'hamstring'
  const mat: Prop = { k: 'mat', x: 30, w: 170 }
  switch (kind) {
    case 'hamstring': {
      const p: Pose = { x: 96, y: 178, t: 120, h: 112, an: [92, 92], af: [90, 90], ln: [92, 92], lf: [90, 90], fn: 170, ff: 170 }
      return { frames: breathe(p, { t: 110, h: 102, an: [98, 98], af: [96, 96] }), props: [mat] }
    }
    case 'forwardfold': {
      const p: Pose = { x: 112, y: 112, t: 40, h: 14, an: T(130, 172, -1), af: T(127, 173, -1), ...feet() }
      return { frames: [fr({ ...stand(), an: [178, 180], af: [176, 178] }, 1100, 300), fr(p, 1400, 900)] }
    }
    case 'quad': {
      const p: Pose = { ...stand(), an: [-40, 10], af: [176, 180], lf: [-10, 170], ff: 180 }
      return { frames: breathe(p, { af: [172, 176] }) }
    }
    case 'hipflexor': {
      const p: Pose = { x: 116, y: 138, t: 182, h: 182, rel: true, ...sym([10, 30]), ln: T(148, G), lf: T(80, 180, 1), ff: -150 }
      return { frames: breathe(p, { x: 120, y: 140, t: 186 }), props: [mat] }
    }
    case 'child': {
      const p: Pose = { x: 74, y: 160, t: 104, h: 104, an: [94, 92], af: [92, 90], ln: T(100, 180, 1), lf: T(97, 180, 1), fn: -175, ff: -175 }
      return { frames: breathe(p, { y: 162, t: 100 }), props: [mat] }
    }
    case 'catcow': {
      const p: Pose = { x: 96, y: 144, t: 92, h: 70, an: T(146, G, 1), af: T(143, G, 1), ln: T(70, 180, 1), lf: T(67, 180, 1), fn: -150, ff: -150 }
      return { frames: [fr(p, 1400, 200), fr({ ...p, y: 138, t: 100, h: 140 }, 1400, 200)], props: [mat] }
    }
    case 'thoracic': {
      // On hands and knees: the far hand behind the head, then the elbow and arm open up to the ceiling, eyes following.
      const p: Pose = { x: 96, y: 144, t: 92, h: 84, an: T(146, G, 1), af: [100, 230], ln: T(70, 180, 1), lf: T(67, 180, 1), fn: -150, ff: -150 }
      return { frames: [fr(p, 1100, 200), fr({ ...p, t: 96, h: 150, af: [178, 178] }, 1100, 600)], props: [{ k: 'mat', x: 30, w: 170 }] }
    }
    case 'ankle': {
      // Half-kneeling, front foot flat: rock the front knee forward over the toes, heel down, then back.
      const p: Pose = { x: 114, y: 138, t: 182, h: 182, an: T(150, 128, -1), af: T(148, 129, -1), ln: T(150, G), lf: T(80, 180, 1), ff: -150 }
      return { frames: [fr(p, 900, 200), fr({ ...p, x: 126, y: 140, t: 176, an: T(164, 130, -1), af: T(162, 131, -1) }, 900, 400)], props: [{ k: 'mat', x: 30, w: 170 }] }
    }
    case 'ninety': {
      // Seated, hands behind: both knees swing from one side to the other (90/90), the chest tall.
      const mid: Pose = { x: 100, y: 176, t: 182, h: 184, an: T(80, G, 1), af: T(78, G, 1), ln: T(146, G), lf: T(142, G) }
      return {
        frames: [fr(mid, 700, 100), fr({ ...mid, h: 176, ln: [96, -72], lf: T(142, G) }, 900, 500), fr(mid, 700, 100), fr({ ...mid, h: 192, ln: T(146, G), lf: [94, -74] }, 900, 500)],
        props: [{ k: 'mat', x: 30, w: 170 }],
      }
    }
    case 'cobra': {
      const p: Pose = { x: 96, y: 178, t: 90, h: 92, an: T(146, G, 1), af: T(143, G, 1), ln: [-90, -90], lf: [-88, -88], fn: -175, ff: -175 }
      return { frames: [fr(p, 1200, 200), fr({ ...p, t: 122, h: 140 }, 1200, 800)], props: [mat] }
    }
    case 'downdog': {
      const p: Pose = { x: 100, y: 100, t: 44, h: 24, an: T(156, G, -1), af: T(153, G, -1), ln: T(56, G), lf: T(53, G), fn: 80, ff: 80 }
      return { frames: breathe(p, { y: 98 }), props: [mat] }
    }
    case 'chest': {
      const p: Pose = { ...stand(), an: [-40, -30], af: [-42, -32] }
      return { frames: breathe(p, { an: [-56, -44], af: [-58, -46] }) }
    }
    case 'crossbody': {
      const p = frontStand({ an: T(104, 76, 1), af: [30, 150] })
      return { view: 'front', frames: breathe(p, { an: T(100, 76, 1) }) }
    }
    case 'tricepsstretch': {
      const p = frontStand({ an: [176, -10], af: [150, 210] })
      return { view: 'front', frames: breathe(p, { an: [180, -14] }) }
    }
    case 'calf': {
      const p: Pose = { x: 110, y: 112, t: 160, h: 166, an: T(166, 72, -1), af: T(163, 73, -1), ln: T(132, G), lf: T(72, G), ff: 100 }
      return { frames: breathe(p, { x: 112, t: 158 }), props: [{ k: 'wall', x: 172 }] }
    }
    case 'figure4': {
      const p = supine({ ln: [150, 40], lf: [170, 90], fn: 175, ff: 175, an: [150, 150], af: [148, 148] })
      return { frames: breathe(p, { lf: [176, 96], ln: [156, 44] }), props: [mat] }
    }
    case 'butterfly': {
      const p: Pose = { x: 120, y: 174, t: 180, an: T(126, 180, 1), af: T(114, 180, -1), ln: [78, -92], lf: [78, -92] }
      return { view: 'front', frames: breathe(p, { ln: [84, -90], lf: [84, -90] }), props: [mat] }
    }
    case 'twist': {
      const p: Pose = { x: 100, y: 176, t: 182, h: 200, an: T(132, 132, -1), af: [-60, -40], ln: [140, 20], lf: [92, 92] }
      return { frames: breathe(p, { h: 210 }), props: [mat] }
    }
    case 'worldsgreatest': {
      const p: Pose = { x: 110, y: 140, t: 120, h: 130, an: T(150, G, -1), af: [180, 180], ln: T(146, G), lf: T(62, G - 4), ff: 30 }
      return { frames: [fr({ ...p, af: T(147, G, -1) }, 900, 150), fr(p, 900, 600)] }
    }
    case 'neck': {
      const p = frontStand({ h: 200 })
      return { view: 'front', frames: [fr(p, 1200, 400), fr({ ...p, h: 160 }, 1200, 400)] }
    }
    case 'armcircles': {
      const a = frontStand()
      return { view: 'front', frames: [0, 90, 180, 270].map((d) => fr({ ...a, an: [90 + 14 * Math.sin((d * Math.PI) / 180), 90 + 14 * Math.sin((d * Math.PI) / 180)], af: [90 + 14 * Math.sin((d * Math.PI) / 180), 90 + 14 * Math.sin((d * Math.PI) / 180)], y: 108 + 0 * d }, 220)) }
    }
    case 'legswing': {
      const a: Pose = { ...stand(), an: [0, 0], af: [-30, 40] }
      return { frames: [fr({ ...a, ln: [60, 50] }, 450), fr({ ...a, ln: [-40, -30] }, 450)], props: [{ k: 'wall', x: 70 }] }
    }
    case 'foamquad': {
      const p: Pose = { x: 110, y: 168, t: 96, h: 100, an: [0, 90], af: [0, 90], ln: [-86, -86], lf: [-84, -84], fn: -175, ff: -175 }
      return { frames: [fr(p, 900), fr({ ...p, x: 124 }, 900)], props: [{ k: 'roller', at: 'thigh' }] }
    }
    case 'foamback': {
      const p: Pose = { x: 116, y: 164, t: -84, h: -70, rel: true, ...sym([160, -120]), ln: T(152, G), lf: T(149, G) }
      return { frames: [fr(p, 900), fr({ ...p, x: 124 }, 900)], props: [{ k: 'roller', at: 'back' }] }
    }
    case 'tree': {
      const p = frontStand({ lf: [40, -150], an: T(124, 40, 1), af: T(116, 40, -1) })
      return { view: 'front', frames: breathe(p, { y: 107 }) }
    }
    case 'warrior2': {
      const p = frontStand({ y: 128, ln: T(162, G, 1), lf: T(74, G), an: [90, 90], af: [90, 90], h: 186 })
      return { view: 'front', frames: breathe(p, { y: 129.5 }) }
    }
    case 'chair': {
      const p: Pose = { x: 104, y: 136, t: 154, h: 166, an: [168, 170], af: [166, 168], ...feet() }
      return { frames: breathe(p, { y: 137.5 }) }
    }
    case 'boat': {
      const p: Pose = { x: 106, y: 176, t: -146, h: -152, an: [96, 96], af: [94, 94], ln: [132, 132], lf: [130, 130], fn: 200, ff: 200 }
      return { frames: breathe(p, { t: -144 }), props: [mat] }
    }
    case 'sun': {
      const st = stand()
      const up: Pose = { ...st, t: 186, h: 192, an: [182, 182], af: [180, 180] }
      const fold: Pose = { x: 112, y: 112, t: 40, h: 14, an: T(130, 172, -1), af: T(127, 173, -1), ...feet() }
      const plankP: Pose = { x: 110, y: 151, t: 112, h: 104, an: T(155, G, -1), af: T(152, G, -1), ln: [-68, -68], lf: [-68, -68], fn: 12, ff: 12 }
      const cobraP: Pose = { x: 98, y: 176, t: 120, h: 138, an: T(146, G, 1), af: T(143, G, 1), ln: [-90, -90], lf: [-88, -88], fn: -175, ff: -175 }
      const dog: Pose = { x: 100, y: 100, t: 44, h: 24, an: T(156, G, -1), af: T(153, G, -1), ln: T(56, G), lf: T(53, G), fn: 80, ff: 80 }
      return { frames: [fr(st, 700, 200), fr(up, 700, 200), fr(fold, 800, 200), fr(plankP, 800, 200), fr(cobraP, 800, 300), fr(dog, 800, 400), fr(fold, 800, 200), fr(up, 700, 200)], props: [mat] }
    }
  }
  return { frames: [fr(stand(), 1000)] }
}

export const PATTERNS: Record<string, (o: O) => Move> = {
  squat, sumoSquat, hinge, lunge, stepUp, bridge, calfRaise, pushup, plank, benchPress, fly, press, dip, row, pullUp, curl, triceps, raise, facePull, core, cardio, olympic, machine, stretch,
}

/** The move for an exercise's animation spec: { m: pattern, o: options }. */
export function moveFor(spec: { m: string; o?: O } | undefined): Move | null {
  if (!spec) return null
  const f = PATTERNS[spec.m]
  return f ? f(spec.o ?? {}) : null
}
