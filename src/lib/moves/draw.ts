import { GROUND, L, MUSCLE_PARTS, dir, solve, type Body, type Move, type Muscle, type Pose, type Prop } from './rig'

// The figure as SVG markup (classes .mv-* in styles.css colour it, so it follows the app's look).

type P = readonly [number, number]
const f1 = (n: number) => Math.round(n * 10) / 10
const line = (a: P, b: P, w: number, cls: string, extra = '') => `<line x1="${f1(a[0])}" y1="${f1(a[1])}" x2="${f1(b[0])}" y2="${f1(b[1])}" stroke-width="${w}" class="${cls}"${extra}/>`
const circ = (c: P, r: number, cls: string, extra = '') => `<circle cx="${f1(c[0])}" cy="${f1(c[1])}" r="${r}" class="${cls}"${extra}/>`
const rect = (x: number, y: number, w: number, h: number, rx: number, cls: string, extra = '') =>
  `<rect x="${f1(x)}" y="${f1(y)}" width="${f1(w)}" height="${f1(h)}" rx="${rx}" class="${cls}"${extra}/>`
const poly = (pts: P[], w: number, cls: string) => `<polyline points="${pts.map((p) => `${f1(p[0])},${f1(p[1])}`).join(' ')}" stroke-width="${w}" class="${cls}" fill="none"/>`
const mid = (a: P, b: P): P => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]
const num = (v: number | string | undefined, d: number) => (typeof v === 'number' ? v : d)

