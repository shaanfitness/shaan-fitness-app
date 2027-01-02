import './strings'
import { Link, Navigate, Outlet, Route, Routes, useLocation, useParams } from 'react-router-dom'
import { Suspense, lazy, useEffect, type ComponentType, type ReactNode } from 'react'
import { AppShell, MenuPage } from './components/AppShell'
import { homeFor, startAuth, useAuth } from './auth'
import type { Role } from './db/types'
import { ALL_PAGES, pageFor } from './nav'
import { useAccess } from './access'
import { PageHeader } from './components/ui'
import { MemberShell } from './components/MemberShell'
import { prettyPhone, telLink, useSite } from './db/site'
import { Notice } from './components/controls'
import { syncPush } from './lib/push'

// The website's pages tell the browser they're dark before their styles load; the app has light themes too.
if (typeof document !== 'undefined') document.querySelectorAll('meta[name="color-scheme"], #sf-dark').forEach((el) => el.remove())

// The analysis reports load on first visit, so the member app and other pages stay light.
// The app needs the signed-in state straight away (the website loads it only for people who signed in before).
void startAuth()

const people = () => import('./screens/staff/analysis/People')
const money = () => import('./screens/staff/analysis/Money')
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Mod = Record<string, ComponentType<any>>
// Every screen loads when it's first opened, so the dashboard and the app start with only what they show.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const page = (load: () => Promise<unknown>, name: string) => lazy(() => load().then((m) => ({ default: (m as Mod)[name] as ComponentType<any> })))
const m_Dashboard1 = () => import('./screens/staff/Dashboard')
const Dashboard = lazy(m_Dashboard1)
const m_Enquiries2 = () => import('./screens/staff/Enquiries')
const Enquiries = lazy(m_Enquiries2)
const m_EnquiryForm3 = () => import('./screens/staff/EnquiryForm')
const EnquiryForm = lazy(m_EnquiryForm3)
const m_FollowUps4 = () => import('./screens/staff/FollowUps')
const FollowUps = lazy(m_FollowUps4)
const m_Lists5 = () => import('./screens/staff/Lists')
const Lists = lazy(m_Lists5)
const m_InProgress6 = () => import('./screens/staff/InProgress')
const InProgress = lazy(m_InProgress6)
const m_ClientList7 = () => import('./screens/staff/ClientList')
const ClientList = lazy(m_ClientList7)
const m_ClientProfile8 = () => import('./screens/staff/ClientProfile')
const ClientProfile = lazy(m_ClientProfile8)
const m_PaymentDetails9 = () => import('./screens/staff/PaymentDetails')
const PaymentDetails = lazy(m_PaymentDetails9)
const m_Plans10 = () => import('./screens/staff/Plans')
const PlanForm = page(m_Plans10, 'PlanForm')
const PlanList = page(m_Plans10, 'PlanList')
const m_Subscriptions11 = () => import('./screens/staff/Subscriptions')
const Subscriptions = lazy(m_Subscriptions11)
const m_QuickBilling12 = () => import('./screens/staff/QuickBilling')
const QuickBilling = lazy(m_QuickBilling12)
const m_Referrals13 = () => import('./screens/staff/Referrals')
const ClientReferrals = page(m_Referrals13, 'ClientReferrals')
const OtherBranchMembers = page(m_Referrals13, 'OtherBranchMembers')
const m_Print14 = () => import('./screens/Print')
const Print = lazy(m_Print14)
const PrintReport = page(m_Print14, 'PrintReport')
const m_RegisterExtras15 = () => import('./screens/staff/RegisterExtras')
const CollectionReport = page(m_RegisterExtras15, 'CollectionReport')
const SessionRegisterRoute = page(m_RegisterExtras15, 'SessionRegisterRoute')
const m_Batches16 = () => import('./screens/staff/Batches')
const BatchForm = page(m_Batches16, 'BatchForm')
const BatchList = page(m_Batches16, 'BatchList')
const m_Classes17 = () => import('./screens/staff/Classes')
const CapacityInfo = page(m_Classes17, 'CapacityInfo')
const ClassBookings = page(m_Classes17, 'ClassBookings')
const ClassCalendar = page(m_Classes17, 'ClassCalendar')
const m_Programs18 = () => import('./screens/staff/Programs')
const ProgramForm = page(m_Programs18, 'ProgramForm')
const ProgramList = page(m_Programs18, 'ProgramList')
const m_Appointments19 = () => import('./screens/staff/Appointments')
const DailyAppointments = page(m_Appointments19, 'DailyAppointments')
const m_ClassFeedback20 = () => import('./screens/staff/ClassFeedback')
const ClassFeedback = lazy(m_ClassFeedback20)
const m_Offers21 = () => import('./screens/staff/Offers')
const ComboForm = page(m_Offers21, 'ComboForm')
const ComboList = page(m_Offers21, 'ComboList')
const CouponForm = page(m_Offers21, 'CouponForm')
const CouponList = page(m_Offers21, 'CouponList')
const m_People22 = () => import('./screens/staff/People')
const PeopleList = page(m_People22, 'PeopleList')
const PersonForm = page(m_People22, 'PersonForm')
const m_TeamExtras23 = () => import('./screens/staff/TeamExtras')
const AccessControl = page(m_TeamExtras23, 'AccessControl')
const LeaveRequests = page(m_TeamExtras23, 'LeaveRequests')
const Targets = page(m_TeamExtras23, 'Targets')
const Transformations = page(m_TeamExtras23, 'Transformations')
const m_Payroll24 = () => import('./screens/staff/Payroll')
const PayrollCalculator = page(m_Payroll24, 'PayrollCalculator')
const PayrollRegister = page(m_Payroll24, 'PayrollRegister')
const m_Expenses25 = () => import('./screens/staff/Expenses')
const ExpenseList = page(m_Expenses25, 'ExpenseList')
const VendorList = page(m_Expenses25, 'VendorList')
const m_AttendanceReports26 = () => import('./screens/staff/AttendanceReports')
const CheckinLeaderboard = page(m_AttendanceReports26, 'CheckinLeaderboard')
const ClientTraffic = page(m_AttendanceReports26, 'ClientTraffic')
const StaffAttendance = page(m_AttendanceReports26, 'StaffAttendance')
const m_Home27 = () => import('./screens/member/Home')
const MemberHome = lazy(m_Home27)
const m_Home28 = () => import('./screens/coach/Home')
const CoachHome = lazy(m_Home28)
const m_More30 = () => import('./screens/More')
const More = lazy(m_More30)
const m_Privacy31 = () => import('./site/Privacy')
const Privacy = lazy(m_Privacy31)
const m_Policies32 = () => import('./site/Policies')
const Delivery = page(m_Policies32, 'Delivery')
const Refunds = page(m_Policies32, 'Refunds')
const Terms = page(m_Policies32, 'Terms')
const m_Auth33 = () => import('./site/Auth')
const ForgotPassword = page(m_Auth33, 'ForgotPassword')
const Join = page(m_Auth33, 'Join')
const Login = page(m_Auth33, 'Login')
const ResetPassword = page(m_Auth33, 'ResetPassword')
const SetPasswordLink = page(m_Auth33, 'SetPasswordLink')
const WorkoutsJoin = page(m_Auth33, 'WorkoutsJoin')
const m_WebsiteSettings34 = () => import('./screens/staff/WebsiteSettings')
const WebsiteSettings = lazy(m_WebsiteSettings34)
const m_Center35 = () => import('./screens/staff/Center')
const BiometricManager = page(m_Center35, 'BiometricManager')
const CenterEdit = page(m_Center35, 'CenterEdit')
const CenterList = page(m_Center35, 'CenterList')
const CenterView = page(m_Center35, 'CenterView')
const CurrencySetting = page(m_Center35, 'CurrencySetting')
const EmailManager = page(m_Center35, 'EmailManager')
const InvoiceSettings = page(m_Center35, 'InvoiceSettings')
const OtpManager = page(m_Center35, 'OtpManager')
const m_CenterSettings36 = () => import('./screens/staff/CenterSettings')
const AppPermissions = page(m_CenterSettings36, 'AppPermissions')
const CenterSettings = page(m_CenterSettings36, 'CenterSettings')
const MeasurementSettings = page(m_CenterSettings36, 'MeasurementSettings')
const m_CenterLists37 = () => import('./screens/staff/CenterLists')
const Equipment = page(m_CenterLists37, 'Equipment')
const FeedbackList = page(m_CenterLists37, 'FeedbackList')
const Holidays = page(m_CenterLists37, 'Holidays')
const Notices = page(m_CenterLists37, 'Notices')
const Rules = page(m_CenterLists37, 'Rules')
const m_AppContent38 = () => import('./screens/staff/AppContent')
const ActionForm = page(m_AppContent38, 'ActionForm')
const ActionList = page(m_AppContent38, 'ActionList')
const BannerForm = page(m_AppContent38, 'BannerForm')
const BannerList = page(m_AppContent38, 'BannerList')
const GalleryForm = page(m_AppContent38, 'GalleryForm')
const GalleryList = page(m_AppContent38, 'GalleryList')
const QrLinks = page(m_AppContent38, 'QrLinks')
const ServicesList = page(m_AppContent38, 'ServicesList')
const SocialLinks = page(m_AppContent38, 'SocialLinks')
const m_AppPages39 = () => import('./screens/member/AppPages')
const AppContact = page(m_AppPages39, 'AppContact')
const AppFeedback = page(m_AppPages39, 'AppFeedback')
const AppNotices = page(m_AppPages39, 'AppNotices')
const AppPlans = page(m_AppPages39, 'AppPlans')
const AppResults = page(m_AppPages39, 'AppResults')
const SiteOrNotFound = lazy(() => import('./site/SiteOrNotFound'))
const RegisterRoute = page(() => Promise.all([import('./screens/staff/registers'), import('./screens/staff/classRegisters')]).then(([r, cr]) => ({
  RegisterRoute: ({ name }: { name: string }) => {
    const def = (r as Record<string, unknown>)[name] ?? (cr as Record<string, unknown>)[name]
    return <r.RegisterPage def={def as Parameters<typeof r.RegisterPage>[0]['def']} />
  },
})), 'RegisterRoute')
const BusinessReport = lazy(() => import('./screens/staff/analysis/BusinessReport'))
const AN = {
  traffic: page(people, 'TrafficAnalysis'), members: page(people, 'MembersAnalysis'), stages: page(people, 'EnquiryStageAnalysis'),
  followUps: page(people, 'FollowUpAnalysis'), conversion: page(people, 'ConversionAnalysis'), enquiries: page(people, 'EnquiryAnalysis'),
  enquiryConversion: page(people, 'EnquiryConversionReport'), leadSources: page(people, 'LeadSourceAnalysis'), weightLoss: page(people, 'WeightLossAnalysis'),
  collection: page(money, 'CollectionAnalysis'), subscriptions: page(money, 'SubscriptionsAnalysis'), expenses: page(money, 'ExpenseAnalysis'),
  profitLoss: page(money, 'ProfitLossAnalysis'), billing: page(money, 'BillingAnalysis'), sales: page(money, 'SalesLeaderboard'),
  daily: page(money, 'DailyCollectionAnalysis'), pt: page(money, 'PtAnalysis'), leaderboard: page(money, 'Leaderboard'),
  forecast: page(money, 'RevenueForecast'), branches: page(money, 'BranchAnalysis'),
}
const workouts = () => import('./screens/staff/training/Workouts')
const diets = () => import('./screens/staff/training/Diets')
const library = () => import('./screens/staff/training/Library')
const coachStudio = () => import('./screens/coach/Clients')
const coachPrograms = () => import('./screens/coach/Programs')
const COACH = { clients: page(coachStudio, 'CoachClients'), client: page(coachStudio, 'CoachClient'), programs: page(coachPrograms, 'CoachPrograms'),
  newProgram: page(coachPrograms, 'NewProgram'), program: page(coachPrograms, 'ProgramEditor') }
