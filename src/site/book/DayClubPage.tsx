import { useEffect, type CSSProperties } from 'react'
import { useSearchParams } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { bookingCatalog, type BookingSlot } from '../../db/booking'
import { whatsappLink, type SiteInfo } from '../../db/site'
import { Ic } from '../art'
import { fill, type Lang } from '../content'
import { rupees } from '../data'
import { useCopy } from '../layout'
import { clockOf } from './format'
import { BOOKING, BookLink } from './modal'

// /day-club: the page the ads and posters land on. Arriving from an ad, the poster QR (/999) or a team member's link
// opens the booking pop-up straight on Day Club's start times (seats live, price on every time); the site's own menu
// and footer land on the page itself. Behind it, the whole timetable with each time's monthly price, how it works,
// and what is included. The times are written into the page for search engines; prices come in live.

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
    lede: 'Self training at Shaan Fitness at the start time you choose. Pick your time, see the seats left, and pay online in a minute.',
    cta: 'See times and seats', wa: 'Ask on WhatsApp', waText: 'Hi Shaan Fitness, I want to join Day Club.',
    length: '{{n}} minutes from your start time', lengthMixed: '{{n}} minutes from your start time ({{m}} minutes at {{times}})',
    facts: ['10 members per start time', 'A trainer on the floor'],
    boardTitle: 'Every start time, with its monthly price',
    boardSub: 'Quieter hours cost less. Every time is on the same floor, with the same equipment, and shows when it ends.',
    groups: { early: 'Early morning', late: 'Late morning', afternoon: 'Afternoon', evening: 'Evening' } as Record<string, string>,
    till: 'till {{time}}', month: 'a month', ask: 'Filled', book: 'Book',
    howTitle: 'How it works',
    how: [
      { t: 'Pick your time', d: 'Choose a start time and your start date. Green means plenty of seats; red means almost full.' },
      { t: 'Pay online', d: 'UPI, card or net banking through Razorpay. Your receipt comes on screen, on WhatsApp and by email.' },
      { t: 'Walk in at your time', d: 'Come 10 minutes early on day one. We set up your biometric entry and check your posture, mobility and strength.' },
    ],
    getTitle: 'What you get',
    get: ['The full studio for your whole session: strength, cardio, AC and showers', 'A trainer on the floor for help with any machine or lift', 'Never crowded: at most 10 members start at the same time', 'Your start time is yours: entry by biometric at that time', 'Steam on the 6 PM and later evening times, once a month'],
    rulesTitle: 'Good to know',
    rules: ['A month is 28 days. Monday to Saturday; closed on Sundays.', 'One visit a day, at your registered start time.', 'Changing your time needs approval, and the new time’s price applies.', 'Memberships are non-refundable.'],
  },
  te: {
    h1: 'డే క్లబ్',
    lede: 'మీరు ఎంచుకున్న సమయంలో షాన్ ఫిట్‌నెస్‌లో సెల్ఫ్ ట్రైనింగ్. మీ సమయం ఎంచుకోండి, మిగిలిన సీట్లు చూడండి, ఒక నిమిషంలో ఆన్‌లైన్‌లో చెల్లించండి.',
    cta: 'సమయాలు, సీట్లు చూడండి', wa: 'WhatsAppలో అడగండి', waText: 'హాయ్ షాన్ ఫిట్‌నెస్, నేను డే క్లబ్‌లో చేరాలనుకుంటున్నాను.',
    length: 'మీ సమయం నుండి {{n}} నిమిషాలు', lengthMixed: 'మీ సమయం నుండి {{n}} నిమిషాలు ({{times}}కు {{m}} నిమిషాలు)',
    facts: ['ప్రతి సమయానికి 10 మంది', 'ఫ్లోర్‌పై ట్రైనర్'],
    boardTitle: 'ప్రతి సమయం, దాని నెలవారీ ధరతో',
    boardSub: 'రద్దీ తక్కువ సమయాలకు ధర తక్కువ. ప్రతి సమయం అదే ఫ్లోర్, అదే ఎక్విప్‌మెంట్; ఎప్పుడు ముగుస్తుందో పక్కనే ఉంటుంది.',
    groups: { early: 'తెల్లవారుజాము', late: 'ఉదయం', afternoon: 'మధ్యాహ్నం', evening: 'సాయంత్రం' } as Record<string, string>,
    till: '{{time}} వరకు', month: 'నెలకు', ask: 'నిండింది', book: 'బుక్',
    howTitle: 'ఎలా పని చేస్తుంది',
    how: [
      { t: 'మీ సమయం ఎంచుకోండి', d: 'మొదలయ్యే సమయం, తేదీ ఎంచుకోండి. ఆకుపచ్చ అంటే చాలా సీట్లు; ఎరుపు అంటే దాదాపు నిండింది.' },
      { t: 'ఆన్‌లైన్‌లో చెల్లించండి', d: 'Razorpay ద్వారా UPI, కార్డు లేదా నెట్ బ్యాంకింగ్. రసీదు స్క్రీన్‌పై, WhatsAppలో, ఈమెయిల్‌లో వస్తుంది.' },
      { t: 'మీ సమయానికి రండి', d: 'మొదటి రోజు 10 నిమిషాలు ముందుగా రండి. బయోమెట్రిక్ ఎంట్రీ సెట్ చేసి, పోస్చర్, మొబిలిటీ, బలం చెక్ చేస్తాం.' },
    ],
    getTitle: 'మీకు వచ్చేవి',
    get: ['మీ సెషన్ మొత్తం పూర్తి స్టూడియో: స్ట్రెంత్, కార్డియో, AC, షవర్లు', 'ఏ మెషీన్‌కైనా సహాయానికి ఫ్లోర్‌పై ట్రైనర్', 'రద్దీ ఉండదు: ఒకే సమయానికి గరిష్టంగా 10 మంది', 'మీ సమయం మీదే: ఆ సమయంలో బయోమెట్రిక్ ప్రవేశం', 'సాయంత్రం 6 తర్వాతి సమయాలకు నెలకు ఒకసారి స్టీమ్'],
    rulesTitle: 'తెలుసుకోవాల్సినవి',
    rules: ['ఒక నెల అంటే 28 రోజులు. సోమవారం నుండి శనివారం; ఆదివారం సెలవు.', 'రోజుకు ఒకసారి, మీరు నమోదు చేసుకున్న సమయంలో.', 'సమయం మార్చడానికి అనుమతి కావాలి, కొత్త సమయం ధర వర్తిస్తుంది.', 'మెంబర్‌షిప్‌లు రిఫండ్ కావు.'],
  },
} satisfies Record<Lang, unknown>

