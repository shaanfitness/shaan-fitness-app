import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import QRCode from 'qrcode'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Link } from 'react-router-dom'
import { partnerLink } from '../../components/BookingLinks'
import { Notice, TextArea, TextInput } from '../../components/controls'
import { useToast } from '../../components/toast'
import { Icon, Loading, Sheet } from '../../components/ui'
import { bookingCatalog, newGroupStart } from '../../db/booking'
import { myPartnerDashboard, partnerProfileSave, partnerRefer, type PartnerDashboard, type PartnerReferral } from '../../db/memberApp'
import { fmtDay } from '../../lib/dates'
import { money } from '../../lib/format'
import { PROFILE_FIELDS, STYLE, type PartnerKind, type PartnerProfile, type PartnerStyle, type ProfileKey } from '../../lib/partners'

// A referral partner's dashboard (part 88), by profession:
// - creators (influencers): their link at work, and what to share now with ready captions;
// - clinical (doctors, physiotherapists, dietitians): refer a patient with what the coach should know, a QR poster for the
//   clinic, and each patient's status and (when the patient agreed) how regularly they train;
// - everyone else (coaches, companies, other professionals): refer someone, their link and poster, and where each stands.
// Each has a profile for their work that they keep up to date. Read only otherwise, and never a referral's mobile,
// email, photo or other personal detail (the database leaves them out).

export function MemberPartner() {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['my-partner'], queryFn: myPartnerDashboard })
  return (
    <div className="flex flex-col gap-4 px-5 pt-6 pb-6 lg:mx-auto lg:max-w-[720px]" data-partner-dashboard>
      <Link to="/app/profile" className="flex items-center gap-1 self-start text-[13px] font-semibold no-underline lg:hidden"><Icon name="chevronLeft" size={16} />{t('app.back')}</Link>
      {q.isLoading ? <Loading /> : q.isError ? <Notice tone="error">{(q.error as Error).message}</Notice>
        : !q.data ? <Notice>{t('partner.none')}</Notice>
        : <Dashboard d={q.data} />}
    </div>
  )
}

const styleOf = (k: PartnerKind): PartnerStyle => STYLE[k] ?? 'pro'
/** How the dashboard names the partner on their poster: a doctor as "Dr.". */
const shownName = (d: PartnerDashboard) => {
  const n = d.full_name || d.name
  return d.kind === 'doctor' && !/^dr\b/i.test(n) ? `Dr. ${n}` : n
}

function Dashboard({ d }: { d: PartnerDashboard }) {
  const { t } = useTranslation()
  const style = styleOf(d.kind)
  const [refer, setRefer] = useState(false)
  const intro = style === 'creator' ? t('partner.influencerIntro') : style === 'clinical' ? t('partner.clinicalIntro')
    : d.kind === 'corporate' ? t('partner.corporateIntro') : t('partner.intro')
  const referLabel = style === 'clinical' ? t('partner.refer.patient') : d.kind === 'corporate' ? t('partner.refer.colleague') : t('partner.refer.someone')
  return (
    <>
      <header className="flex flex-col gap-1" data-partner-style={style}>
        <p className="m-0 text-[13px] font-bold text-gold">{t(`partner.kind.${d.kind}`)}</p>
        <h1 className="title m-0 text-[34px]">{t('partner.hi', { name: d.name })}</h1>
        <p className="m-0 text-[14px] text-muted">{intro}</p>
      </header>

      {d.promo_code && <CodeCard d={d} />}
      {style === 'creator' ? <ShareNow code={d.code} promo={d.promo_code ?? null} /> : (
        <section className="card flex flex-col gap-3 p-4" aria-labelledby="pt-refer-h" data-partner-refer-card>
          <h2 id="pt-refer-h" className="m-0 text-[15px] font-bold">{referLabel}</h2>
          <p className="m-0 text-[13px] text-muted">{style === 'clinical' ? t('partner.refer.patientText') : t('partner.refer.someoneText')}</p>
          <button type="button" className="btn-gold self-start" onClick={() => setRefer(true)} data-partner-refer><Icon name="userPlus" size={16} />{referLabel}</button>
        </section>
      )}
      {style === 'creator' && <ShareCard code={d.code} />}

      <Counts d={d} style={style} />
      <People d={d} style={style} />

      {style !== 'creator' && <PosterCard d={d} />}
      {style !== 'creator' && <ShareCard code={d.code} />}
      <ProfileCard d={d} />

      <ReferSheet open={refer} onClose={() => setRefer(false)} title={referLabel} clinical={style === 'clinical'} />
    </>
  )
}

