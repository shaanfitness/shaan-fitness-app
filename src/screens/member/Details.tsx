import { useEffect, useRef, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { myDetails, saveMyDetails, uploadSelfie, type MyDetails } from '../../db/access'
import { photoUrl } from '../../db/profile'
import { Field, Notice, TextInput } from '../../components/controls'
import { DeckChoices, DeckDone, StepDeck, type DeckStep } from '../../components/StepDeck'
import { useToast } from '../../components/toast'
import { Icon, Loading } from '../../components/ui'

// The client's details, needed before using the gym (the door check-in): a photo, date of birth, gender, address and an
// emergency contact. The app opens here until they are given; receipts, profile and notices stay open meanwhile.

const RELS = ['Parent', 'Spouse', 'Brother', 'Sister', 'Son', 'Daughter', 'Friend', 'Other'] as const

export default function MemberDetails() {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['my-details'], queryFn: myDetails })
  if (q.isLoading) return <Loading />
  if (q.error) return <div className="p-6"><Notice tone="error">{(q.error as Error).message}</Notice></div>
  if (!q.data) return <div className="p-6"><Notice>{t('details.sub')}</Notice></div>
  return <DetailsForm d={q.data} />
}

const STEPS = ['photo', 'date_of_birth', 'gender', 'address', 'emergency'] as const

/** Age in whole years on a date of birth (yyyy-mm-dd). */
function ageOf(dob: string) {
  const b = new Date(`${dob}T00:00:00`)
  if (Number.isNaN(b.getTime())) return null
  const n = new Date()
  let a = n.getFullYear() - b.getFullYear()
  if (n.getMonth() < b.getMonth() || (n.getMonth() === b.getMonth() && n.getDate() < b.getDate())) a--
  return a >= 10 && a < 100 ? a : null
}

