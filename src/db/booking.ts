import type { PartnerKind, PartnerProfile } from '../lib/partners'
import { publicRpc, getSupabase } from '../lib/rest'

// Booking and paying online (supabase/migrations/…_online_booking.sql). The website reads what is sold and the live
// seats without an account; "Pay" holds a seat and makes a Razorpay order; the checkout's signature (or Razorpay's
// webhook, or the 5-minute check) makes the member. The dashboard edits what is sold and lists the bookings.

export type ProgramCode = 'advanced' | 'elite' | 'vip' | 'club5am' | 'dayclub' | 'evening' | (string & {})

/** On sale; shown as "Not available now"; or left off the website. */
export type TermSale = 'on' | 'shown' | 'off'
export interface BookingTerm {
  code: string; label: string; days: number; sessions: number | null; extension_days: number
  price: number | null; general_price: number | null; steam: string | null
  sale?: TermSale
  /** Priced by the system from the start time's prices (a day pass, a week, flexible lengths). */
  auto?: boolean
  /** A length the client chose: d<days> or m<months>. */
  flexible?: boolean
}
/** A coached group's calendar (part 89): the first group's first day (a Monday) and the weeks between groups. */
export interface GroupCalendar { first: string; gap_weeks?: number | null }
/** Flexible lengths on the website: from min_days up to max_days (the longest length on sale). */
export interface FlexRange { min_days: number; max_days: number }
export interface BookingProgram {
  /** Part 89: groups of 12 weeks from a first Monday, a week between (Advanced Training). */
  group?: GroupCalendar | null
  code: ProgramCode; name: string; family: 'coaching' | 'general'; kind: 'gym' | 'pt'; active?: boolean
  format: string | null; summary: string | null; includes: string[]; sale_from: string | null; start_from: string | null
  terms: BookingTerm[]
  window?: { min: string; max: string; open: boolean; opens: string | null }
  /** Settings: flexible lengths on or off. The website: the range, or null. */
  flexible?: boolean | FlexRange | null
  /** A day pass and a week as a share of 1 month (0.22 and 0.45 to start with). */
  pricing?: { day: number; week: number }
}
export interface BookingSlot {
  id: string; program: ProgramCode; label: string; start: string; end: string; note: string | null; capacity: number
  prices: Record<string, number> | null
  /** The actual price, struck through when it is more than the price paid. */
  list_prices?: Record<string, number> | null
  /** By request: shown with its price, booked through the front desk. */
  restricted?: boolean
}
export interface Founding { active: boolean; program?: string; limit?: number; left?: number; from?: string; to?: string }
/** Pay part now to hold the seat, the rest by a date (part 68): for one program's plan length and some start dates. */
export interface DepositRule { program: string; term: string; amount: number; due: string; from: string | null; to: string | null; active?: boolean }
export interface BookingCatalog {
  enabled: boolean; pay: boolean; mode: 'test' | 'live' | null; today: string; hold_minutes: number
  founding: Founding; programs: BookingProgram[]; slots: BookingSlot[]
  /** Deposits still on offer (an older database sends none). */
  deposits?: DepositRule[]
  /** Paid online bookings in the last 7 days (shown as social proof from 3). */
  booked_week: number
}
export interface SlotAvailability {
  id: string; label: string; start: string; end: string; note: string | null; capacity: number; left: number
  price: number; general_price: number | null; restricted?: boolean
  /** Starting today, and this time has already begun today. */
  passed?: boolean
}
export interface Availability { start: string; end: string; window: NonNullable<BookingProgram['window']>; founding: Founding; slots: SlotAvailability[] }

export interface PayPayload {
  mode: 'pay'; token: string; key: string; order_id: string; amount: number; currency: string; name: string; description: string
  prefill: { name: string; email: string; contact: string }; hold_until: string
}
export type StartResult = PayPayload | { mode: 'request'; token: string | null }

