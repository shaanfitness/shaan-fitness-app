import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { doorAnswer, doorWaiting } from '../db/access'
import { fmtTime } from '../lib/dates'
import { Icon } from './ui'

// Clients at the door outside their start time (they scanned the door QR and were asked to call the front desk).
// Shows on every dashboard page for the owner and front desk, so whoever answers the call can let them in.
export function DoorWaiting({ studioId }: { studioId: string }) {
  const qc = useQueryClient()
  const q = useQuery({ queryKey: ['door-waiting', studioId], queryFn: () => doorWaiting(studioId), refetchInterval: 8000, enabled: !!studioId, retry: false })
  const answer = useMutation({
    mutationFn: (v: { id: string; letIn: boolean }) => doorAnswer(v.id, v.letIn),
    onSettled: () => { void qc.invalidateQueries({ queryKey: ['door-waiting', studioId] }); void qc.invalidateQueries({ queryKey: ['staff-alerts'] }) },
  })
  const list = q.data ?? []
  if (!list.length) return null
  return (
    <section aria-label="At the door" aria-live="assertive" className="fixed inset-x-3 bottom-[92px] z-50 flex flex-col gap-2 sm:left-auto sm:w-[420px] lg:bottom-4" data-door-waiting>
      {list.map((w) => (
        <div key={w.id} className="card flex flex-col gap-3 border-amber/60 p-4 shadow-lg" data-request={w.id}>
          <div className="flex items-start gap-3">
            <span className="flex h-10 w-10 flex-none items-center justify-center rounded-xl bg-amber/15 text-amber"><Icon name="lock" size={20} /></span>
            <div className="min-w-0">
              <div className="text-[15px] font-bold">{w.name} is at the door</div>
              <div className="text-[13px] leading-snug text-muted">{w.detail} Scanned at {fmtTime(w.at)}.</div>
            </div>
          </div>
          <div className="flex gap-2">
            <button type="button" className="btn-gold btn-sm flex-1" disabled={answer.isPending} onClick={() => answer.mutate({ id: w.id, letIn: true })}>Let in</button>
            <button type="button" className="btn btn-sm flex-1" disabled={answer.isPending} onClick={() => answer.mutate({ id: w.id, letIn: false })}>Not now</button>
          </div>
        </div>
      ))}
    </section>
  )
}
