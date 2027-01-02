import { useTranslation } from 'react-i18next'
import { CLIENT_LOOKS, setClientLook, type ClientLookId } from './look'

/** Profile › Look: how the client app looks, for this client, on this phone. */
export function ClientLookPicker({ look }: { look: ClientLookId }) {
  const { t } = useTranslation()
  return (
    <div role="radiogroup" aria-labelledby="look-h" className="grid max-w-[560px] grid-cols-3 gap-2.5" data-client-looks>
      {CLIENT_LOOKS.map((l) => (
        <button key={l.id} type="button" role="radio" aria-checked={l.id === look} data-client-look={l.id} onClick={() => setClientLook(l.id)}
          className={`flex flex-col overflow-hidden rounded-2xl border-2 bg-surface text-left text-ink ${l.id === look ? 'border-gold' : 'border-line'}`}>
          <span aria-hidden="true" className="h-[84px] w-full" style={{ background: l.swatch }} />
          <span className="flex flex-col gap-0.5 px-2.5 py-2"><span className="text-[14px] font-bold">{t(`spot.look.${l.id}`)}</span><span className="text-[12px] leading-tight text-muted">{t(`spot.lookNote.${l.id}`)}</span></span>
        </button>
      ))}
    </div>
  )
}