const TR = {
  workoutList: page(workouts, 'WorkoutPlanList'), workoutForm: page(workouts, 'WorkoutPlanForm'), workoutDays: page(workouts, 'WorkoutPlanDays'),
  printWorkout: page(workouts, 'PrintWorkout'), dietList: page(diets, 'DietPlanList'), dietForm: page(diets, 'DietPlanForm'), dietMeals: page(diets, 'DietPlanMeals'),
  printDiet: page(diets, 'PrintDiet'), exercises: page(library, 'ExerciseList'), foods: page(library, 'FoodList'), recipes: page(library, 'RecipeList'),
  recipeVerify: page(library, 'RecipeVerify'), memberPlan: lazy(() => import('./screens/member/Plan')),
}
const whatsapp = () => import('./screens/staff/messages/WhatsApp')
const sms = () => import('./screens/staff/messages/Sms')
const email = () => import('./screens/staff/messages/Email')
const MSG = {
  notify: page(email, 'SendNotification'), qr: page(whatsapp, 'QrManager'), waSettings: page(whatsapp, 'WhatsAppSettings'), waHistory: page(whatsapp, 'WhatsAppHistory'),
  smsBalance: page(sms, 'SmsBalance'), smsSettings: page(sms, 'SmsSettings'), smsBulk: page(sms, 'SmsBulk'), smsHistory: page(sms, 'SmsHistory'),
  smsCampaigns: page(sms, 'CampaignHistory'), smsRecharges: page(sms, 'RechargeHistory'), email: page(email, 'EmailListing'),
  memberNotifications: lazy(() => import('./screens/member/Notifications')),
}
const community = () => import('./screens/staff/community/Community')
const challenges = () => import('./screens/staff/community/Challenges')
const memberCommunity = () => import('./screens/member/Community')
const memberSocial = () => import('./screens/member/Social')
const CHAT = { inbox: page(() => import('./screens/Chat'), 'ChatInbox'), thread: page(() => import('./screens/Chat'), 'ChatThreadPage') }
const REELS = lazy(() => import('./screens/member/Reels'))
const CM = {
  community: page(community, 'CommunityPage'), list: page(challenges, 'ChallengeList'), form: page(challenges, 'ChallengeForm'), tasks: page(challenges, 'ChallengeTasks'),
  view: page(challenges, 'ChallengeView'), teams: page(challenges, 'TeamList'), teamForm: page(challenges, 'TeamForm'), teamMembers: page(challenges, 'TeamMembers'),
  feed: page(memberSocial, 'SocialHome'), profile: page(memberSocial, 'SocialProfilePage'), myChallenges: page(memberCommunity, 'MemberChallenges'), myChallenge: page(memberCommunity, 'MemberChallenge'),
}

