import { useEffect, useState, type ReactNode } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { olderDb, supabase } from '../lib/supabase'
import { digitsOnly, prettyPhone, telLink, useSite, whatsappLink } from '../db/site'
import { money, moneyIn } from '../lib/format'
import { appOffer, appSignup, countryName, detectCountry } from '../db/worldwide'
import { Field, Notice, TextInput } from '../components/controls'
import { Icon } from '../components/ui'
import { LangToggle, Wordmark, useSiteLook } from './chrome'
import { PRIVACY_VERSION } from './Privacy'
import { planDuration } from './Website'
import { loginEmail, mobileDigits } from '../lib/mobileLogin'
import { loginLinkCheck, loginLinkSetPassword } from '../db/booking'
import { emailConfirmFinish, emailConfirmStart, loginForMobile, passwordResetFinish, passwordResetStart, siteSignupFinish, siteSignupStart } from '../db/access'
import { CodeBoxes, DeckChoices, DeckDone, StepDeck, passwordScore, type DeckStep } from '../components/StepDeck'
import { useAuth } from '../auth'

// Sign in, join and password pages: one for everyone. After signing in, the app sends each
// person to their own place (members to the app, coaches to their day, staff to the CRM).
type T = (k: string, o?: Record<string, unknown>) => string

function authError(msg: string, t: T) {
  if (/not authorized/i.test(msg)) return t('auth.cantEmail')
  if (/rate limit|too many|security purposes/i.test(msg)) return t('auth.tooMany')
  if (/already registered|already exists/i.test(msg)) return t('auth.exists')
  if (/password should|weak password/i.test(msg)) return t('auth.errPwd')
  if (/invalid.*email|email.*invalid|unable to validate email/i.test(msg)) return t('auth.errEmail')
  return msg
}

const origin = () => window.location.origin

export function AuthFrame({ title, sub, children }: { title: string; sub?: ReactNode; children: ReactNode }) {
  const { t } = useTranslation()
  useSiteLook()
  useEffect(() => { document.title = `${title} · Shaan Fitness` }, [title])
  return (
    <div className="min-h-dvh lg:grid lg:grid-cols-[1fr_minmax(480px,560px)]">
      <aside className="relative hidden overflow-hidden border-r border-line lg:flex lg:flex-col lg:justify-between lg:p-12">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0"
          style={{ background: 'radial-gradient(60% 55% at 30% 60%, color-mix(in srgb, var(--color-gold) 24%, transparent), transparent 72%)' }} />
        <div className="relative"><Wordmark /></div>
        <div className="relative flex flex-col gap-6">
          <p className="headline text-[76px]">{t('login.tagline')}</p>
          <p className="m-0 text-[18px] font-semibold text-ink">{t('auth.sideTitle')}</p>
          <ul className="m-0 flex list-none flex-col gap-3 p-0 text-[15px] text-ink-soft">
            {(['side1', 'side2', 'side3'] as const).map((k) => (
              <li key={k} className="flex items-start gap-3"><span aria-hidden="true" className="mt-2 h-1.5 w-1.5 flex-none rounded-full bg-gold" />{t(`auth.${k}`)}</li>
            ))}
          </ul>
        </div>
        <Link to="/" className="relative text-[14px] font-semibold no-underline">← {t('auth.backToSite')}</Link>
      </aside>
      <main className="flex min-h-dvh flex-col px-5 pt-4 pb-10 sm:px-8 lg:px-14">
        <div className="flex items-center justify-between gap-3">
          <Link to="/" className="flex min-h-11 items-center gap-1.5 text-[14px] font-semibold no-underline lg:invisible">
            <Icon name="chevronLeft" size={18} />{t('auth.backToSite')}
          </Link>
          <div className="lang-tall"><LangToggle /></div>
        </div>
        <div className="mx-auto my-auto flex w-full max-w-[420px] flex-col gap-6 py-8">
          <img src="/icon-192.png" alt="Shaan Fitness" width="64" height="64" className="h-16 w-16 rounded-[16px] border border-line lg:hidden" />
          <div className="flex flex-col gap-2.5">
            <h1 className="headline text-[44px]">{title}</h1>
            {sub && <div className="text-[15px] leading-normal text-muted">{sub}</div>}
          </div>
          {children}
        </div>
      </main>
    </div>
  )
}

function Password({ id, value, onChange, autoComplete }: { id: string; value: string; onChange: (v: string) => void; autoComplete: string }) {
  const [show, setShow] = useState(false)
  return (
    <div className="relative">
      <TextInput id={id} type={show ? 'text' : 'password'} autoComplete={autoComplete} value={value} onChange={onChange} className="pr-14" />
      <button type="button" className="absolute top-1/2 right-1 flex h-11 w-11 -translate-y-1/2 items-center justify-center rounded-lg text-muted hover:text-ink"
        aria-label={show ? 'Hide password' : 'Show password'} aria-pressed={show} onClick={() => setShow((s) => !s)}>
        <Icon name="eye" size={18} />
      </button>
    </div>
  )
}

