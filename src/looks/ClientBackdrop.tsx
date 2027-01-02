import './fonts-glass'
import type { ClientLookId } from './look'

/** The client app's background, still, behind every page. */
export default function ClientBackdrop({ look }: { look: ClientLookId }) {
  return <div className={`fixed inset-0 -z-10 ${look === 'dawn' ? 'cb-dawn' : 'cb-night'}`} aria-hidden="true" data-client-backdrop={look} />
}
