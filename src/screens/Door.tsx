import { useEffect, useRef, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { homeFor, startAuth, useAuth } from '../auth'
import { doorCheckIn, doorInfo, doorRequestStatus, doorStatus, type DoorResult } from '../db/access'
import { telLink, useSite } from '../db/site'
import { fmtTime } from '../lib/dates'
import { Notice } from '../components/controls'
import { BrandMark, Icon } from '../components/ui'
import { locate, locationPermission, onVpn, phoneKind, type Spot } from '../lib/where'
import { deviceBeep } from '../lib/beep'
import { supabase } from '../lib/supabase'

// The door QR (/door/<code>): scanned with the phone's camera or in the app. Signed in, it checks the person in (the app
// knows who from their login), and asks the eSSL device to open the door; the page shows when it has. Signed out, it
// asks them to sign in and comes back here. The same QR hangs at the exit (part 54): scanned by someone inside, it
// checks them out and opens the door; when the server can't tell, the page asks "Coming in or leaving?".
// When the owner limits the door to phones at the gym, the page needs the phone's location. A pop-up says why and which
// answer to pick before the phone asks; there is no "not now" in it. If location is blocked, switched off, only
// approximate, or the phone is on a VPN, the pop-up says how to fix that on this phone, then tries again.

export const NEXT_KEY = 'sf.next'

// Outside their start time: the phone buzzes and a pop-up asks them to call the front desk, whose screen shows them
// waiting with "Let in". While it is open, the page checks every few seconds whether they were let in.
function TimeGate({ res, onLetIn, onClose }: { res: DoorResult; onLetIn: (op: string | null) => void; onClose: () => void }) {
  const { t } = useTranslation()
  const site = useSite()
  const ref = useRef<HTMLDialogElement>(null)
  const [answer, setAnswer] = useState<'waiting' | 'declined'>('waiting')
  useEffect(() => {
    const d = ref.current
    if (d && !d.open) d.showModal()
    try { navigator.vibrate?.([250, 120, 250, 120, 400]) } catch { /* no vibration on this phone */ }
    return () => { if (d?.open) d.close() }
  }, [])
  useEffect(() => {
    if (!res.request) return
    let live = true
    let n = 0
    const look = async () => {
      if (!live) return
      n++
      const s = await doorRequestStatus(res.request!).catch(() => null)
      if (!live) return
      if (s?.status === 'let_in') { onLetIn(s.op); return }
      if (s?.status === 'declined') { setAnswer('declined'); return }
      if (n < 200) window.setTimeout(() => { void look() }, 3000)   // about 10 minutes
    }
    void look()
    return () => { live = false }
  }, [res.request]) // eslint-disable-line react-hooks/exhaustive-deps
  const tel = telLink(site.data?.studio.mobile ?? '+919642467896')
  return (
    <dialog ref={ref} onCancel={(e) => { e.preventDefault(); onClose() }} aria-labelledby="time-h" aria-describedby="time-sub" data-gate="time"
      className="m-0 mt-auto max-h-[92dvh] w-full max-w-none overflow-y-auto rounded-t-[22px] border border-line bg-surface p-0 text-left text-ink backdrop:bg-black/70 sm:m-auto sm:max-w-[440px] sm:rounded-[22px]">
      <div className="flex flex-col gap-4 px-5 pt-6 pb-6">
        <span className="flex h-14 w-14 items-center justify-center rounded-2xl bg-amber/15 text-amber"><Icon name="clock" size={28} /></span>
        <h2 id="time-h" className="title m-0 text-[26px]">{res.today ? t('door.time.title') : t('door.time.titleNone')}</h2>
        <p id="time-sub" className="m-0 text-[15px] leading-relaxed text-ink-soft">
          {res.today ? t('door.time.sub', { start: res.start, from: res.from, to: res.to }) : t('door.time.subNone', { start: res.start })}
        </p>
        <p className="m-0 text-[15px] font-semibold">{t('door.time.call')}</p>
        {tel && <a href={tel} className="btn-gold flex min-h-[54px] w-full items-center justify-center gap-2 text-[15px] no-underline" autoFocus><Icon name="phone" size={18} />{t('door.time.callDesk')}</a>}
        <p className="m-0 flex items-center gap-2 text-[14px] text-muted" role="status" data-answer={answer}>
          {answer === 'waiting' ? <><span className="h-3 w-3 animate-pulse rounded-full bg-amber" aria-hidden="true" />{t('door.time.waiting')}</> : t('door.time.declined')}
        </p>
        {res.can_change && <Link to="/app?times=1" className="btn min-h-12 w-full no-underline">{t('door.time.change')}</Link>}
        <button type="button" className="btn min-h-12 w-full" onClick={onClose}>{t('door.time.ok')}</button>
      </div>
    </dialog>
  )
}

// The device's own answer, drawn as its screen shows it: a refusal (outside their time, or no active plan) with a red ✗
// and two beeps, as when a finger or card is refused there; a green ✓ when the door opens for them.
const two = (n: number) => String(n).padStart(2, '0')
const deviceClock = (d: Date) => `${two(d.getFullYear() % 100)}-${two(d.getMonth() + 1)}-${two(d.getDate())} ${two(d.getHours())}:${two(d.getMinutes())}`
function DeviceVerdict({ kind, code, name, bye }: { kind: 'time' | 'membership' | 'ok'; code: string | null; name: string; bye?: boolean }) {
  const { t } = useTranslation()
  const [at] = useState(() => new Date())
  useEffect(() => {
    deviceBeep(kind === 'ok' ? 'accept' : 'refuse')
    try { navigator.vibrate?.(kind === 'ok' ? 120 : [120, 80, 120, 80, 120]) } catch { /* no vibration on this phone */ }
  }, [kind])
  const ok = kind === 'ok'
  return (
    <div className="w-full overflow-hidden rounded-2xl border border-white/10 text-left text-white shadow-lg" data-verdict={kind}
      style={{ background: 'linear-gradient(160deg, #2c2f6e 0%, #4a4ea6 55%, #3a3d86 100%)' }} role="alert" aria-label={ok ? t('door.verdict.okAria') : t('door.verdict.noAria')}>
      <div className="flex items-center justify-between bg-white/15 px-3 py-1.5 text-[12px] font-semibold tabular-nums">
        <span>{deviceClock(at)}</span>
        <span className="flex items-center gap-1.5 opacity-80" aria-hidden="true"><Icon name="qr" size={13} /><Icon name="lock" size={13} /></span>
      </div>
      <div className="grid grid-cols-[auto_1fr] items-center gap-4 px-4 py-5">
        <span className={`flex h-16 w-16 items-center justify-center rounded-xl ${ok ? 'text-[#4ade80]' : 'text-[#ff4d4d]'}`} aria-hidden="true">
          <Icon name={ok ? 'check' : 'close'} size={54} />
        </span>
        <div className="flex flex-col gap-1 text-[14px] font-semibold leading-snug">
          <span>{t('door.verdict.verify')}</span>
          {ok ? <span>{t(bye ? 'door.verdict.bye' : 'door.verdict.ok', { name })}</span> : <span>{kind === 'time' ? t('door.verdict.time') : t('door.verdict.membership')}</span>}
          {!ok && <span>{t('door.verdict.failed')}</span>}
        </div>
      </div>
      <div className="px-4 pb-3 text-[12px] font-semibold tabular-nums opacity-90">{t('door.verdict.user')} : {code ?? name}</div>
    </div>
  )
}

type Gate = 'ask' | 'blocked' | 'off' | 'precise' | 'vpn'
/** A far-off answer this vague is the phone's approximate location (or a VPN's), not the person's real place. */
const VAGUE_METRES = 250

function LocationGate({ gate, onGo, home }: { gate: Gate; onGo: () => void; home: string }) {
  const { t } = useTranslation()
  const ref = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const d = ref.current
    if (d && !d.open) d.showModal()
    return () => { if (d?.open) d.close() }
  }, [])
  const phone = phoneKind()
  const iphone = phone.startsWith('iphone')
  const key = gate === 'blocked' ? `door.loc.blocked.${phone}`
    : gate === 'off' ? `door.loc.off.${iphone ? 'iphone' : phone}`
    : gate === 'precise' ? `door.loc.precise.${phone === 'iphoneChrome' ? 'iphoneChrome' : iphone ? 'iphone' : phone}`
    : gate === 'vpn' ? 'door.loc.vpn' : null
  const steps = key ? (t(key, { returnObjects: true }) as unknown as string[]) : []
  return (
    // Escape doesn't close it: the door needs the location, so the way on is to allow it.
    <dialog ref={ref} onCancel={(e) => e.preventDefault()} aria-labelledby="loc-h" aria-describedby="loc-sub" data-gate={gate}
      className="m-0 mt-auto max-h-[92dvh] w-full max-w-none overflow-y-auto rounded-t-[22px] border border-line bg-surface p-0 text-left text-ink backdrop:bg-black/70 sm:m-auto sm:max-w-[440px] sm:rounded-[22px]">
      <div className="flex flex-col gap-4 px-5 pt-6 pb-6">
        <span className={`flex h-14 w-14 items-center justify-center rounded-2xl ${gate === 'ask' ? 'bg-accent-tint text-gold' : 'bg-amber/15 text-amber'}`}>
          <Icon name={gate === 'vpn' ? 'lock' : 'pin'} size={28} />
        </span>
        <h2 id="loc-h" className="title m-0 text-[26px]">{t(`door.loc.${gate}Title`)}</h2>
        <p id="loc-sub" className="m-0 text-[15px] leading-relaxed text-ink-soft">{t(`door.loc.${gate}Sub`)}</p>
        {gate === 'ask' ? (
          <div className="rounded-xl bg-surface-2 px-4 py-3 text-[15px]">
            <p className="m-0 text-muted">{t('door.loc.askPick')}</p>
            <p className="m-0 mt-1 font-semibold" data-pick>{t(`door.loc.askPhone.${phone}`)}</p>
          </div>
        ) : (
          <ol className="m-0 flex flex-col gap-2 pl-5 text-[15px] leading-relaxed" data-steps>
            {steps.map((x) => <li key={x}>{x}</li>)}
          </ol>
        )}
        <button type="button" className="btn-gold min-h-[54px] w-full text-[15px]" onClick={onGo} autoFocus>
          {gate === 'ask' ? t('door.loc.allow') : t('door.loc.done')}
        </button>
        {gate !== 'ask' && <Link to={home} className="btn min-h-12 w-full no-underline">{t('door.openApp')}</Link>}
      </div>
    </dialog>
  )
}