const walletP = () => import('./screens/staff/more/Wallet')
const storeP = () => import('./screens/staff/more/Store')
const helpP = () => import('./screens/staff/Help')
const schedP = () => import('./screens/staff/ScheduleAppointments')
const memberShop = () => import('./screens/member/Shop')
const memberServices = () => import('./screens/member/Services')
const memberBook = () => import('./screens/member/Times')
const memberAccount = () => import('./screens/member/Account')
const memberHealth = () => import('./screens/member/Health')
const memberTools = () => import('./screens/member/Tools')
const ExerciseLibraryPage = lazy(() => import('./screens/member/Library'))
const TrainNowPage = lazy(() => import('./screens/member/Train'))
const Challenge66Page = lazy(() => import('./screens/member/Challenge66'))
const ProgramPage = lazy(() => import('./screens/member/Program'))
const challenges66 = () => import('./screens/member/Challenges66')
const C66 = { folder: lazy(challenges66), habits: page(challenges66, 'Habits66Page') }
/** The plan's first address (part 60) now lives in Challenges › 66 Days Challenge. */
function Old66Day() { const { day } = useParams(); return <Navigate to={`/app/challenges/66-days/hybrid${day ? `/${day}` : ''}`} replace /> }
const memberRecipeMaker = () => import('./screens/member/RecipeMaker')
const HC = { check: lazy(() => import('./screens/member/HealthCheck')), upgrade: lazy(() => import('./screens/member/Upgrade')), recipes: lazy(memberRecipeMaker) }
const HL = {
  track: page(memberHealth, 'MemberTrack'), diary: page(memberHealth, 'MemberDiary'), parq: page(memberHealth, 'MemberHealthForm'),
  tools: page(memberTools, 'MemberTools'), recipes: page(memberTools, 'MemberRecipes'), recipe: page(memberTools, 'MemberRecipe'),
  freePlans: page(memberTools, 'MemberFreePlans'), analysis: page(memberTools, 'MemberAnalysis'),
}
const alertsP = () => import('./screens/staff/Alerts')
const MoveFromYdl = lazy(() => import('./screens/staff/MoveFromYdl'))
const BookingReceipt = lazy(() => import('./site/book/Receipt'))
const BillLink = lazy(() => import('./screens/BillLink'))
const onlineBooking = () => import('./screens/staff/OnlineBooking')
const OB = { settings: lazy(onlineBooking), list: page(onlineBooking, 'OnlineBookingsList') }
const AppPremiumPage = lazy(() => import('./screens/staff/AppPremium'))
const onlineP = () => import('./screens/staff/OnlineTraining')
const ONL = { clients: page(onlineP, 'default'), checkins: page(onlineP, 'OnlineCheckinsPage'), packages: page(onlineP, 'OnlinePackagesPage') }
const partnersP = () => import('./screens/staff/Partners')
const PTN = { all: page(partnersP, 'default'), influencers: page(partnersP, 'PartnersInfluencers'), clinical: page(partnersP, 'PartnersClinical'),
  others: page(partnersP, 'PartnersOthers'), referrals: page(partnersP, 'PartnersReferrals') }
const MemberOnline = lazy(() => import('./screens/member/Online'))
const importsP = () => import('./screens/staff/Imports')
const DoorPage = lazy(() => import('./screens/Door'))
const MA = {
  book: lazy(memberBook), details: lazy(() => import('./screens/member/Details')), memberships: page(memberAccount, 'MemberMemberships'), attendance: page(memberAccount, 'MemberAttendance'),
  traffic: page(memberAccount, 'MemberTraffic'), refer: page(memberAccount, 'MemberRefer'), care: page(() => import('./screens/member/Care'), 'MemberCare'), articles: page(() => import('./screens/member/Articles'), 'MemberArticles'), coaches: page(memberAccount, 'MemberCoaches'),
  alerts: page(alertsP, 'StaffNotifications'), importBatches: page(importsP, 'ImportBatches'), importPlans: page(importsP, 'ImportPlans'),
}
const MO = {
  cats: page(walletP, 'WalletCategoryList'), catForm: page(walletP, 'WalletCategoryForm'), acts: page(walletP, 'WalletActivityList'), actForm: page(walletP, 'WalletActivityForm'),
  traffic: page(walletP, 'ActivityTraffic'), register: page(walletP, 'WalletRegister'),
  stores: page(storeP, 'StoreList'), storeForm: page(storeP, 'StoreForm'), storeView: page(storeP, 'StoreView'), storeCats: page(storeP, 'StoreCategories'),
  products: page(storeP, 'StoreProducts'), orders: page(storeP, 'ClientOrders'), addOrder: page(storeP, 'AddOrder'),
  videos: page(helpP, 'TutorialVideos'), faq: page(helpP, 'AdminFaq'), schedule: page(schedP, 'ScheduleAppointments'),
  shop: page(memberShop, 'MemberStore'), myOrders: page(memberShop, 'MemberOrders'), wallet: page(memberServices, 'MemberWallet'),
  appointments: page(memberServices, 'MemberAppointments'), memberVideos: page(memberServices, 'MemberVideos'),
}
function Lazy({ c: C }: { c: ComponentType }) {
  return <Suspense fallback={<div className="px-5 py-10 text-center text-[14px] text-muted lg:px-8" role="status">Loading…</div>}><C /></Suspense>
}

const partnerP = () => import('./screens/partner/App')
const PA = { shell: page(partnerP, 'PartnerShell'), home: page(partnerP, 'PartnerHome'), share: page(partnerP, 'PartnerShare'), people: page(partnerP, 'PartnerPeople'), you: page(partnerP, 'PartnerYou') }
const CARE_APP = { home: page(() => import('./screens/care/Home'), 'default'), client: page(() => import('./screens/care/Client'), 'default') }
const AppsPage = page(() => import('./screens/Apps'), 'default')
const STAFF: Role[] = ['owner', 'front_desk', 'coach', 'doctor']
const DESK: Role[] = ['owner', 'front_desk']
const DC: Role[] = ['owner', 'front_desk', 'coach']