function Counts({ d, style }: { d: PartnerDashboard; style: PartnerStyle }) {
  const { t } = useTranslation()
  const creator = style === 'creator'
  const count = (s: PartnerReferral['status']) => d.referrals.filter((r) => r.status === s).length
  const joined = count('joined') + count('paid')
  const rate = d.opened > 0 ? Math.round((joined / d.opened) * 100) : null
  return (
    <section aria-labelledby="pt-funnel-h" className="flex flex-col gap-2">
      <h2 id="pt-funnel-h" className="m-0 text-[15px] font-bold">{creator ? t('partner.funnelTitle') : t('partner.countsTitle')}</h2>
      <ul className="m-0 grid list-none grid-cols-2 gap-2.5 p-0 sm:grid-cols-3" data-partner-counts>
        {creator && <Stat label={t('partner.opened')} value={d.opened} sub={t('partner.thisWeek', { n: d.opened_week })} k="opened" />}
        {creator ? <Stat label={t('partner.came')} value={d.referrals.length} sub={t('partner.cameSub')} k="came" />
          : <Stat label={t('partner.referred')} value={d.referrals.length} sub={t('partner.referredSub')} k="came" />}
        <Stat label={t('partner.status.pending')} value={count('pending')} sub={t('partner.pendingSub')} k="pending" />
        <Stat label={t('partner.status.joined')} value={count('joined')} sub={t('partner.joinedSub')} k="joined" />
        <Stat label={t('partner.status.paid')} value={count('paid')} sub={t('partner.paidSub')} k="paid" />
        {creator && rate != null && <Stat label={t('partner.rate')} value={`${rate}%`} sub={t('partner.rateSub')} k="rate" />}
      </ul>
    </section>
  )
}

function Stat({ label, value, sub, k }: { label: string; value: number | string; sub: string; k: string }) {
  return (
    <li className="card flex flex-col gap-0.5 p-3.5" data-stat={k}>
      <span className="text-[12px] font-semibold text-muted">{label}</span>
      <strong className="text-[26px] leading-tight">{value}</strong>
      <span className="text-[12px] text-muted">{sub}</span>
    </li>
  )
}

function People({ d, style }: { d: PartnerDashboard; style: PartnerStyle }) {
  const { t } = useTranslation()
  const empty = style === 'creator' ? t('partner.emptyInfluencer') : style === 'clinical' ? t('partner.emptyClinical') : t('partner.empty')
  return (
    <section aria-labelledby="pt-list-h" className="flex flex-col gap-2">
      <h2 id="pt-list-h" className="m-0 text-[15px] font-bold">{style === 'clinical' ? t('partner.patientsTitle') : t('partner.listTitle')}</h2>
      {!d.referrals.length ? <div className="card px-5 py-8 text-center text-[14px] text-muted">{empty}</div> : (
        <ul className="card m-0 list-none p-0" data-partner-list>
          {d.referrals.map((r) => <Row key={r.n} r={r} clinical={style === 'clinical'} />)}
        </ul>
      )}
      <p className="m-0 text-[12px] text-muted">{t('partner.privacy')}</p>
    </section>
  )
}

const TONE: Record<PartnerReferral['status'], string> = { pending: 'chip-muted', joined: 'chip-amber', paid: 'chip-green' }

