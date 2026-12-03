import { useEffect, type CSSProperties } from 'react'
import { useSearchParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { bookingCatalog, type BookingCatalog, type BookingSlot } from '../../db/booking'
import { whatsappLink, type SiteInfo } from '../../db/site'
import { Ic } from '../art'
import { fill, type Lang } from '../content'
import { rupees } from '../data'
import { useCopy } from '../layout'
import { clockOf } from './format'
import { BOOKING, BookLink } from './modal'

// /day-club: the page the ₹999 ads and posters land on. Arriving opens the booking pop-up straight on Day Club's
// start times (seats live, price on every time). Behind it, the whole timetable with each time's monthly price, how
// it works, and what is included. The times are written into the page for search engines; prices come in live.

/** Day Club's timetable as the site was built (prices and seats come from the live catalog). */
const TIMES: { start: string; end: string; ask?: boolean }[] = [
  { start: '06:15', end: '07:15', ask: true }, { start: '07:30', end: '08:30', ask: true }, { start: '08:45', end: '09:45', ask: true },
  { start: '10:00', end: '11:30' }, { start: '10:30', end: '12:00' }, { start: '11:00', end: '12:30' }, { start: '11:30', end: '13:00' }, { start: '12:00', end: '13:30' },
  { start: '14:00', end: '15:30' }, { start: '14:30', end: '16:00' }, { start: '15:00', end: '16:30' }, { start: '15:30', end: '17:00' },
  { start: '16:00', end: '17:30' }, { start: '16:30', end: '18:00' }, { start: '17:00', end: '18:30' }, { start: '17:30', end: '19:00' },
  { start: '18:00', end: '19:30' }, { start: '18:30', end: '20:00', ask: true }, { start: '19:00', end: '20:30', ask: true }, { start: '19:30', end: '21:00', ask: true },
]

const COPY = {
  en: {
    h1: 'Day Club',
    lede: 'Train at Shaan Fitness from {{price}} a month. Pick your start time, see the seats left, and pay online in a minute.',
    cta: 'See times and seats', wa: 'Ask on WhatsApp', waText: 'Hi Shaan Fitness, I want to join Day Club.',
    facts: ['90 minutes from your start time', '10 members per start time', 'A trainer on the floor'],
    boardTitle: 'Every start time, with its monthly price',
    boardSub: 'Quieter hours cost less. Every time is 90 minutes on the same floor, with the same equipment.',
    groups: { early: 'Early morning', late: 'Late morning', afternoon: 'Afternoon', evening: 'Evening' } as Record<string, string>,
    till: 'till {{time}}', month: 'a month', ask: 'By request', book: 'Book',
    askNote: 'By request: early mornings are coached group hours and evenings are our busiest, so our team confirms these times with you first.',
    howTitle: 'How it works',
    how: [
      { t: 'Pick your time', d: 'Choose a start time and your start date. Green means plenty of seats; red means almost full.' },
      { t: 'Pay online', d: 'UPI, card or net banking through Razorpay. Your receipt comes on screen, on WhatsApp and by email.' },
      { t: 'Walk in at your time', d: 'Come 10 minutes early on day one. We set up your biometric entry and check your posture, mobility and strength.' },
    ],
    getTitle: 'What you get',
    get: ['The full studio for 90 minutes: strength, cardio, AC and showers', 'A trainer on the floor for help with any machine or lift', 'Never crowded: at most 10 members start at the same time', 'Your start time is yours: entry by biometric at that time', 'Steam on the 6 PM and later evening times, once a month'],
    rulesTitle: 'Good to know',
    rules: ['A month is 28 days. Monday to Saturday; closed on Sundays.', 'One visit a day, at your registered start time.', 'Changing your time needs approval, and the new time’s price applies.', 'Memberships are non-refundable.'],
  },
  te: {
    h1: 'డే క్లబ్',
    lede: 'షాన్ ఫిట్‌నెస్‌లో నెలకు {{price}} నుండి ట్రైన్ అవ్వండి. మీ సమయం ఎంచుకోండి, మిగిలిన సీట్లు చూడండి, ఒక నిమిషంలో ఆన్‌లైన్‌లో చెల్లించండి.',
    cta: 'సమయాలు, సీట్లు చూడండి', wa: 'WhatsAppలో అడగండి', waText: 'హాయ్ షాన్ ఫిట్‌నెస్, నేను డే క్లబ్‌లో చేరాలనుకుంటున్నాను.',
    facts: ['మీ సమయం నుండి 90 నిమిషాలు', 'ప్రతి సమయానికి 10 మంది', 'ఫ్లోర్‌పై ట్రైనర్'],
    boardTitle: 'ప్రతి సమయం, దాని నెలవారీ ధరతో',
    boardSub: 'రద్దీ తక్కువ సమయాలకు ధర తక్కువ. ప్రతి సమయం 90 నిమిషాలు, అదే ఫ్లోర్, అదే ఎక్విప్‌మెంట్.',
    groups: { early: 'తెల్లవారుజాము', late: 'ఉదయం', afternoon: 'మధ్యాహ్నం', evening: 'సాయంత్రం' } as Record<string, string>,
    till: '{{time}} వరకు', month: 'నెలకు', ask: 'అభ్యర్థనపై', book: 'బుక్',
    askNote: 'అభ్యర్థనపై: తెల్లవారుజాము కోచింగ్ గ్రూప్ సమయాలు, సాయంత్రం అత్యంత రద్దీ సమయం, అందుకే ఈ సమయాలను మా టీమ్ ముందుగా మీతో నిర్ధారిస్తుంది.',
    howTitle: 'ఎలా పని చేస్తుంది',
    how: [
      { t: 'మీ సమయం ఎంచుకోండి', d: 'మొదలయ్యే సమయం, తేదీ ఎంచుకోండి. ఆకుపచ్చ అంటే చాలా సీట్లు; ఎరుపు అంటే దాదాపు నిండింది.' },
      { t: 'ఆన్‌లైన్‌లో చెల్లించండి', d: 'Razorpay ద్వారా UPI, కార్డు లేదా నెట్ బ్యాంకింగ్. రసీదు స్క్రీన్‌పై, WhatsAppలో, ఈమెయిల్‌లో వస్తుంది.' },
      { t: 'మీ సమయానికి రండి', d: 'మొదటి రోజు 10 నిమిషాలు ముందుగా రండి. బయోమెట్రిక్ ఎంట్రీ సెట్ చేసి, పోస్చర్, మొబిలిటీ, బలం చెక్ చేస్తాం.' },
    ],
    getTitle: 'మీకు వచ్చేవి',
    get: ['90 నిమిషాలు పూర్తి స్టూడియో: స్ట్రెంత్, కార్డియో, AC, షవర్లు', 'ఏ మెషీన్‌కైనా సహాయానికి ఫ్లోర్‌పై ట్రైనర్', 'రద్దీ ఉండదు: ఒకే సమయానికి గరిష్టంగా 10 మంది', 'మీ సమయం మీదే: ఆ సమయంలో బయోమెట్రిక్ ప్రవేశం', 'సాయంత్రం 6 తర్వాతి సమయాలకు నెలకు ఒకసారి స్టీమ్'],
    rulesTitle: 'తెలుసుకోవాల్సినవి',
    rules: ['ఒక నెల అంటే 28 రోజులు. సోమవారం నుండి శనివారం; ఆదివారం సెలవు.', 'రోజుకు ఒకసారి, మీరు నమోదు చేసుకున్న సమయంలో.', 'సమయం మార్చడానికి అనుమతి కావాలి, కొత్త సమయం ధర వర్తిస్తుంది.', 'మెంబర్‌షిప్‌లు రిఫండ్ కావు.'],
  },
} satisfies Record<Lang, unknown>

const groupOf = (start: string) => (start < '10:00' ? 'early' : start < '13:00' ? 'late' : start < '18:00' ? 'afternoon' : 'evening')

/** The lowest monthly price anyone can book straight away (₹999 until the catalog says otherwise). */
function dayClubFrom(cat: BookingCatalog | null) {
  const prog = cat?.programs.find((p) => p.code === 'dayclub')
  const month = prog?.terms.find((t) => t.days === 28)
  if (!cat || !month) return 999
  const prices = cat.slots.filter((s) => s.program === 'dayclub' && !s.restricted).map((s) => s.prices?.[month.code]).filter((x): x is number => x != null)
  return prices.length ? Math.min(...prices) : 999
}

export function DayClubPage({ site }: { site: SiteInfo | null }) {
  const { lang } = useCopy()
  const d = COPY[lang]
  const [params, setParams] = useSearchParams()
  const catalog = useQuery({ queryKey: ['booking-catalog'], queryFn: bookingCatalog, staleTime: 60_000 })
  const cat = catalog.data ?? null
  const month = cat?.programs.find((p) => p.code === 'dayclub')?.terms.find((t) => t.days === 28) ?? null
  const live: BookingSlot[] = cat?.slots.filter((s) => s.program === 'dayclub') ?? []
  const rows = live.length ? live.map((s) => ({ start: s.start, end: s.end, ask: !!s.restricted, slot: s })) : TIMES.map((t) => ({ ...t, ask: !!t.ask, slot: null as BookingSlot | null }))
  const groups = ['early', 'late', 'afternoon', 'evening'].map((g) => ({ g, list: rows.filter((r) => groupOf(r.start) === g) })).filter((x) => x.list.length)
  const wa = whatsappLink(site?.website.whatsapp || site?.studio.mobile, d.waText)

  // Arriving here opens Day Club's start times (the link in the ads: the times are the first thing seen).
  useEffect(() => {
    if (params.get(BOOKING)) return
    const next = new URLSearchParams(params)
    next.set(BOOKING, 'times')
    next.set('program', 'dayclub')
    setParams(next, { replace: true, preventScrollReset: true })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  return (
    <>
      <section className="sf-book sf-dc" aria-labelledby="sf-h1">
        <div className="sf-hero-bg" />
        <div className="sf-wrap sf-dc-hero">
          <div className="sf-book-intro">
            <h1 id="sf-h1" className="sf-h1 sf-dc-title">{d.h1}</h1>
            <p className="sf-lede">{fill(d.lede, { price: rupees(dayClubFrom(cat)) })}</p>
            <div className="sf-ctas">
              <BookLink program="dayclub" className="sf-btn sf-btn-red sf-magnet">{d.cta}</BookLink>
              {wa && <a className="sf-btn" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}{d.wa}</a>}
            </div>
            <ul className="sf-book-facts">{d.facts.map((f) => <li key={f}>{Ic.check(16)}{f}</li>)}</ul>
          </div>
        </div>
      </section>

      <section className="sf-section" aria-labelledby="sf-dc-board">
        <div className="sf-wrap">
          <div className="sf-head-block">
            <h2 id="sf-dc-board" className="sf-h2">{d.boardTitle}</h2>
            <p className="sf-lede">{d.boardSub}</p>
          </div>
          <div className="sf-dc-board">
            {groups.map(({ g, list }) => (
              <div key={g} className="sf-dc-group">
                <h3>{d.groups[g]}</h3>
                <ul>
                  {list.map((r, i) => {
                    const price = r.slot && month ? r.slot.prices?.[month.code] ?? null : null
                    const actual = r.slot && month ? r.slot.list_prices?.[month.code] ?? month.general_price : null
                    return (
                      <li key={r.start} style={{ '--i': i } as CSSProperties}>
                        <BookLink program="dayclub" className={`sf-dc-row ${r.ask ? 'is-ask' : ''}`}>
                          <span className="sf-dc-time">{clockOf(r.start)}</span>
                          <span className="sf-dc-till">{fill(d.till, { time: clockOf(r.end) })}</span>
                          <span className="sf-dc-price">
                            {price != null ? <>{actual && actual > price && <s>{rupees(actual)}</s>}<b>{rupees(price)}</b><small>{d.month}</small></> : <small>&nbsp;</small>}
                          </span>
                          <span className="sf-dc-go">{r.ask ? <>{Ic.lock(14)}{d.ask}</> : d.book}</span>
                        </BookLink>
                      </li>
                    )
                  })}
                </ul>
              </div>
            ))}
          </div>
          <p className="sf-small sf-dc-note">{Ic.lock(14)} {d.askNote}</p>
        </div>
      </section>

      <section className="sf-section" aria-labelledby="sf-dc-how">
        <div className="sf-wrap">
          <div className="sf-head-block"><h2 id="sf-dc-how" className="sf-h2">{d.howTitle}</h2></div>
          <ol className="sf-steps is-3">{d.how.map((s) => <li key={s.t} className="sf-step"><h3>{s.t}</h3><p>{s.d}</p></li>)}</ol>
        </div>
      </section>

      <section className="sf-section" aria-labelledby="sf-dc-get">
        <div className="sf-wrap sf-dc-two">
          <div>
            <h2 id="sf-dc-get" className="sf-h2">{d.getTitle}</h2>
            <ul className="sf-checks">{d.get.map((x) => <li key={x}>{Ic.check(18)}<span>{x}</span></li>)}</ul>
          </div>
          <div>
            <h2 className="sf-h2">{d.rulesTitle}</h2>
            <ul className="sf-dc-rules">{d.rules.map((x) => <li key={x}>{x}</li>)}</ul>
            <div className="sf-ctas"><BookLink program="dayclub" className="sf-btn sf-btn-red">{d.cta}</BookLink></div>
          </div>
        </div>
      </section>
    </>
  )
}
