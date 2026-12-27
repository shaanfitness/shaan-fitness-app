// Referral partners by profession (part 88): which dashboard each one gets in the app, and the profile fields for their
// work. The database keeps the same professions (app.partner_kinds) and the same profile fields (app.clean_partner_profile).

export type PartnerKind = 'influencer' | 'doctor' | 'physio' | 'dietitian' | 'coach' | 'corporate' | 'other'
/** creator: their link at work and a share kit. clinical: refer a patient, with what the coach should know and (with
 *  the patient's agreement) how regularly they train. pro: refer someone, a link and a QR. */
export type PartnerStyle = 'creator' | 'clinical' | 'pro'
export type ProfileKey = 'handle' | 'audience' | 'niche' | 'specialty' | 'practice' | 'registration' | 'qualification' | 'discipline'
  | 'organisation' | 'company' | 'team_size' | 'profession' | 'city' | 'about'
export type PartnerProfile = Partial<Record<ProfileKey, string>>

export const PARTNER_KINDS: PartnerKind[] = ['influencer', 'doctor', 'physio', 'dietitian', 'coach', 'corporate', 'other']
export const STYLE: Record<PartnerKind, PartnerStyle> = {
  influencer: 'creator', doctor: 'clinical', physio: 'clinical', dietitian: 'clinical', coach: 'pro', corporate: 'pro', other: 'pro',
}
/** The dashboard's names (English; the app has them in Telugu too). */
export const KIND_LABEL: Record<PartnerKind, string> = {
  influencer: 'Influencer or creator', doctor: 'Doctor', physio: 'Physiotherapist', dietitian: 'Dietitian or nutritionist',
  coach: 'Coach or trainer', corporate: 'Company or HR', other: 'Other professional',
}
/** The profile fields for each profession, in order (city and a short "about" for everyone). */
export const PROFILE_FIELDS: Record<PartnerKind, ProfileKey[]> = {
  influencer: ['handle', 'audience', 'niche', 'city', 'about'],
  doctor: ['specialty', 'practice', 'registration', 'city', 'about'],
  physio: ['specialty', 'practice', 'qualification', 'city', 'about'],
  dietitian: ['specialty', 'practice', 'qualification', 'city', 'about'],
  coach: ['discipline', 'organisation', 'city', 'about'],
  corporate: ['company', 'team_size', 'city', 'about'],
  other: ['profession', 'organisation', 'city', 'about'],
}
/** The two fields the dashboard asks for when adding a partner (the partner fills in the rest in the app). */
export const QUICK_FIELDS: Record<PartnerKind, ProfileKey[]> = {
  influencer: ['handle', 'audience'], doctor: ['specialty', 'practice'], physio: ['specialty', 'practice'], dietitian: ['specialty', 'practice'],
  coach: ['discipline', 'organisation'], corporate: ['company', 'team_size'], other: ['profession', 'organisation'],
}
export const FIELD_LABEL: Record<ProfileKey, string> = {
  handle: 'Instagram or YouTube handle', audience: 'Followers', niche: 'What they post about', specialty: 'Specialty', practice: 'Clinic or hospital',
  registration: 'Registration number', qualification: 'Qualification', discipline: 'Discipline (yoga, sport…)', organisation: 'Studio, school or club',
  company: 'Company', team_size: 'Employees', profession: 'Profession', city: 'City', about: 'About',
}