export default function Door() {
  const { t } = useTranslation()
  const { code = '' } = useParams()
  const navigate = useNavigate()
  const { ready, user, session } = useAuth()
  const info = useQuery({ queryKey: ['door', code], queryFn: () => doorInfo(code), retry: false, staleTime: 60_000 })
  const [state, setState] = useState<'idle' | 'locating' | 'checking' | 'done'>('idle')
  const [res, setRes] = useState<DoorResult | null>(null)
  const [door, setDoor] = useState<'waiting' | 'open' | 'slow' | 'none'>('waiting')
  const [gate, setGate] = useState<Gate | null>(null)
  const [timeOpen, setTimeOpen] = useState(false)
  const [byDesk, setByDesk] = useState(false)
  const ran = useRef(false)
  useEffect(() => { void startAuth(); try { sessionStorage.removeItem(NEXT_KEY) } catch { /* nothing kept */ } }, [])
  // Their code on the device (biometric code, else the mobile number's last 10 digits), for the device-style answer.
  const myCode = useQuery({
    queryKey: ['door-code', user?.memberId], enabled: !!user?.memberId, retry: false, staleTime: 10 * 60_000,
    queryFn: async () => {
      const r = await supabase.from('members').select('phone, biometric_code').eq('id', user!.memberId!).maybeSingle()
      const m = r.data as { phone: string | null; biometric_code: string | null } | null
      return m ? (m.biometric_code?.trim() || (m.phone ?? '').replace(/\D/g, '').slice(-10) || null) : null
    },
  })

  // asked: the person has just tapped a button in the pop-up, so the phone may ask them straight away (and must, on an
  // iPhone, while the tap is still fresh: nothing is awaited before locate()). Trying again always takes a new position.
  const run = async (asked = false, fresh = asked, dir?: 'in' | 'out') => {
    setRes(null); setDoor('waiting'); setGate(null)
    let spot: Spot | null = null
    let vpn: Promise<boolean> = Promise.resolve(false)
    if (info.data?.near) {
      setState('locating')
      vpn = onVpn()   // in parallel; only needed when the location can't be found or is vague and far off
      if (!asked) {
        const may = await locationPermission()
        if (may === 'prompt' || may === 'unknown') return setGate('ask')
        if (may === 'denied') return setGate('blocked')
      }
      const got = await locate(fresh)
      if ('miss' in got) {
        if (got.miss === 'denied') return setGate('blocked')
        return setGate((await vpn) ? 'vpn' : 'off')
      }
      spot = got.spot
    }
    setState('checking')
    try {
      const r = await doorCheckIn({ code, lat: spot?.lat, lng: spot?.lng, accuracy: spot?.accuracy, dir })
      if (!r.ok && r.reason === 'far' && spot && spot.accuracy > VAGUE_METRES) {
        setState('locating')
        return setGate((await vpn) ? 'vpn' : 'precise')
      }
      if (!r.ok && r.reason === 'far') { setRes({ ...r, message: t('door.far') }); setState('done'); return }
      setRes(r)
      if (r.ok && !r.door) setDoor('none')
      // Outside their time: the device-style refusal first, then the pop-up to call the front desk.
      if (!r.ok && r.reason === 'time') window.setTimeout(() => setTimeOpen(true), 2500)
    } catch (e) {
      setRes({ ok: false, message: (e as Error).message })
    }
    setState('done')
  }
  useEffect(() => {
    if (ran.current || !ready || !user || !info.isSuccess || !info.data) return
    ran.current = true
    void run()
  }, [ready, user, info.isSuccess, info.data]) // eslint-disable-line react-hooks/exhaustive-deps
  // The device answers within a few seconds of opening.
  useEffect(() => {
    if (!res?.ok || !res.op) return
    let n = 0
    let live = true
    const look = async () => {
      if (!live) return
      n++
      const s = await doorStatus(res.op!).catch(() => null)
      if (!live) return
      if (s?.status === 'done') { setDoor('open'); return }
      if (s?.status === 'failed' || n > 14) { setDoor('slow'); return }
      window.setTimeout(() => { void look() }, 1500)
    }
    void look()
    return () => { live = false }
  }, [res])

  const signIn = () => { try { sessionStorage.setItem(NEXT_KEY, `/door/${code}`) } catch { /* this visit only */ } navigate('/login') }
  const first = (res?.name ?? user?.name ?? '').split(' ')[0]

  return (
    <div className="flex min-h-dvh flex-col items-center justify-center gap-6 px-5 py-10 text-center">
      <BrandMark />
      <div className="card flex w-full max-w-[420px] flex-col items-center gap-4 p-7" aria-live="polite">
        {info.isLoading || !ready ? <p className="m-0 text-muted">…</p>
          : !info.data ? <Notice tone="error">{t('door.wrongCode')}</Notice>
          : !session || !user ? (
            <>
              <span className="flex h-16 w-16 items-center justify-center rounded-2xl bg-accent-tint text-gold"><Icon name="qr" size={30} /></span>
              <h1 className="headline m-0 text-[34px]">{t('door.title')}</h1>
              <p className="m-0 text-[15px] text-muted">{t('door.signInSub')}</p>
              <button type="button" className="btn-gold min-h-[54px] w-full text-[15px]" onClick={signIn}>{t('door.signIn')}</button>
            </>
          ) : gate ? (
            <>
              <span className="flex h-16 w-16 items-center justify-center rounded-2xl bg-accent-tint text-gold"><Icon name="pin" size={30} /></span>
              <p className="m-0 text-[16px] font-semibold">{t('door.located')}</p>
            </>
          ) : state !== 'done' ? (
            <>
              <span className="h-12 w-12 animate-spin rounded-full border-4 border-line border-t-gold" aria-hidden="true" />
              <p className="m-0 text-[16px] font-semibold">{state === 'locating' ? t('door.locating') : t('door.checking')}</p>
            </>
          ) : res?.ok && res.action === 'out' ? (
            <div className="flex w-full flex-col items-center gap-4" data-door-out>
              {res.kind === 'member' && <DeviceVerdict kind="ok" bye code={myCode.data ?? null} name={first} />}
              <h1 className="headline m-0 text-[30px]">{t('door.out.title', { name: first })}</h1>
              {res.checked_out_at && <p className="m-0 text-[15px] text-ink-soft" data-out-time>
                {res.minutes ? t('door.out.sub', { time: fmtTime(res.checked_out_at), mins: res.minutes }) : t('door.out.at', { time: fmtTime(res.checked_out_at) })}</p>}
              <p className="m-0 text-[14px] font-semibold" data-door={door}>{door === 'open' ? t('door.out.opened') : door === 'waiting' ? t('door.out.opening') : ''}</p>
              {door === 'none' && <Notice>{t('door.out.noDoor')}</Notice>}
              {door === 'slow' && <Notice tone="warn">{t('door.slow')}</Notice>}
              <Link to={homeFor(user.role)} className="btn min-h-12 w-full no-underline">{t('door.openApp')}</Link>
            </div>
          ) : res?.reason === 'which' ? (
            <div className="flex w-full flex-col items-center gap-4" data-door-which>
              <span className="flex h-16 w-16 items-center justify-center rounded-2xl bg-accent-tint text-gold"><Icon name="qr" size={30} /></span>
              <h1 className="headline m-0 text-[30px]">{t('door.which.title')}</h1>
              {res.checked_in_at && <p className="m-0 text-[15px] text-ink-soft">{t('door.which.sub', { time: fmtTime(res.checked_in_at) })}</p>}
              <button type="button" className="btn-gold min-h-[54px] w-full text-[15px]" onClick={() => { void run(false, false, 'out') }} data-dir="out">{t('door.which.out')}</button>
              <button type="button" className="btn min-h-[54px] w-full text-[15px]" onClick={() => { void run(false, false, 'in') }} data-dir="in">{t('door.which.in')}</button>
            </div>
          ) : res?.ok ? (
            <>
              {res.kind === 'member' && <DeviceVerdict kind="ok" code={myCode.data ?? null} name={first} />}
              <span className={`flex h-20 w-20 items-center justify-center rounded-full ${door === 'open' || door === 'waiting' ? 'bg-green/15 text-green' : 'bg-amber/15 text-amber'} ${res.kind === 'member' ? 'hidden' : ''}`} data-door={door}>
                <Icon name="check" size={42} />
              </span>
              <h1 className="headline m-0 text-[30px]">{res.action === 'back' ? t('door.back', { name: first }) : door === 'open' ? t('door.opened') : t('door.opening', { name: first })}</h1>
              {res.checked_in_at && <p className="m-0 text-[14px] text-muted">{t('door.checkedAt', { time: fmtTime(res.checked_in_at) })}</p>}
              {byDesk && <p className="m-0 text-[14px] font-semibold text-green" data-by-desk>{t('door.time.letIn')}</p>}
              {door === 'none' && <Notice>{t('door.noDoor')}</Notice>}
              {door === 'slow' && <Notice tone="warn">{t('door.slow')}</Notice>}
              <Link to={homeFor(user.role)} className="btn min-h-12 w-full no-underline">{t('door.openApp')}</Link>
            </>
          ) : (
            <>
              {res?.reason === 'time' || res?.reason === 'membership'
                ? <DeviceVerdict kind={res.reason} code={myCode.data ?? null} name={first} />
                : <span className="flex h-16 w-16 items-center justify-center rounded-full bg-red/15 text-red"><Icon name="close" size={32} /></span>}
              <p className="m-0 text-[16px] font-semibold" role={res?.reason === 'time' || res?.reason === 'membership' ? undefined : 'alert'}>{res?.message}</p>
              {res?.reason === 'details' && <Link to={`/app/details?next=${encodeURIComponent(`/door/${code}`)}`} className="btn-gold min-h-12 w-full no-underline">{t('door.addDetails')}</Link>}
              {res?.reason === 'membership' && <Link to="/app/plans" className="btn-gold min-h-12 w-full no-underline">{t('door.renew')}</Link>}
              {(res?.reason === 'location' || res?.reason === 'far' || !res?.reason) && <button type="button" className="btn-gold min-h-12 w-full" onClick={() => { void run(false, true) }}>{t('door.retry')}</button>}
              {res?.reason === 'signin' && <button type="button" className="btn-gold min-h-12 w-full" onClick={signIn}>{t('door.signIn')}</button>}
              {res?.reason === 'time' && <button type="button" className="btn-gold min-h-12 w-full" onClick={() => setTimeOpen(true)}>{t('door.time.callDesk')}</button>}
              <Link to={homeFor(user.role)} className="btn min-h-12 w-full no-underline">{t('door.openApp')}</Link>
            </>
          )}
      </div>
      {gate && user && <LocationGate key={gate} gate={gate} home={homeFor(user.role)} onGo={() => { void run(true) }} />}
      {timeOpen && res?.reason === 'time' && (
        <TimeGate res={res} onClose={() => setTimeOpen(false)} onLetIn={(op) => {
          setTimeOpen(false); setByDesk(true); setDoor(op ? 'waiting' : 'none')
          setRes({ ok: true, name: user?.name, kind: 'member', op, door: !!op, checked_in_at: new Date().toISOString() })
        }} />
      )}
    </div>
  )
}