function Row({ r, clinical }: { r: PartnerReferral; clinical: boolean }) {
  const { t } = useTranslation()
  const shared = r.sessions_30 != null
  return (
    <li className="flex items-start justify-between gap-3 border-b border-line-soft px-4 py-3 last:border-b-0" data-referral={r.n}>
      <div className="flex min-w-0 flex-col gap-0.5">
        <strong className="text-[14px]">{r.name}</strong>
        <span className="text-[12px] text-muted" data-referral-via={r.via ?? (r.direct ? 'app' : '')}>{r.via ? `${t(`partner.via.${r.via}`)} · ` : r.direct ? `${t('partner.byYou')} · ` : ''}{t('partner.cameOn', { date: fmtDay(r.came, 'd MMM yyyy') })}</span>
        {r.plan && <span className="text-[12px] text-muted">{r.start ? t('partner.planFrom', { plan: r.plan, date: fmtDay(r.start, 'd MMM yyyy') }) : r.plan}</span>}
        {r.note && <span className="text-[12px] text-ink-soft" data-referral-note>{t('partner.youTold', { note: r.note })}</span>}
        {shared ? (
          <span className="text-[12px] font-semibold" data-referral-training={r.sessions_30}>
            {r.sessions_30 ? t('partner.trained', { count: r.sessions_30 }) : t('partner.trainedNone')}
            {r.last_visit ? ` · ${t('partner.lastVisit', { date: fmtDay(r.last_visit, 'd MMM') })}` : ''}
          </span>
        ) : clinical && r.direct ? <span className="text-[12px] text-muted" data-referral-training="private">{t('partner.notShared')}</span> : null}
      </div>
      <div className="flex shrink-0 flex-col items-end gap-1">
        <span className={`chip ${TONE[r.status]}`}>{t(`partner.status.${r.status}`)}</span>
        {r.paid > 0 && <span className="text-[12px] font-semibold">{t('partner.paidAmount', { amount: money(r.paid) })}</span>}
        {r.status === 'joined' && r.due > 0 && <span className="text-[12px] text-muted">{t('partner.dueAmount', { amount: money(r.due) })}</span>}
      </div>
    </li>
  )
}

const dateLong = (iso: string, lang: string) =>
  new Intl.DateTimeFormat(lang === 'te' ? 'te-IN' : 'en-IN', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }).format(new Date(`${iso}T00:00:00Z`))

/** For creators: what to post now (the next group, while it can be booked) and captions with their link in them. */
function ShareNow({ code, promo }: { code: string; promo: string | null }) {
  const { t, i18n } = useTranslation()
  const toast = useToast()
  const cat = useQuery({ queryKey: ['partner-catalog'], queryFn: bookingCatalog, staleTime: 5 * 60_000 })
  const link = partnerLink(code)
  const group = cat.data?.programs.find((p) => newGroupStart(p)) ?? null
  const start = newGroupStart(group)
  const seats = group ? Math.max(0, ...(cat.data?.slots ?? []).filter((s) => s.program === group.code).map((s) => s.capacity ?? 0)) || 8 : 8
  const date = start ? dateLong(start, i18n.language) : ''
  const withCode = (c: string) => (promo ? `${c} ${t('partner.captionCode', { code: promo })}` : c)
  const captions = [
    ...(start ? [t('partner.captionGroup', { date, seats, link })] : []),
    t('partner.captionPlan', { link }), t('partner.captionLocal', { link }),
  ].map(withCode)
  return (
    <section className="card flex flex-col gap-3 p-4" aria-labelledby="pt-now-h" data-partner-now>
      <h2 id="pt-now-h" className="m-0 text-[15px] font-bold">{t('partner.nowTitle')}</h2>
      <p className="m-0 text-[14px]" data-partner-now-text>{start ? t('partner.nowGroup', { date, seats }) : t('partner.nowAny')}</p>
      <h3 className="m-0 text-[13px] font-bold text-muted">{t('partner.captions')}</h3>
      <ul className="m-0 flex list-none flex-col gap-2 p-0">
        {captions.map((c, i) => (
          <li key={i} className="flex flex-col gap-2 rounded-xl border border-line p-3" data-partner-caption={i}>
            <p className="m-0 break-words text-[13px] leading-relaxed">{c}</p>
            <div className="flex flex-wrap gap-2">
              <button type="button" className="btn btn-sm" aria-label={t('partner.copyCaption')} onClick={() => { void navigator.clipboard?.writeText(c); toast(t('partner.captionCopied')) }}><Icon name="copy" size={15} />{t('partner.copyShort')}</button>
              <a className="btn btn-sm" aria-label={t('partner.whatsapp')} href={`https://wa.me/?text=${encodeURIComponent(c)}`} target="_blank" rel="noreferrer"><Icon name="share" size={15} />WhatsApp</a>
            </div>
          </li>
        ))}
      </ul>
    </section>
  )
}

