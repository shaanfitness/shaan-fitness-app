import { useEffect, useRef, useState } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../auth'
import type { Food } from '../db/training'
import { addPackagedFood, barcodeOk, foodByBarcode, lookupBarcode, type OffProduct } from '../db/health'
import { Field, Notice, TextInput } from './controls'
import { Icon, Loading } from './ui'
import { haptic } from '../lib/haptics'

// Packaged foods: scan the barcode (the phone's camera; the numbers can be typed if the camera can't read it). A product
// already on the gym's list is used at once; one Open Food Facts knows is shown to add; anything else is added from its
// label. A packaged food can't be added without its barcode.

type Detector = { detect: (v: HTMLVideoElement) => Promise<{ rawValue: string }[]> }
const FORMATS = ['ean_13', 'ean_8', 'upc_a']

export function BarcodeScanner({ onCode }: { onCode: (code: string) => void }) {
  const { t } = useTranslation()
  const video = useRef<HTMLVideoElement>(null)
  const hasCamera = typeof navigator !== 'undefined' && typeof navigator.mediaDevices?.getUserMedia === 'function'
  const [mode, setMode] = useState<'camera' | 'type'>(hasCamera ? 'camera' : 'type')
  const [error, setError] = useState<string | null>(null)
  const [typed, setTyped] = useState('')
  const done = useRef(false)
  useEffect(() => {
    if (mode !== 'camera') return
    let stop = () => {}
    let alive = true
    const found = (raw: string) => {
      const code = raw.replace(/\D/g, '')
      if (done.current || !barcodeOk(code)) return
      done.current = true
      haptic('success')
      stop()
      onCode(code)
    }
    ;(async () => {
      try {
        const W = window as unknown as { BarcodeDetector?: { new (o: { formats: string[] }): Detector; getSupportedFormats?: () => Promise<string[]> } }
        const native = W.BarcodeDetector && (await W.BarcodeDetector.getSupportedFormats?.())?.includes('ean_13')
        if (native && W.BarcodeDetector) {
          const stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment', width: { ideal: 1280 } }, audio: false })
          if (!alive) { stream.getTracks().forEach((x) => x.stop()); return }
          stop = () => stream.getTracks().forEach((x) => x.stop())
          const v = video.current!
          v.srcObject = stream
          await v.play()
          const det = new W.BarcodeDetector({ formats: FORMATS })
          const loop = async () => {
            if (!alive || done.current) return
            try { const r = await det.detect(v); if (r[0]) found(r[0].rawValue) } catch { /* next frame */ }
            setTimeout(loop, 180)
          }
          loop()
        } else {
          // Phones without a built-in barcode reader (iPhone Safari): ZXing, loaded only now.
          const [{ BrowserMultiFormatReader }, { BarcodeFormat, DecodeHintType }] = await Promise.all([import('@zxing/browser'), import('@zxing/library')])
          const hints = new Map([[DecodeHintType.POSSIBLE_FORMATS, [BarcodeFormat.EAN_13, BarcodeFormat.EAN_8, BarcodeFormat.UPC_A]]])
          const reader = new BrowserMultiFormatReader(hints, { delayBetweenScanAttempts: 150 })
          const controls = await reader.decodeFromConstraints({ video: { facingMode: 'environment' }, audio: false }, video.current!, (res) => { if (res) found(res.getText()) })
          stop = () => controls.stop()
          if (!alive) stop()
        }
      } catch (e) {
        setError((e as Error).name === 'NotAllowedError' ? t('scan.denied') : t('scan.noCamera'))
        setMode('type')
      }
    })()
    return () => { alive = false; stop() }
  }, [mode, onCode, t])
  const submit = () => {
    const code = typed.replace(/\D/g, '')
    if (!barcodeOk(code)) return setError(t('scan.badCode'))
    haptic('success')
    onCode(code)
  }
  return (
    <div className="flex flex-col gap-3" data-scanner>
      {mode === 'camera' ? (
        <>
          <div className="relative overflow-hidden rounded-[20px] bg-black" style={{ aspectRatio: '4 / 3' }}>
            <video ref={video} className="h-full w-full object-cover" muted playsInline autoPlay />
            <div aria-hidden="true" className="pointer-events-none absolute inset-x-[12%] top-1/2 h-[34%] -translate-y-1/2 rounded-2xl border-2 border-gold/80 shadow-[0_0_0_9999px_rgba(0,0,0,.35)]" />
            <div aria-hidden="true" className="scan-line pointer-events-none absolute inset-x-[14%] top-1/2 h-0.5 bg-gold/80" />
          </div>
          <p className="m-0 text-center text-[13px] text-muted">{t('scan.point')}</p>
          <button type="button" className="link-btn self-center text-[13px]" onClick={() => setMode('type')}>{t('scan.typeInstead')}</button>
        </>
      ) : (
        <div className="flex flex-col gap-3" onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); submit() } }}>
          <Field label={t('scan.digits')} id="bc-digits" hint={t('scan.digitsHint')}>
            <TextInput id="bc-digits" inputMode="numeric" autoComplete="off" value={typed} onChange={(v) => { setTyped(v); setError(null) }} maxLength={16} />
          </Field>
          <button type="button" className="btn-gold" onClick={submit}>{t('scan.find')}</button>
          {hasCamera && <button type="button" className="link-btn self-start text-[13px]" onClick={() => { setError(null); setMode('camera') }}>{t('scan.useCamera')}</button>}
        </div>
      )}
      {error && <Notice tone="error">{error}</Notice>}
    </div>
  )
}