// One card at a time, starting at the first thing still missing: photo, birthday, gender, address, emergency contact.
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
  const [done, setDone] = useState(false)
  const [deck, setDeck] = useState(() => ({ key: 0, start: Math.max(0, STEPS.findIndex((k) => d.missing.includes(k))) }))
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
      const path = await uploadSelfie(d.studio_id, d.member_id, fl)
      setPhoto(path)
      setPreview(URL.createObjectURL(fl))
    } catch (e) { setPhotoErr((e as Error).message) } finally { setBusyPhoto(false) }
  }
  const leave = () => navigate(next && next.startsWith('/') && !next.startsWith('/app/details') ? next : '/app', { replace: true })
  const save = useMutation({
    mutationFn: () => saveMyDetails({ ...f, member_id: d.member_id, photo_url: photo }),
    onSuccess: async (r) => {
      await qc.invalidateQueries({ queryKey: ['my-details'] })
      if (r.missing.length === 0) {
        toast(t('details.saved'))
        setDone(true)
        window.setTimeout(leave, 1600)
        return
      }
      // Something the gym still needs: back to that card.
      const at = STEPS.findIndex((k) => r.missing.includes(k))
      setDeck((x) => ({ key: x.key + 1, start: at < 0 ? 0 : at }))
    },
  })
  const today = new Date()
  const maxDob = new Date(today.getFullYear() - 10, today.getMonth(), today.getDate()).toISOString().slice(0, 10)
  const age = f.date_of_birth ? ageOf(f.date_of_birth) : null
  const name = d.first_name ?? ''

  if (done) {
    return (
      <div className="flex flex-col gap-5 px-5 pt-10 pb-8 lg:mx-auto lg:max-w-[560px]">
        <DeckDone title={t('deck.det.doneQ', { name })} text={t('deck.det.doneH')}>
          <button type="button" className="deck-next mt-2 w-full" onClick={leave}><span>{t('deck.next')}</span><Icon name="chevronRight" size={20} /></button>
        </DeckDone>
      </div>
    )
  }

  const steps: DeckStep[] = [
    {
      key: 'photo', icon: 'image', title: t('deck.det.photoQ'), hint: t('deck.det.photoH'),
      body: (
        <>
          <input ref={file} type="file" accept="image/*" capture="user" className="sr-only" id="det-photo-file" data-photo-input tabIndex={-1} aria-hidden="true"
            onChange={(e) => { void pick(e.target.files?.[0]); e.target.value = '' }} />
          <button type="button" className="deck-photo" data-has={preview ? true : undefined} data-deck-pick="photo" onClick={() => file.current?.click()} disabled={busyPhoto}
            aria-label={busyPhoto ? t('details.uploading') : photo ? t('details.changePhoto') : t('details.takePhoto')}>
            {preview ? <img src={preview} alt="" /> : <Icon name="person" size={64} stroke={1.2} />}
            <span aria-hidden="true" className="deck-photo-cam"><Icon name="image" size={18} /></span>
          </button>
          <p className="m-0 text-center text-[13px] font-semibold text-muted" aria-live="polite">
            {busyPhoto ? t('details.uploading') : photo ? t('details.changePhoto') : t('deck.det.photoTap')}
          </p>
          {photoErr && <Notice tone="error">{photoErr}</Notice>}
        </>
      ),
      check: () => (busyPhoto ? t('details.uploading') : photo ? null : t('deck.det.needPhoto')),
    },
    {
      key: 'date_of_birth', icon: 'calendar', title: t('deck.det.dobQ'), hint: t('deck.det.dobH'),
      body: (
        <>
          <Field label={t('details.dob')} id="det-dob"><input id="det-dob" type="date" className="input" max={maxDob} value={f.date_of_birth} onChange={(e) => set('date_of_birth')(e.target.value)} /></Field>
          {age !== null && <p key={age} className="deck-fun">{t('deck.det.age', { n: age })}</p>}
        </>
      ),
      check: () => (age !== null ? null : t('deck.det.needDob')),
    },
    {
      key: 'gender', icon: 'person', title: t('deck.det.genderQ'),
      body: (
        <DeckChoices name="det-gender" value={f.gender} onChange={set('gender')}
          options={[{ value: 'male', label: t('details.male') }, { value: 'female', label: t('details.female') }, { value: 'other', label: t('details.other') }]} />
      ),
      check: () => (f.gender ? null : t('deck.det.needGender')),
    },
    {
      key: 'address', icon: 'pin', title: t('deck.det.addrQ'), hint: t('deck.det.addrH'),
      body: (
        <>
          <Field label={t('details.address')} id="det-st1"><TextInput id="det-st1" autoComplete="address-line1" value={f.street1} onChange={set('street1')} maxLength={200} /></Field>
          <Field label={t('details.area')} id="det-st2"><TextInput id="det-st2" autoComplete="address-line2" value={f.street2} onChange={set('street2')} maxLength={200} /></Field>
          <div className="grid grid-cols-2 gap-3">
            <Field label={t('details.city')} id="det-city"><TextInput id="det-city" autoComplete="address-level2" value={f.city} onChange={set('city')} maxLength={80} /></Field>
            <Field label={t('details.pincode')} id="det-pin"><TextInput id="det-pin" inputMode="numeric" autoComplete="postal-code" maxLength={6} value={f.pincode} onChange={(v) => set('pincode')(v.replace(/\D/g, ''))} /></Field>
          </div>
          <Field label={t('details.state')} id="det-state"><TextInput id="det-state" autoComplete="address-level1" value={f.state} onChange={set('state')} maxLength={80} /></Field>
        </>
      ),
      check: () => (f.street1.trim() && f.city.trim() && /^[1-9]\d{5}$/.test(f.pincode) ? null : t('deck.det.needAddr')),
    },
    {
      key: 'emergency', icon: 'heart', title: t('deck.det.emQ'), hint: t('deck.det.emH'), next: save.isPending ? t('details.saving') : t('details.save'),
      body: (
        <>
          <Field label={t('details.emName')} id="det-emn"><TextInput id="det-emn" value={f.emergency_first_name} onChange={set('emergency_first_name')} maxLength={80} /></Field>
          <Field label={t('details.emPhone')} id="det-emp"><TextInput id="det-emp" type="tel" inputMode="tel" value={f.emergency_phone} onChange={set('emergency_phone')} maxLength={16} /></Field>
          <fieldset className="m-0 flex min-w-0 flex-col border-0 p-0">
            <legend className="mb-2 p-0 text-[12px] font-semibold text-muted">{t('details.emRel')}</legend>
            <DeckChoices name="det-emr" columns={4} value={f.emergency_relationship} onChange={set('emergency_relationship')}
              options={RELS.map((r) => ({ value: r, label: t(`details.rel.${r}`) }))} />
          </fieldset>
        </>
      ),
      check: () => {
        const p = f.emergency_phone.replace(/\D/g, '').replace(/^(91|0)(?=\d{10}$)/, '')
        return f.emergency_first_name.trim() && /^[6-9]\d{9}$/.test(p) && f.emergency_relationship ? null : t('deck.det.needEm')
      },
    },
  ]

  return (
    <div className="flex flex-col gap-5 px-5 pt-6 pb-8 lg:mx-auto lg:max-w-[560px]">
      <div className="flex flex-col gap-2">
        <h1 id="det-title" className="title text-[34px]">{t('details.title')}</h1>
        <p className="m-0 text-[14px] leading-relaxed text-muted">{t('details.sub')}</p>
      </div>
      <StepDeck key={deck.key} start={deck.start} steps={steps} labelledBy="det-title" busy={save.isPending}
        error={save.error ? (save.error as Error).message : null} startNote={deck.key > 0 ? t('deck.det.missing') : null}
        onFinish={async () => { if (!save.isPending) await save.mutateAsync().catch(() => undefined) }} />
      <Link to="/app/memberships" className="self-center text-[14px] font-semibold no-underline">{t('details.later')}</Link>
    </div>
  )
}