export function Login() {
  const { t } = useTranslation()
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [unconfirmed, setUnconfirmed] = useState<string | null>(null)
  const [resent, setResent] = useState(false)
  const [busy, setBusy] = useState(false)

  // The login actually used: a mobile number's own login, or (part 85) the email login of the team member or client
  // with that mobile number, once the database has checked the password.
  const [usedLogin, setUsedLogin] = useState<string | null>(null)
  const submit = async () => {
    setError(null); setUnconfirmed(null); setResent(false)
    if (!email.trim() || !password) return setError(t('auth.enterBoth'))
    setBusy(true)
    let login = loginEmail(email)
    let msg = (await supabase.auth.signInWithPassword({ email: login, password })).error?.message ?? null
    if (msg && /invalid/i.test(msg) && mobileDigits(email.trim())) {
      try {
        const other = await loginForMobile(email.trim(), password)
        if (other) { login = other; msg = (await supabase.auth.signInWithPassword({ email: other, password })).error?.message ?? null }
      } catch (x) { msg = (x as Error).message }
    }
    setBusy(false)
    setUsedLogin(login)
    if (!msg) return
    if (/not confirmed/i.test(msg)) return setUnconfirmed(login)
    setError(/invalid/i.test(msg) ? t('auth.wrong') : authError(msg, t))
  }
  // A login Supabase left unconfirmed: a code from the gym's mailbox confirms it (part 66); else Supabase's link again.
  const { data: site } = useSite()
  const [confirm, setConfirm] = useState<{ token: string; to: string } | null>(null)
  const [code, setCode] = useState('')
  const resend = async () => {
    if (!unconfirmed) return
    setError(null)
    try {
      const r = await emailConfirmStart(unconfirmed, site?.studio.slug)
      if (r.sent && r.token) { setConfirm({ token: r.token, to: r.to ?? unconfirmed }); setCode(''); return }
    } catch (x) {
      if (!notThereYet((x as Error).message)) { setError((x as Error).message); return }
    }
    const { error: e } = await supabase.auth.resend({ type: 'signup', email: unconfirmed, options: { emailRedirectTo: `${origin()}/login` } })
    if (e) setError(authError(e.message, t)); else setResent(true)
  }
  const confirmAndSignIn = async () => {
    if (!confirm) return
    if (code.length !== 6) { setError(t('deck.join.needCode')); return }
    setError(null); setBusy(true)
    try {
      await emailConfirmFinish(confirm.token, code)
      const { error: e } = await supabase.auth.signInWithPassword({ email: usedLogin ?? loginEmail(email), password })
      if (e) throw new Error(/invalid/i.test(e.message) ? t('auth.wrong') : authError(e.message, t))
    } catch (x) { setError((x as Error).message); setBusy(false) }
  }

  return (
    <AuthFrame title={t('auth.loginTitle')} sub={t('auth.loginSub')}>
      <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); submit() }} noValidate>
        <Field label={t('auth.loginId')} id="email" hint={t('auth.loginIdHint')}><TextInput id="email" type="text" inputMode="email" autoComplete="username" plain value={email} onChange={setEmail} /></Field>
        <Field label={t('auth.password')} id="password"><Password id="password" autoComplete="current-password" value={password} onChange={setPassword} /></Field>
        <Link to="/forgot-password" className="-mt-1 inline-flex min-h-11 items-center self-end text-[13px] font-semibold no-underline">{t('auth.forgot')}</Link>
        {error && <Notice tone="error">{error}</Notice>}
        {unconfirmed && !confirm && (
          <Notice tone="warn">
            {t('auth.notConfirmed', { email: unconfirmed })}{' '}
            {resent ? <strong>{t('auth.resent')}</strong> : <button type="button" className="link-btn" onClick={resend}>{t('deck.join.confirmSend')}</button>}
          </Notice>
        )}
        {confirm && (
          <div className="deck-card" data-dir="fwd" data-deck-step="confirm">
            <span aria-hidden="true" className="deck-light" />
            <h2 className="deck-q text-[24px]">{t('deck.join.confirmQ')}</h2>
            <p className="deck-hint">{t('deck.join.confirmH', { to: confirm.to })}</p>
            <CodeBoxes id="lcode" value={code} onChange={setCode} label={t('deck.join.codeLabel')} />
            <button type="button" className="deck-next" disabled={busy} onClick={() => void confirmAndSignIn()}><span>{t('deck.join.confirmGo')}</span></button>
          </div>
        )}
        <button type="submit" className="btn-gold min-h-[54px] text-[15px]" disabled={busy}>{busy ? t('auth.signingIn') : t('auth.signIn')}</button>
      </form>
      <p className="m-0 border-t border-line pt-5 text-[14px] text-muted">
        {t('auth.newHere')} <Link to="/workouts" className="font-semibold">{t('auth.createAccount')}</Link>
      </p>
    </AuthFrame>
  )
}

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/

