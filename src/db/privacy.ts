import { supabase } from '../lib/supabase'

// Who may read a client's medical answers and medical documents (part 87). The database decides; this only asks.

export type MedicalAccess =
  | { access: 'full' }
  | { access: 'record' }                               // front desk, nothing on file yet: may record the first answers
  | { access: 'recorded'; recorded_at: string }        // front desk, answers on file: hidden
  | { access: 'none' }

/** Before part 87 is in the database the function doesn't exist: everyone who could read before still can. */
export async function medicalAccess(memberId: string): Promise<MedicalAccess> {
  const { data, error } = await supabase.rpc('medical_access', { p_member: memberId })
  if (error) {
    if (/medical_access|function|schema cache/i.test(error.message)) return { access: 'full' }
    throw new Error(error.message)
  }
  return data as MedicalAccess
}

export interface PrivacySettings { desk_medical?: boolean; reason?: string | null; decided_at?: string; decided_by?: string }

export async function savePrivacy(studioId: string, deskMedical: boolean, reason: string | null) {
  const { data, error } = await supabase.rpc('privacy_save', { p_studio: studioId, p_desk_medical: deskMedical, p_reason: reason })
  if (error) throw new Error(error.message)
  return data as PrivacySettings
}
