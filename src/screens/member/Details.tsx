import { useEffect, useRef, useState } from 'react'
import { useSwitches } from '../../lib/switches'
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

// Where clients live, with each country's calling code (India first; clients abroad are mostly in these).
const COUNTRIES: { name: string; iso: string; cc: string }[] = [
  { name: 'India', iso: 'IN', cc: '+91' }, { name: 'United Kingdom', iso: 'GB', cc: '+44' }, { name: 'United States', iso: 'US', cc: '+1' },
  { name: 'Canada', iso: 'CA', cc: '+1' }, { name: 'Australia', iso: 'AU', cc: '+61' }, { name: 'New Zealand', iso: 'NZ', cc: '+64' },
  { name: 'United Arab Emirates', iso: 'AE', cc: '+971' }, { name: 'Saudi Arabia', iso: 'SA', cc: '+966' }, { name: 'Qatar', iso: 'QA', cc: '+974' },
  { name: 'Oman', iso: 'OM', cc: '+968' }, { name: 'Kuwait', iso: 'KW', cc: '+965' }, { name: 'Bahrain', iso: 'BH', cc: '+973' },
  { name: 'Singapore', iso: 'SG', cc: '+65' }, { name: 'Malaysia', iso: 'MY', cc: '+60' }, { name: 'Ireland', iso: 'IE', cc: '+353' },
  { name: 'Germany', iso: 'DE', cc: '+49' }, { name: 'France', iso: 'FR', cc: '+33' }, { name: 'Netherlands', iso: 'NL', cc: '+31' },
  { name: 'South Africa', iso: 'ZA', cc: '+27' },
]
const OTHER = 'Other'
const inIndia = (c: string) => !c.trim() || /^(india|in|ind|bharat)$/i.test(c.trim())