function propMarkup(pr: Prop, b: Body, pose: Pose, u: number, front: boolean): { back: string; front: string } {
  const pp = pose.p ?? {}
  const wN = b.arms[0].w, wF = b.arms[1].w
  const hands = mid(wN, wF)
  const g = (v: string | number | undefined, d: number) => (typeof v === 'string' ? pp[v] ?? d : num(v, d))
  switch (pr.k) {
    case 'db': {
      if (front) return { back: '', front: [wN, wF].map((w) => `${rect(w[0] - 9, w[1] - 3, 18, 6, 2, 'mv-prop')}${rect(w[0] - 11, w[1] - 5, 5, 10, 1.5, 'mv-prop-d')}${rect(w[0] + 6, w[1] - 5, 5, 10, 1.5, 'mv-prop-d')}`).join('') }
      return { back: circ(wF, 6.5, 'mv-prop-d mv-dim'), front: circ(wN, 7, 'mv-prop-d') + circ(wN, 2.2, 'mv-prop') }
    }
    case 'bb': case 'bbBack': case 'bbFront': {
      const at: P = pr.k === 'bbBack' ? [b.sh[0] - 4 * dir(pose.t)[1], b.sh[1] - 2] : pr.k === 'bbFront' ? [b.sh[0] + 5, b.sh[1] + 1] : hands
      if (front) {
        const y = at[1], cx = b.sh[0]
        return { back: '', front: line([cx - 62, y], [cx + 62, y], 3.5, 'mv-prop') + rect(cx - 66, y - 15, 8, 30, 2, 'mv-prop-d') + rect(cx + 58, y - 15, 8, 30, 2, 'mv-prop-d') }
      }
      return { back: '', front: circ(at, 16, 'mv-plate') + circ(at, 3, 'mv-prop') }
    }
    case 'kb': {
      const c: P = [hands[0], hands[1] + 11]
      return { back: '', front: `<path d="M${f1(hands[0] - 5)} ${f1(hands[1] + 5)} Q${f1(hands[0])} ${f1(hands[1] - 4)} ${f1(hands[0] + 5)} ${f1(hands[1] + 5)}" stroke-width="2.5" class="mv-prop" fill="none"/>` + circ(c, 9, 'mv-prop-d') }
    }
    case 'mb': {
      const c: P = [hands[0] + num(pr.dx, 0), hands[1] + num(pr.dy, 0)]
      return { back: '', front: circ(c, 10, 'mv-prop-d') + `<path d="M${f1(c[0] - 10)} ${f1(c[1])} H${f1(c[0] + 10)}" stroke-width="1.2" class="mv-prop"/>` }
    }
    case 'plate': return { back: '', front: circ(hands, 13, 'mv-plate') + circ(hands, 3, 'mv-prop') }
    case 'band': case 'cable': {
      const anchor: P = pr.anchor === 'feet' ? [b.legs[0].a[0] + 4, GROUND - 2] : [g(pr.x, 200), g(pr.y, 60)]
      const to = pr.hand === 'far' ? wF : pr.hand === 'both' ? hands : wN
      let s = pr.k === 'band' ? line(anchor, to, 3, 'mv-band') : line(anchor, to, 1.6, 'mv-prop')
      if (pr.k === 'cable') {
        const cx = num(pr.colX, anchor[0])
        s = rect(cx - 5, 30, 10, GROUND - 30, 2, 'mv-machine') + circ(anchor, 4, 'mv-prop-d') + s + rect(to[0] - 5, to[1] - 2, 10, 4, 2, 'mv-prop-d')
      } else s = s + circ(anchor, 2.5, 'mv-prop-d')
      return { back: pr.k === 'cable' ? s : '', front: pr.k === 'band' ? s : '' }
    }
    case 'bench': {
      const x = num(pr.x, 100), y = num(pr.y, 140), w = num(pr.w, 80), a = num(pr.a, 0)
      const back = num(pr.back, 0)   // a back rest of this length, at angle a (180 = upright; the torso's angle when lying back)
      if (pr.top) return { back: rect(x, y - 9, w, 18, 5, 'mv-machine'), front: '' }   // seen from above
      let s = rect(x, y, w, 7, 3, 'mv-machine') + line([x + 10, y + 7], [x + 10, GROUND], 4, 'mv-machine-l') + line([x + w - 10, y + 7], [x + w - 10, GROUND], 4, 'mv-machine-l')
      if (back) { const [ds, dc] = dir(a || 180); const p0: P = [x + 4, y + 2]; s += line(p0, [p0[0] + ds * back, p0[1] + dc * back], 8, 'mv-machine-l') }
      return { back: s, front: '' }
    }
    case 'bar': {
      const y = num(pr.y, 22), x1 = num(pr.x1, 70), x2 = num(pr.x2, 180)
      return { back: line([x1, y], [x2, y], 4, 'mv-machine-l') + line([x1, y], [x1, GROUND], 3, 'mv-machine-l mv-faint') + line([x2, y], [x2, GROUND], 3, 'mv-machine-l mv-faint'), front: '' }
    }
    case 'dipbars': {
      const y = num(pr.y, 100), x = num(pr.x, 118)
      return { back: line([x - 30, y], [x + 30, y], 4, 'mv-machine-l') + line([x + 22, y], [x + 22, GROUND], 4, 'mv-machine-l') + line([x - 22, y], [x - 22, GROUND], 4, 'mv-machine-l mv-faint'), front: '' }
    }
    case 'box': return { back: rect(num(pr.x, 150), num(pr.y, 150), num(pr.w, 44), GROUND - num(pr.y, 150), 3, 'mv-machine'), front: '' }
    case 'wall': return { back: line([num(pr.x, 60), 10], [num(pr.x, 60), GROUND], 6, 'mv-machine-l mv-faint'), front: '' }
    case 'ball': {
      const c: P = pr.at === 'hips' ? [b.hip[0] + num(pr.dx, 0), b.hip[1] + num(pr.dy, 22)] : pr.at === 'feet' ? [b.legs[0].a[0] + num(pr.dx, 0), b.legs[0].a[1] + num(pr.dy, 22)] : [num(pr.x, 120), num(pr.y, 160)]
      return { back: circ(c, num(pr.r, 26), 'mv-ball'), front: '' }
    }
    case 'roller': {
      const c: P = pr.at === 'thigh' ? [mid(b.legs[0].h, b.legs[0].k)[0], GROUND - 9] : pr.at === 'back' ? [mid(b.hip, b.sh)[0], GROUND - 9] : pr.at === 'calf' ? [mid(b.legs[0].k, b.legs[0].a)[0], GROUND - 9] : [num(pr.x, 120), GROUND - 9]
      return { back: circ(c, 9, 'mv-prop-d'), front: '' }
    }
    case 'mat': return { back: rect(num(pr.x, 40), GROUND - 3, num(pr.w, 160), 4, 2, 'mv-machine'), front: '' }
    case 'rope': {
      // The rope turns around the body once a loop.
      const ang = u * 360, cx = b.hip[0] + 2, cy = b.hip[1] - 14
      const [s, c] = dir(ang)
      const m: P = [cx + s * 12, cy + c * 90], hm = mid(wN, wF)
      const ctl: P = [2 * m[0] - hm[0], 2 * m[1] - hm[1]]   // so the rope's middle passes through m
      const d = `M${f1(wN[0])} ${f1(wN[1])} Q${f1(ctl[0])} ${f1(ctl[1])} ${f1(wF[0])} ${f1(wF[1])}`
      return { back: '', front: `<path d="${d}" stroke-width="1.8" class="mv-prop" fill="none"/>` }
    }
    case 'ropes': {
      const ax = num(pr.x, 222), ay = GROUND - 4
      const wave = (w: P, ph: number) => {
        const pts: P[] = []
        for (let i = 0; i <= 10; i++) { const t = i / 10; pts.push([w[0] + (ax - w[0]) * t, w[1] + (ay - w[1]) * t + Math.sin((t * 3 - u * 2) * Math.PI * 2 + ph) * 7 * (1 - t * 0.6)]) }
        return poly(pts, 2.5, 'mv-band')
      }
      return { back: wave(wF, 1.2), front: wave(wN, 0) }
    }
    case 'treadmill': {
      const x = num(pr.x, 70), w = num(pr.w, 120)
      return { back: rect(x, GROUND - 8, w, 8, 4, 'mv-machine') + line([x + w - 6, GROUND - 8], [x + w + 6, 96], 5, 'mv-machine-l') + rect(x + w - 2, 90, 16, 7, 2, 'mv-machine'), front: '' }
    }
    case 'bike': {
      const sx = num(pr.sx, 112), sy = num(pr.sy, 118), cx = num(pr.cx, 128), cy = num(pr.cy, 158)
      return {
        back: line([sx, sy + 4], [cx, cy], 5, 'mv-machine-l') + line([cx + 10, cy], [cx + 40, 104], 5, 'mv-machine-l') + rect(sx - 10, sy, 22, 5, 2.5, 'mv-machine') +
          circ([cx + 42, cy + 8], 18, 'mv-machine-o') + line([cx - 30, GROUND], [cx + 60, GROUND], 5, 'mv-machine-l') + circ([cx, cy], 10, 'mv-machine-o'),
        front: '',
      }
    }
    case 'rower': {
      return { back: line([40, GROUND - 14], [210, GROUND - 14], 4, 'mv-machine-l') + circ([212, GROUND - 26], 16, 'mv-machine-o') + rect(b.hip[0] - 12, GROUND - 22, 24, 7, 3, 'mv-machine') + line([hands[0], hands[1]], [202, GROUND - 30], 1.4, 'mv-prop'), front: '' }
    }
    case 'sled': {
      // The leg press: a foot plate at the feet, square to the push, on a rail.
      const a = b.legs[0].a, d = num(pr.a, 125), [s, c] = dir(d), [ps, pc] = dir(d + 90)
      const plate: P = [a[0] + s * 6, a[1] + c * 6]
      return { back: line([plate[0] - s * 40, plate[1] - c * 40], [plate[0] + s * 50, plate[1] + c * 50], 3, 'mv-machine-l mv-faint') + line([plate[0] - ps * 16, plate[1] - pc * 16], [plate[0] + ps * 16, plate[1] + pc * 16], 7, 'mv-machine-l'), front: '' }
    }
    case 'pad': {
      const at = pr.at === 'thigh' ? b.legs[0].k : b.legs[0].a
      return { back: '', front: circ([at[0] + num(pr.dx, 0), at[1] + num(pr.dy, 0)], 6, 'mv-prop-d') }
    }
    case 'rack': return { back: line([num(pr.x, 160), 30], [num(pr.x, 160), GROUND], 5, 'mv-machine-l mv-faint') + line([num(pr.x, 160) - 14, num(pr.y, 70)], [num(pr.x, 160), num(pr.y, 70)], 4, 'mv-machine-l mv-faint'), front: '' }
    case 'wheel': return { back: '', front: circ([hands[0], GROUND - 9], 9, 'mv-prop-d') + circ([hands[0], GROUND - 9], 2.5, 'mv-prop') }
    case 'trx': return { back: line([num(pr.x, 210), 12], wN, 1.6, 'mv-prop') + line([num(pr.x, 210) - 2, 12], wF, 1.6, 'mv-prop mv-dim'), front: '' }
    case 'landmine': return { back: '', front: line([num(pr.x, 30), GROUND - 2], hands, 3.5, 'mv-prop') + circ(mid([num(pr.x, 30), GROUND - 2], hands), 12, 'mv-plate') }
    case 'bag': {
      // A sandbag: on the shoulders (at: 'sh') or held at the chest.
      const c: P = pr.at === 'sh' ? [b.sh[0] - 9, b.sh[1] + 4] : [hands[0] - 4, hands[1]]
      return { back: '', front: rect(c[0] - 17, c[1] - 8, 34, 16, 7, 'mv-prop-d') + line([c[0] - 9, c[1] - 8], [c[0] - 9, c[1] + 8], 1.2, 'mv-prop') + line([c[0] + 9, c[1] - 8], [c[0] + 9, c[1] + 8], 1.2, 'mv-prop') }
    }
    case 'ski': {
      // A ski erg: a tall column with a fan at the top and two handles on cords.
      const x = num(pr.x, 176)
      return {
        back: rect(x - 6, 26, 12, GROUND - 26, 3, 'mv-machine') + circ([x, 34], 10, 'mv-machine-o') + rect(x - 18, GROUND - 6, 36, 6, 2, 'mv-machine')
          + line([x - 3, 38], wF, 1.3, 'mv-prop mv-dim') + line([x - 3, 38], wN, 1.4, 'mv-prop'),
        front: '',
      }
    }
    case 'sledx': {
      // A push-and-pull sled with plates, on the floor; a rope to the hands when pulled.
      const x = num(pr.x, 186)
      const up = pr.tall ? 82 : 62
      let s = rect(x, GROUND - 12, 50, 12, 3, 'mv-machine') + line([x + 8, GROUND - 12], [x + 8, GROUND - up], 4, 'mv-machine-l') + line([x + 42, GROUND - 12], [x + 42, GROUND - up + 10], 4, 'mv-machine-l')
        + circ([x + 25, GROUND - 24], 12, 'mv-plate')
      if (pr.rope) s += poly([[x, GROUND - 8], [mid([x, GROUND - 8], hands)[0], mid([x, GROUND - 8], hands)[1] + 10], hands], 1.6, 'mv-prop')
      return { back: s, front: '' }
    }
    case 'elliptical': {
      // A cross-trainer: a long base, a flywheel at the back, a column at the front with two moving handles; pedal arms
      // from each foot to the flywheel.
      const x = num(pr.x, 62), hx = num(pr.hx, 176), hy = num(pr.hy, 66)
      const fly: P = [x + 14, GROUND - 20]
      const aN = b.legs[0].a, aF = b.legs[1].a
      return {
        back: rect(x, GROUND - 9, 140, 9, 4, 'mv-machine') + circ(fly, 15, 'mv-machine-o') + line([x + 128, GROUND - 9], [hx - 4, hy + 20], 6, 'mv-machine-l')
          + line([hx, hy], wF, 3, 'mv-machine-l mv-dim') + line(aF, fly, 3, 'mv-machine-l mv-dim'),
        front: line([hx, hy], wN, 3.2, 'mv-machine-l') + line(aN, fly, 3.2, 'mv-machine-l') + rect(aN[0] - 8, aN[1] + 2, 20, 4, 2, 'mv-machine'),
      }
    }
    case 'hack': {
      // A hack squat: the back pad along the torso, its rail behind, and the foot platform square to the rail.
      const [ts, tc] = dir(pose.t), [bs, bc] = dir(pose.t + 90)
      const pad0: P = [b.hip[0] + bs * 7 - ts * 4, b.hip[1] + bc * 7 - tc * 4], pad1: P = [b.sh[0] + bs * 7 + ts * 16, b.sh[1] + bc * 7 + tc * 16]
      const r0: P = [pad0[0] + bs * 9 - ts * 70, pad0[1] + bc * 9 - tc * 70], r1: P = [pad1[0] + bs * 9 + ts * 20, pad1[1] + bc * 9 + tc * 20]
      const a = b.legs[0].a
      const plate: P = [a[0] - ts * 6, a[1] - tc * 6]
      return {
        back: line(r0, r1, 4, 'mv-machine-l mv-faint') + line(pad0, pad1, 10, 'mv-machine-l') + line([plate[0] - bs * 18, plate[1] - bc * 18], [plate[0] + bs * 16, plate[1] + bc * 16], 7, 'mv-machine-l')
          + line([plate[0] + bs * 16, plate[1] + bc * 16], [plate[0] + bs * 16, GROUND], 4, 'mv-machine-l mv-faint'),
        front: '',
      }
    }
    case 'stepper': {
      const x = num(pr.x, 80)
      return { back: rect(x, GROUND - 12, 90, 12, 3, 'mv-machine') + line([x + 84, GROUND - 12], [x + 92, 92], 5, 'mv-machine-l'), front: '' }
    }
  }
  return { back: '', front: '' }
}