/** Part 92: their referral code, for people who come any way (the front desk, WhatsApp, typed on the website). */
function CodeCard({ d }: { d: PartnerDashboard }) {
  const { t } = useTranslation()
  const toast = useToast()
  const code = d.promo_code ?? ''
  const share = t('partner.codeShare', { code, link: partnerLink(code) })
  return (
    <section className="card flex flex-col gap-3 border-gold p-4" aria-labelledby="pt-code-h" data-partner-promo>
      <h2 id="pt-code-h" className="m-0 text-[15px] font-bold">{t('partner.codeTitle')}</h2>
      <p className="m-0 text-[30px] font-bold tracking-[0.08em] text-gold" data-partner-promo-code>{code}</p>
      <p className="m-0 text-[13px] text-muted">{t('partner.codeText')}</p>
      {d.source_label && <p className="m-0 text-[12px] text-muted" data-partner-source>{t('partner.sourceAs', { label: d.source_label })}</p>}
      <div className="flex flex-wrap gap-2">
        <button type="button" className="btn-gold" onClick={() => { void navigator.clipboard?.writeText(code); toast(t('partner.codeCopied')) }}><Icon name="copy" size={16} />{t('partner.copyCode')}</button>
        <a className="btn" href={`https://wa.me/?text=${encodeURIComponent(share)}`} target="_blank" rel="noreferrer"><Icon name="share" size={16} />{t('partner.whatsapp')}</a>
      </div>
    </section>
  )
}

/** Their link: copy it, share it on WhatsApp, or download its QR for a story or a poster. */
function ShareCard({ code }: { code: string }) {
  const { t } = useTranslation()
  const toast = useToast()
  const link = partnerLink(code)
  const qr = async () => {
    const data = await QRCode.toDataURL(link, { margin: 2, width: 1024 })
    const a = document.createElement('a'); a.href = data; a.download = `shaan-fitness-${code}.png`; a.click()
  }
  return (
    <section className="card flex flex-col gap-3 p-4" aria-labelledby="pt-link-h">
      <h2 id="pt-link-h" className="m-0 text-[15px] font-bold">{t('partner.linkTitle')}</h2>
      <p className="m-0 text-[13px] text-muted">{t('partner.linkText')}</p>
      <code className="break-all rounded-xl border border-line px-3 py-2 text-[12px]" data-partner-link>{link}</code>
      <div className="flex flex-wrap gap-2">
        <button type="button" className="btn-gold" onClick={() => { void navigator.clipboard?.writeText(link); toast(t('partner.copied')) }}><Icon name="copy" size={16} />{t('partner.copy')}</button>
        <a className="btn" href={`https://wa.me/?text=${encodeURIComponent(t('partner.shareText', { link }))}`} target="_blank" rel="noreferrer"><Icon name="share" size={16} />{t('partner.whatsapp')}</a>
        <button type="button" className="btn" onClick={() => { void qr() }}><Icon name="qr" size={16} />{t('partner.qr')}</button>
      </div>
    </section>
  )
}