function Only({ roles, children, right }: { roles: Role[]; children: ReactNode; right?: [string, string] }) {
  const { user } = useAuth()
  if (!user) return <Navigate to="/login" replace />
  if (!roles.includes(user.role)) return <Navigate to={homeFor(user.role)} replace />
  return <Rights right={right}>{children}</Rights>
}

// Front-desk staff also need the right YDL's access control gives their employee type.
function Rights({ right, children }: { right?: [string, string]; children: ReactNode }) {
  const { pathname } = useLocation()
  const access = useAccess()
  const page = pageFor(pathname)
  if (!access.ready) return null
  const ok = right ? access.can(right[0], right[1]) : !page || access.page(page)
  if (ok) return <>{children}</>
  return (
    <>
      <PageHeader title={page?.label ?? 'No access'} />
      <div className="px-5 pt-5 lg:px-8"><Notice>Your account doesn’t have access to this page. The owner can change it in Staff › Staff Access Control.</Notice></div>
    </>
  )
}

// The pages that are live; every other menu page shows what's being built.
const BUILT: Record<string, { el: ReactNode; roles: Role[] }> = {
  '/dashboard': { el: <Dashboard />, roles: DESK },
  '/enquiries': { el: <Enquiries />, roles: DESK },
  '/enquiries/new': { el: <EnquiryForm />, roles: DESK },
  '/follow-ups': { el: <FollowUps />, roles: ['owner', 'front_desk', 'coach'] },
  '/settings/lists': { el: <Lists />, roles: ['owner'] },
  '/members/new': { el: <EnquiryForm key="member" mode="member" />, roles: DESK },
  '/members/quick': { el: <EnquiryForm key="quick" mode="quick" />, roles: DESK },
  '/members': { el: <ClientList key="members" variant="members" />, roles: ['owner', 'front_desk', 'coach'] },
  '/clients': { el: <ClientList key="database" variant="database" />, roles: DESK },
  '/clients/referrals': { el: <ClientReferrals />, roles: DESK },
  '/members/birthdays': { el: <ClientList key="birthdays" variant="birthdays" />, roles: DESK },
  '/members/other-branches': { el: <OtherBranchMembers />, roles: DESK },
  '/plans/new': { el: <PlanForm key="new" />, roles: DESK },
  '/plans': { el: <PlanList />, roles: DESK },
  '/subscriptions': { el: <Subscriptions />, roles: DESK },
  '/quick-billing': { el: <QuickBilling />, roles: DESK },
  '/analysis/traffic': { el: <Lazy c={AN.traffic} />, roles: DESK },
  '/analysis/members': { el: <Lazy c={AN.members} />, roles: DESK },
  '/analysis/enquiry-stages': { el: <Lazy c={AN.stages} />, roles: DESK },
  '/analysis/collection': { el: <Lazy c={AN.collection} />, roles: ['owner'] },
  '/analysis/business-report': { el: <Lazy c={BusinessReport} />, roles: ['owner'] },
  '/analysis/subscriptions': { el: <Lazy c={AN.subscriptions} />, roles: ['owner'] },
  '/analysis/follow-ups': { el: <Lazy c={AN.followUps} />, roles: DESK },
  '/analysis/conversion': { el: <Lazy c={AN.conversion} />, roles: DESK },
  '/analysis/enquiries': { el: <Lazy c={AN.enquiries} />, roles: DESK },
  '/analysis/enquiry-conversion': { el: <Lazy c={AN.enquiryConversion} />, roles: ['owner'] },
  '/analysis/expenses': { el: <Lazy c={AN.expenses} />, roles: ['owner'] },
  '/analysis/profit-loss': { el: <Lazy c={AN.profitLoss} />, roles: ['owner'] },
  '/analysis/billing': { el: <Lazy c={AN.billing} />, roles: ['owner'] },
  '/analysis/sales-leaderboard': { el: <Lazy c={AN.sales} />, roles: ['owner'] },
  '/analysis/daily-collection': { el: <Lazy c={AN.daily} />, roles: DESK },
  '/analysis/pt': { el: <Lazy c={AN.pt} />, roles: ['owner'] },
  '/analysis/leaderboard': { el: <Lazy c={AN.leaderboard} />, roles: ['owner'] },
  '/analysis/revenue-forecast': { el: <Lazy c={AN.forecast} />, roles: ['owner'] },
  '/analysis/weight-loss': { el: <Lazy c={AN.weightLoss} />, roles: DC },
  '/analysis/lead-sources': { el: <Lazy c={AN.leadSources} />, roles: ['owner'] },
  '/analysis/branches': { el: <Lazy c={AN.branches} />, roles: ['owner'] },
  '/registers/collection': { el: <CollectionReport />, roles: DESK },
  '/registers/receipts': { el: <RegisterRoute name="receiptRegister" />, roles: DESK },
  '/registers/subscriptions': { el: <RegisterRoute name="subscriptionsRegister" />, roles: DESK },
  '/registers/cash': { el: <RegisterRoute name="cashRegister" />, roles: DESK },
  '/registers/sessions': { el: <SessionRegisterRoute />, roles: DESK },
  '/registers/recorded-sessions': { el: <RegisterRoute name="recordedSessions" />, roles: DESK },
  '/registers/deleted-sessions': { el: <RegisterRoute name="deletedSessions" />, roles: DESK },
  '/registers/coupons': { el: <RegisterRoute name="couponRegister" />, roles: DESK },
  '/registers/expired': { el: <RegisterRoute name="expiredRegister" />, roles: DESK },
  '/registers/expired-sessions': { el: <RegisterRoute name="expiredSessions" />, roles: DESK },
  '/registers/balance-due': { el: <RegisterRoute name="balanceDue" />, roles: DESK },
  '/registers/tax': { el: <RegisterRoute name="taxRegister" />, roles: ['owner'] },
  '/registers/write-offs': { el: <RegisterRoute name="writeOffRegister" />, roles: ['owner'] },
  '/registers/deleted-subscriptions': { el: <RegisterRoute name="deletedSubs" />, roles: ['owner'] },
  '/registers/trials': { el: <RegisterRoute name="trialRegister" />, roles: DESK },
  '/registers/cancelled': { el: <RegisterRoute name="cancelledSubs" />, roles: DESK },
  '/registers/transfers': { el: <RegisterRoute name="transferRegister" />, roles: DESK },
  '/registers/freezes': { el: <RegisterRoute name="freezeRegister" />, roles: DESK },
  '/registers/upgrades': { el: <RegisterRoute name="upgradeRegister" />, roles: DESK },
  '/registers/extensions': { el: <RegisterRoute name="extensionRegister" />, roles: DESK },
  '/registers/downgrades': { el: <RegisterRoute name="downgradeRegister" />, roles: DESK },
  '/registers/course-orders': { el: <RegisterRoute name="courseOrders" />, roles: DESK },
  '/registers/receipt-log': { el: <RegisterRoute name="receiptLog" />, roles: ['owner'] },
  '/registers/recurring': { el: <RegisterRoute name="recurringRegister" />, roles: DESK },
  // Batches & Classes
  '/batches/new': { el: <BatchForm key="new" />, roles: DESK },
  '/batches': { el: <BatchList />, roles: DC },
  '/classes/bookings': { el: <ClassBookings />, roles: DC },
  '/classes/calendar': { el: <ClassCalendar />, roles: DC },
  '/programs/new': { el: <ProgramForm key="new" />, roles: DESK },
  '/programs': { el: <ProgramList />, roles: DC },
  '/programs/attendance': { el: <RegisterRoute name="programAttendance" />, roles: DC },
  '/classes/capacity': { el: <CapacityInfo />, roles: DC },
  '/batches/attendance': { el: <RegisterRoute name="batchwiseAttendance" />, roles: DC },
  '/classes/waiting-list': { el: <RegisterRoute name="waitingList" />, roles: DC },
  '/classes/attendance': { el: <RegisterRoute name="classAttendance" />, roles: DC },
  '/classes/cancelled': { el: <RegisterRoute name="cancelledClasses" />, roles: DESK },
  '/classes/deleted': { el: <RegisterRoute name="deletedClasses" />, roles: DESK },
  '/classes/feedback': { el: <ClassFeedback />, roles: DC },
  '/appointments/daily': { el: <DailyAppointments />, roles: DC },
  // Attendance Reports
  '/attendance/staff': { el: <StaffAttendance />, roles: DESK },
  '/attendance/clients': { el: <ClientTraffic />, roles: DC },
  '/attendance/leaderboard': { el: <CheckinLeaderboard />, roles: DC },
  // Memberships › Coupon and Combo Offer
  '/coupons/new': { el: <CouponForm key="new" />, roles: DESK },
  '/coupons': { el: <CouponList />, roles: DESK },
  '/combos/new': { el: <ComboForm key="new" />, roles: DESK },
  '/combos': { el: <ComboList />, roles: DESK },
  // Trainers and Staff
  '/trainers/new': { el: <PersonForm key="trainer-new" kind="trainer" />, roles: DESK },
  '/trainers': { el: <PeopleList key="trainers" kind="trainer" />, roles: DESK },
  '/trainers/transformations': { el: <Transformations />, roles: DC },
  '/trainers/leave': { el: <LeaveRequests />, roles: DC },
  '/staff/new': { el: <PersonForm key="staff-new" kind="staff" />, roles: DESK },
  '/staff': { el: <PeopleList key="staff" kind="staff" />, roles: DESK },
  '/staff/access': { el: <AccessControl />, roles: ['owner'] },
  '/staff/targets': { el: <Targets />, roles: DESK },
  // Accounts › Payroll and Expense
  '/payroll': { el: <PayrollCalculator />, roles: DESK },
  '/payroll/register': { el: <PayrollRegister />, roles: DESK },
  '/expenses': { el: <ExpenseList />, roles: ['owner'] },
  '/vendors': { el: <VendorList />, roles: ['owner'] },
  // Fitness Center
  '/centers': { el: <CenterList />, roles: DESK },
  '/centers/settings': { el: <CenterSettings />, roles: DESK },
  '/centers/invoice-settings': { el: <InvoiceSettings />, roles: DESK },
  '/centers/biometric': { el: <BiometricManager key="bio" />, roles: DESK },
  '/centers/biometric-extended': { el: <BiometricManager key="bio-x" extended />, roles: DESK },
  '/centers/otp': { el: <OtpManager />, roles: ['owner'] },
  '/centers/email': { el: <EmailManager />, roles: ['owner'] },
  '/centers/holidays': { el: <Holidays />, roles: DESK },
  '/centers/equipment': { el: <Equipment />, roles: DESK },
  '/centers/notices': { el: <Notices />, roles: DESK },
  '/centers/rules': { el: <Rules />, roles: DESK },
  '/centers/currency': { el: <CurrencySetting />, roles: ['owner'] },
  '/centers/feedback': { el: <FeedbackList />, roles: DESK },
  // App Settings
  '/app-settings/permissions': { el: <AppPermissions />, roles: DESK },
  '/app-settings/services': { el: <ServicesList />, roles: DESK },
  '/app-settings/gallery/new': { el: <GalleryForm key="new" />, roles: DESK },
  '/app-settings/gallery': { el: <GalleryList />, roles: DESK },
  '/app-settings/actions/new': { el: <ActionForm key="a-new" kind="action" />, roles: DESK },
  '/app-settings/actions': { el: <ActionList kind="action" />, roles: DESK },
  '/app-settings/quick-actions/new': { el: <ActionForm key="q-new" kind="quick" />, roles: DESK },
  '/app-settings/quick-actions': { el: <ActionList kind="quick" />, roles: DESK },
  '/app-settings/banners/new': { el: <BannerForm key="new" />, roles: DESK },
  '/app-settings/banners': { el: <BannerList />, roles: DESK },
  '/app-settings/social': { el: <SocialLinks />, roles: DESK },
  '/qr-links': { el: <QrLinks />, roles: DESK },
  '/app-settings/measurements': { el: <MeasurementSettings />, roles: DESK },
  // App Settings › Workouts & Diet
  '/workouts': { el: <Lazy c={TR.workoutList} />, roles: DC },
  '/workouts/new': { el: <Lazy key="wp-new" c={TR.workoutForm} />, roles: DC },
  '/diets': { el: <Lazy c={TR.dietList} />, roles: DC },
  '/diets/new': { el: <Lazy key="dp-new" c={TR.dietForm} />, roles: DC },
  '/diets/foods': { el: <Lazy c={TR.foods} />, roles: DC },
  '/recipes/verify': { el: <Lazy c={TR.recipeVerify} />, roles: DC },
  '/recipes': { el: <Lazy c={TR.recipes} />, roles: DC },
  '/exercises': { el: <Lazy c={TR.exercises} />, roles: DC },
  // Notification & WhatsApp
  '/notifications/send': { el: <Lazy c={MSG.notify} />, roles: DESK },
  '/notifications': { el: <Lazy c={MA.alerts} />, roles: DESK },
  '/batches/import': { el: <Lazy c={MA.importBatches} />, roles: DESK },
  '/plans/import': { el: <Lazy c={MA.importPlans} />, roles: DESK },
  '/migrate': { el: <Lazy c={MoveFromYdl} />, roles: ['owner'] },
  '/whatsapp/qr': { el: <Lazy c={MSG.qr} />, roles: ['owner'] },
  '/whatsapp/settings': { el: <Lazy c={MSG.waSettings} />, roles: ['owner'] },
  '/whatsapp/history': { el: <Lazy c={MSG.waHistory} />, roles: DESK },
  '/sms/balance': { el: <Lazy c={MSG.smsBalance} />, roles: ['owner'] },
  '/sms/settings': { el: <Lazy c={MSG.smsSettings} />, roles: ['owner'] },
  '/sms/bulk': { el: <Lazy c={MSG.smsBulk} />, roles: DESK },
  '/sms/history': { el: <Lazy c={MSG.smsHistory} />, roles: DESK },
  '/sms/campaigns': { el: <Lazy c={MSG.smsCampaigns} />, roles: DESK },
  '/sms/recharges': { el: <Lazy c={MSG.smsRecharges} />, roles: ['owner'] },
  '/email': { el: <Lazy c={MSG.email} />, roles: DESK },
  // App Settings › Community and Challenges
  '/community': { el: <Lazy c={CM.community} />, roles: DESK },
  '/challenges/new': { el: <Lazy key="ch-new" c={CM.form} />, roles: DESK },
  '/challenges': { el: <Lazy c={CM.list} />, roles: DESK },
  '/challenges/teams/new': { el: <Lazy key="tm-new" c={CM.teamForm} />, roles: DESK },
  '/challenges/teams': { el: <Lazy c={CM.teams} />, roles: DESK },
  // Tutorial & Help Videos, Appointments, More Options › Wallet and › E-commerce
  '/help/videos': { el: <Lazy c={MO.videos} />, roles: STAFF },
  '/help/faq': { el: <Lazy c={MO.faq} />, roles: STAFF },
  '/appointments': { el: <Lazy c={MO.schedule} />, roles: DC },
  '/wallet/categories/new': { el: <Lazy key="wc-new" c={MO.catForm} />, roles: ['owner'] },
  '/wallet/categories': { el: <Lazy c={MO.cats} />, roles: ['owner'] },
  '/wallet/activities/new': { el: <Lazy key="wa-new" c={MO.actForm} />, roles: ['owner'] },
  '/wallet/activities': { el: <Lazy c={MO.acts} />, roles: ['owner'] },
  '/wallet/traffic': { el: <Lazy c={MO.traffic} />, roles: ['owner'] },
  '/wallet/register': { el: <Lazy c={MO.register} />, roles: ['owner'] },
  '/store/new': { el: <Lazy key="st-new" c={MO.storeForm} />, roles: ['owner'] },
  '/store': { el: <Lazy c={MO.stores} />, roles: ['owner'] },
  '/store/orders': { el: <Lazy c={MO.orders} />, roles: DESK },
  // Shaan Fitness additions
  '/settings/website': { el: <WebsiteSettings />, roles: ['owner'] },
  '/settings/online-booking': { el: <Lazy c={OB.settings} />, roles: ['owner'] },
  '/online-bookings': { el: <Lazy c={OB.list} />, roles: DESK },
  '/premium': { el: <Lazy c={AppPremiumPage} />, roles: DESK },
  '/online': { el: <Lazy key="onl-c" c={ONL.clients} />, roles: ['owner', 'front_desk', 'coach'] },
  '/online/checkins': { el: <Lazy key="onl-k" c={ONL.checkins} />, roles: ['owner', 'front_desk', 'coach'] },
  '/online/packages': { el: <Lazy key="onl-p" c={ONL.packages} />, roles: DESK },
  '/partners': { el: <Lazy key="ptn-a" c={PTN.all} />, roles: DESK },
  '/partners/influencers': { el: <Lazy key="ptn-i" c={PTN.influencers} />, roles: DESK },
  '/partners/clinical': { el: <Lazy key="ptn-c" c={PTN.clinical} />, roles: DESK },
  '/partners/others': { el: <Lazy key="ptn-o" c={PTN.others} />, roles: DESK },
  '/partners/referrals': { el: <Lazy key="ptn-r" c={PTN.referrals} />, roles: DESK },
}