/** The figure at a pose: SVG inner markup. Muscles that work light up (primary bright, secondary soft). */
export function drawFigure(m: Move, pose: Pose, u: number, primary: Muscle[] = [], secondary: Muscle[] = []): string {
  const view = m.view ?? 'side'
  const b = solve(pose, view)
  const hot = new Set(primary.flatMap((x) => MUSCLE_PARTS[x] ?? []))
  const warm = new Set(secondary.flatMap((x) => MUSCLE_PARTS[x] ?? []))
  const cls = (part: string, base: string) => (hot.has(part as never) ? `${base} mv-hot` : warm.has(part as never) ? `${base} mv-warm` : base)
  const props = (m.props ?? []).map((pr) => propMarkup(pr, b, pose, u, view === 'front'))
  const out: string[] = []
  if (m.floor !== false) out.push(line([8, GROUND + 1], [232, GROUND + 1], 1.5, 'mv-ground'))
  out.push(...props.map((p) => p.back))
  const arm = (a: Body['arms'][number], dim: boolean) => line(a.s, a.e, 8, cls('ua', `mv-body${dim ? ' mv-dim' : ''}`)) + line(a.e, a.w, 7, cls('fa', `mv-body${dim ? ' mv-dim' : ''}`)) + circ(a.w, 3.6, `mv-fill${dim ? ' mv-dim' : ''}`)
  const leg = (l: Body['legs'][number], dim: boolean) => line(l.h, l.k, 10.5, cls('th', `mv-body${dim ? ' mv-dim' : ''}`)) + line(l.k, l.a, 8.5, cls('sh', `mv-body${dim ? ' mv-dim' : ''}`)) +
    line(l.heel, l.toe, 5.5, `mv-body${dim ? ' mv-dim' : ''}`)
  const torso = line(b.hip, b.sh, 13, cls('torso', 'mv-body'))
  const neckEnd: P = [b.sh[0] + (b.head[0] - b.sh[0]) * 0.45, b.sh[1] + (b.head[1] - b.sh[1]) * 0.45]
  const neck = line(b.sh, neckEnd, 6, cls('neck', 'mv-body'))
  const head = circ(b.head, L.headR, 'mv-fill')
  if (view === 'front') {
    out.push(leg(b.legs[0], false), leg(b.legs[1], false))
    out.push(line(b.legs[0].h, b.legs[1].h, 11, cls('hipj', 'mv-body')))
    out.push(torso, line(b.arms[0].s, b.arms[1].s, 9, 'mv-body'), neck, head)
    out.push(arm(b.arms[0], false), arm(b.arms[1], false))
    if (hot.has('delt')) out.push(circ(b.arms[0].s, 5.5, 'mv-spot'), circ(b.arms[1].s, 5.5, 'mv-spot'))
    else if (warm.has('delt')) out.push(circ(b.arms[0].s, 5, 'mv-spot mv-soft'), circ(b.arms[1].s, 5, 'mv-spot mv-soft'))
  } else {
    out.push(arm(b.arms[1], true), leg(b.legs[1], true))
    out.push(torso, neck, head)
    if (hot.has('hipj')) out.push(circ(b.hip, 6.5, 'mv-spot')); else if (warm.has('hipj')) out.push(circ(b.hip, 6, 'mv-spot mv-soft'))
    out.push(leg(b.legs[0], false), arm(b.arms[0], false))
    if (hot.has('delt')) out.push(circ(b.sh, 5.5, 'mv-spot')); else if (warm.has('delt')) out.push(circ(b.sh, 5, 'mv-spot mv-soft'))
  }
  out.push(...props.map((p) => p.front))
  return out.join('')
}