// The poster: A4 proportions at print size, in the app's own colours and type, the partner's QR and their name. Drawn in
// the browser, downloaded as a PNG.
function wrap(ctx: CanvasRenderingContext2D, text: string, max: number) {
  const lines: string[] = []
  let line = ''
  for (const w of text.split(' ')) {
    const next = line ? `${line} ${w}` : w
    if (ctx.measureText(next).width > max && line) { lines.push(line); line = w } else line = next
  }
  if (line) lines.push(line)
  return lines
}
/** Lines of even length: the narrowest width that needs no more lines than the widest (no word left alone). */
function balanced(ctx: CanvasRenderingContext2D, text: string, max: number) {
  const n = wrap(ctx, text, max).length
  let w = max
  while (w > 200 && wrap(ctx, text, w - 20).length === n) w -= 20
  return wrap(ctx, text, w)
}
const cssVar = (name: string, fallback: string) => getComputedStyle(document.documentElement).getPropertyValue(name).trim() || fallback
async function drawPoster(d: PartnerDashboard, words: { heading: string; scan: string; by: string }) {
  const W = 1240, H = 1754
  const c = document.createElement('canvas'); c.width = W; c.height = H
  const ctx = c.getContext('2d')
  if (!ctx) return null
  const ground = cssVar('--color-ground', '#0B1220'), ink = cssVar('--color-ink', '#F2F4F8'), muted = cssVar('--color-muted', '#A3AEC2')
  const accent = cssVar('--color-gold', '#D92D3A'), line = cssVar('--color-line-strong', '#33456B')
  const sans = cssVar('--font-sans', 'system-ui, sans-serif'), display = cssVar('--font-display', sans)
  await document.fonts?.ready
  ctx.fillStyle = ground; ctx.fillRect(0, 0, W, H)
  ctx.strokeStyle = line; ctx.lineWidth = 3; ctx.strokeRect(60, 60, W - 120, H - 120)
  ctx.fillStyle = accent; ctx.fillRect(60, 60, W - 120, 14)
  ctx.textAlign = 'center'
  ctx.fillStyle = accent; ctx.font = `700 44px ${sans}`; ctx.fillText('SHAAN FITNESS', W / 2, 200)
  ctx.fillStyle = ink; ctx.font = `700 104px ${display}`
  let y = 345
  for (const l of balanced(ctx, words.heading, W - 240)) { ctx.fillText(l, W / 2, y); y += 112 }
  ctx.fillStyle = muted; ctx.font = `500 40px ${sans}`
  y += 6
  for (const l of balanced(ctx, words.scan, W - 300)) { ctx.fillText(l, W / 2, y); y += 54 }
  const qr = new Image()
  qr.src = await QRCode.toDataURL(partnerLink(d.code), { margin: 2, width: 720, color: { dark: '#000000', light: '#FFFFFF' } })
  await new Promise((ok, no) => { qr.onload = ok; qr.onerror = no })
  const size = 640, top = Math.max(y + 40, 700)
  ctx.fillStyle = '#FFFFFF'; ctx.fillRect((W - size) / 2 - 20, top - 20, size + 40, size + 40)
  ctx.drawImage(qr, (W - size) / 2, top, size, size)
  ctx.fillStyle = ink; ctx.font = `700 46px ${sans}`
  ctx.fillText(words.by, W / 2, top + size + 120)
  const work = d.profile.practice || d.profile.company || d.profile.organisation
  if (work) { ctx.fillStyle = muted; ctx.font = `500 36px ${sans}`; ctx.fillText(work, W / 2, top + size + 175) }
  ctx.fillStyle = muted; ctx.font = `500 32px ${sans}`; ctx.fillText('Kakinada · shaanfitness.com', W / 2, H - 110)
  return c.toDataURL('image/png')
}

function PosterCard({ d }: { d: PartnerDashboard }) {
  const { t } = useTranslation()
  const toast = useToast()
  const [busy, setBusy] = useState(false)
  const title = styleOf(d.kind) === 'clinical' ? t('partner.poster.title') : d.kind === 'corporate' ? t('partner.poster.corporate') : t('partner.poster.other')
  const download = async () => {
    setBusy(true)
    try {
      const data = await drawPoster(d, { heading: t('partner.poster.heading'), scan: t('partner.poster.scan'), by: t('partner.poster.by', { name: shownName(d) }) })
      if (!data) return
      const a = document.createElement('a'); a.href = data; a.download = `shaan-fitness-poster-${d.code}.png`; a.click()
    } catch (e) { toast((e as Error).message) } finally { setBusy(false) }
  }
  return (
    <section className="card flex flex-col gap-3 p-4" aria-labelledby="pt-poster-h" data-partner-poster>
      <h2 id="pt-poster-h" className="m-0 text-[15px] font-bold">{title}</h2>
      <p className="m-0 text-[13px] text-muted">{t('partner.poster.text')}</p>
      <button type="button" className="btn self-start" disabled={busy} onClick={() => { void download() }}><Icon name="download" size={16} />{t('partner.poster.download')}</button>
    </section>
  )
}

