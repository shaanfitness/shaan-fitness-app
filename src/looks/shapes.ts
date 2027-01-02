/** A closed wavy loop around a circle: the lines of a muggu. */
export const loop = (R: number, A: number, n: number, ph: number) => {
  let d = ''
  for (let i = 0; i <= 420; i++) { const a = (i / 420) * 2 * Math.PI, r = R + A * Math.sin(n * a + ph); d += `${i ? 'L' : 'M'}${(Math.cos(a) * r).toFixed(1)} ${(Math.sin(a) * r).toFixed(1)}` }
  return d + 'Z'
}
export const LOOPS = [loop(348, 26, 21, 0), loop(348, 26, 21, Math.PI), loop(98, 9, 21, 0)]
