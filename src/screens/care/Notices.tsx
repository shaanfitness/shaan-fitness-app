import { Link } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import { fmtDay } from '../../lib/dates'

/** What just happened with this person's clients (pain reported, a limit set or lifted, an online check-in). "Seen" clears them. */
export function CareNotices() {
  const qc = useQueryClient()
  const q = useQuery({ queryKey: ['coach-notices'], refetchInterval: 120_000, queryFn: async () => {
    const r = await supabase.from('coach_notices').select('id,title,body,link,created_at').is('read_at', null).order('created_at', { ascending: false }).limit(20)
    return r.error ? [] : (r.data as { id: string; title: string; body: string | null; link: string | null; created_at: string }[])
  } })
  const seen = useMutation({
    mutationFn: async (ids: string[]) => { const r = await supabase.from('coach_notices').update({ read_at: new Date().toISOString() }).in('id', ids); if (r.error) throw new Error(r.error.message) },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['coach-notices'] }),
  })
  if (!q.data?.length) return null
  return (
    <section className="card flex max-w-[860px] flex-col gap-1 p-4" aria-label="New for you" data-coach-notices={q.data.length}>
      <div className="flex items-center justify-between gap-3"><h2 className="m-0 text-[16px] font-bold">New for you</h2>
        <button type="button" className="btn btn-sm" disabled={seen.isPending} onClick={() => seen.mutate(q.data!.map((x) => x.id))}>Seen</button></div>
      <ul className="m-0 flex list-none flex-col p-0">{q.data.map((x) => (
        <li key={x.id} className="flex items-baseline justify-between gap-3 border-b border-line-soft py-2 text-[14px] last:border-b-0">
          <span>{x.link ? <Link to={x.link} className="font-semibold">{x.title}</Link> : <b>{x.title}</b>}{x.body && <span className="block text-[13px] text-muted">{x.body}</span>}</span>
          <span className="shrink-0 text-[12px] text-muted">{fmtDay(x.created_at, 'd MMM')}</span>
        </li>))}</ul>
    </section>
  )
}
