import { useEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import QRCode from 'qrcode'
import { doorAdmin, doorTest, doorUrl, saveDoor, type DoorAdmin } from '../db/access'
import { fmtDateTime } from '../lib/dates'
import { Checkbox, Field, Notice, Select, TextInput } from './controls'
import { useToast } from './toast'
import { Icon } from './ui'

// Biometric Manager › Door QR: two QRs (part 55). The entrance QR checks clients and the team in; the exit QR checks
// them out and always opens the door, whatever their plan or time. They scan with the phone camera or the app; the eSSL
// device opens the door. Print both posters, make new QRs (the printed ones stop working), test the door, and set how
// long it opens, the session reminder, and whether phones must be at the gym.

function poster(url: string, png: string, gym: string, exit = false) {
  const w = window.open('', '_blank')
  if (!w) return
  w.document.write(`<!doctype html><html><head><meta charset="utf-8"><title>Door QR · ${gym}</title>
<style>@page{size:A4;margin:16mm}body{font-family:'Century Gothic','Trebuchet MS',Arial,sans-serif;text-align:center;color:#0B0F2A;margin:0}
h1{font-size:44px;letter-spacing:.06em;margin:10mm 0 4mm}p{font-size:18px;margin:2mm 0;color:#333}img{width:120mm;height:120mm;margin:6mm auto;display:block}
.u{font-size:12px;color:#777;word-break:break-all}</style></head><body>
${exit
  ? `<h1>SCAN TO CHECK OUT</h1><p>${gym}</p><img src="${png}" alt=""><p>Leaving? Scan this QR with your phone's camera or the Shaan Fitness app.</p>
<p>The door opens and the time you leave is recorded.</p>`
  : `<h1>SCAN TO CHECK IN</h1><p>${gym}</p><img src="${png}" alt=""><p>Open your phone's camera or the Shaan Fitness app and scan.</p>
<p>The door opens and your visit is recorded. Scan the exit QR when you leave.</p>`}<p class="u">${url}</p><script>setTimeout(function(){print()},400)</script></body></html>`)
  w.document.close()
}

/** A device's own location is good enough for the gym's place only within this (a phone's GPS at the gym easily is). */
const PLACE_METRES = 150

/** The gym's place from what Google Maps gives: "16.98765, 82.24567", or a full Maps link with the place in it. */
export function parsePlace(text: string): { lat: number; lng: number } | null {
  let s = text.trim()
  try { s = decodeURIComponent(s) } catch { /* as typed */ }
  const pats = [
    /!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)/,                                     // the place's own pin in a Maps link
    /[?&](?:q|query|ll|center|destination)=(-?\d{1,2}\.\d+),\s*(-?\d{1,3}\.\d+)/,
    /@(-?\d{1,2}\.\d+),\s*(-?\d{1,3}\.\d+)/,                                     // where the map was centred
    /^(-?\d{1,2}\.\d+)\s*[,\s]\s*(-?\d{1,3}\.\d+)$/,                              // the numbers on their own
  ]
  for (const re of pats) {
    const m = re.exec(s)
    if (!m) continue
    const lat = Number(m[1]), lng = Number(m[2])
    if (Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && (lat !== 0 || lng !== 0)) return { lat, lng }
  }
  return null
}

/** A setting typed in a box, saved when the box is left. */
function BlurField({ id, label, hint, value, min, max, text, onSave }: {
  id: string; label: string; hint?: string; value: string; min?: number; max?: number; text?: boolean; onSave: (v: string | number) => void
}) {
  const [v, setV] = useState(value)
  useEffect(() => { setV(value) }, [value])
  const leave = () => {
    if (v === value) return
    if (text) return onSave(v.trim())
    const n = parseInt(v, 10)
    if (Number.isFinite(n) && n >= (min ?? 0) && n <= (max ?? 9999)) onSave(n); else setV(value)
  }
  return (
    <Field label={label} id={id} hint={hint}>
      <TextInput id={id} inputMode={text ? undefined : 'numeric'} value={v} onChange={setV} onBlur={leave} plain={text} />
    </Field>
  )
}

