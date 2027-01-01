import { useState } from 'react'
import { Link } from 'react-router-dom'
import type { Growth } from '../db/growth'
import { money, telLink, waLink } from '../lib/format'

// What every look shares: the people to call, one at a time, and how it words counts and money.
export const still = () => window.matchMedia('(prefers-reduced-motion: reduce)').matches
export const many = (n: number, one: string, more = `${one}s`) => `${n} ${n === 1 ? one : more}`
export const inr = (v: number) => money(Math.round(v))
const full = (cc: string | null, phone: string) => `${(cc ?? '+91').replace(/\D/g, '')}${phone.replace(/\D/g, '')}`

export const moneyLine = (g: Growth) => g.collected < g.breakeven ? `${inr(g.breakeven - g.collected)} more covers the bills.`
  : g.collected < g.target ? `Bills are covered. ${inr(g.target - g.collected)} to the target.` : 'Target reached.'

/** Today's moves by money (renewals, balances, follow-ups), one person at a time. */
export function NextPerson({ g, titleClass, enter }: { g: Growth; titleClass: string; enter: string }) {
  const [at, setAt] = useState(0)
  const m = g.moves.length ? g.moves[at % g.moves.length] : null
  if (!m) return <><h2 className={titleClass}>No payment needs you today.</h2><p className="m-0 mt-2">Your follow-ups are below.</p></>
  return (
    <div key={`${m.member_id}-${at}`} className={`${enter} flex h-full flex-col`}>
      <h2 className={titleClass}><Link to={`/clients/${m.member_id}`} className="text-inherit no-underline hover:underline">{m.name}</Link></h2>
      <p className="m-0 mt-2 mb-5 text-[16px]">{m.text}. {inr(m.amount)}.</p>
      <div className="mt-auto flex flex-wrap gap-2.5">
        {m.phone && <a className="btn-gold min-h-[52px] flex-[1_1_130px]" href={telLink(`+${full(m.country_code, m.phone)}`)}>Call</a>}
        {m.phone && <a className="btn min-h-[52px] flex-[1_1_130px]" href={waLink(full(m.country_code, m.phone))} target="_blank" rel="noreferrer">WhatsApp</a>}
        {g.moves.length > 1 && <button type="button" className="btn min-h-[52px]" onClick={() => setAt((v) => v + 1)} data-next-person>Next ({(at % g.moves.length) + 1} of {g.moves.length})</button>}
      </div>
    </div>
  )
}
