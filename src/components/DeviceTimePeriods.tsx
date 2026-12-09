import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { TextInput } from './controls'
import { useToast } from './toast'

// Biometric Manager › Time periods. The device refuses a timed client outside their time by itself ("Invalid time
// period"), using its own time periods: each start time uses one. The app learns which from the device (what YDL set up)
// and keeps it; the owner can change it. The hours of each period live on the device (Menu › Access Control › Time Zone).
interface Row {
  batch_id: string; name: string; start: string; from: string; to: string; days: number[]; clients: number
  set_no: number | null; source: 'owner' | 'device' | null; learned_no: number | null; learned_count: number
}
const DAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
const days = (d: number[]) => (d.length === 7 ? 'every day' : d.map((x) => DAYS[x - 1]).join(', '))
const older = (m: string) => /could not find the function|schema cache/i.test(m)

export function DeviceTimePeriods({ studioId, canEdit }: { studioId: string; canEdit: boolean }) {
  const qc = useQueryClient()
  const toast = useToast()
  const q = useQuery({
    queryKey: ['device-time-periods', studioId], retry: false, refetchInterval: 60_000,
    queryFn: async () => {
      const r = await supabase.rpc('device_time_periods_list', { p_studio: studioId })
      if (r.error) { if (older(r.error.message)) return null; throw new Error(r.error.message) }
      return r.data as Row[]
    },
  })
  const [edit, setEdit] = useState<Record<string, string>>({})
  const save = useMutation({
    mutationFn: async ({ batch, no }: { batch: string; no: number | null }) => {
      const r = await supabase.rpc('save_device_time_period', { p_studio: studioId, p_batch: batch, p_no: no })
      if (r.error) throw new Error(r.error.message)
      return r.data as Row[]
    },
    onSuccess: (rows, v) => {
      qc.setQueryData(['device-time-periods', studioId], rows)
      setEdit((e) => { const x = { ...e }; delete x[v.batch]; return x })
      toast(v.no ? `Time period ${v.no} saved: its clients follow within a minute` : 'Time period cleared')
    },
    onError: (e: Error) => toast(e.message),
  })
  if (!q.data) return null
  const rows = q.data
  return (
    <section className="card flex flex-col gap-3 p-5" data-time-periods>
      <div className="flex flex-col gap-1">
        <h2 className="m-0 text-[17px] font-semibold">Time periods on the device</h2>
        <p className="m-0 text-[13px] text-muted">
          Clients on “Only around their start time” stay on the device and are refused by it outside their time (“Invalid time period”).
          Each start time uses one of the device’s time periods: the app learned these from the device and gives each client theirs.
          The hours of each period are kept on the device (Menu › Access Control › Time Zone); they should match the window shown here.
        </p>
      </div>
      {rows.length === 0 ? <p className="m-0 text-[14px] text-muted">No start times with clients yet.</p> : (
        <div className="overflow-x-auto">
          <table className="w-full border-collapse text-[14px]">
            <thead>
              <tr className="text-left text-[12px] text-muted">
                <th className="py-2 pr-3 font-semibold">Start time</th><th className="py-2 pr-3 font-semibold">Device lets them in</th>
                <th className="py-2 pr-3 text-right font-semibold">Clients</th><th className="py-2 font-semibold">Time period on the device</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => {
                const v = edit[r.batch_id] ?? (r.set_no ? String(r.set_no) : '')
                const dirty = v !== (r.set_no ? String(r.set_no) : '')
                return (
                  <tr key={r.batch_id} className="border-t border-line align-top" data-period-row={r.start}>
                    <td className="py-2.5 pr-3"><span className="font-semibold">{r.start}</span><span className="block text-[12px] text-muted">{r.name}</span></td>
                    <td className="whitespace-nowrap py-2.5 pr-3">{r.from} – {r.to}<span className="block text-[12px] text-muted">{days(r.days)}</span></td>
                    <td className="py-2.5 pr-3 text-right tabular-nums">{r.clients}</td>
                    <td className="py-2.5">
                      <div className="flex flex-wrap items-center gap-2">
                        <TextInput small inputMode="numeric" className="w-20" value={v} disabled={!canEdit} placeholder="—"
                          onChange={(x) => setEdit((e) => ({ ...e, [r.batch_id]: x.replace(/\D/g, '').slice(0, 2) }))} ariaLabel={`Time period for ${r.start}`} />
                        {canEdit && dirty && (
                          <button type="button" className="btn btn-sm" disabled={save.isPending}
                            onClick={() => save.mutate({ batch: r.batch_id, no: v ? Number(v) : null })}>Save</button>
                        )}
                      </div>
                      <span className="block pt-1 text-[12px] text-muted" data-period-note>
                        {r.set_no == null
                          ? 'None yet: its timed clients keep what the device has. Enter the period the device uses for these hours.'
                          : r.source === 'device' ? `Learned from the device${r.learned_count ? ` (${r.learned_count} clients on it)` : ''}.`
                          : `Set here.${r.learned_no && r.learned_no !== r.set_no ? ` The device had ${r.learned_no} for these clients.` : ''}`}
                      </span>
                    </td>
                  </tr>
                )
              })}
            </tbody>
          </table>
        </div>
      )}
    </section>
  )
}
