import { useEffect, useRef, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { myDetails, saveMyDetails, uploadSelfie, type MyDetails } from '../../db/access'
import { photoUrl } from '../../db/profile'
import { Field, Notice, RadioGroup, Select, TextInput } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading } from '../../components/ui'

// The client's details, needed before using the gym (the door check-in): a photo, date of birth, gender, address and an
// emergency contact. The app opens here until they are given; receipts, profile and notices stay open meanwhile.

const RELS = ['Parent', 'Spouse', 'Brother', 'Sister', 'Son', 'Daughter', 'Friend', 'Other'] as const

/** A photo from the camera or gallery, as a JPEG no larger than 900 px. */
async function shrink(file: File): Promise<Blob> {
  const img = await createImageBitmap(file).catch(() => null)
  if (!img) return file
  const scale = Math.min(1, 900 / Math.max(img.width, img.height))
  const c = document.createElement('canvas')
  c.width = Math.round(img.width * scale); c.height = Math.round(img.height * scale)
  c.getContext('2d')!.drawImage(img, 0, 0, c.width, c.height)
  return await new Promise<Blob>((ok) => c.toBlob((b) => ok(b ?? file), 'image/jpeg', 0.86))
}

export default function MemberDetails() {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['my-details'], queryFn: myDetails })
  if (q.isLoading) return <Loading />
  if (q.error) return <div className="p-6"><Notice tone="error">{(q.error as Error).message}</Notice></div>
  if (!q.data) return <div className="p-6"><Notice>{t('details.sub')}</Notice></div>
  return <DetailsForm d={q.data} />
}