/** The database update with the sign-up codes (part 66) isn't in yet: the website uses Supabase's email, as before. */
const notThereYet = (m: string) => /could not find the function|PGRST202|schema cache/i.test(m)

// Joining on the website, one card at a time: name, mobile, email, password, a little about you (optional), and the
// privacy notice. Then a 6-digit code from the gym's mailbox confirms the email, the account is made and the app opens.
// With no mailbox connected (or before part 66), Supabase's confirm link is used, as before.
export function Join() {
  const { t } = useTranslation()
  const [params] = useSearchParams()
  const { data: site } = useSite()
  const planId = params.get('plan')
  const plan = site?.plans.find((p) => p.id === planId)
  const [f, setF] = useState({ first: '', last: '', mobile: '', email: '', password: '', gender: '', interest: '' })
  const [consent, setConsent] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [phase, setPhase] = useState<'deck' | 'code' | 'link'>('deck')
  const [deckKey, setDeckKey] = useState(0)
  const [deckStart, setDeckStart] = useState(0)
  const [token, setToken] = useState<string | null>(null)
  const [codeTo, setCodeTo] = useState('')
  const [code, setCode] = useState('')
  const [resent, setResent] = useState(false)
  const set = (k: keyof typeof f) => (v: string) => setF((x) => ({ ...x, [k]: v }))
  const phone = site?.studio.mobile ?? null
  const mob = digitsOnly(f.mobile).replace(/^(91|0)(?=\d{10}$)/, '')
  const email = f.email.trim().toLowerCase()
  const score = passwordScore(f.password)
  const pwdWords = t('deck.join.pwd', { returnObjects: true }) as unknown as string[]

  const details = () => ({
    email, first_name: f.first.trim(), last_name: f.last.trim() || undefined, phone: mob, password: f.password,
    gender: f.gender || undefined, interest: f.interest || undefined, plan: plan?.id ?? null, privacy_version: PRIVACY_VERSION,
  })
  // Supabase's own confirm-email link (no mailbox connected yet).
  const supabaseSignUp = async () => {
    const { data, error: err } = await supabase.auth.signUp({
      email, password: f.password,
      options: {
        emailRedirectTo: `${origin()}/login`,
        data: {
          signup: 'website', studio: site?.studio.slug ?? 'shaan-fitness', first_name: f.first.trim(), last_name: f.last.trim() || null,
          full_name: `${f.first.trim()} ${f.last.trim()}`.trim(), phone: mob, gender: f.gender || null, interest: f.interest || null,
          plan: plan?.id ?? null, privacy_version: PRIVACY_VERSION,
        },
      },
    })
    if (err) throw new Error(authError(err.message, t))
    if (data.session) return // signed straight in; the app opens their page
    if (data.user && Array.isArray(data.user.identities) && data.user.identities.length === 0) throw new Error(t('auth.exists'))
    setPhase('link')
  }
  const sendCode = async () => {
    let r: { sent: boolean; token?: string; to?: string }
    try { r = await siteSignupStart(email, site?.studio.slug) } catch (x) {
      if (!notThereYet((x as Error).message)) throw x
      r = { sent: false }
    }
    if (r.sent && r.token) { setToken(r.token); setCodeTo(r.to ?? email); setCode(''); setPhase('code'); return }
    await supabaseSignUp()
  }
  const finish = async () => {
    setError(null); setBusy(true)
    try { await sendCode() } catch (x) { setError((x as Error).message) } finally { setBusy(false) }
  }
  const join = async () => {
    if (!token) return
    if (code.length !== 6) { setError(t('deck.join.needCode')); return }
    setError(null); setBusy(true)
    try {
      const r = await siteSignupFinish(token, code, details())
      const { error: err } = await supabase.auth.signInWithPassword({ email: r.email, password: f.password })
      if (err) throw new Error(authError(err.message, t))
      // Signed in: the sign-in wrapper opens their app.
    } catch (x) { setError((x as Error).message); setBusy(false) }
  }
  const again = async () => {
    setError(null); setResent(false)
    try {
      const r = await siteSignupStart(email, site?.studio.slug)
      if (r.sent && r.token) { setToken(r.token); setCode(''); setResent(true) }
    } catch (x) { setError((x as Error).message) }
  }

  if (site && site.studio.can_sign_up === false) {
    return (
      <AuthFrame title={t('auth.joinTitle')}>
        <Notice>{t('auth.closed')}</Notice>
        {phone && (
          <div className="flex flex-wrap gap-2.5">
            <a href={telLink(phone) ?? undefined} className="btn"><Icon name="phone" size={18} />{prettyPhone(phone)}</a>
            <a href={whatsappLink(site.website.whatsapp || phone) ?? undefined} target="_blank" rel="noreferrer" className="btn"><Icon name="whatsapp" size={18} className="wa-green" />WhatsApp</a>
          </div>
        )}
        <Link to="/login" className="text-[14px] font-semibold no-underline">{t('auth.haveAccount')} {t('auth.signIn')}</Link>
      </AuthFrame>
    )
  }

  if (phase === 'link') {
    return (
      <AuthFrame title={t('auth.joinTitle')}>
        <DeckDone title={t('auth.checkTitle')} text={t('auth.checkText', { email })}>
          {error && <Notice tone="error">{error}</Notice>}
          {resent ? <Notice tone="success">{t('auth.resent')}</Notice> : (
            <button type="button" className="btn" onClick={async () => {
              const { error: e } = await supabase.auth.resend({ type: 'signup', email, options: { emailRedirectTo: `${origin()}/login` } })
              if (e) setError(authError(e.message, t)); else setResent(true)
            }}>{t('auth.resend')}</button>
          )}
        </DeckDone>
        <Link to="/login" className="text-[14px] font-semibold no-underline">{t('auth.haveAccount')} {t('auth.signIn')}</Link>
      </AuthFrame>
    )
  }

  if (phase === 'code') {
    return (
      <AuthFrame title={t('auth.joinTitle')}>
        <form className="deck" noValidate onSubmit={(e) => { e.preventDefault(); if (!busy) void join() }}>
          <div className="deck-stack">
            <section className="deck-card" data-dir="fwd" aria-labelledby="deck-q-code" data-deck-step="code">
              <span aria-hidden="true" className="deck-light" />
              <span aria-hidden="true" className="deck-badge"><Icon name="lock" size={24} /></span>
              <h2 id="deck-q-code" className="deck-q">{t('deck.join.codeQ')}</h2>
              <p className="deck-hint">{t('deck.join.codeH', { to: codeTo })}</p>
              <CodeBoxes id="jcode" value={code} onChange={setCode} label={t('deck.join.codeLabel')} />
              {resent && <Notice tone="success">{t('deck.join.resent')}</Notice>}
              {error && <p className="deck-err" role="alert"><Icon name="alert" size={16} />{error}</p>}
              <div className="flex flex-wrap gap-x-5 gap-y-1">
                <button type="button" className="link-btn min-h-11 text-[14px]" onClick={() => void again()}>{t('deck.join.resend')}</button>
                <button type="button" className="link-btn min-h-11 text-[14px]" onClick={() => { setPhase('deck'); setError(null); setDeckStart(2); setDeckKey((k) => k + 1) }}>{t('deck.join.change')}</button>
              </div>
            </section>
          </div>
          <div className="deck-nav">
            <button type="submit" className="deck-next" disabled={busy} data-deck-next><span>{busy ? t('deck.join.joining') : t('deck.join.join')}</span>{!busy && <Icon name="chevronRight" size={20} />}</button>
          </div>
        </form>
      </AuthFrame>
    )
  }

  const steps: DeckStep[] = [
    {
      key: 'name', icon: 'person', title: t('deck.join.nameQ'), hint: t('deck.join.nameH'),
      body: (
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label={t('auth.first')} id="jfirst" required><TextInput id="jfirst" autoComplete="given-name" value={f.first} onChange={set('first')} /></Field>
          <Field label={t('auth.last')} id="jlast"><TextInput id="jlast" autoComplete="family-name" value={f.last} onChange={set('last')} /></Field>
        </div>
      ),
      check: () => (f.first.trim() ? null : t('auth.errName')),
    },
    {
      key: 'mobile', icon: 'phone', title: t('deck.join.mobileQ'), hint: t('deck.join.mobileH'),
      body: (
        <Field label={t('auth.mobile')} id="jmobile" required>
          <div className="flex gap-2">
            <span className="input flex w-[68px] flex-none items-center justify-center text-muted" aria-hidden="true">+91</span>
            <TextInput id="jmobile" type="tel" inputMode="tel" autoComplete="tel-national" value={f.mobile} onChange={set('mobile')} maxLength={14} />
          </div>
        </Field>
      ),
      check: () => (/^[6-9]\d{9}$/.test(mob) ? null : t('auth.errMobile')),
    },
    {
      key: 'email', icon: 'send', title: t('deck.join.emailQ'), hint: t('deck.join.emailH'),
      body: <Field label={t('auth.email')} id="jemail" required><TextInput id="jemail" type="email" inputMode="email" autoComplete="email" value={f.email} onChange={set('email')} /></Field>,
      check: () => (EMAIL_RE.test(f.email.trim()) ? null : t('auth.errEmail')),
    },
    {
      key: 'password', icon: 'lock', title: t('deck.join.pwdQ'), hint: t('deck.join.pwdH'),
      body: (
        <>
          <Field label={t('auth.password')} id="jpass" required><Password id="jpass" autoComplete="new-password" value={f.password} onChange={set('password')} /></Field>
          {f.password && (
            <div className="flex flex-col gap-2" aria-live="polite">
              <div className="deck-meter" data-score={score} aria-hidden="true"><span /><span /><span /><span /></div>
              <span className="text-[13px] font-semibold text-muted">{pwdWords[f.password.length < 8 ? 0 : score] ?? ''}</span>
            </div>
          )}
        </>
      ),
      check: () => (f.password.length >= 8 ? null : t('auth.errPwd')),
    },
    {
      key: 'you', icon: 'sparkle', title: t('deck.join.youQ'), hint: t('deck.join.youH'), optional: true,
      body: (
        <>
          <DeckChoices name="jgender" value={f.gender} onChange={set('gender')}
            options={[{ value: 'male', label: t('auth.male') }, { value: 'female', label: t('auth.female') }, { value: 'other', label: t('auth.other') }]} />
          {(site?.services ?? []).length > 0 && (
            <fieldset className="m-0 flex min-w-0 flex-col gap-2.5 border-0 p-0">
              <legend className="mb-2 p-0 text-[13px] font-semibold text-muted">{t('deck.join.interestQ')}</legend>
              <DeckChoices name="jint" columns={2} value={f.interest} onChange={set('interest')}
                options={(site?.services ?? []).slice(0, 6).map((v) => ({ value: v.name, label: v.name }))} />
            </fieldset>
          )}
        </>
      ),
      check: () => null,
    },
    {
      key: 'agree', icon: 'check', title: t('deck.join.agreeQ'), hint: t('deck.join.agreeH', { name: f.first.trim() || t('auth.first'), email: email || '…' }),
      next: t('deck.join.sendCode'),
      body: (
        <label htmlFor="jconsent" className="flex cursor-pointer items-start gap-3 text-[14px] leading-normal text-ink-soft">
          <input id="jconsent" type="checkbox" className="check mt-0.5" checked={consent} onChange={(e) => setConsent(e.target.checked)} />
          <span>{t('auth.consentA')} <Link to="/privacy" target="_blank" rel="noreferrer" className="underline underline-offset-2">{t('auth.consentLink')}</Link> {t('auth.consentB')}</span>
        </label>
      ),
      check: () => (consent ? null : t('auth.errConsent')),
    },
  ]

  return (
    <AuthFrame title={t('auth.joinTitle')} sub={t('auth.joinSub')}>
      <StepDeck key={deckKey} start={deckStart} steps={steps} onFinish={finish} busy={busy}
        error={error && (
          error === t('auth.cantEmail') && phone ? `${error} ${prettyPhone(phone)}` : error
        )}
        top={plan && (
          <div className="flex items-center justify-between gap-3 rounded-2xl border border-accent-line bg-accent-tint px-4 py-3">
            <div className="min-w-0">
              <div className="text-[12px] font-semibold tracking-[.1em] text-muted uppercase">{t('auth.plan')}</div>
              <div className="truncate text-[15px] font-bold">{plan.name}</div>
              <div className="text-[13px] text-muted">{money(plan.total_price)} · {planDuration(plan, t)}</div>
            </div>
            <Link to="/#plans" className="flex-none text-[13px] font-semibold no-underline">Change</Link>
          </div>
        )} />
      <p className="m-0 border-t border-line pt-5 text-[14px] text-muted">
        {t('auth.haveAccount')} <Link to="/login" className="font-semibold">{t('auth.signIn')}</Link>
      </p>
    </AuthFrame>
  )
}