export interface BookingReceipt {
  status: 'requested' | 'held' | 'paid' | 'expired' | 'replaced' | 'failed'; token: string; name: string; phone: string; email: string | null
  program: string; program_name: string; term: string; term_label: string; slot_text: string
  plan: { family?: string; format?: string; days?: number; sessions?: number | null; extension_days?: number; steam?: string | null; note?: string | null; label?: string; start?: string; end?: string; request?: 'restricted' | 'presale' }
  start_date: string; end_date: string; amount: number; general_price: number | null; founding: boolean
  /** With a deposit: the plan's price (amount is the deposit), the date the rest is due by, and what is still to pay. */
  full_price?: number | null; balance_due?: string | null; balance_left?: number | null
  hold_until: string | null; paid_at: string | null; receipt_no: string | null; invoice_no: string | null; member_code: string | null
  payment_ref: string | null; method: string | null; created_at: string
  studio: { name: string; branch: string | null; address: string; phone: string | null; email: string | null; gstin: string | null }
  /** Who signs the receipt: the team member whose link the client came through, else "Website Enrolled". */
  signed_by?: string
  /** The client's app login: none yet, made and waiting for a password, or ready; by mobile number or their own email. */
  login?: { state: 'none' | 'new' | 'ready'; by: 'mobile' | 'email'; can_set: boolean } | null
  /** The receipt's WhatsApp and email messages (queued, sent, failed…), and whether those channels are connected. */
  sent?: { whatsapp: string | null; email: string | null }
  channels?: { whatsapp: boolean; email: boolean }
}

/** The deposit for a booking, as the database works it out: the rule's date, the day before the start at the latest,
 *  at least a day away, and less than the price. */
export function depositFor(cat: BookingCatalog, program: string, term: string, start: string, price: number | null) {
  if (!start || !price) return null
  const dayBefore = new Date(Date.parse(start + 'T00:00:00Z') - 86400000).toISOString().slice(0, 10)
  for (const d of cat.deposits ?? []) {
    if (d.program !== program || d.term !== term || d.active === false) continue
    if ((d.from && start < d.from) || (d.to && start > d.to)) continue
    const due = d.due < dayBefore ? d.due : dayBefore
    if (due <= cat.today || d.amount < 1 || d.amount >= price) continue
    return { amount: d.amount, balance: price - d.amount, due }
  }
  return null
}

export const bookingCatalog = () => publicRpc<BookingCatalog | null>('booking_catalog', { p_slug: null })
export const bookingAvailability = (p: { program: string; term: string; start?: string | null }) =>
  publicRpc<Availability>('booking_availability', { p: { ...p, start: p.start ?? null } })
export const bookingStart = (p: Record<string, unknown>) => publicRpc<StartResult>('booking_start', { p })
/** A by-request time, or a time chosen before booking opens: no payment, the front desk calls. */
export const bookingRequest = (p: Record<string, unknown>) => publicRpc<{ mode: 'request'; token: string | null }>('booking_request', { p })
/** The payment window was closed without paying: give the seat back at once. */
export const bookingRelease = (token: string) => publicRpc<{ released: boolean }>('booking_release', { p: { token } })
// A failed payment (part 53): the database keeps the bank's reason, holds the seat a little longer and tells the desk.
export const bookingFailed = (token: string, e: PayFailure) =>
  publicRpc<{ ok: boolean; hold_until?: string }>('booking_failed', { p: { token, description: e.description ?? null, reason: e.reason ?? null } })
