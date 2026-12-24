import { olderDb } from '../lib/supabase'
import { getSupabase, publicRpc } from '../lib/rest'
import { packImage } from '../lib/image'

// Client access: codes (OTP) for bookings and passwords, the client's details, the door QR and the session timer,
// the desk's password setting and the gym's WhatsApp link. Website pages use the light public calls; the app and
// dashboard use the signed-in client.

async function rpc<T>(fn: string, args: Record<string, unknown> = {}) {
  const res = await (await getSupabase()).rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}

// Codes ---------------------------------------------------------------------------------------------------------------
export interface OtpSent { sent: boolean; token?: string; channel?: string; to?: string; reason?: string }
export const bookingOtpState = () => publicRpc<{ mobile: boolean; email: boolean }>('booking_otp_state', { p_slug: null })
export const otpSend = (channel: 'whatsapp' | 'email', to: string) => publicRpc<OtpSent>('otp_send', { p: { channel, to } })
export const otpVerify = (token: string, code: string) => publicRpc<{ verified: boolean; token: string }>('otp_verify', { p: { token, code } })

// Forgot password -----------------------------------------------------------------------------------------------------
/** A mobile number whose login is an email (the team, clients who joined by email): the email, once the password matches. */
export const loginForMobile = (login: string, password: string) => publicRpc<string | null>('login_for_mobile', { p_login: login, p_password: password })
export const passwordResetStart = (login: string) =>
  publicRpc<{ sent: boolean; token?: string; to?: string[]; email_link?: boolean }>('password_reset_start', { p: { login } })
export const passwordResetFinish = (token: string, code: string, password: string) =>
  publicRpc<{ email: string }>('password_reset_finish', { p: { token, code, password } })

// Joining on the website, and confirming an old login, with a code from the gym's mailbox (part 66) ---------------------
/** sent: false when no mailbox is connected (the website then uses Supabase's email, as before). */
export const siteSignupStart = (email: string, studio?: string | null) =>
  publicRpc<{ sent: boolean; token?: string; to?: string }>('site_signup_start', { p: { email, studio: studio ?? null } })
export interface SignupDetails {
  email: string; first_name: string; last_name?: string; phone: string; password: string; gender?: string; interest?: string
  plan?: string | null; privacy_version?: string
}
export const siteSignupFinish = (token: string, code: string, d: SignupDetails) =>
  publicRpc<{ email: string }>('site_signup_finish', { p: { ...d, token, code } })
export const emailConfirmStart = (email: string, studio?: string | null) =>
  publicRpc<{ sent: boolean; token?: string; to?: string }>('email_confirm_start', { p: { email, studio: studio ?? null } })
export const emailConfirmFinish = (token: string, code: string) => publicRpc<{ email: string }>('email_confirm_finish', { p: { token, code } })

// The front desk sets a client's password ------------------------------------------------------------------------------
export const clientSetPassword = (memberId: string, password: string) => rpc<{ mobile: string }>('client_set_password', { p_member: memberId, p_password: password })

// The gym's WhatsApp, linked by QR --------------------------------------------------------------------------------------
export interface WaLink { state: 'not_set' | 'connected' | 'qr' | 'waiting' | 'error' | 'elsewhere' | 'official'; provider?: string; qr_png?: string; note?: string; url?: string }
export const whatsappLinkStatus = (studioId: string) => rpc<WaLink>('whatsapp_link_status', { p_studio: studioId })
export interface WaFault { since: string; last_at: string; error: string | null; down: boolean }
/** Whether the gym's WhatsApp has been failing to send (null when it's fine, or the database is older than this). */
export const whatsappFault = (studioId: string) => rpc<WaFault | null>('whatsapp_fault', { p_studio: studioId })
  .catch((e: Error) => { if (olderDb(e.message)) return null; throw e })
/** The service's reason, in plain words. */
export function plainWaError(e: string | null | undefined) {
  const m = e ?? ''
  if (/\b466\b|quota/i.test(m)) return 'Green API’s free Developer plan only messages 3 numbers a month, and they’re used up. Change this instance to the Business plan at console.green-api.com; messages go out again at once.'
  if (/\b40[13]\b|unauthori|not ?authori/i.test(m)) return 'The WhatsApp service refused the token, or the phone was unlinked. Check the token above, or scan the QR again.'
  if (/timed? ?out|no answer|\b50\d\b/i.test(m)) return 'The WhatsApp service didn’t answer. It’s usually back within minutes.'
  return m || 'The WhatsApp service didn’t say why.'
}