export function ForgotPassword() {
  const { t } = useTranslation()
  const { data: site } = useSite()
  const [login, setLogin] = useState('')
  const [step, setStep] = useState<'ask' | 'code' | 'email' | 'desk'>('ask')
  const [sent, setSent] = useState<{ token: string; to: string } | null>(null)
  const [code, setCode] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const phone = site?.studio.mobile ?? null
  // A code on WhatsApp (or by email) through the gym's own WhatsApp and mailbox. Supabase's own reset email only
  // reaches the Supabase account's team, so it is used only when the gym can't send a code and they gave an email.
  const start = async () => {
    setError(null)
    if (!mobileDigits(login.trim()) && !EMAIL_RE.test(login.trim())) return setError(t('auth.enterId'))
    setBusy(true)
    try {
      // Until the database has the code reset (update.sql), an email gets Supabase's own link as before.
      const r = await passwordResetStart(login.trim()).catch((e: Error) => {
        if (olderDb(e.message)) return { sent: false, token: undefined, to: undefined, email_link: EMAIL_RE.test(login.trim()) }
        // The gym's WhatsApp couldn't send (an older database says so as an error): the front desk, not the service's details.
        if (/couldn.t be sent on (WhatsApp|email): /i.test(e.message)) return { sent: false, token: undefined, to: undefined, email_link: false }
        throw e
      })
      if (r.sent && r.token) { setSent({ token: r.token, to: (r.to ?? []).join(', ') }); setStep('code'); return }
      if (r.email_link) {
        const { error: e } = await supabase.auth.resetPasswordForEmail(login.trim(), { redirectTo: `${origin()}/reset-password` })
        if (e) throw new Error(authError(e.message, t))
        setStep('email'); return
      }
      setStep('desk')
    } catch (e) { setError((e as Error).message) } finally { setBusy(false) }
  }
  const finish = async () => {
    setError(null)
    if (!/^\d{6}$/.test(code.trim())) return setError(t('auth.codeSix'))
    if (password.length < 8) return setError(t('auth.errPwd'))
    setBusy(true)
    try {
      const r = await passwordResetFinish(sent!.token, code.trim(), password)
      const { error: e } = await supabase.auth.signInWithPassword({ email: r.email, password })
      if (e) throw new Error(authError(e.message, t))
    } catch (e) { setError((e as Error).message); setBusy(false) }
  }
  return (
    <AuthFrame title={t('auth.forgotTitle')} sub={step === 'ask' ? t('auth.resetSub') : undefined}>
      {step === 'ask' && (
        <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); if (!busy) void start() }} noValidate>
          <Field label={t('auth.loginId')} id="femail"><TextInput id="femail" type="text" inputMode="email" autoComplete="username" plain value={login} onChange={setLogin} /></Field>
          {error && <Notice tone="error">{error}</Notice>}
          <button type="submit" className="btn-gold min-h-[54px] text-[15px]" disabled={busy}>{busy ? t('auth.sending') : t('auth.send')}</button>
        </form>
      )}
      {step === 'code' && sent && (
        <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); if (!busy) void finish() }} noValidate>
          <Notice tone="success">{t('auth.codeSent', { to: sent.to })}</Notice>
          <Field label={t('auth.code')} id="fcode"><TextInput id="fcode" inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={code} onChange={(v) => setCode(v.replace(/\D/g, ''))} /></Field>
          <Field label={t('auth.newPassword')} id="fpass" hint={t('auth.pwdHint')}><Password id="fpass" autoComplete="new-password" value={password} onChange={setPassword} /></Field>
          {error && <Notice tone="error">{error}</Notice>}
          <button type="submit" className="btn-gold min-h-[54px] text-[15px]" disabled={busy}>{busy ? t('auth.saving') : t('auth.resetSave')}</button>
          <button type="button" className="link-btn self-start text-[14px]" onClick={() => { setStep('ask'); setSent(null); setCode(''); setError(null) }}>{t('auth.otherLogin')}</button>
        </form>
      )}
      {step === 'email' && <Notice tone="success">{t('auth.sent')}</Notice>}
      {step === 'desk' && (
        <Notice>
          {t('auth.askDesk')}
          {phone && (
            <span className="mt-2 flex flex-wrap gap-4">
              <a href={telLink(phone) ?? undefined}>{prettyPhone(phone)}</a>
              <a href={whatsappLink(site?.website.whatsapp || phone, t('auth.deskText', { id: login.trim() })) ?? undefined} target="_blank" rel="noreferrer" data-desk-wa>WhatsApp</a>
            </span>
          )}
        </Notice>
      )}
      <Link to="/login" className="inline-flex min-h-11 items-center text-[14px] font-semibold no-underline">← {t('auth.signIn')}</Link>
    </AuthFrame>
  )
}

