import { useQuery } from '@tanstack/react-query'
import { useAuth } from '../auth'
import { supabase } from './supabase'

type Bag = Record<string, unknown>
const flag = (bag: Bag | undefined, k: string, fallback: boolean) => {
  const v = bag?.[k]
  return v === undefined || v === null ? fallback : v === true || v === 'true'
}

/** The studio's switches (part 83): App Settings › On/Off Permission ("app") and Fitness Center Settings ("center"),
 *  as saved. Each feature asks here whether it shows. Where both pages have a switch for the same thing, both must be on. */
export function useSwitches() {
  // The same cache as useStudio(), but safe on pages anyone can open (the door link): signed out, nothing is on.
  const studioId = useAuth().user?.studioId
  const { data: studio } = useQuery({
    queryKey: ['studio', studioId], staleTime: 5 * 60_000, enabled: !!studioId,
    queryFn: async () => { const r = await supabase.from('studios').select('*').eq('id', studioId!).single(); if (r.error) throw new Error(r.error.message); return r.data as { settings: unknown } },
  })
  const s = (studio?.settings ?? {}) as unknown as { app?: Bag; center?: Bag }
  const app = (k: string, fallback = true) => flag(s.app, k, fallback)
  const center = (k: string, fallback = true) => flag(s.center, k, fallback)
  const text = (bag: Bag | undefined, k: string) => (typeof bag?.[k] === 'string' && (bag[k] as string).trim() ? (bag[k] as string).trim() : null)
  const list = (k: string) => (Array.isArray(s.center?.[k]) ? (s.center![k] as string[]) : [])
  return {
    ready: !!studio,
    app, center,
    appText: (k: string) => text(s.app, k),
    centerText: (k: string) => text(s.center, k),
    centerList: list,
    // The features with a switch on both pages.
    traffic: app('live_gym_traffic') && center('app_live_traffic'),
    diet: app('is_Diet_PlanAllowed') && center('app_diet_plan'),
    workout: app('is_woplan_allowed') && center('app_workout_plan') && !app('is_wellness_coach', false),
    cardio: app('is_allow_cardio') && center('app_cardio_plan'),
  }
}
export type Switches = ReturnType<typeof useSwitches>