function DetailsForm({ d }: { d: MyDetails }) {
  const { t } = useTranslation()
  const toast = useToast()
  const qc = useQueryClient()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const next = params.get('next')
  const [f, setF] = useState({
    date_of_birth: d.date_of_birth ?? '', gender: d.gender ?? '', street1: d.street1 ?? '', street2: d.street2 ?? '', city: d.city ?? 'Kakinada',
    state: d.state ?? 'Andhra Pradesh', pincode: d.pincode ?? '', emergency_first_name: d.emergency_first_name ?? '',
    emergency_phone: d.emergency_phone ?? '', emergency_relationship: d.emergency_relationship ?? '',
  })
  const set = (k: keyof typeof f) => (v: string) => setF((x) => ({ ...x, [k]: v }))
  const [photo, setPhoto] = useState<string | null>(d.photo_url)
  const [preview, setPreview] = useState<string | null>(null)
  const [busyPhoto, setBusyPhoto] = useState(false)
  const [photoErr, setPhotoErr] = useState<string | null>(null)
  const file = useRef<HTMLInputElement>(null)
  useEffect(() => {
    let live = true
    if (d.photo_url && !preview) void photoUrl(d.photo_url).then((u) => { if (live && u) setPreview(u) })
    return () => { live = false }
  }, [d.photo_url]) // eslint-disable-line react-hooks/exhaustive-deps
  const pick = async (fl: File | undefined) => {
    if (!fl) return
    setBusyPhoto(true); setPhotoErr(null)
    try {
      const blob = await shrink(fl)
      const path = await uploadSelfie(d.studio_id, d.member_id, blob)
      setPhoto(path)
      setPreview(URL.createObjectURL(blob))
    } catch (e) { setPhotoErr((e as Error).message) } finally { setBusyPhoto(false) }
  }
  const save = useMutation({
    mutationFn: () => saveMyDetails({ ...f, member_id: d.member_id, photo_url: photo }),
    onSuccess: async (r) => {
      await qc.invalidateQueries({ queryKey: ['my-details'] })
      if (r.missing.length === 0) { toast(t('details.saved')); navigate(next && next.startsWith('/') && !next.startsWith('/app/details') ? next : '/app', { replace: true }) }
    },
  })
  const today = new Date()
  const maxDob = new Date(today.getFullYear() - 10, today.getMonth(), today.getDate()).toISOString().slice(0, 10)
  return (
    <div className="flex flex-col gap-5 px-5 pt-6 pb-8 lg:mx-auto lg:max-w-[640px]">
      <div className="flex flex-col gap-2">
        <h1 className="title text-[34px]">{t('details.title')}</h1>
        <p className="m-0 text-[14px] leading-relaxed text-muted">{t('details.sub')}</p>
      </div>
      <form className="flex flex-col gap-5" noValidate onSubmit={(e) => { e.preventDefault(); if (!save.isPending) save.mutate() }}>
        <section className="card flex flex-col gap-3 p-5" aria-labelledby="det-photo">
          <h2 id="det-photo" className="m-0 text-[15px] font-bold">{t('details.photo')}</h2>
          <div className="flex items-center gap-4">
            <div className="flex h-24 w-24 flex-none items-center justify-center overflow-hidden rounded-2xl border border-line bg-surface-2">
              {preview ? <img src={preview} alt="" className="h-full w-full object-cover" /> : <Icon name="person" size={36} />}
            </div>
            <div className="flex flex-col gap-2">
              <input ref={file} type="file" accept="image/*" capture="user" className="sr-only" id="det-photo-file" data-photo-input tabIndex={-1} aria-hidden="true"
                onChange={(e) => { void pick(e.target.files?.[0]); e.target.value = '' }} />
              <button type="button" className="btn btn-sm self-start" onClick={() => file.current?.click()} disabled={busyPhoto}>
                <Icon name="image" size={16} />{busyPhoto ? t('details.uploading') : photo ? t('details.changePhoto') : t('details.takePhoto')}
              </button>
              <p className="m-0 text-[12px] text-muted">{t('details.photoHint')}</p>
            </div>
          </div>
          {photoErr && <Notice tone="error">{photoErr}</Notice>}
        </section>
        <section className="card flex flex-col gap-4 p-5">
          <Field label={t('details.dob')} id="det-dob"><input id="det-dob" type="date" className="input" max={maxDob} value={f.date_of_birth} onChange={(e) => set('date_of_birth')(e.target.value)} /></Field>
          <RadioGroup name="det-gender" legend={t('details.gender')} value={f.gender} onChange={set('gender')}
            options={[{ value: 'male', label: t('details.male') }, { value: 'female', label: t('details.female') }, { value: 'other', label: t('details.other') }]} />
          <Field label={t('details.address')} id="det-st1"><TextInput id="det-st1" autoComplete="address-line1" value={f.street1} onChange={set('street1')} maxLength={200} /></Field>
          <Field label={t('details.area')} id="det-st2"><TextInput id="det-st2" autoComplete="address-line2" value={f.street2} onChange={set('street2')} maxLength={200} /></Field>
          <div className="grid grid-cols-2 gap-3">
            <Field label={t('details.city')} id="det-city"><TextInput id="det-city" autoComplete="address-level2" value={f.city} onChange={set('city')} maxLength={80} /></Field>
            <Field label={t('details.pincode')} id="det-pin"><TextInput id="det-pin" inputMode="numeric" autoComplete="postal-code" maxLength={6} value={f.pincode} onChange={(v) => set('pincode')(v.replace(/\D/g, ''))} /></Field>
          </div>
          <Field label={t('details.state')} id="det-state"><TextInput id="det-state" autoComplete="address-level1" value={f.state} onChange={set('state')} maxLength={80} /></Field>
        </section>
        <section className="card flex flex-col gap-4 p-5" aria-labelledby="det-em">
          <h2 id="det-em" className="m-0 text-[15px] font-bold">{t('details.emergency')}</h2>
          <Field label={t('details.emName')} id="det-emn"><TextInput id="det-emn" value={f.emergency_first_name} onChange={set('emergency_first_name')} maxLength={80} /></Field>
          <Field label={t('details.emPhone')} id="det-emp"><TextInput id="det-emp" type="tel" inputMode="tel" value={f.emergency_phone} onChange={set('emergency_phone')} maxLength={16} /></Field>
          <Field label={t('details.emRel')} id="det-emr">
            <Select id="det-emr" value={f.emergency_relationship} onChange={set('emergency_relationship')} placeholder="—"
              options={RELS.map((r) => ({ value: r, label: t(`details.rel.${r}`) }))} />
          </Field>
        </section>
        {save.error && <Notice tone="error">{(save.error as Error).message}</Notice>}
        <button type="submit" className="btn-gold min-h-[54px] text-[15px]" disabled={save.isPending || busyPhoto}>{save.isPending ? t('details.saving') : t('details.save')}</button>
        <Link to="/app/memberships" className="self-center text-[14px] font-semibold no-underline">{t('details.later')}</Link>
      </form>
    </div>
  )
}
