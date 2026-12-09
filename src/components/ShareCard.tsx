import { useEffect, useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../auth'
import { addStory, socialPost, uploadSocialPhoto } from '../db/social'
import { haptic } from '../lib/haptics'
import { Notice } from './controls'
import { Icon, Sheet } from './ui'
import { useToast } from './toast'

// Share to the community in one tap (stage 1): a finished workout, a personal best, the Day score or a before-and-after
// becomes a picture card in the app's own colours, drawn on the phone, then posted to the feed or added as a story.

export type CardData =
  | { kind: 'workout'; title: string; stats: [string, string][]; lines: string[] }
  | { kind: 'best'; name: string; what: string }
  | { kind: 'day'; score: number; rings: [string, number][]; date: string }
  | { kind: 'beforeAfter'; a: string; b: string; aLabel: string; bLabel: string; change: string }

const W = 1080; const H = 1350
const css = (name: string, fallback: string) => getComputedStyle(document.documentElement).getPropertyValue(name).trim() || fallback

function loadImage(src: string) {
  return new Promise<HTMLImageElement>((ok, fail) => {
    const img = new Image()
    img.crossOrigin = 'anonymous'
    img.onload = () => ok(img)
    img.onerror = () => fail(new Error('The photo could not be loaded'))
    img.src = src
  })
}
function cover(ctx: CanvasRenderingContext2D, img: HTMLImageElement, x: number, y: number, w: number, h: number) {
  const s = Math.max(w / img.width, h / img.height)
  const sw = w / s; const sh = h / s
  ctx.drawImage(img, (img.width - sw) / 2, (img.height - sh) / 2, sw, sh, x, y, w, h)
}
function fit(ctx: CanvasRenderingContext2D, text: string, max: number, size: number, weight: string, family: string) {
  let s = size
  do { ctx.font = `${weight} ${s}px ${family}`; s -= 4 } while (ctx.measureText(text).width > max && s > 24)
}

/** Draws the card and returns it as a JPEG file. */
export async function drawCard(d: CardData, footer: string, words: { workout: string; best: string }): Promise<File> {
  await document.fonts?.ready
  const c = document.createElement('canvas'); c.width = W; c.height = H
  const ctx = c.getContext('2d')!
  const ground = css('--color-ground', '#0A1020'); const surface = css('--color-surface-2', '#16213A')
  const accent = css('--color-gold', '#E63946'); const ink = css('--color-ink', '#F2F4F8'); const muted = css('--color-muted', '#A3AEC2')
  const display = css('--font-display', 'sans-serif'); const sans = css('--font-sans', 'sans-serif')
  ctx.fillStyle = ground; ctx.fillRect(0, 0, W, H)
  try {
    const glow = ctx.createRadialGradient(W * 0.85, H * 0.1, 40, W * 0.85, H * 0.1, W * 0.9)
    glow.addColorStop(0, /^#[0-9a-f]{6}$/i.test(accent) ? `${accent}55` : 'rgba(255,255,255,.12)'); glow.addColorStop(1, 'rgba(0,0,0,0)')
    ctx.fillStyle = glow; ctx.fillRect(0, 0, W, H)
  } catch { /* a colour the canvas can't read: no glow */ }
  if (!ctx.roundRect) (ctx as unknown as { roundRect: (x: number, y: number, w: number, h: number) => void }).roundRect = (x, y, w, h) => ctx.rect(x, y, w, h)
  ctx.fillStyle = accent; ctx.fillRect(80, 96, 120, 10)
  ctx.textBaseline = 'alphabetic'

  if (d.kind === 'beforeAfter') {
    const [a, b] = await Promise.all([loadImage(d.a), loadImage(d.b)])
    const top = 170; const h = 920; const w = (W - 80 * 2 - 24) / 2
    ;[[a, 80, d.aLabel], [b, 80 + w + 24, d.bLabel]].forEach(([img, x, label]) => {
      ctx.save(); ctx.beginPath(); ctx.roundRect(x as number, top, w, h, 28); ctx.clip()
      cover(ctx, img as HTMLImageElement, x as number, top, w, h); ctx.restore()
      ctx.fillStyle = 'rgba(0,0,0,.6)'; ctx.beginPath(); ctx.roundRect((x as number) + 24, top + 24, 230, 64, 32); ctx.fill()
      ctx.fillStyle = '#fff'; ctx.font = `700 30px ${sans}`; ctx.fillText(label as string, (x as number) + 48, top + 67)
    })
    ctx.fillStyle = ink; fit(ctx, d.change, W - 160, 64, '800', display); ctx.fillText(d.change, 80, 1170)
  } else if (d.kind === 'best') {
    ctx.fillStyle = muted; ctx.font = `600 40px ${sans}`; ctx.fillText(words.best, 80, 260)
    ctx.fillStyle = ink; fit(ctx, d.name, W - 160, 96, '800', display); ctx.fillText(d.name, 80, 420)
    ctx.fillStyle = accent; fit(ctx, d.what, W - 160, 150, '800', display); ctx.fillText(d.what, 80, 640)
  } else if (d.kind === 'day') {
    ctx.fillStyle = muted; ctx.font = `600 40px ${sans}`; ctx.fillText(d.date.toUpperCase(), 80, 230)
    const cx = W / 2; const cy = 600
    d.rings.forEach(([, v], i) => {
      const r = 330 - i * 70
      ctx.lineWidth = 46; ctx.lineCap = 'round'
      ctx.strokeStyle = surface; ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2); ctx.stroke()
      ctx.strokeStyle = i === 0 ? accent : i === 1 ? ink : muted
      ctx.beginPath(); ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * Math.max(0.01, Math.min(1, v / 100))); ctx.stroke()
    })
    ctx.fillStyle = ink; ctx.textAlign = 'center'; ctx.font = `800 150px ${display}`; ctx.fillText(String(d.score), cx, cy + 50)
    ctx.textAlign = 'left'
    d.rings.forEach(([label, v], i) => {
      const x = 80 + i * ((W - 160) / 3)
      ctx.fillStyle = i === 0 ? accent : i === 1 ? ink : muted; ctx.font = `800 64px ${display}`; ctx.fillText(`${Math.round(v)}`, x, 1080)
      ctx.fillStyle = muted; ctx.font = `600 34px ${sans}`; ctx.fillText(label, x, 1130)
    })
  } else {
    ctx.fillStyle = muted; ctx.font = `600 40px ${sans}`; ctx.fillText(words.workout, 80, 230)
    ctx.fillStyle = ink; fit(ctx, d.title, W - 160, 110, '800', display); ctx.fillText(d.title, 80, 360)
    d.stats.forEach(([v, l], i) => {
      const x = 80 + i * ((W - 160) / d.stats.length)
      ctx.fillStyle = accent; ctx.font = `800 120px ${display}`; ctx.fillText(v, x, 560)
      ctx.fillStyle = muted; ctx.font = `600 36px ${sans}`; ctx.fillText(l, x, 615)
    })
    ctx.fillStyle = ink; ctx.font = `500 42px ${sans}`
    d.lines.slice(0, 6).forEach((ln, i) => { fit(ctx, ln, W - 160, 42, '500', sans); ctx.fillText(ln, 80, 760 + i * 70) })
  }
  ctx.fillStyle = muted; ctx.font = `600 34px ${sans}`; ctx.fillText(footer, 80, H - 90)
  try { const logo = await loadImage('/logo-mark-240.png'); ctx.drawImage(logo, W - 80 - 140, H - 80 - 140, 140, 140) } catch { /* no logo: the card still works */ }
  const blob = await new Promise<Blob>((ok, fail) => c.toBlob((b) => (b ? ok(b) : fail(new Error('The card could not be made'))), 'image/jpeg', 0.92))
  return new File([blob], `shaan-${d.kind}.jpg`, { type: 'image/jpeg' })
}

