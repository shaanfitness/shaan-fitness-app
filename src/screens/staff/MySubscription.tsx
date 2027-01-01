import { PageHeader, Section, Loading } from '../../components/ui'
import { Notice } from '../../components/controls'
import { RenewHow } from '../../components/GymPlan'
import { STATUS_LABEL, useSubscription, type MySubscription as Sub } from '../../db/platform'
import { MODULES } from '../../lib/modules'
import { fmtDate } from '../../lib/format'

// Fitness Center › My Subscription (part 95): this gym's plan with the software's provider, what it includes, the end
// date and how to renew. YDL shows only a banner ("Your YDL subscription is expiring on …") and asks for a payment
// screenshot by email; here the owner sees everything in one place.

const day = (iso?: string | null) => (iso ? fmtDate(iso, 'd MMM yyyy') : '—')

function statusTone(s: Sub): string {
  if (s.locked) return 'chip-red'
  if (s.status === 'grace' || (s.days_left != null && s.days_left <= 15 && s.status !== 'lifetime')) return 'chip-amber'
  return 'chip-green'
}

function Usage({ label, used, limit }: { label: string; used?: number; limit?: number }) {
  const over = limit != null && used != null && used > limit
  return (
    <div className="flex items-baseline justify-between gap-3 border-b border-line py-2.5 last:border-0">
      <span className="text-[14px]">{label}</span>
      <span className={`text-[14px] font-semibold ${over ? 'text-red' : ''}`}>{used ?? 0}{limit != null ? ` of ${limit}` : ''}</span>
    </div>
  )
}

export default function MySubscription() {
  const { sub, ready, error } = useSubscription()
  if (!ready) return <><PageHeader title="My Subscription" /><Loading /></>
  if (error || !sub) {
    return (
      <>
        <PageHeader title="My Subscription" />
        <div className="px-5 pt-5 lg:px-8"><Notice>Your subscription details show here once the latest Database update SQL has run.</Notice></div>
      </>
    )
  }
  const unmanaged = sub.status === 'unmanaged' || sub.status === 'lifetime'
  const on = (k: string) => sub.all || !!sub.modules?.includes(k)
  return (
    <>
      <PageHeader title="My Subscription" sub={sub.provider?.name ? `This app is provided by ${sub.provider.name}.` : undefined} />
      <Section>
        <div className="card flex flex-col gap-3 p-5" data-my-subscription>
          <div className="flex flex-wrap items-center gap-2">
            <span className={`chip ${statusTone(sub)}`}>{STATUS_LABEL[sub.status]}</span>
            {sub.plan && <span className="text-[15px] font-bold">{sub.plan}</span>}
          </div>
          {unmanaged ? (
            <p className="m-0 text-[15px]">Every part of the app is on, with no end date.</p>
          ) : (
            <dl className="m-0 grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-[14px]">
              <dt className="text-muted">Ends on</dt><dd className="m-0 font-semibold">{day(sub.ends_on)}{sub.days_left != null && sub.days_left >= 0 ? ` (${sub.days_left} day${sub.days_left === 1 ? '' : 's'} left)` : ''}</dd>
              <dt className="text-muted">Grace days</dt><dd className="m-0">{sub.grace_days ?? 0} days after the end date, then the app locks{sub.grace_until ? ` (${day(sub.grace_until)})` : ''}</dd>
            </dl>
          )}
        </div>
      </Section>
      {!unmanaged && (
        <Section title="How to renew" id="renew">
          <div className="card p-5"><RenewHow sub={sub} /></div>
        </Section>
      )}
      <Section title="What your plan includes" id="modules">
        <div className="card p-5">
          <p className="m-0 mb-3 text-[13px] text-muted">Clients, enquiries, follow-ups, memberships, billing, the registers, staff accounts and the gym’s settings are always included.</p>
          <ul className="m-0 grid list-none gap-2 p-0 sm:grid-cols-2">
            {MODULES.map((m) => (
              <li key={m.key} className="flex items-start gap-2.5 text-[14px]" data-module={m.key} data-on={on(m.key)}>
                <span className={`chip ${on(m.key) ? 'chip-green' : 'chip-muted'} flex-none`}>{on(m.key) ? 'On' : 'Off'}</span>
                <span><b className="font-semibold">{m.label}</b><br /><span className="text-[13px] text-muted">{m.about}</span></span>
              </li>
            ))}
          </ul>
        </div>
      </Section>
      {sub.usage && (
        <Section title="What you use" id="usage">
          <div className="card px-5 py-2">
            <Usage label="Team accounts" used={sub.usage.staff} limit={sub.limits?.staff} />
            <Usage label="Members" used={sub.usage.members} limit={sub.limits?.members} />
          </div>
        </Section>
      )}
    </>
  )
}
