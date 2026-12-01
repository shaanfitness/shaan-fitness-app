import { useEffect } from 'react'
import { useSearchParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { bookingCatalog } from '../../db/booking'
import type { SiteInfo } from '../../db/site'
import { Ic } from '../art'
import { Cta } from '../sections'
import { useCopy } from '../layout'
import { BOOK_COPY } from './copy'
import { BOOKING, BookLink } from './modal'

// /book: the page ads and shared links land on. It opens the booking pop-up straight away; behind it (and after
// closing it) is a short page to start again or go straight to a program's times. Search engines see this page.

export function BookPage({ site }: { site: SiteInfo | null }) {
  const { lang } = useCopy()
  const b = BOOK_COPY[lang]
  const [params, setParams] = useSearchParams()
  const catalog = useQuery({ queryKey: ['booking-catalog'], queryFn: bookingCatalog, staleTime: 60_000 })
  const cat = catalog.data ?? null

  // Arriving here opens the pop-up (a program in the link goes straight to its times).
  useEffect(() => {
    if (params.get(BOOKING)) return
    const next = new URLSearchParams(params)
    next.set(BOOKING, params.get('program') ? 'times' : 'q0')
    setParams(next, { replace: true, preventScrollReset: true })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  return (
    <>
      <section className="sf-book is-intro" aria-labelledby="sf-h1">
        <div className="sf-hero-bg" />
        <div className="sf-wrap">
          <div className="sf-book-intro">
            <h1 id="sf-h1" className="sf-h1">{b.h1}</h1>
            <p className="sf-lede">{b.intro}</p>
            <div className="sf-ctas"><BookLink className="sf-btn sf-btn-red sf-magnet">{b.start}</BookLink></div>
            <ul className="sf-book-facts">{b.facts.map((f) => <li key={f}>{Ic.check(16)}{f}</li>)}</ul>
            {cat && cat.programs.length > 0 && (
              <div className="sf-book-renew">
                <p><b>{b.renew}</b> {b.renewText}</p>
                <div className="sf-book-renew-list">
                  {cat.programs.map((p) => <BookLink key={p.code} program={p.code} className="sf-pill">{p.name}</BookLink>)}
                </div>
              </div>
            )}
          </div>
        </div>
      </section>
      {/* If booking can't load (no connection, or the database not updated yet), the call-back form still takes the request. */}
      {(catalog.isError || cat?.enabled === false) && <Cta site={site} page="book" />}
    </>
  )
}