/** Opened from the "reset your password" email: the link signs the person in, then they choose a new password. */
export function ResetPassword() {
  const { t } = useTranslation()
  const navigate = useNavigate()
  const [password, setPassword] = useState('')
  const [again, setAgain] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const submit = async () => {
    setError(null)
    if (password.length < 8) return setError(t('auth.errPwd'))
    if (password !== again) return setError(t('auth.mismatch'))
    setBusy(true)
    const { error: e } = await supabase.auth.updateUser({ password })
    setBusy(false)
    if (e) return setError(/session|missing/i.test(e.message) ? t('auth.expired') : authError(e.message, t))
    navigate('/login', { replace: true })
  }
  return (
    <AuthFrame title={t('auth.newPassword')}>
      <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); submit() }} noValidate>
        <Field label={t('auth.password')} id="np" hint={t('auth.pwdHint')}><Password id="np" autoComplete="new-password" value={password} onChange={setPassword} /></Field>
        <Field label={t('auth.again')} id="np2"><Password id="np2" autoComplete="new-password" value={again} onChange={setAgain} /></Field>
        {error && <Notice tone="error">{error}</Notice>}
        <button type="submit" className="btn-gold min-h-[54px] text-[15px]" disabled={busy}>{busy ? t('auth.saving') : t('auth.save')}</button>
      </form>
    </AuthFrame>
  )
}