// Refer someone from the app, one question at a time: their name, their mobile, what the coach should know and (for
// clinical partners) whether the person agreed to share how regularly they train.
type ReferStep = 'name' | 'phone' | 'note' | 'share'
const digits = (s: string) => s.replace(/\D/g, '').slice(-10)

function ReferSheet({ open, onClose, title, clinical }: { open: boolean; onClose: () => void; title: string; clinical: boolean }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const toast = useToast()
  const steps: ReferStep[] = clinical ? ['name', 'phone', 'note', 'share'] : ['name', 'phone', 'note']
  const [i, setI] = useState(0)
  const [f, setF] = useState({ name: '', phone: '', note: '' })
  const [error, setError] = useState<string | null>(null)
  const close = () => { setI(0); setF({ name: '', phone: '', note: '' }); setError(null); onClose() }
  const m = useMutation({
    mutationFn: (share: boolean) => partnerRefer({ name: f.name.trim(), phone: digits(f.phone), note: f.note.trim() || undefined, share_progress: share }),
    onSuccess: () => { void qc.invalidateQueries({ queryKey: ['my-partner'] }); toast(t('partner.refer.sent', { name: f.name.trim().split(' ')[0] })); close() },
    onError: (e: Error) => setError(e.message),
  })
  const step = steps[i]
  const last = i === steps.length - 1
  const next = () => {
    setError(null)
    if (step === 'name' && !f.name.trim()) return setError(t('partner.refer.needName'))
    if (step === 'phone' && digits(f.phone).length !== 10) return setError(t('partner.refer.needPhone'))
    if (last) return m.mutate(false)
    setI(i + 1)
  }
  const q = step === 'name' ? { h: t('partner.refer.name'), sub: '' }
    : step === 'phone' ? { h: t('partner.refer.phone'), sub: t('partner.refer.phoneSub') }
    : step === 'note' ? { h: clinical ? t('partner.refer.notePatient') : t('partner.refer.note'), sub: clinical ? t('partner.refer.notePatientSub') : t('partner.refer.noteSub') }
    : { h: t('partner.refer.share'), sub: t('partner.refer.shareSub') }
  return (
    <Sheet open={open} onClose={close} title={title}>
      <form className="flex flex-col gap-3" noValidate data-refer-step={step} onSubmit={(e) => { e.preventDefault(); next() }}>
        <p className="m-0 text-[12px] font-semibold text-muted">{t('partner.refer.step', { n: i + 1, total: steps.length })}</p>
        <label htmlFor={`pr-${step}`} className="m-0 text-[20px] font-bold leading-snug">{q.h}</label>
        {q.sub && <p className="m-0 -mt-1 text-[13px] text-muted">{q.sub}</p>}
        {step === 'name' && <TextInput id="pr-name" value={f.name} maxLength={60} autoComplete="off" onChange={(v) => setF({ ...f, name: v })} />}
        {step === 'phone' && <TextInput id="pr-phone" type="tel" inputMode="tel" value={f.phone} maxLength={16} autoComplete="off" onChange={(v) => setF({ ...f, phone: v })} />}
        {step === 'note' && <TextArea id="pr-note" rows={3} value={f.note} onChange={(v) => setF({ ...f, note: v.slice(0, 400) })} />}
        {error && <Notice tone="error">{error}</Notice>}
        {step === 'share' ? (
          <div className="flex flex-col gap-2" id="pr-share">
            <button type="button" className="btn-gold" disabled={m.isPending} onClick={() => { setError(null); m.mutate(true) }} data-share="yes">{m.isPending ? t('partner.refer.sending') : t('partner.refer.shareYes')}</button>
            <button type="button" className="btn" disabled={m.isPending} onClick={() => { setError(null); m.mutate(false) }} data-share="no">{t('partner.refer.shareNo')}</button>
          </div>
        ) : (
          <div className="flex flex-wrap items-center gap-2">
            <button type="submit" className="btn-gold" disabled={m.isPending}>{last ? (m.isPending ? t('partner.refer.sending') : t('partner.refer.send')) : t('partner.refer.next')}</button>
            {step === 'note' && !f.note.trim() && !last && <button type="button" className="btn" onClick={() => { setError(null); setI(i + 1) }}>{t('partner.refer.skip')}</button>}
          </div>
        )}
        {i > 0 && <button type="button" className="self-start text-[13px] font-semibold text-muted" onClick={() => { setError(null); setI(i - 1) }}>{t('partner.refer.back')}</button>}
      </form>
    </Sheet>
  )
}

