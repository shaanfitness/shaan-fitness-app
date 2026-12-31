import { useEffect, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { Link } from 'react-router-dom'
import { addressLines, prettyPhone, useSite } from '../db/site'
import { SiteLayout } from './layout'

// The policy pages payment providers (Razorpay) and members look for: terms, refunds and cancellations, and
// delivery. Plain words that match how the studio actually works and what the booking pages already say.

const UPDATED = '3 December 2026'
// The business name registered with Razorpay; the policy pages must name it.
const BUSINESS = 'Shaan Fitness Gym'

function useStudio() {
  const { data } = useSite()
  const s = data?.studio
  const name = s?.name ?? 'Shaan Fitness'
  const address = s ? addressLines(s).join(', ') : ''
  const contact = [s?.mobile ? `call ${prettyPhone(s.mobile)}` : null, data?.website.whatsapp ? `WhatsApp ${prettyPhone(data.website.whatsapp)}` : null, s?.email ? `email ${s.email}` : null]
    .filter(Boolean).join(', ')
  return { name, address, contact }
}

function Page({ title, children }: { title: string; children: ReactNode }) {
  const { i18n } = useTranslation()
  const { name } = useStudio()
  useEffect(() => { document.title = `${title} | ${name}` }, [title, name])
  return (
    <SiteLayout>
      <article className="sf-wrap sf-prose" lang="en">
        <header>
          <p className="sf-small">{BUSINESS}, Kakinada · Last updated {UPDATED}</p>
          <h1 className="sf-h1">{title}</h1>
          {i18n.language === 'te' && <p className="sf-small" lang="te">ఈ పేజీ ప్రస్తుతం ఇంగ్లీష్‌లో మాత్రమే ఉంది. సందేహాలుంటే ఫ్రంట్ డెస్క్‌ను అడగండి.</p>}
        </header>
        {children}
        <p className="sf-small">See also: <Link to="/terms">Terms and conditions</Link> · <Link to="/refund-policy">Refunds and cancellations</Link> · <Link to="/shipping-policy">Delivery</Link> · <Link to="/privacy">Privacy notice</Link></p>
      </article>
    </SiteLayout>
  )
}

function Part({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section>
      <h2 className="sf-h3">{title}</h2>
      {children}
    </section>
  )
}

function ContactPart() {
  const { name, address, contact } = useStudio()
  return (
    <Part title="Contact us">
      <p>{name}{address ? `, ${address}` : ''}.{contact ? ` To reach us: ${contact}.` : ''} We answer Monday to Saturday.</p>
    </Part>
  )
}

export function Terms() {
  const { name } = useStudio()
  return (
    <Page title="Terms and conditions">
      <p>
        These terms apply to every membership, coaching program and booking with {BUSINESS} ({name}, “we”, “the studio”), bought at the studio or
        on this website. By booking or paying, you agree to them.
      </p>
      <Part title="Memberships and programs">
        <ul>
          <li>Each plan runs for the length shown when you book. A month is 28 days.</li>
          <li>Your plan starts on the start date you choose and ends on the date on your receipt. Sessions not used by then lapse.</li>
          <li>Day Club: you train from your registered start time until that time’s end time (90 minutes; 1 hour for the start times before 10 AM), once a day, Monday to Saturday.</li>
          <li>Coaching programs include the sessions and extension described for that plan when you book.</li>
          <li>Changing your start time needs the front desk’s approval when a seat is free; the new time’s price applies.</li>
          <li>A membership is for the person named on it and can’t be shared or transferred.</li>
        </ul>
      </Part>
      <Part title="Prices and payment">
        <ul>
          <li>Prices are in Indian rupees and are the full amount you pay.</li>
          <li>Online payments are processed securely by Razorpay (UPI, cards, net banking, wallets). We never see your card or UPI details.</li>
          <li>Your receipt is shown on screen straight after payment and sent on WhatsApp, and by email if you give one.</li>
          <li>Prices for new plans and renewals can change. A plan you have paid for keeps its price until it ends.</li>
        </ul>
      </Part>
      <Part title="Health and safety">
        <ul>
          <li>Tell your coach about anything that could affect your training before you start, and check with your doctor if you are unsure.</li>
          <li>Follow the trainer’s instructions and use equipment only as shown.</li>
          <li>We are not responsible for injury caused by ignoring instructions or by something you did not tell us about.</li>
          <li>Keep your belongings with you; we are not responsible for items lost or left behind.</li>
        </ul>
      </Part>
      <Part title="Entry and conduct">
        <ul>
          <li>Entry is by biometric at your booked time. Please arrive on time; a late start does not extend the session.</li>
          <li>The studio is closed on Sundays and listed holidays. We tell members in advance about any change to timings.</li>
          <li>We may end a membership, without refund, for behaviour that puts members or staff at risk.</li>
        </ul>
      </Part>
      <Part title="Law">
        <p>These terms are governed by the laws of India, and disputes are subject to the courts at Kakinada, Andhra Pradesh.</p>
      </Part>
      <ContactPart />
    </Page>
  )
}

export function Refunds() {
  return (
    <Page title="Refunds and cancellations">
      <Part title="Memberships">
        <p>
          Memberships and coaching programs are non-refundable once paid, and can’t be cancelled for a refund. You can ask to change your
          start time: the front desk approves it when a seat is free, and the new time’s price applies.
        </p>
      </Part>
      <Part title="Payment problems">
        <ul>
          <li>If money left your account but no booking was made, or you were charged twice, we refund the extra amount in full.</li>
          <li>Tell us within 7 days with your payment reference. Once we confirm it, the refund goes back to the same UPI, card or account within 5 to 7 working days.</li>
          <li>Most failed payments are reversed by your bank automatically within that time.</li>
        </ul>
      </Part>
      <Part title="If we can’t run your session">
        <p>If the studio cancels your booked time, we offer you another time or add the missed days to the end of your plan.</p>
      </Part>
      <ContactPart />
    </Page>
  )
}

export function Delivery() {
  return (
    <Page title="Delivery">
      <p>
        We sell fitness memberships and coaching, which are services. Nothing is shipped or delivered to an address.
      </p>
      <ul>
        <li>Your membership is active from the start date on your receipt, at the studio in Kakinada.</li>
        <li>Your receipt is shown on screen straight after payment and sent on WhatsApp, and by email if you give one.</li>
        <li>Online coaching starts on the date we agree with you.</li>
      </ul>
      <ContactPart />
    </Page>
  )
}