// The client's details ---------------------------------------------------------------------------------------------------
export interface MyDetails {
  member_id: string; studio_id: string; first_name: string | null; last_name: string | null; phone: string | null; email: string | null
  photo_url: string | null; date_of_birth: string | null; gender: string | null; street1: string | null; street2: string | null
  city: string | null; state: string | null; pincode: string | null; emergency_first_name: string | null; emergency_last_name: string | null
  emergency_phone: string | null; emergency_relationship: string | null; phone_verified: boolean; has_plan: boolean; missing: string[]
  country?: string | null; country_code?: string | null; app_country?: string | null; app_only?: boolean
}
export const myDetails = () => rpc<MyDetails | null>('my_details')
export const saveMyDetails = (p: Record<string, unknown>) => rpc<{ missing: string[] }>('save_my_details', { p })
/** The client's own photo, into their private folder. Returns the path to save with the details. */
export async function uploadSelfie(studioId: string, memberId: string, file: Blob) {
  // The door photo is always a .jpg (the server and the storage rules accept only that name).
  const img = await packImage(file, 'avatar', { jpeg: true })
  const path = `${studioId}/${memberId}/selfie-${Date.now()}.jpg`
  const up = await (await getSupabase()).storage.from('member-files').upload(path, img.blob, { contentType: img.type || 'image/jpeg', upsert: false })
  if (up.error) throw new Error(up.error.message)
  return path
}

// The door QR --------------------------------------------------------------------------------------------------------------
export interface DoorResult {
  ok: boolean; reason?: 'signin' | 'code' | 'location' | 'far' | 'unknown' | 'details' | 'membership' | 'time'; message?: string
  /** Parts 54–55: in: checked in at the entrance; out: checked out by the exit QR (with their minutes, when there was a
   *  check-in today); back: in again by the entrance soon after leaving. */
  action?: 'in' | 'out' | 'back'; checked_out_at?: string; minutes?: number
  name?: string; kind?: 'member' | 'staff'; checked_in_at?: string; op?: string | null; door?: boolean; missing?: string[]
  /** reason 'time': their start time today (or their usual one), when the door opens for them, and the request the desk sees. */
  start?: string; from?: string; to?: string; today?: boolean; request?: string; can_change?: boolean
}
/** exit: this is the exit QR (part 55), which checks out and always opens the door. */
export const doorInfo = (code: string) => publicRpc<{ studio: string; near: boolean; exit?: boolean } | null>('door_info', { p_code: code })
export const doorCheckIn = (p: { code: string; lat?: number; lng?: number; accuracy?: number }) => rpc<DoorResult>('door_check_in', { p })
/** Waiting at the door outside their time: whether the front desk let them in. */
export const doorRequestStatus = (id: string) => rpc<{ status: 'waiting' | 'let_in' | 'declined'; op: string | null } | null>('door_request_status', { p_request: id })
export interface DoorWaiting { id: string; member_id: string; name: string; phone: string | null; detail: string | null; at: string }
export const doorWaiting = (studioId: string) => rpc<DoorWaiting[]>('door_waiting', { p_studio: studioId })
export const doorAnswer = (id: string, letIn: boolean) => rpc<{ status: string; op: string | null; door: boolean }>('door_answer', { p_request: id, p_let_in: letIn })
export const doorStatus = (op: string) => rpc<{ status: string; result: string | null; return_code: number | null } | null>('door_status', { p_op: op })
export interface DoorAdmin {
  code: string | null; exit_code?: string | null; open_seconds: number; command: string | null; near_meters: number | null; lat: number | null; lng: number | null
  device_id: string | null; session_reminder: boolean; reminder_minutes: number; session_minutes: number
  window: boolean; early_minutes: number; late_minutes: number; start_reminder: boolean; start_minutes: number; miss_you: boolean
  devices: { id: string; name: string; serial: string; last_seen_at: string | null }[]
  recent: { at: string; status: string; result: string | null; return_code: number | null; name: string | null; kind: string | null }[]
}
export const doorAdmin = (studioId: string) => rpc<DoorAdmin>('door_admin', { p_studio: studioId })
export const saveDoor = (studioId: string, p: Record<string, unknown>) => rpc<DoorAdmin>('save_door', { p_studio: studioId, p })
export const doorTest = (studioId: string) => rpc<string>('door_test', { p_studio: studioId })
export const doorUrl = (code: string) => `${typeof window !== 'undefined' ? window.location.origin : 'https://www.shaanfitness.com'}/door/${code}`

// The session timer ----------------------------------------------------------------------------------------------------------
export const mySession = () => rpc<{ checked_in_at: string; ends_at: string; remind_minutes: number } | null>('my_session')

// Start times: the client's own, and the ones with the same price they can move to ------------------------------------------
export interface TimeOption { id: string; label: string; start: string; end: string; current: boolean; left: number | null }
export interface MyTimes { subscription_id: string; ends: string; start: string; end: string; name: string; trained_today: boolean; options: TimeOption[] }
export const myTimes = () => rpc<MyTimes | null>('my_times')
export const changeMyTime = (slotId: string) => rpc<MyTimes>('change_my_time', { p_slot: slotId })
