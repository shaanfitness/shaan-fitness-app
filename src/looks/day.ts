import { useEffect, useMemo, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { batchSummary, dashboardSummary } from '../db/dashboard'
import { dashboardGrowth } from '../db/growth'
import type { BatchSummaryRow } from '../db/types'
import { fmtClock, studioToday } from '../lib/dates'

// Today in the studio, as every look draws it: each start time with who is expected and who came, who is in now, the
// month's money and the people to call first.
export interface Slot { start: number; end: number; label: string; expected: number; came: number; state: 'done' | 'on' | 'ahead' }

const mins = (t: string) => Number(t.slice(0, 2)) * 60 + Number(t.slice(3, 5))

/** Batches that share a start time are one start time. Times with nobody on them are left out. */
export function slotsOf(rows: BatchSummaryRow[], now: number): Slot[] {
  const by = new Map<number, Slot>()
  for (const r of rows) {
    const start = mins(r.start_time), end = Math.max(start + 1, mins(r.end_time))
    const s = by.get(start) ?? { start, end, label: fmtClock(r.start_time), expected: 0, came: 0, state: 'ahead' as const }
    s.expected += Number(r.active_members) || 0; s.came += Number(r.check_ins) || 0; s.end = Math.max(s.end, end)
    by.set(start, s)
  }
  return [...by.values()].filter((s) => s.expected > 0 || s.came > 0).sort((a, b) => a.start - b.start)
    .map((s) => ({ ...s, expected: Math.max(s.expected, s.came), state: now >= s.end ? 'done' : now >= s.start ? 'on' : 'ahead' }))
}

const nowMins = () => { const p = new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Kolkata', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date()); return mins(p) }

/** Minutes since midnight at the studio, kept fresh. */
export function useNow() {
  const [now, setNow] = useState(nowMins)
  useEffect(() => { const iv = setInterval(() => setNow(nowMins()), 30_000); return () => clearInterval(iv) }, [])
  return now
}

export function useDay(studioId: string) {
  const today = studioToday()
  const now = useNow()
  const batches = useQuery({ queryKey: ['dashboard', 'batches', studioId, { from: today, to: today }], queryFn: () => batchSummary(studioId, today, today), refetchInterval: 60_000 })
  const summary = useQuery({ queryKey: ['dashboard', 'summary', studioId], queryFn: () => dashboardSummary(studioId), refetchInterval: 60_000 })
  const growth = useQuery({ queryKey: ['dashboard', 'growth', studioId], queryFn: () => dashboardGrowth(studioId), staleTime: 60_000, retry: false })
  const slots = useMemo(() => slotsOf(batches.data ?? [], now), [batches.data, now])
  return { today, now, slots, batches, summary, growth }
}
