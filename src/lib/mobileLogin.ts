// Clients sign in with their mobile number. Supabase logins need an email, so a client's login is kept as
// <10 digits>@mobile.shaanfitness.com (made by the database when they pay online or the front desk sends a password
// link). The team, and clients who joined with their own email, sign in with their email as before.

export const MOBILE_DOMAIN = 'mobile.shaanfitness.com'

/** A 10-digit Indian mobile number typed any common way (+91, 0, spaces), or null. */
export function mobileDigits(input: string): string | null {
  const d = input.replace(/[\s()-]/g, '').replace(/^\+?91(?=\d{10}$)/, '').replace(/^0(?=\d{10}$)/, '')
  return /^[6-9]\d{9}$/.test(d) ? d : null
}

/** What to sign in with: the mobile login for a number, else the email as typed. */
export function loginEmail(input: string): string {
  const d = mobileDigits(input.trim())
  return d ? `${d}@${MOBILE_DOMAIN}` : input.trim()
}

export const isMobileLogin = (email: string | null | undefined) => !!email && email.toLowerCase().endsWith(`@${MOBILE_DOMAIN}`)

/** The email to show for a login: none for a mobile login. */
export const shownEmail = (email: string | null | undefined) => (email && !isMobileLogin(email) ? email : null)