/** After a failed payment: pay at the studio instead. The seat is kept for a day and the desk calls. */
export const bookingPayLater = (token: string) => publicRpc<{ status: 'pay_later' | 'paid'; token: string; hold_until?: string }>('booking_pay_later', { p: { token } })
/** Why a payment failed, in a few kinds the page can explain. */
export function failKind(e: PayFailure): 'bank' | 'limit' | 'pin' | 'other' {
  const t = `${e.reason ?? ''} ${e.description ?? ''}`.toLowerCase()
  if (/balance|insufficient|limit|exceed/.test(t)) return 'limit'
  if (/pin|otp|authenticat|incorrect|wrong/.test(t)) return 'pin'
  if (/secur|risk|declin|fraud|bank/.test(t)) return 'bank'
  return 'other'
}
export const bookingConfirm = (p: { token: string; order_id: string; payment_id: string; signature: string }) =>
  publicRpc<{ status: 'paid'; token: string }>('booking_confirm', { p })
export const bookingReceipt = (token: string) => publicRpc<BookingReceipt | null>('booking_receipt', { p_token: token })
export const bookingCheck = (token: string) => publicRpc<BookingReceipt | null>('booking_check', { p_token: token })
/** From the receipt: the client chooses their app password (once, within 30 days of paying). Returns the login. */
export const bookingSetPassword = (token: string, password: string) =>
  publicRpc<{ email: string; payment_id?: string | null }>('booking_set_password', { p: { token, password } })
/** The front desk's set-password link: who it is for, and choosing the password. */
export const loginLinkCheck = (token: string) => publicRpc<{ name: string; mobile: string } | null>('login_link_check', { p_token: token })
export const loginLinkSetPassword = (token: string, password: string) =>
  publicRpc<{ email: string }>('login_link_set_password', { p: { token, password } })

/** The price of a slot for a plan length: the start time's own price, or the program's. */
export const slotPrice = (slot: Pick<BookingSlot, 'prices'>, term: BookingTerm) => slot.prices?.[term.code] ?? term.price ?? null

// Plan lengths ------------------------------------------------------------------------------------------------------------
export const onSale = (t: BookingTerm) => (t.sale ?? 'on') === 'on'
export const flexRange = (p: BookingProgram): FlexRange | null => (p.flexible && typeof p.flexible === 'object' ? p.flexible : null)
/** A flexible length by its code, as the server makes it (app.booking_term): d17 is 17 days, m2 is 2 months (56 days). */
export function flexTerm(p: BookingProgram, code: string | null | undefined): BookingTerm | null {
  const f = flexRange(p)
  const m = code ? /^([dm])(\d{1,3})$/.exec(code) : null
  if (!f || !m || !code) return null
  const n = Number(m[2])
  const days = m[1] === 'd' ? n : n * 28
  if (n < 1 || days < f.min_days || days > f.max_days) return null
  return { code, label: m[1] === 'm' ? `${n} month${n === 1 ? '' : 's'}` : `${days} days`, days, sessions: null, extension_days: 0,
    price: null, general_price: null, steam: null, sale: 'on', auto: true, flexible: true }
}
export const termOf = (p: BookingProgram, code: string | null | undefined) => p.terms.find((t) => t.code === code) ?? flexTerm(p, code)
/** The length to start on: the one asked for if it is on sale, else the first standard length on sale (1 month). */
/** The 12-week plan a coaching program leads with (none for the open gym, or when it isn't on sale). */
export const leadTerm = (p: BookingProgram): BookingTerm | undefined =>
  p.family === 'coaching' ? p.terms.find((t) => t.days === 84 && onSale(t) && !t.auto) : undefined

/** The length chosen when none is: the one asked for if it's on sale, else 12 weeks for coaching, else the first on sale. */
export const defaultTerm = (p: BookingProgram, prefer?: string | null): BookingTerm =>
  p.terms.find((t) => t.code === prefer && onSale(t)) ?? flexTerm(p, prefer) ?? leadTerm(p) ?? p.terms.find((t) => onSale(t) && !t.auto) ?? p.terms.find(onSale) ?? p.terms[0]

