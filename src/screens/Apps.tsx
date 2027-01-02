import { Link } from 'react-router-dom'
import { PageHeader } from '../components/ui'
import { LOOKS, type LookId } from '../looks/look'

// The owner's way into every app, to see what each person sees. Each app keeps its own style for whoever uses it.
const APPS: { to: string; name: string; who: string; does: string; look: LookId }[] = [
  { to: '/care/doctor', name: 'Doctor', who: 'Your doctor', does: 'Decides who can train, one person at a time, from a short story of each.', look: 'clinic' },
  { to: '/care/physio', name: 'Physio', who: 'Your physiotherapist', does: 'Sees everyone’s pain on one body, sets limits the coach’s makers obey, and gives home exercises.', look: 'ocean' },
  { to: '/care/dietitian', name: 'Dietitian', who: 'Your dietitian or nutritionist', does: 'A plate for every client, empty ones first. Makes the diet and a note for whoever cooks.', look: 'forest' },
  { to: '/coach/clients', name: 'Coach', who: 'Your coaches', does: 'Briefs, programs, workouts and diets for their own clients, with limits already applied.', look: 'volt' },
  { to: '/partners/influencers', name: 'Partner', who: 'Influencers, clinics and companies', does: 'Their link, code, captions and who joined. Each partner signs in to their own; you see them all here.', look: 'bloom' },
  { to: '/dashboard', name: 'Dashboard and CRM', who: 'You and the front desk', does: 'The day, the money, who to call, and every record.', look: 'glass' },
]
export default function Apps() {
  return (
    <div data-apps-page>
      <PageHeader title="Every app" sub="Who uses it, and what it does for them. Open one to see it as they do." />
      <ul className="m-0 grid list-none gap-4 px-5 pt-5 pb-8 sm:grid-cols-2 lg:grid-cols-3 lg:px-8">
        {APPS.map((a) => (
          <li key={a.to}><Link to={a.to} className="card flex h-full flex-col overflow-hidden text-ink no-underline hover:border-gold" data-open-app={a.name}>
            <span aria-hidden className="block h-24 w-full" style={{ background: LOOKS.find((l) => l.id === a.look)?.swatch }} />
            <span className="flex flex-1 flex-col gap-1 p-5"><b className="text-[20px] leading-tight">{a.name}</b><span className="text-[14px] font-semibold text-gold">{a.who}</span><span className="text-[14px] text-ink-soft">{a.does}</span></span>
          </Link></li>
        ))}
      </ul>
      <p className="m-0 px-5 pb-8 text-[14px] text-muted lg:px-8">To give someone the Doctor, Physio or Dietitian app: Trainers, then add them and choose that category. Then, on a client’s page under Care team, tick who looks after them.</p>
    </div>
  )
}
