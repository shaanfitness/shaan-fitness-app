// Making a reel small on the phone before it's uploaded: at most 60 seconds, the long side at most 1280 px (720p), about
// 1.8 Mbps, as an .mp4 that every phone plays. Mediabunny reads the phone's own file (.mp4 or an iPhone .mov), and the
// browser's video encoder does the work, faster than the clip plays. A phone without that encoder sends the file as it
// is when it's already small enough. A still picture from the clip shows while the reel loads.

export const REEL_MAX_SECONDS = 60
const LONG = 1280
const SHORT = 720
const VIDEO_BPS = 1_800_000
const AUDIO_BPS = 96_000
const PLAIN_MAX = 30 * 1024 * 1024   // sent as it is only up to this size

export interface PackedVideo { blob: Blob; poster: Blob | null; width: number; height: number; duration: number; trimmed: boolean; packed: boolean }

const even = (n: number) => Math.max(2, Math.round(n / 2) * 2)

/** The clip's size and length, from the browser's own player. */
function probe(file: Blob): Promise<{ w: number; h: number; duration: number; el: HTMLVideoElement; url: string }> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file)
    const el = document.createElement('video')
    el.muted = true
    el.playsInline = true
    el.preload = 'auto'
    el.onloadedmetadata = () => resolve({ w: el.videoWidth, h: el.videoHeight, duration: Number.isFinite(el.duration) ? el.duration : 0, el, url })
    el.onerror = () => { URL.revokeObjectURL(url); reject(new Error('This video can’t be opened here. Try another clip.')) }
    el.src = url
  })
}

/** A still from about half a second in, as a small picture. */
async function still(file: Blob, maxW: number): Promise<Blob | null> {
  try {
    const { el, url, duration } = await probe(file)
    await new Promise<void>((res) => { el.onseeked = () => res(); el.currentTime = Math.min(0.5, Math.max(0, duration / 2)) })
    const scale = Math.min(1, maxW / Math.max(1, el.videoWidth))
    const c = document.createElement('canvas')
    c.width = even(el.videoWidth * scale)
    c.height = even(el.videoHeight * scale)
    c.getContext('2d')!.drawImage(el, 0, 0, c.width, c.height)
    URL.revokeObjectURL(url)
    return await new Promise<Blob | null>((res) => c.toBlob((b) => res(b), 'image/jpeg', 0.8))
  } catch { return null }
}

export async function packVideo(file: File, onProgress?: (share: number) => void): Promise<PackedVideo> {
  if (!file.type.startsWith('video/') && !/\.(mp4|mov|m4v|webm|3gp)$/i.test(file.name)) throw new Error('Choose a video.')
  let packedErr: unknown = null
  try {
    const mb = await import('mediabunny')
    const input = new mb.Input({ source: new mb.BlobSource(file), formats: mb.ALL_FORMATS })
    const vt = await input.getPrimaryVideoTrack()
    if (!vt) throw new Error('That file has no video in it.')
    const at = await input.getPrimaryAudioTrack()
    const total = await input.computeDuration()
    const end = Math.min(total, REEL_MAX_SECONDS)
    const dw = vt.displayWidth
    const dh = vt.displayHeight
    const scale = Math.min(1, LONG / Math.max(dw, dh), SHORT / Math.min(dw, dh))
    const width = even(dw * scale)
    const height = even(dh * scale)
    if (!(await mb.canEncodeVideo('avc', { width, height, bitrate: VIDEO_BPS }))) throw new Error('no H.264 encoder')
    let audio: Record<string, unknown> = { discard: true }
    if (at) {
      if (at.codec === 'aac') audio = {}                                                   // kept as it is
      else if (await mb.canEncodeAudio('aac', { bitrate: AUDIO_BPS })) audio = { codec: 'aac', bitrate: AUDIO_BPS }
      else if (await mb.canEncodeAudio('opus', { bitrate: AUDIO_BPS })) audio = { codec: 'opus', bitrate: AUDIO_BPS }
    }
    const output = new mb.Output({ format: new mb.Mp4OutputFormat({ fastStart: 'in-memory' }), target: new mb.BufferTarget() })
    const conversion = await mb.Conversion.init({
      input, output, showWarnings: false,
      video: { width, height, fit: 'fill', codec: 'avc', bitrate: VIDEO_BPS, frameRate: 30, keyFrameInterval: 2, forceTranscode: true },
      audio, trim: { start: 0, end },
    })
    if (!conversion.isValid) throw new Error('this clip can’t be converted here')
    conversion.onProgress = (p: number) => onProgress?.(Math.min(0.98, p))
    await conversion.execute()
    const buf = output.target.buffer
    if (!buf) throw new Error('nothing was made')
    const blob = new Blob([buf], { type: 'video/mp4' })
    onProgress?.(1)
    return { blob, poster: await still(blob, SHORT), width, height, duration: end, trimmed: total > REEL_MAX_SECONDS + 0.5, packed: true }
  } catch (e) { packedErr = e }

  // No encoder here: send the clip as it is if it's short and small enough.
  const meta = await probe(file)
  URL.revokeObjectURL(meta.url)
  if (meta.duration > REEL_MAX_SECONDS + 0.5) throw new Error(`Choose a clip up to ${REEL_MAX_SECONDS} seconds (this phone can’t shorten it here).`)
  if (file.size > PLAIN_MAX) throw new Error('This video is too big to send from this phone. Choose a shorter clip.')
  if (import.meta.env.DEV) console.info('reel sent as it is:', packedErr)
  onProgress?.(1)
  return { blob: file, poster: await still(file, SHORT), width: meta.w, height: meta.h, duration: meta.duration, trimmed: false, packed: false }
}