// Razorpay's checkout script, loaded the first time someone is about to pay.
interface RazorpayResponse { razorpay_payment_id: string; razorpay_order_id: string; razorpay_signature: string }
/** What Razorpay says when a payment fails (the bank declined it, the PIN was wrong, …). */
export interface PayFailure { code?: string; description?: string; reason?: string; source?: string; step?: string }
interface RazorpayFailure { error?: PayFailure }
interface RazorpayInstance { open: () => void; on: (ev: 'payment.failed', cb: (r: RazorpayFailure) => void) => void }
type RazorpayCtor = new (o: Record<string, unknown>) => RazorpayInstance
declare global { interface Window { Razorpay?: RazorpayCtor } }

let loading: Promise<RazorpayCtor> | null = null
export function loadRazorpay(): Promise<RazorpayCtor> {
  if (window.Razorpay) return Promise.resolve(window.Razorpay)
  loading ??= new Promise<RazorpayCtor>((resolve, reject) => {
    const s = document.createElement('script')
    s.src = 'https://checkout.razorpay.com/v1/checkout.js'
    s.async = true
    s.onload = () => (window.Razorpay ? resolve(window.Razorpay) : reject(new Error('Razorpay did not load')))
    s.onerror = () => { loading = null; reject(new Error('Razorpay did not load')) }
    document.head.appendChild(s)
  })
  return loading
}

/** Opens Razorpay's checkout for an order. Resolves with the payment once Razorpay says it went through; resolves
 *  null when the person closes the window; `onFail` hears about failed attempts (they can retry in the window). */
// A pop-up opened with showModal() sits in the browser's top layer, above everything else whatever its z-index, and makes
// the rest of the page unclickable, so Razorpay's checkout (added to the page) would open behind it. While checkout is
// open, open pop-ups are put away (closed, their contents kept), and come back when it closes, unless they were meant to
// close meanwhile (data-wanted="0", set by the booking pop-up).
function putAwayModals(): () => void {
  const away = Array.from(document.querySelectorAll('dialog[open]')) as HTMLDialogElement[]
  for (const d of away) { d.dataset.underPay = '1'; d.close() }
  return () => {
    for (const d of away) {
      delete d.dataset.underPay
      if (d.isConnected && !d.open && d.dataset.wanted !== '0') { try { d.showModal() } catch { d.show() } }
    }
  }
}

export async function payWithRazorpay(p: PayPayload, opts: { color: string; onFail: (msg: string, err: PayFailure) => void }) {
  const Razorpay = await loadRazorpay()
  return new Promise<RazorpayResponse | null>((resolve) => {
    let restore: (() => void) | null = null
    const done = (r: RazorpayResponse | null) => { restore?.(); restore = null; resolve(r) }
    const rzp = new Razorpay({
      key: p.key, amount: p.amount, currency: p.currency, name: p.name, description: p.description, order_id: p.order_id,
      prefill: p.prefill, notes: { booking: p.token }, theme: { color: opts.color }, retry: { enabled: true },
      handler: (r: RazorpayResponse) => done(r),
      modal: { ondismiss: () => done(null), confirm_close: true, escape: false },
    })
    rzp.on('payment.failed', (r) => opts.onFail(r.error?.description || 'The payment did not go through.', r.error ?? {}))
    restore = putAwayModals()
    try { rzp.open() } catch (e) { restore(); restore = null; throw e }
  })
}

