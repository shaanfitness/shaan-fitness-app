// Pictures are made small before they are uploaded, without looking it: the longest side is brought down to what a
// phone or laptop screen can show sharp (2048 px for photos), with high-quality downscaling in halves, and saved as
// WebP (JPEG where the browser can't write WebP) at a quality where the difference can't be seen. A 4–6 MB phone photo
// becomes about 250–500 KB. Saving afresh also drops the photo's hidden details (GPS location, camera, time).
// PDFs and other files are left as they are.

export type ImageUse = 'photo' | 'avatar' | 'banner' | 'document'

const SIZES: Record<ImageUse, number> = { photo: 2048, avatar: 1080, banner: 2400, document: 2400 }
const QUALITY = { webp: 0.88, jpeg: 0.9 }

export interface Packed { blob: Blob; type: string; ext: 'webp' | 'jpg' | string; width?: number; height?: number }

const isImage = (b: Blob) => /^image\/(jpe?g|png|webp|heic|heif|avif|bmp)$/i.test(b.type) || (!b.type && b instanceof File && /\.(jpe?g|png|webp|heic|heif|avif|bmp)$/i.test(b.name))

async function decode(file: Blob): Promise<HTMLImageElement | ImageBitmap | null> {
  // An <img> turns the photo the way the camera held it (EXIF orientation) in every current browser.
  const url = URL.createObjectURL(file)
  try {
    const img = new Image()
    img.decoding = 'async'
    img.src = url
    await img.decode()
    return img
  } catch {
    return await createImageBitmap(file).catch(() => null)
  } finally {
    window.setTimeout(() => URL.revokeObjectURL(url), 1000)
  }
}

const dims = (i: HTMLImageElement | ImageBitmap) => ('naturalWidth' in i ? [i.naturalWidth, i.naturalHeight] : [i.width, i.height]) as [number, number]

function canvas(w: number, h: number) {
  const c = document.createElement('canvas')
  c.width = w; c.height = h
  const ctx = c.getContext('2d', { alpha: true })!
  ctx.imageSmoothingEnabled = true
  ctx.imageSmoothingQuality = 'high'
  return { c, ctx }
}

function encode(c: HTMLCanvasElement, type: string, q: number) {
  return new Promise<Blob | null>((ok) => c.toBlob((b) => ok(b), type, q))
}

/** The picture, made small for storage. Returns the original for files that aren't pictures (or can't be read). */
/** jpeg: always JPEG (the client's door photo must be a .jpg, as the server checks). */
export async function packImage(file: Blob, use: ImageUse = 'photo', opts: { jpeg?: boolean } = {}): Promise<Packed> {
  const fallbackExt = file instanceof File ? (file.name.split('.').pop() || 'bin').toLowerCase().replace(/[^a-z0-9]/g, '') : 'bin'
  if (typeof document === 'undefined' || !isImage(file) || /gif|svg/i.test(file.type)) return { blob: file, type: file.type, ext: fallbackExt }
  const img = await decode(file)
  if (!img) return { blob: file, type: file.type, ext: fallbackExt }
  const [w0, h0] = dims(img)
  const max = SIZES[use]
  const scale = Math.min(1, max / Math.max(w0, h0))
  const w = Math.max(1, Math.round(w0 * scale)), h = Math.max(1, Math.round(h0 * scale))
  // Down in halves, then to the final size: no shimmer on fine detail (hair, fabric, text on a document).
  let src: CanvasImageSource = img
  let sw = w0, sh = h0
  while (sw / 2 >= w * 1.5) {
    const half = canvas(Math.round(sw / 2), Math.round(sh / 2))
    half.ctx.drawImage(src, 0, 0, half.c.width, half.c.height)
    src = half.c; sw = half.c.width; sh = half.c.height
  }
  const out = canvas(w, h)
  if (file.type !== 'image/png') { out.ctx.fillStyle = '#fff'; out.ctx.fillRect(0, 0, w, h) }   // photos have no see-through parts
  out.ctx.drawImage(src, 0, 0, w, h)
  let blob = opts.jpeg ? null : await encode(out.c, 'image/webp', QUALITY.webp)
  let type = 'image/webp', ext: Packed['ext'] = 'webp'
  if (!blob || blob.type !== 'image/webp') {   // Safari writes PNG when asked for WebP
    const flat = canvas(w, h)   // JPEG has no see-through parts: on white
    flat.ctx.fillStyle = '#fff'; flat.ctx.fillRect(0, 0, w, h); flat.ctx.drawImage(out.c, 0, 0)
    blob = await encode(flat.c, 'image/jpeg', QUALITY.jpeg)
    type = 'image/jpeg'; ext = 'jpg'
  }
  if (!blob) return { blob: file, type: file.type, ext: fallbackExt }
  return { blob, type, ext, width: w, height: h }
}

/** A short line for the person: how much smaller it got. */
export const savedText = (before: number, after: number) =>
  before > after ? `${(before / 1048576).toFixed(1)} MB → ${Math.max(1, Math.round(after / 1024))} KB` : ''
