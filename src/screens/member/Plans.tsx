import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { bookingCatalog, onSale, slotPrice, type BookingCatalog, type BookingProgram, type BookingTerm } from '../../db/booking'
import { money } from '../../lib/format'
import { Icon, Loading } from '../../components/ui'

// The plans on sale, as the website sells them: Day Club and the coaching plans that are turned on, with the lengths on
// sale and their prices (Day Club: the lowest start-time price, "from"). Turned-off programs, lengths and old plans never
// show here.
const termFrom = (p: BookingProgram, cat: BookingCatalog, t: BookingTerm) => {
  if (t.price != null) return { price: t.price, from: false }
  const prices = cat.slots.filter((s) => s.program === p.code && !s.restricted).map((s) => slotPrice(s, t)).filter((x): x is number => x != null)
  if (!prices.length) return null
  const lo = Math.min(...prices)
  return { price: lo, from: Math.max(...prices) > lo }
}

export function useSalePlans() {
  return useQuery({ queryKey: ['booking-catalog'], queryFn: bookingCatalog, staleTime: 5 * 60_000 })
}

export function SalePlans({ onWant, busy, hidePrice }: { onWant: (name: string) => void; busy?: boolean; hidePrice?: boolean }) {
  const { t } = useTranslation()
  const q = useSalePlans()
  if (q.isLoading) return <Loading />
  const cat = q.data
  // Day Club first, then the coaching plans.
  const programs = (cat?.programs ?? []).filter((p) => p.active !== false && p.terms.some(onSale))
    .sort((a, b) => Number(a.family === 'coaching') - Number(b.family === 'coaching'))
  if (!cat || programs.length === 0) return <div className="card p-5 text-[14px] text-muted">{t('app.soon')}</div>
  return (
    <div className="grid min-w-0 grid-cols-1 gap-3 sm:grid-cols-2" data-sale-plans>
      {programs.map((p) => {
        const terms = p.terms.filter((x) => onSale(x) && !x.flexible).map((x) => ({ x, v: termFrom(p, cat, x) })).filter((r) => r.v)
        return (
          <article key={p.code} className="card flex min-w-0 flex-col gap-4 p-5" data-plan={p.code}>
            <div className="flex flex-col gap-1">
              <h3 className="m-0 text-[18px] leading-snug font-bold">{p.name}</h3>
              {p.format && <span className="text-[13px] font-semibold text-gold">{p.format}</span>}
            </div>
            {p.summary && <p className="m-0 line-clamp-3 text-[14px] leading-relaxed text-ink-soft">{p.summary}</p>}
            {!hidePrice && terms.length > 0 && (
              <ul className="m-0 flex list-none flex-col gap-1.5 p-0" aria-label={t('app.lengths')}>
                {terms.map(({ x, v }) => (
                  <li key={x.code} className="flex items-baseline justify-between gap-3 border-b border-line pb-1.5 last:border-0 last:pb-0">
                    <span className="text-[14px] text-muted">{x.label}</span>
                    <span className="text-[16px] font-bold tabular-nums">{v!.from ? t('app.from', { price: money(v!.price) }) : money(v!.price)}</span>
                  </li>
                ))}
              </ul>
            )}
            {p.includes.length > 0 && (
              <ul className="m-0 flex list-none flex-col gap-1.5 p-0" aria-label={t('app.includes')}>
                {p.includes.slice(0, 4).map((x) => (
                  <li key={x} className="flex items-start gap-2 text-[13px] leading-snug text-ink-soft"><Icon name="check" size={15} className="mt-0.5 shrink-0 text-gold" />{x}</li>
                ))}
              </ul>
            )}
            <div className="mt-auto pt-1">
              <button type="button" className="btn w-full" disabled={busy} onClick={() => onWant(p.name)}>{t('app.want')}</button>
            </div>
          </article>
        )
      })}
    </div>
  )
}
