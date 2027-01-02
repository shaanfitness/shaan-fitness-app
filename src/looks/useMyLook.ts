import { useAuth } from '../auth'
import { CARE } from '../lib/careKind'
import { useLook } from './look'

/** The signed-in person's look in the team's apps. The owner starts on Glass; doctors, physiotherapists and dietitians
 * on their app's own style; everyone else keeps the app they know until they pick. */
export function useMyLook() {
  const { user } = useAuth()
  return useLook(user?.roles.some((r) => r.role === 'owner') ? 'glass' : user?.care ? CARE[user.care].start : 'classic')
}
