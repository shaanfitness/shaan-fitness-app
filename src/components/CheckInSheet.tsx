import { useEffect, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import QRCode from 'qrcode'
import { useMe } from '../auth'
import { supabase } from '../lib/supabase'
import { DoorScanner } from './DoorScanner'
import { Loading } from './ui'

/** "Check-in QR": the member code as a QR for the front desk. */
// Check in: scan the door QR (the door opens and the visit is recorded), or show the member code at the desk.
export function CheckInSheet({ onDone }: { onDone: () => void }) {
  const { t } = useTranslation()
  const [tab, setTab] = useState<'scan' | 'code'>('scan')
  return (
    <div className="flex flex-col gap-4">
      <div role="tablist" className="grid grid-cols-2 gap-1 rounded-xl bg-surface-2 p-1">
        {(['scan', 'code'] as const).map((k) => (
          <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setTab(k)}
            className={`min-h-10 rounded-lg text-[14px] font-semibold ${tab === k ? 'bg-surface text-ink shadow-sm' : 'text-muted'}`}>
            {k === 'scan' ? t('door.scan') : t('door.myCode')}
          </button>
        ))}
      </div>
      {tab === 'scan' ? <DoorScanner onClose={onDone} /> : <CheckInCode />}
    </div>
  )
}

function CheckInCode() {
  const me = useMe()
  const { t } = useTranslation()
  const [svg, setSvg] = useState('')
  const { data } = useQuery({ queryKey: ['my-code', me.memberId], queryFn: async () => {
    const res = await supabase.from('members').select('member_code,enquiry_code').eq('id', me.memberId!).maybeSingle()
    if (res.error) throw new Error(res.error.message)
    return (res.data?.member_code ?? res.data?.enquiry_code ?? null) as string | null
  } })
  useEffect(() => {
    if (!data) return
    let live = true
    QRCode.toString(data, { type: 'svg', margin: 1, width: 240 }).then((x) => { if (live) setSvg(x) }).catch(() => {})
    return () => { live = false }
  }, [data])
  if (!data) return <Loading />
  return (
    <div className="flex flex-col items-center gap-4 pb-2 text-center">
      <div role="img" aria-label={`${t('member.yourCode')}: ${data}`} className="h-[240px] w-[240px] overflow-hidden rounded-2xl bg-white p-3 [&>svg]:h-full [&>svg]:w-full" dangerouslySetInnerHTML={{ __html: svg }} />
      <div className="font-display text-[28px] font-bold tracking-[.06em]">{data}</div>
      <p className="m-0 max-w-[300px] text-[14px] text-muted">{t('member.showAtDesk')}</p>
    </div>
  )
}

