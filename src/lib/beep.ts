// Short tones like the eSSL device's: two quick beeps when it refuses, one when it lets someone in. Best effort: a phone
// may keep sound off until the page has been tapped, and then it simply stays quiet.
let ctx: AudioContext | null = null

export function deviceBeep(kind: 'refuse' | 'accept') {
  try {
    const A = window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
    if (!A) return
    ctx = ctx ?? new A()
    if (ctx.state === 'suspended') void ctx.resume()
    const tones = kind === 'refuse' ? [[0, 0.12], [0.2, 0.12], [0.4, 0.12]] : [[0, 0.18]]
    for (const [at, len] of tones) {
      const o = ctx.createOscillator()
      const g = ctx.createGain()
      o.type = 'square'
      o.frequency.value = kind === 'refuse' ? 2300 : 1800
      g.gain.setValueAtTime(0.0001, ctx.currentTime + at)
      g.gain.exponentialRampToValueAtTime(0.18, ctx.currentTime + at + 0.01)
      g.gain.exponentialRampToValueAtTime(0.0001, ctx.currentTime + at + len)
      o.connect(g).connect(ctx.destination)
      o.start(ctx.currentTime + at)
      o.stop(ctx.currentTime + at + len + 0.02)
    }
  } catch { /* no sound on this phone */ }
}
