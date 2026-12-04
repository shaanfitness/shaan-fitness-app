import { useEffect, useRef, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { homeFor, startAuth, useAuth } from '../auth'
import { doorCheckIn, doorInfo, doorStatus, type DoorResult } from '../db/access'
import { fmtTime } from '../lib/dates'
import { Notice } from '../components/controls'
import { BrandMark, Icon } from '../components/ui'

// The door QR (/door/<code>): scanned with the phone's camera or in the app. Signed in, it checks the person in (the app
// knows who from their login), and asks the eSSL device to open the door; the page shows when it has. Signed out, it
// asks them to sign in and comes back here.

export const NEXT_KEY = 'sf.next'

function where(): Promise<GeolocationPosition | null> {
  return new Promise((ok) => {
    if (!navigator.geolocation) return ok(null)
    navigator.geolocation.getCurrentPosition(ok, () => ok(null), { enableHighAccuracy: true, timeout: 9000, maximumAge: 30000 })
  })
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
  const ran = useRef(false)
  useEffect(() => { void startAuth(); try { sessionStorage.removeItem(NEXT_KEY) } catch { /* nothing kept */ } }, [])

  const run = async () => {
    setRes(null); setDoor('waiting')
    let pos: GeolocationPosition | null = null
    if (info.data?.near) { setState('locating'); pos = await where() }
    setState('checking')
    try {
      const r = await doorCheckIn({ code, lat: pos?.coords.latitude, lng: pos?.coords.longitude, accuracy: pos?.coords.accuracy })
      setRes(r)
      if (r.ok && !r.door) setDoor('none')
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
          ) : state !== 'done' ? (
            <>
              <span className="h-12 w-12 animate-spin rounded-full border-4 border-line border-t-gold" aria-hidden="true" />
              <p className="m-0 text-[16px] font-semibold">{state === 'locating' ? t('door.locating') : t('door.checking')}</p>
            </>
          ) : res?.ok ? (
            <>
              <span className={`flex h-20 w-20 items-center justify-center rounded-full ${door === 'open' || door === 'waiting' ? 'bg-green/15 text-green' : 'bg-amber/15 text-amber'}`} data-door={door}>
                <Icon name="check" size={42} />
              </span>
              <h1 className="headline m-0 text-[30px]">{door === 'open' ? t('door.opened') : t('door.opening', { name: first })}</h1>
              {res.checked_in_at && <p className="m-0 text-[14px] text-muted">{t('door.checkedAt', { time: fmtTime(res.checked_in_at) })}</p>}
              {door === 'none' && <Notice>{t('door.noDoor')}</Notice>}
              {door === 'slow' && <Notice tone="warn">{t('door.slow')}</Notice>}
              <Link to={homeFor(user.role)} className="btn min-h-12 w-full no-underline">{t('door.openApp')}</Link>
            </>
          ) : (
            <>
              <span className="flex h-16 w-16 items-center justify-center rounded-full bg-red/15 text-red"><Icon name="close" size={32} /></span>
              <p className="m-0 text-[16px] font-semibold" role="alert">{res?.message}</p>
              {res?.reason === 'details' && <Link to={`/app/details?next=${encodeURIComponent(`/door/${code}`)}`} className="btn-gold min-h-12 w-full no-underline">{t('door.addDetails')}</Link>}
              {res?.reason === 'membership' && <Link to="/app/plans" className="btn-gold min-h-12 w-full no-underline">{t('door.renew')}</Link>}
              {(res?.reason === 'location' || res?.reason === 'far' || !res?.reason) && <button type="button" className="btn-gold min-h-12 w-full" onClick={() => { void run() }}>{t('door.retry')}</button>}
              {res?.reason === 'signin' && <button type="button" className="btn-gold min-h-12 w-full" onClick={signIn}>{t('door.signIn')}</button>}
              <Link to={homeFor(user.role)} className="btn min-h-12 w-full no-underline">{t('door.openApp')}</Link>
            </>
          )}
      </div>
    </div>
  )
}