function Splash() {
  return <div className="flex min-h-dvh items-center justify-center"><img src="/icon-192.png" alt="Shaan Fitness" width="72" height="72" className="animate-pulse rounded-[18px]" /></div>
}

function NoAccess() {
  const { signOut, session, rolesError } = useAuth()
  const { data: site } = useSite()
  const phone = site?.studio.mobile
  return (
    <div className="mx-auto flex min-h-dvh max-w-[480px] flex-col justify-center gap-4 px-6">
      <img src="/icon-192.png" alt="" width="64" height="64" className="rounded-[16px]" />
      <h1 className="title text-[32px]">This login isn’t linked yet</h1>
      {rolesError
        ? <Notice tone="error">{rolesError}</Notice>
        : <p className="m-0 text-[15px] leading-relaxed text-muted">{session?.user.email ?? 'This account'} is signed in, but no member or staff record uses this email yet. If you just joined, give it a minute and sign in again. Otherwise ask the front desk to add this email to your record{phone ? <>: <a href={telLink(phone) ?? undefined}>{prettyPhone(phone)}</a></> : ''}.</p>}
      <div className="flex flex-wrap gap-2.5">
        <button type="button" className="btn" onClick={() => signOut()}>Sign out</button>
        <Link to="/" className="btn">Website</Link>
      </div>
    </div>
  )
}