/** A button that opens the share sheet for a card. */
export function ShareButton({ card, className = 'btn btn-sm', label }: { card: CardData | null; className?: string; label?: string }) {
  const { t } = useTranslation()
  const [open, setOpen] = useState(false)
  if (!card) return null
  return (
    <>
      <button type="button" className={className} onClick={() => setOpen(true)} data-share={card.kind} aria-label={label || t('share.button')}><Icon name="share" size={15} />{label ?? t('share.button')}</button>
      <Sheet open={open} onClose={() => setOpen(false)} title={t('share.title')}>
        {open && <ShareBody card={card} onDone={() => setOpen(false)} />}
      </Sheet>
    </>
  )
}

function ShareBody({ card, onDone }: { card: CardData; onDone: () => void }) {
  const { t } = useTranslation()
  const me = useMe()
  const qc = useQueryClient()
  const toast = useToast()
  const [file, setFile] = useState<File | null>(null)
  const [url, setUrl] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [caption, setCaption] = useState('')
  const key = JSON.stringify(card)
  useEffect(() => {
    let gone = false; let link: string | null = null
    drawCard(card, 'Shaan Fitness · Kakinada', { workout: t('share.cardWorkout'), best: t('share.cardBest') }).then((f) => { if (gone) return; link = URL.createObjectURL(f); setFile(f); setUrl(link) })
      .catch((e: Error) => !gone && setError(e.message))
    return () => { gone = true; if (link) URL.revokeObjectURL(link) }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key])
  const go = useMutation({
    mutationFn: async (where: 'post' | 'story') => {
      if (!file) throw new Error(t('share.notReady'))
      const photo = await uploadSocialPhoto(me.studioId, file)
      return where === 'post' ? socialPost(me.studioId, caption.trim(), [photo]) : addStory(me.studioId, photo, caption.trim())
    },
    onSuccess: (r, where) => {
      haptic('success')
      qc.invalidateQueries({ queryKey: ['social-feed'] }); qc.invalidateQueries({ queryKey: ['story-rings'] })
      toast(r.status === 'active' ? t(where === 'post' ? 'share.posted' : 'share.storied') : t('share.waiting'))
      onDone()
    },
    onError: (e: Error) => setError(e.message),
  })
  return (
    <div className="flex flex-col gap-3" data-share-sheet>
      <div className="overflow-hidden rounded-2xl border border-line bg-surface-2">
        {url ? <img src={url} alt={t('share.preview')} className="block aspect-[4/5] w-full" data-share-preview /> : <div className="aspect-[4/5] w-full animate-pulse" />}
      </div>
      <div className="flex flex-col gap-1">
        <label className="self-start text-left text-[13px] font-semibold" htmlFor="share-caption">{t('share.caption')}</label>
        <textarea id="share-caption" className="input" rows={2} maxLength={500} value={caption} onChange={(e) => setCaption(e.target.value)} />
      </div>
      {error && <Notice tone="error">{error}</Notice>}
      <div className="grid grid-cols-2 gap-2">
        <button type="button" className="btn-gold" disabled={!file || go.isPending} onClick={() => go.mutate('post')} data-share-post>{t('share.post')}</button>
        <button type="button" className="btn" disabled={!file || go.isPending} onClick={() => go.mutate('story')} data-share-story>{t('share.story')}</button>
      </div>
    </div>
  )
}
