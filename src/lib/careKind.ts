export type CareKind = 'doctor' | 'physio' | 'dietitian'
/** staff.employee_type → which care app. The database says the same (app.care_kind_of). */
export const careKindOf = (type: string | null | undefined): CareKind => /physio/i.test(type ?? '') ? 'physio' : /diet|nutrition/i.test(type ?? '') ? 'dietitian' : 'doctor'
export const CARE: Record<CareKind, { title: string; who: string; task: string; tasks: string; start: 'clinic' | 'ocean' | 'forest' }> = {
  doctor: { title: 'Doctor', who: 'Doctor', task: 'Advice', tasks: 'Advice to follow', start: 'clinic' },
  physio: { title: 'Physio', who: 'Physiotherapist', task: 'Home exercise', tasks: 'Home exercises', start: 'ocean' },
  dietitian: { title: 'Dietitian', who: 'Dietitian', task: 'Food habit', tasks: 'Food habits', start: 'forest' },
}
/** What the staff form calls each of them; all three sign in as care staff (role doctor). */
export const CARE_TYPES = ['Doctor', 'Physiotherapist', 'Dietitian']
export const isCareKind = (v: string | undefined): v is CareKind => v === 'doctor' || v === 'physio' || v === 'dietitian'