export function DoorQrCard({ studioId, owner, gym }: { studioId: string; owner: boolean; gym: string }) {
  const qc = useQueryClient()
  const toast = useToast()
  // After "Open the door now" the card follows that opening closely for a minute and a half: collected, OK, or why not.
  // The tap: when (this phone's clock, only to stop following), the newest test opening before it (the server's clock),
  // and when the server answered.
  const [tap, setTap] = useState<{ at: number; before: string; answered?: number } | null>(null)
  const [, tick] = useState(0)
  const following = tap != null && Date.now() - tap.at < 90_000
  const q = useQuery({ queryKey: ['door-admin', studioId], queryFn: () => doorAdmin(studioId), refetchInterval: following ? 1_500 : 10_000 })
  useEffect(() => { const t = window.setInterval(() => tick((n) => n + 1), 5_000); return () => window.clearInterval(t) }, [])
  const [png, setPng] = useState<string | null>(null)
  const [exitPng, setExitPng] = useState<string | null>(null)
  const d = q.data
  const url = d?.code ? doorUrl(d.code) : null
  const exitUrl = d?.code && d.exit_code ? doorUrl(d.exit_code) : null
  useEffect(() => {
    let live = true
    if (!url) setPng(null); else void QRCode.toDataURL(url, { width: 900, margin: 2, errorCorrectionLevel: 'M' }).then((x) => { if (live) setPng(x) })
    if (!exitUrl) setExitPng(null); else void QRCode.toDataURL(exitUrl, { width: 900, margin: 2, errorCorrectionLevel: 'M' }).then((x) => { if (live) setExitPng(x) })
    return () => { live = false }
  }, [url, exitUrl])
  const save = useMutation({
    mutationFn: (p: Record<string, unknown>) => saveDoor(studioId, p),
    onSuccess: (x) => { qc.setQueryData(['door-admin', studioId], (old: DoorAdmin | undefined) => ({ ...(old ?? x), ...x })); toast('Door QR saved') },
    onError: (e: Error) => toast(e.message),
  })
  const test = useMutation({
    mutationFn: () => doorTest(studioId),
    onMutate: () => setTap({ at: Date.now(), before: q.data?.recent.find((r) => r.kind === 'test')?.at ?? '' }),
    onSuccess: () => {
      setTap((x) => (x ? { ...x, answered: Date.now() } : x))
      toast('Asked the device to open the door'); void qc.invalidateQueries({ queryKey: ['door-admin', studioId] })
    },
    onError: (e: Error) => toast(e.message),
  })
  // The gym's place: this device's location when it is exact enough (a phone at the gym), or pasted from Google Maps.
  const [placeOpen, setPlaceOpen] = useState(false)
  const [placeNote, setPlaceNote] = useState<string | null>(null)
  const [pasted, setPasted] = useState('')
  const savePlace = (lat: number, lng: number) => {
    setPlaceNote(null)
    save.mutate({ near_meters: d?.near_meters ?? 150, lat: Math.round(lat * 1e6) / 1e6, lng: Math.round(lng * 1e6) / 1e6 }, { onSuccess: () => setPasted('') })
  }
  const here = () => {
    setPlaceOpen(true)
    if (!navigator.geolocation) return setPlaceNote('This browser can’t share its location. Paste the gym’s place from Google Maps below.')
    setPlaceNote('Finding this device’s location…')
    navigator.geolocation.getCurrentPosition((p) => {
      if (p.coords.accuracy > PLACE_METRES) {
        return setPlaceNote(`This device knows its place only to about ${Math.round(p.coords.accuracy).toLocaleString('en-IN')} m, too rough for the door. `
          + 'Open this page on your phone while you are at the gym, or paste the gym’s place from Google Maps below.')
      }
      savePlace(p.coords.latitude, p.coords.longitude)
    }, (e) => setPlaceNote(e.code === 1 ? 'Allow location for this site to use this device’s place, or paste the gym’s place from Google Maps below.'
      : 'This device couldn’t find its location. Paste the gym’s place from Google Maps below.'), { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 })
  }
  const paste = () => {
    const at = parsePlace(pasted)
    if (at) return savePlace(at.lat, at.lng)
    setPlaceNote(/goo\.gl|maps\.app/i.test(pasted)
      ? 'A short share link doesn’t include the place. In Google Maps, right-click the gym’s entrance (on a phone, press and hold it) and copy the numbers shown, like 16.98765, 82.24567.'
      : 'Paste the numbers Google Maps shows for the gym’s entrance, like 16.98765, 82.24567, or a full Google Maps link.')
  }
  return (
    <section className="card flex flex-col gap-4 p-5" aria-labelledby="door-h">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 id="door-h" className="m-0 text-[17px] font-bold">Door QR</h2>
        {d?.code && <span className="chip chip-green">On</span>}
      </div>
      <p className="m-0 text-[13px] leading-relaxed text-ink-soft">
        Two QRs: one outside at the entrance, one inside at the exit. Clients and the team scan with the phone camera or the app. The entrance QR checks
        them in from their own login (attendance with date and time) and the eSSL device opens the door; clients need an active membership and their
        details (photo, address, emergency contact). The exit QR checks them out with the real time and opens the door, whatever their plan or time.
      </p>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p> : !d ? null : !d.code ? (
        owner ? <button type="button" className="btn-gold self-start px-5" onClick={() => save.mutate({ new_code: true })} disabled={save.isPending}>Turn on the door QR</button>
          : <Notice>The owner turns the door QR on.</Notice>
      ) : (
        <>
          <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
            {[
              { k: 'entrance', title: 'Entrance QR', note: 'Outside, by the door. Checks in.', u: url, img: png, file: 'shaan-fitness-entrance-qr.png', exit: false },
              { k: 'exit', title: 'Exit QR', note: 'Inside, by the door. Checks out and always opens.', u: exitUrl, img: exitPng, file: 'shaan-fitness-exit-qr.png', exit: true },
            ].map((x) => (
              <div key={x.k} className="flex flex-col gap-2 rounded-xl border border-line p-4" data-door-qr-box={x.k}>
                <div><h3 className="m-0 text-[15px] font-bold">{x.title}</h3><p className="m-0 text-[12px] text-muted">{x.note}</p></div>
                {x.img ? <img src={x.img} alt={x.title} width={180} height={180} className="rounded-xl bg-white p-2" data-door-qr={x.k} />
                  : x.exit && owner ? <button type="button" className="btn-gold btn-sm self-start" onClick={() => save.mutate({ new_exit_code: true })} disabled={save.isPending} data-make-exit>Make the exit QR</button>
                  : x.exit ? <Notice>The owner makes the exit QR.</Notice> : null}
                {x.u && <code className="text-[12px] break-all" {...(x.exit ? { 'data-door-exit-url': '' } : { 'data-door-url': '' })}>{x.u}</code>}
                {x.img && x.u && (
                  <div className="flex flex-wrap gap-2">
                    <a className="btn btn-sm no-underline" href={x.img} download={x.file}><Icon name="download" size={14} />Download PNG</a>
                    <button type="button" className="btn btn-sm" onClick={() => poster(x.u!, x.img!, gym, x.exit)} {...(x.exit ? { 'data-exit-poster': '' } : {})}>
                      <Icon name="doc" size={14} />Print {x.exit ? 'exit' : 'entrance'} poster</button>
                    {owner && x.exit && <button type="button" className="btn btn-sm" onClick={() => { if (window.confirm('Make a new exit QR? The printed exit poster stops working.')) save.mutate({ new_exit_code: true }) }}>New exit QR</button>}
                  </div>
                )}
              </div>
            ))}
          </div>
          <div className="flex flex-col gap-2">
            <div className="flex flex-wrap gap-2">
              <button type="button" className="btn btn-sm" onClick={() => test.mutate()} disabled={test.isPending} data-door-open><Icon name="lock" size={14} />Open the door now</button>
              {owner && <button type="button" className="btn btn-sm" onClick={() => { if (window.confirm('Make new entrance and exit QRs? Both printed posters stop working.')) save.mutate({ new_code: true }) }}>New QRs</button>}
            </div>
            <DoorTestStatus d={d} tap={tap} fetchedAt={q.dataUpdatedAt} failed={test.isError} />
              <Notice>After turning the QR on, restart the eSSL device once (Biometric Device Operations › Restart), so it checks for the door every 3 seconds.</Notice>
          </div>
          {owner && (
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
              <BlurField id="door-secs" label="Door opens for (seconds)" value={String(d.open_seconds)} min={1} max={30} onSave={(n) => save.mutate({ open_seconds: n })}
                hint={/^\s*AC_UNLOCK\s*$/i.test(d.command ?? '') ? 'With AC_UNLOCK, the device’s own Door Lock Delay decides this (on the device: Access Control).' : undefined} />
              <Field label="Device for the door" id="door-dev">
                <Select id="door-dev" value={d.device_id ?? ''} onChange={(v) => save.mutate({ device_id: v || null })} placeholder="The one seen most recently"
                  options={d.devices.map((x) => ({ value: x.id, label: `${x.name} (${x.serial})` }))} />
              </Field>
              <BlurField id="door-rem" label="Session reminder (minutes before the end)" value={String(d.reminder_minutes)} min={2} max={30} onSave={(n) => save.mutate({ reminder_minutes: n })} />
              <Checkbox label="Remind clients on WhatsApp and in the app when their session is about to end" checked={d.session_reminder} onChange={(v) => save.mutate({ session_reminder: v })} />
              <BlurField id="door-len" label="Usual session length (minutes, when the plan has no time slot)" value={String(d.session_minutes)} min={30} max={240} onSave={(n) => save.mutate({ session_minutes: n })} />
              <BlurField id="door-cmd" label="Device command (advanced)" hint="Leave empty for the usual “CONTROL DEVICE 010101<seconds>”." value={d.command ?? ''} text onSave={(v) => save.mutate({ command: v })} />
              <div className="flex flex-col gap-3 rounded-xl border border-line p-4 sm:col-span-3" data-door-times>
                <Checkbox label="Clients come in only around their start time (at another time, they’re asked to call the front desk). A client set to “All day” or “Only around their start time” in their profile follows that instead." checked={d.window}
                  onChange={(v) => save.mutate({ window: v })} />
                {d.window && (
                  <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
                    <BlurField id="door-early" label="Door opens (minutes before the start)" value={String(d.early_minutes)} min={0} max={60} onSave={(n) => save.mutate({ early_minutes: n })} />
                    <BlurField id="door-late" label="Door closes (minutes after the start)" value={String(d.late_minutes)} min={5} max={90} onSave={(n) => save.mutate({ late_minutes: n })} />
                    <p className="m-0 self-center text-[13px] text-muted">
                      A {d.early_minutes + d.late_minutes}-minute window. Elite and VIP clients can come in until 30 minutes before their coaching window closes.
                      Coming back during a session they started is always fine. Clients waiting at the door show at the bottom of every dashboard page with “Let in”.
                    </p>
                  </div>
                )}
                <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
                  <Checkbox label="Remind clients on WhatsApp and in the app before their session starts" checked={d.start_reminder} onChange={(v) => save.mutate({ start_reminder: v })} />
                  {d.start_reminder && <BlurField id="door-start" label="Start reminder (minutes before the start)" value={String(d.start_minutes)} min={10} max={180} onSave={(n) => save.mutate({ start_minutes: n })} />}
                  <Checkbox label="“We miss you” after 3 missed training days in a row (a second message and a call for the desk after 7)" checked={d.miss_you}
                    onChange={(v) => save.mutate({ miss_you: v })} />
                </div>
              </div>
              <div className="flex flex-col gap-3 sm:col-span-3" data-door-place>
                <Checkbox label="Only phones at the gym (uses the phone’s location)" checked={d.near_meters != null}
                  onChange={(v) => { if (v) here(); else { setPlaceOpen(false); setPlaceNote(null); save.mutate({ near_meters: null }) } }} />
                {(d.near_meters != null || placeOpen) && (
                  <div className="flex flex-col gap-3 rounded-xl border border-line p-4">
                    {d.near_meters != null && d.lat != null && d.lng != null ? (
                      <p className="m-0 text-[13px]">
                        On. The door opens for phones within <strong>{d.near_meters} m</strong> of the gym’s place, <strong data-door-at>{d.lat}, {d.lng}</strong>
                        {' '}(<a href={`https://www.google.com/maps?q=${d.lat},${d.lng}`} target="_blank" rel="noopener noreferrer">see it on Google Maps</a>).
                        Members are asked to allow their location when they scan; if it’s blocked, off or on a VPN, they are shown how to fix it.
                      </p>
                    ) : <p className="m-0 text-[13px]">Save the gym’s place to turn this on.</p>}
                    {placeNote && <Notice tone={placeNote.startsWith('Finding') ? undefined : 'warn'}>{placeNote}</Notice>}
                    <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                      <div className="flex flex-col gap-2 sm:col-span-2">
                        <Field label="Gym’s place from Google Maps" id="door-place" hint="Right-click the gym’s entrance in Google Maps (on a phone, press and hold) and copy the numbers, or paste a full Maps link.">
                          <TextInput id="door-place" value={pasted} onChange={setPasted} placeholder="16.98765, 82.24567" autoComplete="off" />
                        </Field>
                        <div className="flex flex-wrap gap-2">
                          <button type="button" className="btn-gold btn-sm" disabled={!pasted.trim() || save.isPending} onClick={paste}>Save this place</button>
                          <button type="button" className="btn btn-sm" onClick={here}><Icon name="pin" size={14} />Use this device’s location</button>
                        </div>
                      </div>
                      {d.near_meters != null && d.lat != null && d.lng != null && (
                        <BlurField id="door-near" label="Distance allowed (metres)" hint="50 to 2,000. 150 suits most gyms." value={String(d.near_meters)} min={50} max={2000}
                          onSave={(n) => save.mutate({ near_meters: n, lat: d.lat, lng: d.lng })} />
                      )}
                    </div>
                  </div>
                )}
              </div>
            </div>
          )}
          <div className="flex flex-col gap-1.5">
            <h3 className="m-0 text-[14px] font-bold">Recent door openings</h3>
            {d.recent.length === 0 ? <p className="m-0 text-[13px] text-muted">None yet.</p> : (
              <ul className="m-0 flex list-none flex-col gap-1 p-0 text-[13px]" data-door-recent>
                {d.recent.map((r, i) => (
                  <li key={i} className="flex flex-wrap justify-between gap-2 border-b border-line-soft py-1.5 last:border-b-0">
                    <span><strong>{r.name ?? '—'}</strong>{r.kind === 'staff' ? ' (team)' : ''} · {fmtDateTime(r.at)}</span>
                    <span className={r.status === 'done' ? 'text-green' : r.status === 'failed' ? 'text-red' : 'text-muted'}>
                      {r.status === 'done' ? 'Device said OK' : r.status === 'failed' ? (r.result ?? 'Device refused') : r.status === 'sent' ? 'Sent to the device' : 'Waiting for the device'}
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </div>
        </>
      )}
    </section>
  )
}

/** Where the door device is, and where the last "Open the door now" got to: waiting, collected, OK or why not. */
function DoorTestStatus({ d, tap, fetchedAt, failed }: { d: DoorAdmin; tap: { at: number; before: string; answered?: number } | null; fetchedAt: number; failed: boolean }) {
  const dev = d.devices.find((x) => x.id === d.device_id) ?? d.devices[0]
  const seen = dev?.last_seen_at ? new Date(dev.last_seen_at).getTime() : null
  const ago = seen != null ? Math.max(0, Math.round((Date.now() - seen) / 1000)) : null
  // The device checks in every few seconds; 90 seconds leaves room for a phone clock that is a little off.
  const online = ago != null && ago < 90
  const agoText = ago == null ? '' : ago < 60 ? `${ago} seconds ago` : ago < 3600 ? `${Math.round(ago / 60)} minutes ago` : fmtDateTime(dev!.last_seen_at!)
  // The opening from this tap: a test newer than the newest one before it. Tapped again within 15 seconds, the server
  // keeps the opening it already has; once the list is fresh and nothing newer came, that one is it.
  const newest = d.recent.find((r) => r.kind === 'test')
  const mine = !tap ? undefined : newest && newest.at > tap.before ? newest
    : tap.answered && fetchedAt > tap.answered ? newest : undefined
  const cmd = (d.command ?? '').trim()
  const cmdHint = /^AC_UNLOCK$/i.test(cmd) ? '' : ` This device opened only with the device command AC_UNLOCK (5 Dec); it's now ${cmd ? `"${cmd}"` : 'empty (the usual CONTROL DEVICE)'}. Set "Device command (advanced)" below to AC_UNLOCK.`
  let state: 'none' | 'wait' | 'sent' | 'ok' | 'missed' | 'refused' = 'none'
  let text = ''
  if (tap && !failed) {
    if (!mine || mine.status === 'queued') {
      state = 'wait'
      text = online ? 'Waiting for the device to collect it (it checks in every few seconds)…'
        : `Waiting for the device… It hasn't checked in ${ago == null ? 'yet' : `since ${agoText}`}, so it's probably off or without internet.`
    } else if (mine.status === 'sent') {
      state = 'sent'; text = 'The device collected it. Waiting for its answer…'
    } else if (mine.status === 'done') {
      state = 'ok'
      text = `The device said OK at ${fmtDateTime(mine.at)}. If the door stayed shut, the command reached the device but the lock didn't move: check the lock's power supply, and on the device Access Control › Door Lock Delay (not 0).${cmdHint}`
    } else if (/didn.t ask/i.test(mine.result ?? '')) {
      state = 'missed'
      text = `The device didn't check in for a minute, so it never got the command. It's offline${ago != null ? ` (last seen ${agoText})` : ''}: check that it's switched on, its network cable or Wi-Fi and the Jio router, then restart it.`
    } else {
      state = 'refused'
      text = `The device refused it${mine.return_code != null ? ` (code ${mine.return_code})` : ''}${mine.result ? `: ${mine.result}` : ''}.${cmdHint}`
    }
  }
  return (
    <div className="flex flex-col gap-1.5" data-door-status={state} aria-live="polite">
      <p className={`m-0 flex items-center gap-2 text-[13px] ${online ? 'text-green' : 'text-red'}`} data-door-device={online ? 'online' : 'offline'}>
        <span aria-hidden="true" className={`inline-block size-2 rounded-full ${online ? 'bg-green' : 'bg-red'}`} />
        {!dev ? 'No eSSL device is connected to the app yet.'
          : online ? `${dev.name} is online: it checked in ${agoText}.`
          : `${dev.name} is offline: ${ago == null ? 'it has never checked in.' : `it last checked in ${agoText}.`} The dashboard and the QRs can't open the door until it's back.`}
      </p>
      {text && <p className={`m-0 rounded-xl border px-3 py-2 text-[13px] leading-snug ${state === 'ok' ? 'border-green/50 bg-green/10' : state === 'missed' || state === 'refused' ? 'border-red/50 bg-red/10' : 'border-line bg-surface-2'}`}>{text}</p>}
    </div>
  )
}