/** The front desk's set-password link (/set-password/<token>): the client chooses a password, is signed in and the app opens. */
export function SetPasswordLink() {
  const { t } = useTranslation()
  const { token = '' } = useParams()
  const navigate = useNavigate()
  const { user } = useAuth()
  const who = useQuery({ queryKey: ['login-link', token], queryFn: () => loginLinkCheck(token), retry: false, staleTime: Infinity })
  const [password, setPassword] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState(false)
  useEffect(() => { if (done && user) navigate('/app', { replace: true }) }, [done, user, navigate])
  const submit = async () => {
    setError(null)
    if (password.length < 8) return setError(t('auth.errPwd'))
    setBusy(true)
    try {
      const res = await loginLinkSetPassword(token, password)
      const { error: e } = await supabase.auth.signInWithPassword({ email: res.email, password })
      if (e) throw new Error(authError(e.message, t))
      setDone(true)
    } catch (e) {
      setError((e as Error).message)
      setBusy(false)
    }
  }
  if (who.isLoading) return <AuthFrame title={t('auth.linkTitle')}><p className="m-0 text-muted">…</p></AuthFrame>
  if (!who.data && !done) {
    return (
      <AuthFrame title={t('auth.linkTitle')}>
        <Notice tone="error">{t('auth.linkBad')}</Notice>
        <Link to="/login" className="inline-flex min-h-11 items-center text-[14px] font-semibold no-underline">← {t('auth.signIn')}</Link>
      </AuthFrame>
    )
  }
  return (
    <AuthFrame title={t('auth.linkTitle')} sub={who.data ? t('auth.linkSub', { name: who.data.name, mobile: who.data.mobile }) : undefined}>
      <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); if (!busy) void submit() }} noValidate>
        <Field label={t('auth.password')} id="lp" hint={t('auth.pwdHint')}><Password id="lp" autoComplete="new-password" value={password} onChange={setPassword} /></Field>
        {error && <Notice tone="error">{error}</Notice>}
        <button type="submit" className="btn-gold min-h-[54px] text-[15px]" disabled={busy}>{busy ? t('auth.saving') : t('auth.linkSave')}</button>
      </form>
    </AuthFrame>
  )
}

