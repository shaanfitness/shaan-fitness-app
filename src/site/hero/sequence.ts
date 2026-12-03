// The recorded hero: the 3D logo animation as still frames along its scroll, at full quality (scripts/record-hero.py
// writes them to /hero/). Devices that can't run the live 3D (no WebGL 2, no graphics chip, or too slow to keep it
// smooth) get this instead, so every device shows the animation. Drawn on a plain 2D canvas, which every browser has.
// The frames arrive coarse to fine (every 8th first, then the ones in between), so scrolling works from the first
// second; the two nearest frames are blended, so the motion is smooth between them. Only a few frames are kept
// decoded at a time, so older phones don't run out of memory.

export interface Sequence {
  setProgress: (p: number) => void
  stop: () => void
}
interface Options {
  /** The first frame is on screen. */
  onReady: () => void
  /** The frames can't be loaded at all (offline): the flat logo stays. */
  onFail: () => void
}
interface Index { frames: number; v?: number; sets: Record<string, { width: number; height: number }> }

const KEEP = 10            // decoded frames kept at a time
const PARALLEL = 4         // downloads at a time

export function startSequence(canvas: HTMLCanvasElement, opts: Options): Sequence | null {
  const ctx = canvas.getContext('2d', { alpha: false })
  if (!ctx) return null
  let stopped = false, ready = false
  let n = 0, set = 'landscape'
  let urls: (string | null)[] = []
  const imgs = new Map<number, HTMLImageElement>()      // decoded, most recently used last
  let target = 0, prog = 0, raf = 0, last = 0, drawn = -1

  const fit = () => {
    const dpr = Math.min(window.devicePixelRatio || 1, 2)
    const w = Math.max(1, Math.round(canvas.clientWidth * dpr)), h = Math.max(1, Math.round(canvas.clientHeight * dpr))
    if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; drawn = -1 }
  }

  // A frame ready to draw now, or null (it is then decoded for the next draw).
  const image = (i: number): HTMLImageElement | null => {
    const url = urls[i]
    if (!url) return null
    let img = imgs.get(i)
    if (img) { imgs.delete(i); imgs.set(i, img); return img.complete && img.naturalWidth ? img : null }
    img = new Image()
    img.decoding = 'async'
    img.onload = () => { if (!stopped) { drawn = -1; kick() } }
    img.src = url
    imgs.set(i, img)
    while (imgs.size > KEEP) {
      const [old, oldImg] = imgs.entries().next().value as [number, HTMLImageElement]
      imgs.delete(old)
      oldImg.onload = null
      oldImg.removeAttribute('src')
    }
    return null
  }
  // The nearest frame that has arrived, looking both ways from i.
  const nearest = (i: number) => {
    for (let d = 0; d < n; d++) {
      if (i - d >= 0 && urls[i - d]) return i - d
      if (i + d < n && urls[i + d]) return i + d
    }
    return -1
  }
  const cover = (img: HTMLImageElement, alpha: number) => {
    const cw = canvas.width, ch = canvas.height, iw = img.naturalWidth, ih = img.naturalHeight
    const s = Math.max(cw / iw, ch / ih)
    const w = iw * s, h = ih * s
    ctx.globalAlpha = alpha
    // Centred across; down the screen the logo sits in the upper part of the portrait frames, so keep the top.
    ctx.drawImage(img, (cw - w) / 2, set === 'portrait' ? Math.min(0, (ch - h) * 0.3) : (ch - h) / 2, w, h)
  }
  const draw = () => {
    fit()
    const f = prog * (n - 1)
    const a = nearest(Math.floor(f)), b = nearest(Math.ceil(f))
    if (a < 0) return
    const key = Math.round(f * 100)
    if (key === drawn) return
    const ia = image(a), ib = b !== a && b >= 0 ? image(b) : null
    if (!ia) return
    ctx.globalAlpha = 1
    ctx.fillStyle = '#040406'
    ctx.fillRect(0, 0, canvas.width, canvas.height)
    cover(ia, 1)
    if (ib && b > a) cover(ib, (f - a) / (b - a))
    ctx.globalAlpha = 1
    drawn = ib || b === a ? key : -1
    if (!ready) { ready = true; opts.onReady() }
  }
  // Follows the scroll smoothly, like the live 3D.
  const loop = (now: number) => {
    raf = 0
    if (stopped) return
    const dt = last ? Math.min(0.1, (now - last) / 1000) : 0.016
    last = now
    prog += (target - prog) * (1 - Math.exp(-dt * 6))
    if (Math.abs(target - prog) < 0.0005) prog = target
    draw()
    if (prog !== target || drawn === -1) raf = requestAnimationFrame(loop)
    else last = 0
  }
  const kick = () => { if (!raf && !stopped) raf = requestAnimationFrame(loop) }

  const load = async () => {
    try {
      const index = (await (await fetch('/hero/index.json', { cache: 'no-cache' })).json()) as Index
      const v = index.v ? `?v=${index.v}` : ''
      n = index.frames
      // Portrait frames for screens taller than wide (phones, tablets held upright), landscape for the rest.
      set = window.innerWidth / window.innerHeight < 0.9 && index.sets.portrait ? 'portrait' : 'landscape'
      urls = new Array(n).fill(null)
      const order: number[] = []
      for (const step of [n - 1, 8, 4, 2, 1]) for (let i = 0; i < n; i += step) if (!order.includes(i)) order.push(i)
      if (!order.includes(n - 1)) order.splice(1, 0, n - 1)
      let next = 0
      const worker = async () => {
        while (!stopped && next < order.length) {
          const i = order[next++]
          try {
            const r = await fetch(`/hero/${set}/${String(i).padStart(3, '0')}.webp${v}`)
            if (!r.ok) continue
            urls[i] = URL.createObjectURL(await r.blob())
            drawn = -1
            kick()
          } catch { /* that frame is skipped; its neighbours stand in */ }
        }
      }
      // The first frame on its own, so the page shows the logo as soon as possible.
      next = 1
      const r0 = await fetch(`/hero/${set}/000.webp${v}`)
      if (!r0.ok) throw new Error('no frames')
      urls[0] = URL.createObjectURL(await r0.blob())
      kick()
      await Promise.all(Array.from({ length: PARALLEL }, worker))
    } catch {
      if (!stopped && !ready) opts.onFail()
    }
  }
  const onResize = () => { drawn = -1; kick() }
  window.addEventListener('resize', onResize)
  void load()

  return {
    setProgress: (p: number) => { target = Math.min(1, Math.max(0, p)); kick() },
    stop: () => {
      stopped = true
      if (raf) cancelAnimationFrame(raf)
      window.removeEventListener('resize', onResize)
      imgs.forEach((img) => img.removeAttribute('src'))
      imgs.clear()
      urls.forEach((u) => u && URL.revokeObjectURL(u))
    },
  }
}
