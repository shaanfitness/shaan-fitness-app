import { useAuth } from '../auth'
import { useLook } from './look'

/** The signed-in person's look. Someone who owns the studio has the owner's start in their coach app too. */
export function useMyLook() {
  const { user } = useAuth()
  return useLook(!!user?.roles.some((r) => r.role === 'owner'))
}