// The app for anyone, anywhere (part 59): free workouts, App Premium at the price for where they live, and a free
// account in one step (an email and a password; nothing to confirm). Signed in at once, the app opens.
export function WorkoutsJoin() {
  const { t, i18n } = useTranslation()
  const navigate = useNavigate()
  const [country, setCountry] = useState<string | null | undefined>(undefined)
  useEffect(() => { void detectCountry().then(setCountry) }, [])
  const offer = useQuery({ queryKey: ['app-offer', country], queryFn: () => appOffer(country ?? null), enabled: country !== undefined, staleTime: 300_000 })
  const [f, setF] = useState({ first: '', last: '', email: '', password: '' })
  const [consent, setConsent] = useState(false)
  const score = passwordScore(f.password)
  const pwdWords = t('deck.join.pwd', { returnObjects: true }) as unknown as string[]
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const set = (k: keyof typeof f) => (v: string) => setF((x) => ({ ...x, [k]: v }))
  const o = offer.data?.offer
  const month = o?.terms.find((x) => x.code === '1m') ?? o?.terms[0]
  const year = o?.terms.find((x) => x.days >= 360)

  const submit = async () => {
    setError(null)
    setBusy(true)
    try {
      const r = await appSignup({ first_name: f.first.trim(), last_name: f.last.trim(), email: f.email.trim(), password: f.password, country: country ?? null })
      const { error: err } = await supabase.auth.signInWithPassword({ email: r.email, password: f.password })
      if (err) throw new Error(authError(err.message, t))
      navigate('/app', { replace: true })
    } catch (x) { setError((x as Error).message) } finally { setBusy(false) }
  }

  if (offer.data && !offer.data.open) {
    return <AuthFrame title={t('wa.title')}><Notice>{t('wa.closed')}</Notice><Link to="/login" className="text-[14px] font-semibold no-underline">{t('wa.have')} {t('wa.signIn')}</Link></AuthFrame>
  }
  return (
    <AuthFrame title={t('wa.title')} sub={t('wa.sub')}>
      <div className="grid gap-3 sm:grid-cols-2" data-wa-offer>
        <section className="card flex flex-col gap-2 p-4">
          <h2 className="m-0 text-[16px] font-bold">{t('wa.freeTitle')}</h2>
          <ul className="m-0 flex list-none flex-col gap-1.5 p-0 text-[13px] text-ink-soft">
            {(['free1', 'free2', 'free3', 'free4'] as const).map((k) => <li key={k} className="flex gap-2"><Icon name="check" size={15} className="mt-0.5 flex-none text-gold" />{t(`wa.${k}`)}</li>)}
          </ul>
        </section>
        <section className="card flex flex-col gap-2 border-accent-line p-4" data-wa-premium>
          <h2 className="m-0 text-[16px] font-bold">{t('wa.premTitle')}</h2>
          {month ? (
            <p className="m-0 text-[15px] font-bold text-gold" data-wa-price>
              {year ? t('wa.premPrice', { month: moneyIn(month.price, o!.currency), year: moneyIn(year.price, o!.currency) }) : t('wa.premMonth', { month: moneyIn(month.price, o!.currency) })}
            </p>
          ) : <span className="skeleton h-4 w-3/4 rounded" aria-hidden="true" />}
          <ul className="m-0 flex list-none flex-col gap-1.5 p-0 text-[13px] text-ink-soft">
            {(['prem0', 'prem1', 'prem2', 'prem3', 'prem4'] as const).map((k) => <li key={k} className={`flex gap-2 ${k === 'prem0' ? 'font-semibold text-ink' : ''}`}><Icon name="check" size={15} className="mt-0.5 flex-none text-gold" />{t(`wa.${k}`)}</li>)}
          </ul>
        </section>
      </div>
      {o && (
        <p className="m-0 text-[12px] text-muted" data-wa-country={o.country}>
          {t('wa.pricesFor', { country: countryName(o.country, i18n.language === 'te' ? 'te' : 'en') })} · {t('wa.elsewhere')}
          {o.country === 'IN' && <> · <Link to="/book" className="font-semibold">{t('wa.gymLink')}</Link></>}
        </p>
      )}
      {/* The free account, one card at a time: name, email, password, the privacy notice. */}
      <div className="flex flex-col gap-3" data-wa-form>
        <h2 className="m-0 text-[18px] font-bold">{t('wa.formTitle')}</h2>
        <StepDeck name="workouts-join" busy={busy} error={error} onFinish={submit} steps={[
          {
            key: 'name', icon: 'person', title: t('deck.join.nameQ'),
            body: (
              <div className="grid gap-3 sm:grid-cols-2">
                <Field label={t('auth.first')} id="wfirst" required><TextInput id="wfirst" autoComplete="given-name" value={f.first} onChange={set('first')} /></Field>
                <Field label={t('auth.last')} id="wlast"><TextInput id="wlast" autoComplete="family-name" value={f.last} onChange={set('last')} /></Field>
              </div>
            ),
            check: () => (f.first.trim() ? null : t('auth.errName')),
          },
          {
            key: 'email', icon: 'send', title: t('deck.join.emailQ'), hint: t('deck.join.emailH'),
            body: <Field label={t('auth.email')} id="wemail" required><TextInput id="wemail" type="email" inputMode="email" autoComplete="email" value={f.email} onChange={set('email')} /></Field>,
            check: () => (EMAIL_RE.test(f.email.trim()) ? null : t('auth.errEmail')),
          },
          {
            key: 'password', icon: 'lock', title: t('deck.join.pwdQ'), hint: t('deck.join.pwdH'),
            body: (
              <>
                <Field label={t('auth.password')} id="wpass" required><Password id="wpass" autoComplete="new-password" value={f.password} onChange={set('password')} /></Field>
                {f.password && (
                  <div className="flex flex-col gap-2" aria-live="polite">
                    <div className="deck-meter" data-score={score} aria-hidden="true"><span /><span /><span /><span /></div>
                    <span className="text-[13px] font-semibold text-muted">{pwdWords[f.password.length < 8 ? 0 : score] ?? ''}</span>
                  </div>
                )}
              </>
            ),
            check: () => (f.password.length >= 8 ? null : t('auth.errPwd')),
          },
          {
            key: 'agree', icon: 'check', title: t('deck.join.agreeQ'), next: busy ? t('wa.creating') : t('wa.create'),
            body: (
              <label htmlFor="wconsent" className="flex cursor-pointer items-start gap-3 text-[14px] leading-normal text-ink-soft">
                <input id="wconsent" type="checkbox" className="check mt-0.5" checked={consent} onChange={(e) => setConsent(e.target.checked)} />
                <span>{t('auth.consentA')} <Link to="/privacy" target="_blank" rel="noreferrer" className="underline underline-offset-2">{t('auth.consentLink')}</Link> {t('auth.consentB')}</span>
              </label>
            ),
            check: () => (consent ? null : t('wa.errAgree')),
          },
        ] satisfies DeckStep[]} />
      </div>
      <Link to="/login" className="text-[14px] font-semibold no-underline">{t('wa.have')} {t('wa.signIn')}</Link>
    </AuthFrame>
  )
}
