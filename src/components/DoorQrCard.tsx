import { useEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import QRCode from 'qrcode'
import { doorAdmin, doorTest, doorUrl, saveDoor, type DoorAdmin } from '../db/access'
import { fmtDateTime } from '../lib/dates'
import { Checkbox, Field, Notice, Select, TextInput } from './controls'
import { useToast } from './toast'
import { Icon } from './ui'

// Biometric Manager › Door QR: one QR for the entrance. Clients and the team scan it (phone camera or the app), are
// checked in from their login, and the eSSL device opens the door. Print it, make a new one (the old stops working),
// test the door, and set how long it opens, the session reminder, and whether phones must be at the gym.

function poster(url: string, png: string, gym: string) {
  const w = window.open('', '_blank')
  if (!w) return
  w.document.write(`<!doctype html><html><head><meta charset="utf-8"><title>Door QR · ${gym}</title>
<style>@page{size:A4;margin:16mm}body{font-family:'Century Gothic','Trebuchet MS',Arial,sans-serif;text-align:center;color:#0B0F2A;margin:0}
h1{font-size:44px;letter-spacing:.06em;margin:10mm 0 4mm}p{font-size:18px;margin:2mm 0;color:#333}img{width:120mm;height:120mm;margin:6mm auto;display:block}
.u{font-size:12px;color:#777;word-break:break-all}</style></head><body>
<h1>SCAN TO CHECK IN</h1><p>${gym}</p><img src="${png}" alt=""><p>Open your phone's camera or the Shaan Fitness app and scan.</p>
<p>The door opens and your visit is recorded.</p><p class="u">${url}</p><script>setTimeout(function(){print()},400)</script></body></html>`)
  w.document.close()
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
  const q = useQuery({ queryKey: ['door-admin', studioId], queryFn: () => doorAdmin(studioId), refetchInterval: 10_000 })
  const [png, setPng] = useState<string | null>(null)
  const d = q.data
  const url = d?.code ? doorUrl(d.code) : null
  useEffect(() => {
    if (!url) { setPng(null); return }
    let live = true
    void QRCode.toDataURL(url, { width: 900, margin: 2, errorCorrectionLevel: 'M' }).then((x) => { if (live) setPng(x) })
    return () => { live = false }
  }, [url])
  const save = useMutation({
    mutationFn: (p: Record<string, unknown>) => saveDoor(studioId, p),
    onSuccess: (x) => { qc.setQueryData(['door-admin', studioId], (old: DoorAdmin | undefined) => ({ ...(old ?? x), ...x })); toast('Door QR saved') },
    onError: (e: Error) => toast(e.message),
  })
  const test = useMutation({
    mutationFn: () => doorTest(studioId),
    onSuccess: () => { toast('Asked the device to open the door'); void qc.invalidateQueries({ queryKey: ['door-admin', studioId] }) },
    onError: (e: Error) => toast(e.message),
  })
  const here = () => {
    if (!navigator.geolocation) return toast('This browser can’t share its location')
    navigator.geolocation.getCurrentPosition((p) => save.mutate({ near_meters: d?.near_meters ?? 150, lat: p.coords.latitude, lng: p.coords.longitude }),
      () => toast('Allow location to save the gym’s place'), { enableHighAccuracy: true, timeout: 10000 })
  }
  const file = `shaan-fitness-door-qr.png`
  return (
    <section className="card flex flex-col gap-4 p-5" aria-labelledby="door-h">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 id="door-h" className="m-0 text-[17px] font-bold">Door QR</h2>
        {d?.code && <span className="chip chip-green">On</span>}
      </div>
      <p className="m-0 text-[13px] leading-relaxed text-ink-soft">
        One QR for the entrance. Clients and the team scan it with the phone camera or the app; they are checked in from their own login (attendance with
        date and time) and the eSSL device opens the door. Clients need an active membership and their details (photo, address, emergency contact).
      </p>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p> : !d ? null : !d.code ? (
        owner ? <button type="button" className="btn-gold self-start px-5" onClick={() => save.mutate({ new_code: true })} disabled={save.isPending}>Turn on the door QR</button>
          : <Notice>The owner turns the door QR on.</Notice>
      ) : (
        <>
          <div className="flex flex-wrap items-start gap-5">
            {png && <img src={png} alt="Door QR" width={200} height={200} className="rounded-xl bg-white p-2" data-door-qr />}
            <div className="flex min-w-[240px] flex-1 flex-col gap-2">
              <code className="text-[12px] break-all" data-door-url>{url}</code>
              <div className="flex flex-wrap gap-2">
                {png && <a className="btn btn-sm no-underline" href={png} download={file}><Icon name="download" size={14} />Download PNG</a>}
                {png && url && <button type="button" className="btn btn-sm" onClick={() => poster(url, png, gym)}><Icon name="doc" size={14} />Print poster</button>}
                <button type="button" className="btn btn-sm" onClick={() => test.mutate()} disabled={test.isPending}><Icon name="lock" size={14} />Open the door now</button>
                {owner && <button type="button" className="btn btn-sm" onClick={() => { if (window.confirm('Make a new door QR? The printed one stops working.')) save.mutate({ new_code: true }) }}>New QR</button>}
              </div>
              <Notice>After turning the QR on, restart the eSSL device once (Biometric Device Operations › Restart), so it checks for the door every 3 seconds.</Notice>
            </div>
          </div>
          {owner && (
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
              <BlurField id="door-secs" label="Door opens for (seconds)" value={String(d.open_seconds)} min={1} max={30} onSave={(n) => save.mutate({ open_seconds: n })} />
              <Field label="Device for the door" id="door-dev">
                <Select id="door-dev" value={d.device_id ?? ''} onChange={(v) => save.mutate({ device_id: v || null })} placeholder="The one seen most recently"
                  options={d.devices.map((x) => ({ value: x.id, label: `${x.name} (${x.serial})` }))} />
              </Field>
              <BlurField id="door-rem" label="Session reminder (minutes before the end)" value={String(d.reminder_minutes)} min={2} max={30} onSave={(n) => save.mutate({ reminder_minutes: n })} />
              <Checkbox label="Remind clients on WhatsApp and in the app when their session is about to end" checked={d.session_reminder} onChange={(v) => save.mutate({ session_reminder: v })} />
              <BlurField id="door-len" label="Usual session length (minutes, when the plan has no time slot)" value={String(d.session_minutes)} min={30} max={240} onSave={(n) => save.mutate({ session_minutes: n })} />
              <div className="flex flex-col gap-2">
                <Checkbox label="Only phones at the gym (uses the phone’s location)" checked={d.near_meters != null}
                  onChange={(v) => { if (v) here(); else save.mutate({ near_meters: null }) }} />
                {d.near_meters != null && <button type="button" className="btn btn-sm self-start" onClick={here}>Use this phone’s location as the gym</button>}
              </div>
              <BlurField id="door-cmd" label="Device command (advanced)" hint="Leave empty for the usual “CONTROL DEVICE 010101<seconds>”." value={d.command ?? ''} text onSave={(v) => save.mutate({ command: v })} />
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