// Dashboard -------------------------------------------------------------------------------------------------------------
export interface AdminSlot extends BookingSlot {
  batch_id: string | null; batch_name: string | null; active: boolean; taken: number
  /** The system's prices for lengths this start time has no price of its own for (a day pass, a week). */
  auto_prices?: Record<string, number>
}
/** Whether WhatsApp and email are connected, and which messages the app sends. */
export interface Channels {
  whatsapp: boolean; whatsapp_provider: string; email: boolean; email_from: string | null; scope: 'website' | 'all'; http: boolean; waiting: number
}
export interface SentMessage { channel: 'whatsapp' | 'email'; status: 'queued' | 'sending' | 'sent' | 'failed' | 'skipped'; error: string | null; at: string }
export interface BookingSettings {
  enabled: boolean; key_id: string | null; hold_minutes: number; days_ahead: number; site_url: string
  founding: { program: string; from: string; to: string; limit: number } | null; programs: BookingProgram[]
  deposits?: DepositRule[]
}
export interface BookingAdmin {
  settings: BookingSettings; saved: boolean; http: boolean; pay: boolean
  secrets: Partial<Record<'razorpay_key_secret' | 'razorpay_webhook_secret', string>>
  founding: Founding; slots: AdminSlot[]; batches: { id: string; name: string; start: string; end: string }[]
  channels?: Channels
}
export interface OnlineBooking {
  id: string; created_at: string; status: BookingReceipt['status']; name: string; phone: string; email: string | null
  program: string; program_name: string; term_label: string; slot_text: string; start_date: string; end_date: string
  amount: number; general_price: number | null; founding: boolean; summary: string | null; recommended: string | null
  /** With a deposit (part 68): the plan's price, the date the rest is due by, and what is still to pay. */
  full_price?: number | null; balance_due?: string | null; balance_left?: number | null
  hold_until: string | null; paid_at: string | null; paid_via: string | null; captured_at: string | null
  rzp_order_id: string | null; rzp_payment_id: string | null; rzp_method: string | null
  member_id: string | null; subscription_id: string | null; invoice_no: string | null; receipt_no: string | null
  over_capacity: boolean; lead_at: string | null; last_error: string | null; token: string
  /** Part 53: payments the bank stopped, and "will pay at the studio" (absent with an older database). */
  fail_count?: number; failed_at?: string | null; pay_later_at?: string | null
  member_code: string | null; enquiry_code: string | null
  source: string; source_detail: Record<string, string | boolean> | null
  restricted: boolean | null; messages: SentMessage[]
}
export interface WebsiteEnquiry {
  id: string; created_at: string; name: string; phone: string | null; email: string | null; kind: 'enquiry' | 'member'
  enquiry_code: string | null; member_code: string | null; lead_status: string | null
  note: string | null; follow_status: string | null; wanted: string | null; booking_status: string | null; messages: SentMessage[]
}
export interface Funnel {
  days: number; steps: Partial<Record<'open' | 'consult' | 'times' | 'slot' | 'details' | 'pay' | 'paid' | 'lead', number>>
  paid: { count: number; revenue: number }; requests: number; abandoned: number
  by_program: { name: string; bookings: number; revenue: number }[]
  sources: { source: string; visits: number; bookings: number; revenue: number }[]
}
export const bookingFunnel = (studioId: string, days = 30) => rpc<Funnel>('booking_funnel', { p_studio: studioId, p_days: days })

async function rpc<T>(fn: string, args: Record<string, unknown>) {
  const res = await (await getSupabase()).rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}
export const bookingAdmin = (studioId: string) => rpc<BookingAdmin>('booking_admin', { p_studio: studioId })
export interface ClientLogin {
  state: 'none' | 'new' | 'ready'; by: 'mobile' | 'email'; mobile: string | null; can_link: boolean
  password_set_at: string | null; link_until: string | null
}
export const clientLogin = (memberId: string) => rpc<ClientLogin>('client_login', { p_member: memberId })
/** Sends the password link through the gym's connected WhatsApp (queued like every other message). */
export const sendClientLoginLink = (memberId: string, token: string) =>
  rpc<{ queued: boolean; connected: boolean }>('client_login_link_send', { p_member: memberId, p_token: token, p_site: typeof window !== 'undefined' ? window.location.origin : null })
export const clientLoginLink = (memberId: string) =>
  rpc<{ token: string; mobile: string; name: string; password_set: boolean }>('client_login_link', { p_member: memberId })