const groupOf = (start: string) => (start < '10:00' ? 'early' : start < '13:00' ? 'late' : start < '18:00' ? 'afternoon' : 'evening')
const minsOf = (t: string) => { const [h, m] = t.split(':').map(Number); return h * 60 + m }

/** "90 minutes from your start time", naming the times that run shorter or longer (6:15, 7:30 and 8:45 AM are 1 hour). */
function lengthLine(rows: { start: string; end: string }[], d: (typeof COPY)[Lang], lang: Lang) {
  const len = rows.map((r) => ({ start: r.start, n: minsOf(r.end) - minsOf(r.start) })).filter((x) => x.n > 0)
  if (!len.length) return null
  const count = new Map<number, number>()
  for (const x of len) count.set(x.n, (count.get(x.n) ?? 0) + 1)
  const main = [...count.entries()].sort((a, b) => b[1] - a[1] || b[0] - a[0])[0][0]
  const odd = len.filter((x) => x.n !== main)
  if (!odd.length) return fill(d.length, { n: main })
  // Only one other length is named (today: the early-morning hour); a third would make the line unreadable.
  const m = odd[0].n
  const times = odd.filter((x) => x.n === m).map((x) => clockOf(x.start))
  const join = lang === 'te' ? (l: string[]) => l.join(', ') : (l: string[]) => (l.length < 2 ? l.join('') : `${l.slice(0, -1).join(', ')} and ${l[l.length - 1]}`)
  return fill(d.lengthMixed, { n: main, m, times: join(times) })
}

/** Visits that come to buy open the start times straight away: an ad click, the poster QR (/999), a team member's link
 *  (?ref=), or a link from the dashboard's "Links to share and for ads" (?length=). */
const ARRIVED_TO_BOOK = /^(utm_\w+|fbclid|gclid|gbraid|wbraid|ttclid|ref|length|program|plan)$/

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

  const length = lengthLine(rows, d, lang)
  const facts = length ? [length, ...d.facts] : d.facts

  // Arriving from an ad, the poster QR or a team member's link opens Day Club's start times (the times are the first
  // thing seen). The site's own menu and footer land on the page, so it can be read first.
  useEffect(() => {
    if (params.get(BOOKING)) return
    if (![...params.keys()].some((k) => ARRIVED_TO_BOOK.test(k))) return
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
            <p className="sf-lede">{d.lede}</p>
            <div className="sf-ctas">
              <BookLink program="dayclub" className="sf-btn sf-btn-red sf-magnet">{d.cta}</BookLink>
              {wa && <a className="sf-btn" href={wa} target="_blank" rel="noreferrer">{Ic.whatsapp(18)}{d.wa}</a>}
            </div>
            <ul className="sf-book-facts">{facts.map((f) => <li key={f}>{Ic.check(16)}{f}</li>)}</ul>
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
                    const cells = <>
                      <span className="sf-dc-time">{clockOf(r.start)}</span>
                      <span className="sf-dc-till">{fill(d.till, { time: clockOf(r.end) })}</span>
                      <span className="sf-dc-price">
                        {price != null ? <>{actual && actual > price && <s>{rupees(actual)}</s>}<b>{rupees(price)}</b><small>{d.month}</small></> : <small>&nbsp;</small>}
                      </span>
                      <span className="sf-dc-go">{r.ask ? d.ask : d.book}</span>
                    </>
                    return (
                      <li key={r.start} style={{ '--i': i } as CSSProperties}>
                        {r.ask ? <div className="sf-dc-row is-full">{cells}</div> : <BookLink program="dayclub" className="sf-dc-row">{cells}</BookLink>}
                      </li>
                    )
                  })}
                </ul>
              </div>
            ))}
          </div>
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