// Pages behind a login wait until we know who is signed in.
function Gate() {
  const { ready, session, user, noAccess, rolesError } = useAuth()
  // Phone notifications: a phone with them on tells the database its subscription again once a session (part 86).
  useEffect(() => { if (user) syncPush() }, [user])
  if (!ready) return <Splash />
  if (session && (noAccess || (rolesError && !user))) return <NoAccess />
  if (session && !user) return <Splash />
  return <Outlet />
}

function SignedOutOnly({ children }: { children: ReactNode }) {
  const { user } = useAuth()
  if (!user) return <>{children}</>
  // Signed in from the door QR: back to the door, which opens it.
  let next: string | null = null
  try { next = sessionStorage.getItem('sf.next') } catch { /* nothing kept */ }   // the door page clears it
  return <Navigate to={next && /^\/door\/[A-Za-z0-9]{12,40}$/.test(next) ? next : homeFor(user.role)} replace />
}

// A new page starts at the top (links to #sections on the same page still scroll to them).

// One address for everything:
//   /              the public website (plans, timings, coaches, contact, Log in and Join)
//   /login, /join  one sign-in for all; afterwards each person lands on their own place
//   /app           the member app (phone-first, installable)
//   /coach, /doctor the coach's and doctor's day
//   /dashboard …   the CRM for the owner and front desk
export default function App() {
  const { user } = useAuth()
  return (
    <>
    <Suspense fallback={<div className="px-5 py-10 text-center text-[14px] text-muted" role="status">Loading…</div>}>
    <Routes>
      <Route path="/booking/receipt/:token" element={<Suspense fallback={null}><BookingReceipt /></Suspense>} />
      <Route path="/receipt/:token" element={<Suspense fallback={null}><BillLink /></Suspense>} />
      <Route path="/privacy" element={<Privacy />} />
      <Route path="/terms" element={<Terms />} />
      <Route path="/refund-policy" element={<Refunds />} />
      <Route path="/shipping-policy" element={<Delivery />} />
      <Route path="/reset-password" element={<ResetPassword />} />
      <Route path="/set-password/:token" element={<SetPasswordLink />} />
      <Route path="/door/:code" element={<Suspense fallback={null}><DoorPage /></Suspense>} />
      <Route element={<Gate />}>
        <Route path="/login" element={<SignedOutOnly><Login /></SignedOutOnly>} />
        <Route path="/join" element={<SignedOutOnly><Join /></SignedOutOnly>} />
        <Route path="/workouts" element={<SignedOutOnly><WorkoutsJoin /></SignedOutOnly>} />
        <Route path="/forgot-password" element={<SignedOutOnly><ForgotPassword /></SignedOutOnly>} />
        <Route path="/print/invoice/:id" element={<Only roles={[...DESK, 'member']}><Print kind="invoice" /></Only>} />
        <Route path="/print/receipt/:id" element={<Only roles={[...DESK, 'member']}><Print kind="receipt" /></Only>} />
        <Route path="/print/collection" element={<Only roles={DESK}><PrintReport kind="collection" /></Only>} />
        <Route path="/print/sales" element={<Only roles={DESK}><PrintReport kind="sales" /></Only>} />
        <Route path="/print/workout/:id" element={<Only roles={[...STAFF, 'member']}><Lazy c={TR.printWorkout} /></Only>} />
        <Route path="/print/diet/:id" element={<Only roles={[...STAFF, 'member']}><Lazy c={TR.printDiet} /></Only>} />

        {/* The partner app: influencers, clinics, companies and others who send people */}
        <Route path="/partner" element={!user ? <Navigate to="/login" replace /> : user.role !== 'member' ? <Navigate to={homeFor(user.role)} replace /> : <Lazy c={PA.shell} />}>
          <Route index element={<Lazy c={PA.home} />} /><Route path="share" element={<Lazy c={PA.share} />} /><Route path="people" element={<Lazy c={PA.people} />} /><Route path="you" element={<Lazy c={PA.you} />} />
        </Route>
        {/* The member app */}
        <Route path="/app" element={!user ? <Navigate to="/login" replace /> : user.role !== 'member' ? <Navigate to={homeFor(user.role)} replace /> : <MemberShell />}>
          <Route index element={<MemberHome />} />
          <Route path="book" element={<Lazy c={MA.book} />} />
          <Route path="plan" element={<Lazy c={TR.memberPlan} />} />
          <Route path="program" element={<Lazy c={ProgramPage} />} />
          <Route path="program/:week/:day" element={<Lazy c={ProgramPage} />} />
          <Route path="notifications" element={<Lazy c={MSG.memberNotifications} />} />
          <Route path="community" element={<Lazy c={CM.feed} />} />
          <Route path="community/me" element={<Lazy c={CM.profile} />} />
          <Route path="community/p/:key" element={<Lazy c={CM.profile} />} />
          <Route path="community/reels" element={<Lazy c={REELS} />} />
          <Route path="challenges" element={<Lazy c={CM.myChallenges} />} />
          <Route path="challenges/66-days" element={<Lazy c={C66.folder} />} />
          <Route path="challenges/66-days/habits" element={<Lazy c={C66.habits} />} />
          <Route path="challenges/66-days/hybrid" element={<Lazy c={Challenge66Page} />} />
          <Route path="challenges/66-days/hybrid/:day" element={<Lazy c={Challenge66Page} />} />
          <Route path="challenges/:id" element={<Lazy c={CM.myChallenge} />} />
          <Route path="store" element={<Lazy c={MO.shop} />} />
          <Route path="orders" element={<Lazy c={MO.myOrders} />} />
          <Route path="wallet" element={<Lazy c={MO.wallet} />} />
          <Route path="appointments" element={<Lazy c={MO.appointments} />} />
          <Route path="videos" element={<Lazy c={MO.memberVideos} />} />
          <Route path="chat" element={<Lazy c={CHAT.inbox} />} />
          <Route path="chat/with/:key" element={<Lazy c={CHAT.thread} />} />
          <Route path="chat/:id" element={<Lazy c={CHAT.thread} />} />
          <Route path="profile" element={<More />} />
          <Route path="notices" element={<AppNotices key="notices" kind="notices" />} />
          <Route path="rules" element={<AppNotices key="rules" kind="rules" />} />
          <Route path="feedback" element={<AppFeedback />} />
          <Route path="plans" element={<AppPlans />} />
          <Route path="coaches" element={<Lazy c={MA.coaches} />} />
          <Route path="memberships" element={<Lazy c={MA.memberships} />} />
          <Route path="details" element={<Lazy c={MA.details} />} />
          <Route path="attendance" element={<Lazy c={MA.attendance} />} />
          <Route path="traffic" element={<Lazy c={MA.traffic} />} />
          <Route path="refer" element={<Lazy c={MA.refer} />} />
          <Route path="partner" element={<Navigate to="/partner" replace />} />
          <Route path="care" element={<Lazy c={MA.care} />} />
          <Route path="articles" element={<Lazy c={MA.articles} />} />
          <Route path="online" element={<Lazy c={MemberOnline} />} />
          <Route path="track" element={<Lazy c={HL.track} />} />
          <Route path="diary" element={<Lazy c={HL.diary} />} />
          <Route path="health-form" element={<Navigate to="/app/health-check" replace />} />
          <Route path="health-check" element={<Lazy c={HC.check} />} />
          <Route path="upgrade" element={<Lazy c={HC.upgrade} />} />
          <Route path="recipe-maker" element={<Lazy c={HC.recipes} />} />
          <Route path="tools" element={<Lazy c={HL.tools} />} />
          <Route path="library" element={<Lazy c={ExerciseLibraryPage} />} />
          <Route path="train" element={<Lazy c={TrainNowPage} />} />
          <Route path="66-day" element={<Old66Day />} />
          <Route path="66-day/:day" element={<Old66Day />} />
          <Route path="recipes" element={<Lazy c={HL.recipes} />} />
          <Route path="recipes/:id" element={<Lazy c={HL.recipe} />} />
          <Route path="free-plans" element={<Lazy c={HL.freePlans} />} />
          <Route path="analysis" element={<Lazy c={HL.analysis} />} />
          <Route path="contact" element={<AppContact />} />
          <Route path="results" element={<AppResults />} />
        </Route>
        <Route path="/home" element={<Navigate to="/app" replace />} />
        <Route path="/plan" element={<Navigate to="/app/plan" replace />} />

        {/* The CRM, and the coach's and doctor's pages */}
        <Route element={user ? <AppShell /> : <Navigate to="/login" replace />}>
          {Object.entries(BUILT).map(([path, b]) => <Route key={path} path={path} element={<Only roles={b.roles}>{b.el}</Only>} />)}
          <Route path="/clients/:id/edit" element={<Only roles={DESK}><EnquiryForm /></Only>} />
          <Route path="/clients/:id/payments/:subId" element={<Only roles={DESK}><PaymentDetails /></Only>} />
          <Route path="/clients/:id" element={<Only roles={['owner', 'front_desk', 'coach']}><ClientProfile /></Only>} />
          <Route path="/clients/:id/:tab" element={<Only roles={['owner', 'front_desk', 'coach']}><ClientProfile /></Only>} />
          <Route path="/plans/:id/edit" element={<Only roles={DESK} right={['plans', 'edit']}><PlanForm /></Only>} />
          <Route path="/challenges/:id/edit" element={<Only roles={DESK}><Lazy c={CM.form} /></Only>} />
          <Route path="/challenges/:id/tasks" element={<Only roles={DESK}><Lazy c={CM.tasks} /></Only>} />
          <Route path="/challenges/:id" element={<Only roles={DESK}><Lazy c={CM.view} /></Only>} />
          <Route path="/challenges/teams/:id/edit" element={<Only roles={DESK}><Lazy c={CM.teamForm} /></Only>} />
          <Route path="/challenges/teams/:id/members" element={<Only roles={DESK}><Lazy c={CM.teamMembers} /></Only>} />
          <Route path="/wallet/categories/:id/edit" element={<Only roles={['owner']}><Lazy c={MO.catForm} /></Only>} />
          <Route path="/wallet/activities/:id/edit" element={<Only roles={['owner']}><Lazy c={MO.actForm} /></Only>} />
          <Route path="/store/orders/new" element={<Only roles={DESK}><Lazy c={MO.addOrder} /></Only>} />
          <Route path="/store/:id/edit" element={<Only roles={['owner']}><Lazy c={MO.storeForm} /></Only>} />
          <Route path="/store/:id/categories" element={<Only roles={['owner']}><Lazy c={MO.storeCats} /></Only>} />
          <Route path="/store/:id/products" element={<Only roles={['owner']}><Lazy c={MO.products} /></Only>} />
          <Route path="/store/:id" element={<Only roles={['owner']}><Lazy c={MO.storeView} /></Only>} />
          <Route path="/workouts/:id/edit" element={<Only roles={DC}><Lazy c={TR.workoutForm} /></Only>} />
          <Route path="/workouts/:id/exercises" element={<Only roles={DC}><Lazy c={TR.workoutDays} /></Only>} />
          <Route path="/diets/:id/edit" element={<Only roles={DC}><Lazy c={TR.dietForm} /></Only>} />
          <Route path="/diets/:id/meals" element={<Only roles={DC}><Lazy c={TR.dietMeals} /></Only>} />
          <Route path="/coupons/:id/edit" element={<Only roles={DESK} right={['coupons', 'on']}><CouponForm /></Only>} />
          <Route path="/combos/:id/edit" element={<Only roles={DESK} right={['plans', 'add']}><ComboForm /></Only>} />
          <Route path="/trainers/:id/edit" element={<Only roles={DESK} right={['trainers', 'edit']}><PersonForm kind="trainer" /></Only>} />
          <Route path="/staff/:id/edit" element={<Only roles={DESK} right={['staff_accounts', 'edit']}><PersonForm kind="staff" /></Only>} />
          <Route path="/batches/:id/edit" element={<Only roles={DESK} right={['batches', 'edit']}><BatchForm /></Only>} />
          <Route path="/programs/:id/edit" element={<Only roles={DESK} right={['programs', 'edit']}><ProgramForm /></Only>} />
          <Route path="/centers/:id" element={<Only roles={DESK} right={['fitness_center', 'view']}><CenterView /></Only>} />
          <Route path="/centers/:id/edit" element={<Only roles={DESK} right={['fitness_center', 'edit']}><CenterEdit /></Only>} />
          <Route path="/app-settings/gallery/:id/edit" element={<Only roles={DESK} right={['app_settings', 'on']}><GalleryForm /></Only>} />
          <Route path="/app-settings/actions/:id/edit" element={<Only roles={DESK} right={['app_settings', 'on']}><ActionForm kind="action" /></Only>} />
          <Route path="/app-settings/quick-actions/:id/edit" element={<Only roles={DESK} right={['app_settings', 'on']}><ActionForm kind="quick" /></Only>} />
          <Route path="/app-settings/banners/:id/edit" element={<Only roles={DESK} right={['app_settings', 'on']}><BannerForm /></Only>} />
          {ALL_PAGES.filter((p) => !BUILT[p.path]).map((p) => <Route key={p.path} path={p.path} element={<Only roles={p.roles}><InProgress /></Only>} />)}
          <Route path="/menu" element={<Only roles={STAFF}><MenuPage /></Only>} />
          <Route path="/coach" element={<Only roles={['coach']}><CoachHome /></Only>} />
          <Route path="/coach/clients" element={<Only roles={['coach', 'owner']}><Lazy c={COACH.clients} /></Only>} />
          <Route path="/coach/clients/:id" element={<Only roles={['coach', 'owner']}><Lazy c={COACH.client} /></Only>} />
          <Route path="/coach/programs" element={<Only roles={['coach', 'owner']}><Lazy c={COACH.programs} /></Only>} />
          <Route path="/coach/programs/new" element={<Only roles={['coach', 'owner']}><Lazy c={COACH.newProgram} /></Only>} />
          <Route path="/coach/programs/:id" element={<Only roles={['coach', 'owner']}><Lazy c={COACH.program} /></Only>} />
          <Route path="/doctor" element={<Navigate to={`/care/${user?.care ?? 'doctor'}`} replace />} />
          <Route path="/care/:kind" element={<Only roles={['doctor', 'owner']}><Lazy c={CARE_APP.home} /></Only>} />
          <Route path="/care/:kind/:id" element={<Only roles={['doctor', 'owner']}><Lazy c={CARE_APP.client} /></Only>} />
          <Route path="/apps" element={<Only roles={['owner']}><Lazy c={AppsPage} /></Only>} />
          <Route path="/chat" element={<Only roles={STAFF}><Lazy c={CHAT.inbox} /></Only>} />
          <Route path="/chat/with/:key" element={<Only roles={STAFF}><Lazy c={CHAT.thread} /></Only>} />
          <Route path="/chat/:id" element={<Only roles={STAFF}><Lazy c={CHAT.thread} /></Only>} />
          <Route path="/more" element={<Only roles={STAFF}><More /></Only>} />
        </Route>
      </Route>
      <Route path="*" element={<SiteOrNotFound />} />
    </Routes>
    </Suspense>
    </>
  )
}