export const saveBookingSettings = (studioId: string, p: Partial<BookingSettings>) => rpc<null>('save_booking_settings', { p_studio: studioId, p })
export const saveOnlineSlots = (studioId: string, slots: unknown[]) => rpc<null>('save_online_slots', { p_studio: studioId, p: slots })
export const setStudioSecret = (studioId: string, key: 'razorpay_key_secret' | 'razorpay_webhook_secret' | 'meta_capi_token', value: string) =>
  rpc<null>('set_studio_secret', { p_studio: studioId, p_key: key, p_value: value })
export const onlineBookings = (studioId: string, status?: string | null) => rpc<OnlineBooking[]>('online_booking_list', { p_studio: studioId, p_status: status ?? null, p_limit: 300 })
export const recheckBooking = (id: string) => rpc<string>('booking_recheck', { p_id: id })
export interface RazorpayCheck { ok: boolean; status: number | null; message: string; via?: string | null; mode?: string }
export const razorpayCheck = (studioId: string) => rpc<RazorpayCheck>('razorpay_check', { p_studio: studioId })
export const websiteEnquiries = (studioId: string, days = 30) => rpc<WebsiteEnquiry[]>('online_enquiry_list', { p_studio: studioId, p_days: days })
export const messageChannels = (studioId: string) => rpc<Channels>('message_channels', { p_studio: studioId })

/** A team member's booking-link code (…?ref=<code>): sales through it are signed and credited to them. */
export interface StaffLink { id: string; name: string; role: string; code: string; me: boolean }
/** The signed-in team member's own link, or (owner and front desk) every active team member's. */
export const staffBookingLinks = (studioId: string) => rpc<StaffLink[]>('staff_booking_links', { p_studio: studioId })

/** Referral partners (part 88): influencers, doctors and others with a client account and a link to the coaching pop-up. */
export interface ReferralPartner {
  id: string; member_id: string; name: string; phone: string; code: string; kind: PartnerKind; profile: PartnerProfile; active: boolean
  created_at: string; has_login: boolean; came: number; pending: number; joined: number; paid: number
  /** Part 92: their short referral code (YOUGAFIT) and how they show as a Source of Promotion (@kakinadaautographs). */
  promo_code?: string | null; source_label?: string | null
}
/** Part 92: the owner changes a partner's referral code or their Source of Promotion label. */
export const saveReferralCodes = (id: string, promo: string, label: string) =>
  rpc<{ promo_code: string; source_label: string }>('referral_partner_codes_save', { p_id: id, p_promo: promo, p_label: label })
export interface ReferralCodeMatch { partner_id: string; member_id: string; name: string; client_code: string | null; promo_code: string | null; source_label: string; kind: PartnerKind }
/** Part 92: the desk types a code (a walk-in, a WhatsApp chat): whose it is. Null when nobody has it. */
export const referralCodeFind = (studioId: string, code: string) => rpc<ReferralCodeMatch | null>('referral_code_find', { p_studio: studioId, p_code: code })
export const referralPartners = (studioId: string) => rpc<ReferralPartner[]>('referral_partners_list', { p_studio: studioId })
export const saveReferralPartner = (studioId: string, p: { id?: string | null; name?: string; phone?: string; kind: string; code?: string; active?: boolean; profile?: PartnerProfile | null }) =>
  rpc<{ id: string; code: string; name?: string; added?: number; member_id: string }>('referral_partner_save', {
    p_studio: studioId, p_id: p.id ?? null, p_name: p.name ?? null, p_phone: p.phone ?? null, p_kind: p.kind, p_code: p.code ?? null, p_active: p.active ?? true,
    p_profile: p.profile ?? null,
  })

// Group calendars (part 89): the rules in a module of their own (no database), checked by scripts/check-groups.ts.
export { groupInfo, newGroupStart, groupNextStart, groupRoom, groupStartOk, groupStarts, isoAdd, type GroupInfo } from '../lib/groupCalendar'