/** Their profile for their work: what the team sees. They edit it one question at a time. */
function ProfileCard({ d }: { d: PartnerDashboard }) {
  const { t } = useTranslation()
  const [open, setOpen] = useState(false)
  const fields = PROFILE_FIELDS[d.kind] ?? PROFILE_FIELDS.other
  const filled = fields.filter((k) => d.profile?.[k])
  return (
    <section className="card flex flex-col gap-3 p-4" aria-labelledby="pt-profile-h" data-partner-profile>
      <h2 id="pt-profile-h" className="m-0 text-[15px] font-bold">{t('partner.profile.title')}</h2>
      <p className="m-0 text-[13px] text-muted">{filled.length ? t('partner.profile.text') : t('partner.profile.empty')}</p>
      {filled.length > 0 && (
        <dl className="m-0 grid gap-x-4 gap-y-2 text-[13px] sm:grid-cols-[auto_1fr]">
          {filled.map((k) => (
            <div key={k} className="contents" data-profile-field={k}>
              <dt className="text-muted">{t(`partner.field.${k}`)}</dt>
              <dd className="m-0 font-semibold">{d.profile[k]}</dd>
            </div>
          ))}
        </dl>
      )}
      <button type="button" className="btn self-start" onClick={() => setOpen(true)} data-profile-edit><Icon name="edit" size={16} />{filled.length ? t('partner.profile.edit') : t('partner.profile.add')}</button>
      <ProfileSheet open={open} onClose={() => setOpen(false)} fields={fields} profile={d.profile ?? {}} />
    </section>
  )
}

function ProfileSheet({ open, onClose, fields, profile }: { open: boolean; onClose: () => void; fields: ProfileKey[]; profile: PartnerProfile }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const toast = useToast()
  const [i, setI] = useState(0)
  const [f, setF] = useState<PartnerProfile>(profile)
  const [error, setError] = useState<string | null>(null)
  const close = () => { setI(0); setError(null); onClose() }
  const m = useMutation({
    mutationFn: () => partnerProfileSave({ ...profile, ...f }),
    onSuccess: () => { void qc.invalidateQueries({ queryKey: ['my-partner'] }); toast(t('partner.profile.saved')); close() },
    onError: (e: Error) => setError(e.message),
  })
  const k = fields[i]
  const last = i === fields.length - 1
  return (
    <Sheet open={open} onClose={close} title={t('partner.profile.title')}>
      <form className="flex flex-col gap-3" noValidate data-profile-step={k}
        onSubmit={(e) => { e.preventDefault(); if (last) m.mutate(); else setI(i + 1) }}>
        <p className="m-0 text-[12px] font-semibold text-muted">{t('partner.profile.step', { n: i + 1, total: fields.length })}</p>
        <label htmlFor={`pf-${k}`} className="m-0 text-[20px] font-bold leading-snug">{t(`partner.field.${k}`)}</label>
        {k === 'about'
          ? <TextArea id={`pf-${k}`} rows={3} value={f[k] ?? ''} onChange={(v) => setF({ ...f, [k]: v.slice(0, 300) })} />
          : <TextInput id={`pf-${k}`} value={f[k] ?? ''} maxLength={120} inputMode={k === 'audience' || k === 'team_size' ? 'numeric' : undefined} onChange={(v) => setF({ ...f, [k]: v })} />}
        {error && <Notice tone="error">{error}</Notice>}
        <div className="flex flex-wrap items-center gap-2">
          <button type="submit" className="btn-gold" disabled={m.isPending}>{last ? t('partner.profile.save') : t('partner.profile.next')}</button>
          {!last && <button type="button" className="btn" onClick={() => setI(i + 1)}>{t('partner.profile.skip')}</button>}
        </div>
        {i > 0 && <button type="button" className="self-start text-[13px] font-semibold text-muted" onClick={() => setI(i - 1)}>{t('partner.profile.back')}</button>}
      </form>
    </Sheet>
  )
}
