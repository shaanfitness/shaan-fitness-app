import { useEffect, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { prettyPhone, useSite, whatsappLink, type SiteInfo } from '../db/site'
import { PATHS, type Copy, type PageId } from './content'
import { faqFor, offerTier, offers, openSpans } from './data'
import { SiteLayout, useCopy } from './layout'
import {
  AppShowcase, Athletic, BmiCheck, Cards, Checks, CoachGrid, ContactBlock, Cta, DayRail, Faq, FindUs, HoursTable, JoinSteps,
  Manifesto, Marquee, Method, PageHero, ResultsGrid, Section, Studio, Subscriptions,
} from './sections'
import { useHead } from './seo'
import { HomeHero } from './hero/HomeHero'
import { EventCards, EventPage, EventsList } from './eventPages'
import { isEventId, type EventId } from './events'
import { GuidePage } from './guidePages'
import { CertBadge, CertifiedPage } from './certified'
import { BookPage } from './book/BookPage'
import { DayClubPage } from './book/DayClubPage'
import { BookLink } from './book/modal'
import { Ic } from './art'
import { guideById, isGuideId, type GuideId } from './guides'

// One component per page. Each page answers one search ("personal trainer in Kakinada", "gym timings", …), ends with
// its own questions (also sent to Google as FAQ data) and the assessment form.

function Story({ title, text, aside }: { title: string; text: string; aside?: ReactNode }) {
  return (
    <div className="sf-two">
      <h2 className="sf-h2">{title}</h2>
      <div style={{ display: 'grid', gap: 24, alignContent: 'start' }}>
        <p className="sf-quote">{text}</p>
        {aside}
      </div>
    </div>
  )
}

/** The fees page says how fees work and where to see yours (no price list: each fee is shown in Book your plan), with
 *  the WhatsApp number written out for anyone who would rather ask. */
function Fees({ site }: { site: SiteInfo | null }) {
  const { c } = useCopy()
  const waNo = site?.website.whatsapp || null
  const wa = whatsappLink(waNo || site?.studio.mobile, c.plans.feesWaText)
  return (
    <Section title={c.plans.feesTitle} sub={c.plans.feesSub} tone="deep" id="fees">
      <Cards items={c.plans.fees} />
      <div className="sf-ctas" style={{ marginTop: 28 }}>
        <BookLink className="sf-btn sf-btn-red sf-magnet">{c.plans.feesCta}</BookLink>
        {wa && (
          <a className="sf-btn sf-magnet" href={wa} target="_blank" rel="noreferrer" aria-label={waNo ? `${c.plans.feesWa}: ${prettyPhone(waNo)}` : c.plans.feesWa}>
            {Ic.whatsapp(18)}{waNo ? `${c.nav.whatsapp} ${prettyPhone(waNo)}` : c.plans.feesWa}
          </a>
        )}
      </div>
    </Section>
  )
}

const hero = (c: Copy, id: Exclude<PageId, 'home' | 'events' | 'book' | 'dayclub' | EventId | GuideId>) => {
  const k = id === 'coaches' ? c.coachesPage : id === 'results' ? c.resultsPage : c[id]
  return { title: k.h1, intro: k.intro }
}

function Body({ id, site }: { id: PageId; site: SiteInfo | null }) {
  const { c } = useCopy()
  if (id === 'home') {
    return (
      <>
        <HomeHero site={site} />
        {site && <Marquee site={site} />}
        <Manifesto />
        <Method />
        {site && <CoachGrid site={site} limit={3} />}
        {site && <ResultsGrid site={site} />}
        {site && <Subscriptions site={site} />}
        <JoinSteps />
        {site && <DayRail site={site} />}
        <Athletic />
        <EventCards />
        {site && <FindUs site={site} />}
      </>
    )
  }
  if (id === 'events') return <EventsList site={site} />
  if (isGuideId(id)) return <GuidePage id={id} site={site} />
  if (isEventId(id)) return <EventPage id={id} />
  if (id === 'certified') return <CertifiedPage />
  if (id === 'book') return <BookPage site={site} />
  if (id === 'dayclub') return <DayClubPage site={site} />
  const h = hero(c, id)
  const top = <PageHero id={id} title={h.title} intro={h.intro} site={site} />
  switch (id) {
    case 'personal': {
      const semi = offers(site).some((o) => offerTier(o) === 'semi')
      return (
        <>
          {top}
          <Section title={c.personal.includesTitle}><Checks items={c.personal.includes} /></Section>
          <Section title={c.personal.forTitle} tone="deep"><Cards items={c.personal.for} /></Section>
          {site && <Subscriptions site={site} only={['semi', 'elite']} title={c.nav.personal} />}
          {semi && <Section tone="ink"><Story title={c.personal.semiTitle} text={c.personal.semiText} /></Section>}
          <Athletic />
          {site && <CoachGrid site={site} limit={3} />}
          <AppShowcase />
        </>
      )
    }
    case 'group':
      return (
        <>
          {top}
          <Section title={c.group.whyTitle}><Cards items={c.group.why} cols={2} /></Section>
          <Method />
          {site && <DayRail site={site} only={['group']} title={c.group.batchesTitle} />}
          {site && <Subscriptions site={site} only={['group']} title={c.nav.group} />}
          <JoinSteps />
        </>
      )
    case 'weightLoss':
      return (
        <>
          {top}
          <Section title={c.weightLoss.howTitle}><Cards items={c.weightLoss.how} /></Section>
          <Section tone="deep">
            <div className="sf-two">
              <div style={{ display: 'grid', gap: 24, alignContent: 'start' }}>
                <h2 className="sf-h2">{c.weightLoss.trackTitle}</h2>
                <Checks items={c.weightLoss.track} />
              </div>
              <div className="sf-card" style={{ alignSelf: 'start' }}>
                <h3 className="sf-h3">{c.weightLoss.paceTitle}</h3>
                <p>{c.weightLoss.paceText}</p>
              </div>
            </div>
          </Section>
          <BmiCheck />
          {site && <Subscriptions site={site} />}
          <AppShowcase />
        </>
      )
    case 'plans':
      return (
        <>
          {top}
          {site && <Subscriptions site={site} more={false} />}
          <Fees site={site} />
          <Section tone="ink"><Story title={c.plans.freezeTitle} text={c.plans.freezeText} /></Section>
          <JoinSteps />
        </>
      )
    case 'timings': {
      const sundayClosed = site ? !openSpans(site)[7].length : false
      return (
        <>
          {top}
          {site && (
            <Section title={c.timings.hoursTitle}>
              <div className="sf-two">
                <HoursTable site={site} />
                {sundayClosed && <p className="sf-quote">{c.timings.sundayNote}</p>}
              </div>
            </Section>
          )}
          {site && <DayRail site={site} title={c.timings.batchesTitle} link={false} />}
          {site && <Subscriptions site={site} />}
        </>
      )
    }
    case 'coaches':
      return (
        <>
          {top}
          {site && <CoachGrid site={site} heading={false} />}
          <Method />
          <JoinSteps />
        </>
      )
    case 'results':
      return (
        <>
          {top}
          {site && <ResultsGrid site={site} empty />}
          <BmiCheck />
        </>
      )
    case 'about':
      return (
        <>
          {top}
          <Section><Story title={c.about.storyTitle} text={c.about.story} /></Section>
          <Manifesto />
          {site ? <Studio site={site} /> : <Section title={c.about.spaceTitle} sub={c.about.space}><span /></Section>}
          <Section title={c.about.valuesTitle} tone="deep"><Cards items={c.about.values} /></Section>
          <Section><Story title={c.certified.h1} text={c.certified.intro} aside={<div><CertBadge /></div>} /></Section>
          {site && <CoachGrid site={site} limit={3} />}
        </>
      )
    case 'contact':
      return (
        <>
          {top}
          {site && <Section><ContactBlock site={site} /></Section>}
        </>
      )
  }
}

/** A whole page of the website: frame, page body, its questions and the assessment form. */
export function SitePage({ id }: { id: PageId }) {
  const { data } = useSite()
  const site = data ?? null
  const { c, lang } = useCopy()
  useHead(id, site)
  return (
    <SiteLayout>
      <Body id={id} site={site} />
      <Faq items={faqFor(id, site, c, lang)} />
      {id !== 'book' && <Cta site={site} page={id} />}
    </SiteLayout>
  )
}

/** An address that isn't on the site (an old link, a typo): say so and offer the main pages. Never indexed. */
export function NotFoundPage() {
  const { c, lang } = useCopy()
  useEffect(() => {
    document.title = `${c.notFound.title} | Shaan Fitness`
    const m = document.createElement('meta'); m.name = 'robots'; m.content = 'noindex'
    document.head.appendChild(m)
    return () => m.remove()
  }, [c])
  const links: PageId[] = ['semi', 'plans', 'timings', 'contact']
  return (
    <SiteLayout>
      <section className="sf-page-hero" aria-labelledby="sf-h1">
        <div className="sf-hero-bg" />
        <div className="sf-wrap sf-enter">
          <h1 id="sf-h1" className="sf-h1">{c.notFound.h1}</h1>
          <p className="sf-lede">{c.notFound.p}</p>
          <div className="sf-ctas" style={{ marginTop: 28 }}>
            <Link to="/" viewTransition className="sf-btn sf-btn-red sf-magnet">{c.notFound.home}</Link>
            {links.map((id) => <Link key={id} to={PATHS[id]} viewTransition className="sf-btn sf-magnet">{id === 'semi' ? guideById('semi').copy[lang].nav : c.nav[id as 'plans' | 'timings' | 'contact']}</Link>)}
          </div>
        </div>
      </section>
    </SiteLayout>
  )
}

/** Route elements for every page, for App.tsx and the build. */
export const SITE_ROUTES = (Object.keys(PATHS) as PageId[]).map((id) => ({ id, path: PATHS[id] }))