const n = (v: string) => (v.trim() === '' || Number.isNaN(Number(v)) ? null : Number(v))

/** Scan → the food (from the gym's list, from Open Food Facts, or added from the label). */
export function BarcodeAdd({ onFood }: { onFood: (f: Food) => void }) {
  const { t } = useTranslation()
  const me = useMe()
  const qc = useQueryClient()
  const [code, setCode] = useState<string | null>(null)
  const [state, setState] = useState<'scan' | 'looking' | 'off' | 'form'>('scan')
  const [off, setOff] = useState<OffProduct | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [f, setF] = useState({ name: '', brand: '', unit: 'g' as 'g' | 'ml' | 'piece', basis: '100' as '100' | 'serving', serving: '', calories: '', protein: '', carbs: '', fats: '', fibre: '', veg: true })
  const done = async (food: Food) => { await qc.invalidateQueries({ queryKey: ['pick-foods'] }); await qc.invalidateQueries({ queryKey: ['foods-pick'] }); onFood(food) }
  const got = async (c: string) => {
    setCode(c); setState('looking'); setError(null)
    try {
      const mine = await foodByBarcode(me.studioId, c)
      if (mine) return done(mine)
      const p = await lookupBarcode(c)
      if (p.found && p.per100?.calories != null) { setOff(p); setState('off'); return }
      setF((x) => ({ ...x, name: p.name ?? '', brand: p.brand ?? '', unit: p.unit ?? 'g' }))
      setState('form')
    } catch (e) { setError((e as Error).message); setState('form') }
  }
  const addOff = async () => {
    if (!off || !code) return
    setBusy(true); setError(null)
    try {
      const food = await addPackagedFood({
        barcode: code, name: off.name || t('scan.product'), brand: off.brand || undefined, unit: off.unit ?? 'g', basis: '100',
        serving_qty: off.serving_qty ?? null, serving_label: off.serving_label ?? null, calories: off.per100!.calories!, protein: off.per100?.protein ?? 0,
        carbs: off.per100?.carbs ?? 0, fats: off.per100?.fats ?? 0, fibre: off.per100?.fibre ?? 0, is_veg: off.veg ?? true, source: 'off', image_url: off.image ?? null,
      })
      haptic('success'); await done(food)
    } catch (e) { setError((e as Error).message) } finally { setBusy(false) }
  }
  const addLabel = async () => {
    if (!code) return
    setError(null)
    if (!f.name.trim()) return setError(t('scan.needName'))
    if (n(f.calories) === null) return setError(t('scan.needKcal'))
    if (f.basis === 'serving' && f.unit !== 'piece' && !(n(f.serving)! > 0)) return setError(t('scan.needServing'))
    setBusy(true)
    try {
      const food = await addPackagedFood({
        barcode: code, name: f.name.trim(), brand: f.brand.trim() || undefined, unit: f.unit, basis: f.unit === 'piece' ? '100' : f.basis, serving_qty: n(f.serving),
        calories: n(f.calories)!, protein: n(f.protein) ?? 0, carbs: n(f.carbs) ?? 0, fats: n(f.fats) ?? 0, fibre: n(f.fibre) ?? 0, is_veg: f.veg, source: 'member',
      })
      haptic('success'); await done(food)
    } catch (e) { setError((e as Error).message) } finally { setBusy(false) }
  }
  if (state === 'scan') return <BarcodeScanner onCode={got} />
  if (state === 'looking') return <div className="flex flex-col items-center gap-2 py-6"><Loading /><p className="m-0 text-[13px] text-muted">{t('scan.looking', { code })}</p></div>
  if (state === 'off' && off) {
    const p = off.per100!
    return (
      <div className="flex flex-col gap-4" data-off-product>
        <div className="card flex gap-3 p-3">
          {off.image && <img src={off.image} alt="" className="h-20 w-20 shrink-0 rounded-xl bg-white object-contain" loading="lazy" />}
          <div className="min-w-0">
            <div className="text-[16px] leading-snug font-bold">{[off.brand, off.name].filter(Boolean).join(' ') || t('scan.product')}</div>
            <div className="text-[12px] text-muted">{[off.pack, code].filter(Boolean).join(' · ')}</div>
          </div>
        </div>
        <dl className="m-0 grid grid-cols-5 gap-1.5 text-center" aria-label={t('scan.per100', { unit: off.unit ?? 'g' })}>
          {([['calories', 'kcal'], ['protein', 'g'], ['carbs', 'g'], ['fats', 'g'], ['fibre', 'g']] as const).map(([k, u]) => (
            <div key={k} className="rounded-xl bg-surface-2 px-1 py-2"><dt className="text-[11px] text-muted">{t(`own.${k === 'calories' ? 'kcal' : k}`, { defaultValue: k })}</dt><dd className="m-0 text-[15px] font-bold tabular-nums">{p[k] ?? '–'}<span className="text-[10px] font-normal text-muted"> {u}</span></dd></div>
          ))}
        </dl>
        <p className="m-0 text-[12px] text-muted">{t('scan.per100', { unit: off.unit ?? 'g' })}{off.serving_label ? ` · ${t('scan.serving', { s: off.serving_label })}` : ''} · {t('scan.fromOff')}</p>
        {error && <Notice tone="error">{error}</Notice>}
        <button type="button" className="btn-gold" disabled={busy} onClick={addOff} data-add-off>{busy ? t('own.saving') : t('scan.addThis')}</button>
        <button type="button" className="link-btn self-start text-[13px]" onClick={() => { setF((x) => ({ ...x, name: off.name ?? '', brand: off.brand ?? '' })); setState('form') }}>{t('scan.wrong')}</button>
      </div>
    )
  }
  const set = (k: keyof typeof f) => (v: string) => setF((x) => ({ ...x, [k]: v }))
  return (
    <div className="flex flex-col gap-4" data-label-form>
      <Notice>{t('scan.notFound', { code })}</Notice>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label={t('scan.name')} id="pf-name" required><TextInput id="pf-name" value={f.name} onChange={set('name')} maxLength={80} /></Field>
        <Field label={t('scan.brand')} id="pf-brand"><TextInput id="pf-brand" value={f.brand} onChange={set('brand')} maxLength={50} /></Field>
      </div>
      <div className="flex flex-col gap-2">
        <span className="text-[13px] font-semibold">{t('scan.measured')}</span>
        <div className="flex flex-wrap gap-1.5" role="group" aria-label={t('scan.measured')}>
          {(['g', 'ml', 'piece'] as const).map((u) => (
            <button key={u} type="button" aria-pressed={f.unit === u} onClick={() => setF((x) => ({ ...x, unit: u }))}
              className={`rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${f.unit === u ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t(`scan.unit.${u}`)}</button>
          ))}
        </div>
        {f.unit !== 'piece' && (
          <div className="flex flex-wrap gap-1.5" role="group" aria-label={t('scan.labelSays')}>
            {(['100', 'serving'] as const).map((b) => (
              <button key={b} type="button" aria-pressed={f.basis === b} onClick={() => setF((x) => ({ ...x, basis: b }))}
                className={`rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${f.basis === b ? 'border-gold text-gold' : 'border-line bg-surface text-muted'}`}>{b === '100' ? t('scan.per100short', { unit: f.unit }) : t('scan.perServing')}</button>
            ))}
          </div>
        )}
      </div>
      {f.unit !== 'piece' && (
        <Field label={t('scan.servingSize', { unit: f.unit })} id="pf-serv" hint={t('scan.servingHint')} required={f.basis === 'serving'}>
          <TextInput id="pf-serv" inputMode="decimal" value={f.serving} onChange={set('serving')} />
        </Field>
      )}
      <div className="grid grid-cols-2 gap-3">
        <Field label={t('food.calories')} id="pf-kcal" required><TextInput id="pf-kcal" inputMode="decimal" value={f.calories} onChange={set('calories')} /></Field>
        <Field label={t('food.protein')} id="pf-p"><TextInput id="pf-p" inputMode="decimal" value={f.protein} onChange={set('protein')} /></Field>
        <Field label={t('food.carbs')} id="pf-c"><TextInput id="pf-c" inputMode="decimal" value={f.carbs} onChange={set('carbs')} /></Field>
        <Field label={t('food.fats')} id="pf-f"><TextInput id="pf-f" inputMode="decimal" value={f.fats} onChange={set('fats')} /></Field>
        <Field label={t('scan.fibre')} id="pf-fi"><TextInput id="pf-fi" inputMode="decimal" value={f.fibre} onChange={set('fibre')} /></Field>
      </div>
      <label className="flex items-center gap-2 text-[14px] font-semibold"><input type="checkbox" className="check" checked={f.veg} onChange={(e) => setF((x) => ({ ...x, veg: e.target.checked }))} />{t('scan.veg')}</label>
      {error && <Notice tone="error">{error}</Notice>}
      <button type="button" className="btn-gold" disabled={busy} onClick={() => void addLabel()} data-add-label><Icon name="barcode" size={18} />{busy ? t('own.saving') : t('scan.addLabel')}</button>
      <p className="m-0 text-[12px] text-muted">{t('scan.shared')}</p>
    </div>
  )
}
