import { useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { Notice } from './controls'

// Scans the door QR with the phone's camera, inside the app (an installed iPhone app keeps its own sign-in, so the
// camera app's link would open signed out). Uses the browser's own QR reader where there is one, else jsQR.

const DOOR = /\/door\/([A-Za-z0-9]{12,40})(?:[?#].*)?$/

export function DoorScanner({ onClose }: { onClose?: () => void }) {
  const { t } = useTranslation()
  const navigate = useNavigate()
  const video = useRef<HTMLVideoElement>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let stream: MediaStream | null = null
    let stop = false
    let raf = 0
    const canvas = document.createElement('canvas')
    const ctx = canvas.getContext('2d', { willReadFrequently: true })
    type Detector = { detect: (s: CanvasImageSource) => Promise<{ rawValue: string }[]> }
    const W = window as unknown as { BarcodeDetector?: new (o: { formats: string[] }) => Detector }
    const detector: Detector | null = W.BarcodeDetector ? new W.BarcodeDetector({ formats: ['qr_code'] }) : null
    let jsqr: ((d: Uint8ClampedArray, w: number, h: number) => { data: string } | null) | null = null
    const found = (text: string) => {
      const m = DOOR.exec(text.trim())
      if (!m) return false
      stop = true
      onClose?.()
      navigate(`/door/${m[1]}`, { state: { inApp: true } })
      return true
    }
    const tick = async () => {
      if (stop) return
      const v = video.current
      if (v && v.readyState >= 2 && ctx) {
        const w = v.videoWidth, h = v.videoHeight
        const scale = Math.min(1, 640 / Math.max(w, h))
        canvas.width = Math.round(w * scale); canvas.height = Math.round(h * scale)
        ctx.drawImage(v, 0, 0, canvas.width, canvas.height)
        try {
          if (detector) {
            const codes = await detector.detect(canvas)
            if (codes.some((c) => found(c.rawValue))) return
          } else {
            if (!jsqr) jsqr = (await import('jsqr')).default
            const img = ctx.getImageData(0, 0, canvas.width, canvas.height)
            const r = jsqr(img.data, img.width, img.height)
            if (r && found(r.data)) return
          }
        } catch { /* next frame */ }
      }
      raf = window.setTimeout(() => { void tick() }, 180) as unknown as number
    }
    ;(async () => {
      try {
        stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' }, audio: false })
        if (stop || !video.current) return
        video.current.srcObject = stream
        await video.current.play().catch(() => undefined)
        void tick()
      } catch { setError(t('door.noCamera')) }
    })()
    return () => { stop = true; window.clearTimeout(raf); stream?.getTracks().forEach((x) => x.stop()) }
  }, [navigate, onClose, t])

  return (
    <div className="flex flex-col items-center gap-3 pb-2 text-center">
      {error ? <Notice tone="error">{error}</Notice> : (
        <>
          <div className="relative aspect-square w-full max-w-[320px] overflow-hidden rounded-2xl bg-black">
            <video ref={video} className="h-full w-full object-cover" playsInline muted aria-label={t('door.scanning')} />
            <div aria-hidden="true" className="pointer-events-none absolute inset-[14%] rounded-2xl border-2 border-gold/80" />
          </div>
          <p className="m-0 max-w-[300px] text-[14px] text-muted">{t('door.scanSub')}</p>
        </>
      )}
    </div>
  )
}
