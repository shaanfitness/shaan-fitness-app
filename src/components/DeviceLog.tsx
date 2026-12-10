import { useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { throwIf } from '../db/studio'
import { fmtDateTime } from '../lib/dates'
import { DataTable } from './table'

// Biometric Manager › Device log (part 49): what the device itself reports happening on it (ZKTeco / eSSL operation log):
// the exit button, the door sensor, the menu being opened, settings changed or restored, the time set, power on and off,
// enrolments. It answers "does the device even see the exit button?" and "did someone change its settings, and when?".

type Ev = { id: number; code: number; admin: string | null; admin_name: string | null; at: string; objs: string[] }
type Summary = { events: number; first: string | null; exit_last: string | null; exit_7d: number; door_last: string | null; settings_last: string | null; reset_last: string | null }

const WHAT: Record<number, string> = {
  0: 'Switched on', 1: 'Switched off', 2: 'A verification failed', 3: 'Alarm', 4: 'Menu opened', 5: 'A setting changed',
  6: 'Fingerprint enrolled', 7: 'Password enrolled', 8: 'Card enrolled', 9: 'Person deleted', 10: 'Fingerprint deleted', 11: 'Password deleted',
  12: 'Card deleted', 13: 'All data cleared', 21: 'Time set', 22: 'Factory settings restored', 23: 'Attendance records deleted',
  24: 'Admin rights cleared', 25: 'Access group settings changed', 26: 'A person’s access settings changed', 27: 'Access time periods changed',
  28: 'Unlock combination changed', 29: 'Door unlocked', 30: 'New person enrolled', 31: 'Fingerprint changed', 32: 'Duress alarm',
  34: 'Anti-passback', 36: 'A person’s details changed', 37: 'Holidays changed', 38: 'Data restored', 39: 'Data backed up',
  40: 'Copied to USB', 41: 'Copied from USB', 53: 'Exit button pressed', 54: 'Door sensor', 55: 'Alarm', 56: 'Settings restored',
  70: 'A person’s name changed', 71: 'A person’s rights changed', 76: 'Network address changed', 77: 'Network mask changed',
  78: 'Network gateway changed', 79: 'Network DNS changed', 82: 'Cloud server address changed', 83: 'Cloud server port changed',
  101: 'Face enrolled', 108: 'Settings changed', 116: 'Access control settings restored',
}
const SETTINGS = new Set([4, 5, 13, 21, 22, 24, 25, 27, 28, 38, 56, 76, 77, 78, 79, 82, 83, 108, 116])
const DOOR = new Set([3, 29, 32, 53, 54, 55])
const what = (c: number) => WHAT[c] ?? `Device event ${c}`
const tone = (c: number) => (c === 53 ? 'chip-green' : DOOR.has(c) ? 'chip-info' : SETTINGS.has(c) ? 'chip-amber' : 'chip-muted')
const by = (e: Ev) => (e.admin ? `${e.admin_name ?? 'Admin'} (code ${e.admin})` : '')

export function DeviceLog({ deviceId, deviceName }: { deviceId: string; deviceName: string }) {
  const [show, setShow] = useState<'all' | 'door' | 'settings'>('all')
  const log = useQuery({ queryKey: ['device_log', deviceId], retry: false, refetchInterval: 60_000, queryFn: async () =>
    throwIf(await supabase.rpc('device_log', { p_device: deviceId, p_limit: 300 })) as Ev[] })
  const sum = useQuery({ queryKey: ['device_log_summary', deviceId], retry: false, refetchInterval: 60_000, queryFn: async () =>
    throwIf(await supabase.rpc('device_log_summary', { p_device: deviceId })) as Summary })
  const rows = (log.data ?? []).filter((e) => show === 'all' || (show === 'door' ? DOOR.has(e.code) : SETTINGS.has(e.code)))
  const s = sum.data
  const lastSetting = (log.data ?? []).find((e) => SETTINGS.has(e.code))
  return (
    <section className="flex flex-col gap-3" data-device-log aria-labelledby={`log-${deviceId}`}>
      <h2 className="eyebrow pt-2" id={`log-${deviceId}`}>Device log · {deviceName}</h2>
      <div className="card flex flex-col gap-2 p-5 text-[14px]">
        {log.error ? <p className="m-0 text-muted">The device log isn’t switched on yet. Run the latest database update (part 49).</p>
          : !s || !s.events ? (
            <p className="m-0" data-log-empty>The device hasn’t sent its log yet. It sends new events as they happen. To get what it already holds, run Biometric Device Operations › <b>Reset OP Stamp</b>.</p>
          ) : (
            <>
              <p className="m-0" data-exit-summary>
                <b>Exit button:</b>{' '}
                {s.exit_last
                  ? <>last reported {fmtDateTime(s.exit_last)}{s.exit_7d ? `, ${s.exit_7d} ${s.exit_7d === 1 ? 'time' : 'times'} in the last 7 days` : ', not in the last 7 days'}.</>
                  : <>no press reported since {fmtDateTime(s.first!)}. Either the press isn’t reaching the device (the button or its wire), or this device doesn’t report it.</>}
              </p>
              <p className="m-0" data-settings-summary>
                <b>Menu and settings:</b>{' '}
                {lastSetting ? <>{what(lastSetting.code).toLowerCase()} {fmtDateTime(lastSetting.at)}{lastSetting.admin ? ` by ${by(lastSetting)}` : ''}.</> : 'no changes reported.'}
                {s.reset_last && <> Settings were restored to defaults {fmtDateTime(s.reset_last)}.</>}
              </p>
              <p className="m-0 text-[13px] text-muted">If the button has stopped opening the door: presses still showing here mean the device sees the button, so check the lock settings on the device. No presses mean the button or its wire. Our app never changes the exit button.</p>
            </>
          )}
      </div>
      {(log.data ?? []).length > 0 && (
        <>
          <div className="flex flex-wrap gap-1.5" role="radiogroup" aria-label="Show">
            {([['all', 'Everything'], ['door', 'Exit button and door'], ['settings', 'Menu and settings']] as const).map(([k, l]) => (
              <button key={k} type="button" role="radio" aria-checked={show === k} onClick={() => setShow(k)}
                className={`rounded-full border px-3.5 py-1.5 text-[13px] font-semibold ${show === k ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{l}</button>
            ))}
          </div>
          <DataTable<Ev> loading={log.isLoading} rows={rows} rowKey={(e) => String(e.id)} caption="What the device reported" empty="Nothing of this kind reported."
            columns={[
              { key: 'at', header: 'Date & Time', cell: (e) => fmtDateTime(e.at) },
              { key: 'what', header: 'What happened', cell: (e) => <span className={`chip ${tone(e.code)}`}>{what(e.code)}</span> },
              { key: 'by', header: 'By', cell: (e) => by(e) || '—' },
              { key: 'objs', header: 'Details', cell: (e) => e.objs.filter((x) => x !== '0').join(', ') },
            ]}
            card={(e) => <div className="flex items-center justify-between gap-3"><div className="flex flex-col gap-0.5"><span className={`chip self-start ${tone(e.code)}`}>{what(e.code)}</span>
              <span className="text-[12px] text-muted">{fmtDateTime(e.at)}{e.admin ? ` · ${by(e)}` : ''}</span></div></div>} />
        </>
      )}
    </section>
  )
}