/** Where this client most likely lives: their saved country, else where they signed up from, else their phone's code. */
function startCountry(d: MyDetails) {
  if (d.country && !inIndia(d.country)) return d.country
  const iso = d.app_country && d.app_country !== 'IN' ? COUNTRIES.find((c) => c.iso === d.app_country) : null
  if (iso) return iso.name
  const cc = d.country_code && d.country_code !== '+91' ? COUNTRIES.find((c) => c.cc === d.country_code) : null
  return cc ? cc.name : 'India'
}
const ccOf = (country: string) => COUNTRIES.find((c) => c.name.toLowerCase() === country.trim().toLowerCase())?.cc ?? '+91'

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
  const country0 = startCountry(d)
  const abroad0 = !inIndia(country0)
  const em0 = d.emergency_phone ?? ''
  const emCc0 = em0.startsWith('+') ? (COUNTRIES.map((c) => c.cc).sort((a, b) => b.length - a.length).find((c) => em0.startsWith(c)) ?? ccOf(country0)) : ccOf(abroad0 && em0 ? 'India' : country0)
  const [f, setF] = useState({
    date_of_birth: d.date_of_birth ?? '', gender: d.gender ?? '', street1: d.street1 ?? '', street2: d.street2 ?? '', city: d.city ?? (abroad0 ? '' : 'Kakinada'),
    state: d.state ?? (abroad0 ? '' : 'Andhra Pradesh'), pincode: d.pincode ?? '', emergency_first_name: d.emergency_first_name ?? '',
    emergency_phone: em0.startsWith('+') ? em0.slice(emCc0.length) : em0, emergency_relationship: d.emergency_relationship ?? '',
    country: COUNTRIES.some((c) => c.name === country0) ? country0 : OTHER, country_other: COUNTRIES.some((c) => c.name === country0) ? '' : country0,
    emergency_cc: emCc0,
  })
  const set = (k: keyof typeof f) => (v: string) => setF((x) => ({ ...x, [k]: v }))
  const countryName = f.country === OTHER ? f.country_other.trim() : f.country
  const abroad = f.country === OTHER ? !inIndia(f.country_other) : f.country !== 'India'
  // App Permission › Hide Pincode (part 83).
  const hidePin = useSwitches().app('hide_pincode', false)
  // A new country: Kakinada's defaults go, and the emergency number's code follows (it can still be changed).
  const pickCountry = (v: string) => setF((x) => {
    const wasIndia = x.country === 'India'
    const n = { ...x, country: v }
    if (wasIndia && v !== 'India') {
      if (x.city === 'Kakinada') n.city = ''
      if (x.state === 'Andhra Pradesh') n.state = ''
      if (/^\d{6}$/.test(x.pincode)) n.pincode = ''
    }
    if (!x.emergency_phone.trim() && v !== OTHER) n.emergency_cc = ccOf(v)
    return n
  })
  const [photo, setPhoto] = useState<string | null>(d.photo_url)
  const [preview, setPreview] = useState<string | null>(null)
  const [busyPhoto, setBusyPhoto] = useState(false)
  const [photoErr, setPhotoErr] = useState<string | null>(null)
  const [done, setDone] = useState(false)
  // Only what's still missing is asked (a birthday or gender given in the health check isn't asked again);
  // with nothing missing (changing them later), every card.
  const [ask, setAsk] = useState(() => (d.missing.length ? new Set(d.missing) : null))
  const [deck, setDeck] = useState(() => ({ key: 0, start: 0 }))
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
    mutationFn: () => saveMyDetails({
      date_of_birth: f.date_of_birth, gender: f.gender, street1: f.street1, street2: f.street2, city: f.city, state: f.state, pincode: f.pincode,
      country: countryName || 'India', emergency_first_name: f.emergency_first_name, emergency_phone: f.emergency_phone, emergency_cc: f.emergency_cc,
      emergency_relationship: f.emergency_relationship, member_id: d.member_id, photo_url: photo,
    }),
    onSuccess: async (r) => {
      await qc.invalidateQueries({ queryKey: ['my-details'] })
      if (r.missing.length === 0) {
        toast(t('details.saved'))
        setDone(true)
        window.setTimeout(leave, 1600)
        return
      }
      // Something the gym still needs: back to that card.
      const nowAsk = new Set([...(ask ?? []), ...r.missing])
      setAsk(nowAsk)
      const at = STEPS.filter((k) => nowAsk.has(k)).findIndex((k) => r.missing.includes(k))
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
          <Field label={t('details.country')} id="det-country">
            <select id="det-country" className="input" autoComplete="country-name" value={f.country} onChange={(e) => pickCountry(e.target.value)} data-det-country>
              {COUNTRIES.map((c) => <option key={c.iso} value={c.name}>{c.name}</option>)}
              <option value={OTHER}>{t('details.other')}</option>
            </select>
          </Field>
          {f.country === OTHER && <Field label={t('details.countryOther')} id="det-country-other"><TextInput id="det-country-other" value={f.country_other} onChange={set('country_other')} maxLength={60} /></Field>}
          <Field label={t('details.address')} id="det-st1"><TextInput id="det-st1" autoComplete="address-line1" value={f.street1} onChange={set('street1')} maxLength={200} /></Field>
          <Field label={t('details.area')} id="det-st2"><TextInput id="det-st2" autoComplete="address-line2" value={f.street2} onChange={set('street2')} maxLength={200} /></Field>
          <div className="grid grid-cols-2 gap-3">
            <Field label={t('details.city')} id="det-city"><TextInput id="det-city" autoComplete="address-level2" value={f.city} onChange={set('city')} maxLength={80} /></Field>
            {abroad
              ? hidePin ? null : <Field label={t('details.postcode')} id="det-pin"><TextInput id="det-pin" autoComplete="postal-code" maxLength={10} value={f.pincode} onChange={(v) => set('pincode')(v.toUpperCase())} /></Field>
              : hidePin ? null : <Field label={t('details.pincode')} id="det-pin"><TextInput id="det-pin" inputMode="numeric" autoComplete="postal-code" maxLength={6} value={f.pincode} onChange={(v) => set('pincode')(v.replace(/\D/g, ''))} /></Field>}
          </div>
          <Field label={abroad ? t('details.region') : t('details.state')} id="det-state"><TextInput id="det-state" autoComplete="address-level1" value={f.state} onChange={set('state')} maxLength={80} /></Field>
        </>
      ),
      check: () => {
        if (f.country === OTHER && f.country_other.trim().length < 2) return t('deck.det.needAddrIntl')
        const pinOk = hidePin || (abroad ? /^[A-Za-z0-9][A-Za-z0-9 -]{1,9}$/.test(f.pincode.trim()) : /^[1-9]\d{5}$/.test(f.pincode))
        return f.street1.trim() && f.city.trim() && pinOk ? null : t(abroad ? 'deck.det.needAddrIntl' : 'deck.det.needAddr')
      },
    },
    {
      key: 'emergency', icon: 'heart', title: t('deck.det.emQ'), hint: t('deck.det.emH'), next: save.isPending ? t('details.saving') : t('details.save'),
      body: (
        <>
          <Field label={t('details.emName')} id="det-emn"><TextInput id="det-emn" value={f.emergency_first_name} onChange={set('emergency_first_name')} maxLength={80} /></Field>
          <div className="grid grid-cols-[minmax(0,7.5rem)_minmax(0,1fr)] gap-3">
            <Field label={t('details.emCc')} id="det-emcc">
              <select id="det-emcc" className="input" value={f.emergency_cc} onChange={(e) => set('emergency_cc')(e.target.value)} data-det-emcc>
                {[...new Set(COUNTRIES.map((c) => c.cc))].map((cc) => <option key={cc} value={cc}>{cc} {COUNTRIES.filter((c) => c.cc === cc).map((c) => c.iso).join('/')}</option>)}
              </select>
            </Field>
            <Field label={t('details.emPhone')} id="det-emp"><TextInput id="det-emp" type="tel" inputMode="tel" autoComplete="off" value={f.emergency_phone} onChange={set('emergency_phone')} maxLength={18} /></Field>
          </div>
          <fieldset className="m-0 flex min-w-0 flex-col border-0 p-0">
            <legend className="mb-2 p-0 text-[12px] font-semibold text-muted">{t('details.emRel')}</legend>
            <DeckChoices name="det-emr" columns={4} value={f.emergency_relationship} onChange={set('emergency_relationship')}
              options={RELS.map((r) => ({ value: r, label: t(`details.rel.${r}`) }))} />
          </fieldset>
        </>
      ),
      check: () => {
        const raw = f.emergency_phone.trim()
        const india = f.emergency_cc === '+91' && !raw.startsWith('+')
        const p = raw.replace(/\D/g, '')
        const ok = india ? /^[6-9]\d{9}$/.test(p.replace(/^(91|0)(?=\d{10}$)/, '')) : (raw.startsWith('+') ? /^[1-9]\d{7,14}$/.test(p) : /^\d{5,14}$/.test(p.replace(/^0+/, '')))
        return f.emergency_first_name.trim() && ok && f.emergency_relationship ? null : t(india ? 'deck.det.needEm' : 'deck.det.needEmIntl')
      },
    },
  ]

  return (
    <div className="flex flex-col gap-5 px-5 pt-6 pb-8 lg:mx-auto lg:max-w-[560px]">
      <div className="flex flex-col gap-2">
        <h1 id="det-title" className="title text-[34px]">{t('details.title')}</h1>
        <p className="m-0 text-[14px] leading-relaxed text-muted">{t('details.sub')}</p>
      </div>
      <StepDeck key={deck.key} start={deck.start} steps={ask ? steps.filter((x) => ask.has(x.key)) : steps} labelledBy="det-title" busy={save.isPending}
        error={save.error ? (save.error as Error).message : null} startNote={deck.key > 0 ? t('deck.det.missing') : null}
        onFinish={async () => { if (!save.isPending) await save.mutateAsync().catch(() => undefined) }} />
      <Link to="/app/memberships" className="self-center text-[14px] font-semibold no-underline">{t('details.later')}</Link>
    </div>
  )
}
