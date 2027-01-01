// The parts of the app a gym's plan switches on (part 95, the Control Room). Shaan Fitness provides this software to
// other gyms the way YDL provides its software to Shaan Fitness: each plan holds a set of modules, and the Control Room
// can switch one on or off for a single gym. The keys match app.platform_modules() in the database.
// Everything not listed here (clients, enquiries, follow-ups, memberships and billing, the core registers, staff
// accounts and their access, the gym's settings) is the core and always on.

export type ModuleKey =
  | 'analysis' | 'offers' | 'classes' | 'accounts_plus' | 'messaging' | 'trainers' | 'attendance' | 'member_app'
  | 'app_premium' | 'website_booking' | 'online_training' | 'partners' | 'wallet' | 'store' | 'multi_branch'

export interface ModuleInfo { key: ModuleKey; label: string; about: string; paths: string[] }

// Paths are prefixes: '/classes' covers '/classes/calendar'. The first match wins, so the narrow ones come first.
export const MODULES: ModuleInfo[] = [
  { key: 'multi_branch', label: 'More than one branch', about: 'Branch Analysis and other branches’ members.', paths: ['/analysis/branches', '/members/other-branches'] },
  { key: 'analysis', label: 'Analysis reports', about: 'Business report, collections, conversion, leaderboards and the other Analysis pages.', paths: ['/analysis'] },
  { key: 'offers', label: 'Coupons and combo offers', about: 'Coupons, combo offers and the coupon register.', paths: ['/coupons', '/combos', '/registers/coupons'] },
  { key: 'classes', label: 'Batches, classes and appointments', about: 'Batches, programs, class bookings, the calendar, waiting lists and appointments.', paths: ['/batches', '/classes', '/programs', '/appointments'] },
  { key: 'accounts_plus', label: 'Payroll and expenses', about: 'Payroll calculator and register, expenses and vendors.', paths: ['/payroll', '/expenses', '/vendors'] },
  { key: 'messaging', label: 'WhatsApp, SMS and email', about: 'Send notifications, WhatsApp, SMS and email.', paths: ['/notifications', '/whatsapp', '/sms', '/email', '/centers/otp', '/centers/email'] },
  { key: 'trainers', label: 'Trainers', about: 'Trainer profiles, transformations and trainer leave.', paths: ['/trainers'] },
  { key: 'attendance', label: 'Attendance and biometric', about: 'Attendance reports and the biometric door device.', paths: ['/attendance', '/centers/biometric'] },
  { key: 'member_app', label: 'Client app and training', about: 'The clients’ app and its settings, workouts, diets, recipes, exercises, community and challenges.',
    paths: ['/app-settings', '/workouts', '/diets', '/recipes', '/exercises', '/community', '/challenges'] },
  { key: 'app_premium', label: 'App Premium', about: 'Paid upgrades inside the client app.', paths: ['/premium'] },
  { key: 'website_booking', label: 'Website and online booking', about: 'The gym’s website, online booking and payments.', paths: ['/settings/website', '/settings/online-booking', '/online-bookings'] },
  { key: 'online_training', label: 'Online training', about: 'Online clients, check-ins and online packages.', paths: ['/online'] },
  { key: 'partners', label: 'Partners', about: 'Influencers, clinics and other referral partners.', paths: ['/partners'] },
  { key: 'wallet', label: 'Wallet and rewards', about: 'Wallet categories, activities and the wallet register.', paths: ['/wallet'] },
  { key: 'store', label: 'Store', about: 'Stores, products and client orders.', paths: ['/store'] },
]

export const MODULE_KEYS = MODULES.map((m) => m.key)
export const moduleLabel = (k: string) => MODULES.find((m) => m.key === k)?.label ?? k

const under = (path: string, prefix: string) => path === prefix || path.startsWith(prefix + '/')

/** The module a page belongs to, or null for the core (always on). */
export function moduleForPath(path: string): ModuleKey | null {
  for (const m of MODULES) if (m.paths.some((p) => under(path, p))) return m.key
  return null
}

/** What my_subscription says about the gym (null modules: every module). */
export interface GymModules { all?: boolean; modules?: string[] | null }

export function moduleOn(sub: GymModules | null | undefined, key: ModuleKey | null): boolean {
  if (!key || !sub || sub.all || !Array.isArray(sub.modules)) return true
  return sub.modules.includes(key)
}
