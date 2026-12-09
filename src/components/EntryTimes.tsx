import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { Notice, Select } from './controls'
import { useToast } from './toast'

// Client profile › entry times on the biometric device: the gym's setting, only around their start time, or all day
// (blocked only when the plan ends), with today's window and where they are on each device now.
type Rule = 'gym' | 'timed' | 'all_day'
interface EntryStatus {
  rule: 'timed' | 'all_day' | null; gym: 'timed' | 'all_day'; timed: boolean; access: boolean
  window: { start: string; from: string; to: string; days: number[]; today: boolean } | null
  period: number | null; period_missing: boolean
  devices: { name: string; blocked: boolean; on_device: boolean; can_return: boolean; kind: string | null; pending: string | null; period: number | null; all_day: boolean; known: boolean }[]
}
const DAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
const PENDING: Record<string, string> = { block: 'blocking now…', unblock: 'unblocking now…', add: 'being added…', re_add: 'being added again…', delete: 'being removed…' }
const older = (e: Error) => /could not find the function|schema cache/i.test(e.message)

export function EntryTimes({ memberId, canEdit }: { memberId: string; canEdit: boolean }) {
  const qc = useQueryClient()
  const toast = useToast()
  const q = useQuery({
    queryKey: ['entry-status', memberId], retry: false, refetchInterval: 30_000,
    queryFn: async () => {
      const r = await supabase.rpc('entry_status', { p_member: memberId })
      if (r.error) { if (older(new Error(r.error.message))) return null; throw new Error(r.error.message) }
      return r.data as EntryStatus
    },
  })
  const save = useMutation({
    mutationFn: async (rule: Rule) => {
      const r = await supabase.rpc('set_entry_times', { p_member: memberId, p_rule: rule })
      if (r.error) throw new Error(r.error.message)
      return r.data as EntryStatus
    },
    onSuccess: (s) => { qc.setQueryData(['entry-status', memberId], s); qc.invalidateQueries({ queryKey: ['device_commands'] }); toast('Entry times saved') },
    onError: (e: Error) => toast(e.message),
  })
  const s = q.data
  if (!s) return null
  const gymLabel = s.gym === 'timed' ? 'only at their start time' : 'all day'
  const allDays = s.window && s.window.days.length === 7
  return (
    <div className="flex flex-col gap-2" data-entry-times>
      <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="entry-rule">Entry times on the device
        <Select id="entry-rule" value={s.rule ?? 'gym'} disabled={!canEdit || save.isPending} onChange={(v) => save.mutate(v as Rule)}
          options={[{ value: 'gym', label: `Gym setting (${gymLabel})` }, { value: 'timed', label: 'Only around their start time' }, { value: 'all_day', label: 'All day (blocked only when the plan ends)' }]} />
      </label>
      <p className="m-0 text-[12px] text-muted" data-entry-line>
        {!s.access ? 'Their plan isn’t active: the morning check blocks them.'
          : !s.timed ? 'Their fingerprint works all day while their plan is active.'
          : !s.window ? 'Their plan has no start time, so their fingerprint works all day.'
          : `The device lets them in ${s.window.from} to ${s.window.to}${allDays ? ' every day' : ` on ${s.window.days.map((d) => DAYS[d - 1]).join(', ')}`} (start time ${s.window.start})${s.period ? `: time period ${s.period}` : ''}. At other times it shows “Invalid time period”.`}
      </p>
      {s.devices.map((d) => (
        <p key={d.name} className="m-0 text-[12px]" data-entry-device>
          <span className="font-semibold">{d.name}:</span>{' '}
          {d.pending ? (PENDING[d.pending] ?? 'sending to the device…')
            : !d.on_device && !d.blocked ? 'not on the device'
            : d.blocked ? (d.kind === 'desk' ? 'blocked by the desk (stays blocked until you unblock them)' : 'blocked')
            : !d.known ? 'on the device (its time period not reported yet)'
            : d.all_day ? 'on the device, all day' : `on the device, time period ${d.period}`}
        </p>
      ))}
      {s.timed && s.window && s.period_missing && (
        <Notice tone="error">Their start time ({s.window.start}) has no time period on the device yet, so the device can’t hold them to it. Set it in Biometric Manager › Time periods.</Notice>
      )}
    </div>
  )
}
