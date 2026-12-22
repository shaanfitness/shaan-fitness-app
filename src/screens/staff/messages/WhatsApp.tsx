import { ByHandPanel } from '../../../components/ByHand'
import { useEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMe } from '../../../auth'
import { useStudio } from '../../../db/studio'
import { messageStats, saveMessageSettings, sendTestMessage, waTemplates, waTemplatesCreate } from '../../../db/messages'
import { plainWaError, whatsappFault, whatsappLinkStatus } from '../../../db/access'
import { fmtDateTime } from '../../../lib/dates'
import { studioLine } from '../../../components/crud'
import { Checkbox, Field, Notice, RadioGroup, Select, TextArea, TextInput } from '../../../components/controls'
import { useToast } from '../../../components/toast'
import { Loading, PageHeader } from '../../../components/ui'
import { SecretField } from '../Center'
import { MessageHistory, SendResult, useMessageSettings } from './common'

// YDL Notification & WhatsApp › WhatsApp (Third Party): QR Manager, WhatsApp Settings, Messages History.

export const WA_DEFAULTS = {
  provider: 'none', instance_id: '' as string | null, number: '' as string | null, send_scope: 'app' as 'website' | 'app' | 'all', api_url: '' as string | null, waba_id: '' as string | null,
  birthday: true, balance_due: true, on_expiry: true, before_expiry: true, after_expiry: true, irregular: true,
  on_enquiry: true, on_bill: true, on_paid_balance: false, auto_resend: true, internationalization: true, customized_bill: true,
  salutation: 'Dear', before_expiry_days: 3, after_expiry_days: 7, irregular_days: 10,
  birthday_template: '', irregular_template: '', enquiry_template: '', customized_bill_template: '',
  suffix_bill: 'Feel free to contact us in case of any queries.', suffix_before_expiry: 'Renew Immediately to continue using the services.',
  suffix_after_expiry: 'Renew Immediately to continue using the services.', suffix_on_expiry: 'Renew Immediately to continue using the services.',
  suffix_balance_due: 'Renew Immediately to continue using the services.', suffix_paid_balance: 'Thank you for your payment.',
}
export type WaSettings = typeof WA_DEFAULTS
const PROVIDERS = [
  { value: 'none', label: 'Not connected' },
  { value: 'greenapi', label: 'Green API (scan the QR here, like YDL)' },
  { value: 'ultramsg', label: 'UltraMsg (scan the QR in UltraMsg)' },
  { value: 'cloud_api', label: 'WhatsApp Business Cloud API (official, by Meta)' },
]
export const useWhatsApp = () => useMessageSettings('whatsapp', WA_DEFAULTS)

// Meta's message templates (part 47) --------------------------------------------------------------------------
const STATUS: Record<string, [string, string]> = {
  APPROVED: ['Approved', 'chip-green'], PENDING: ['Waiting for Meta', 'chip-amber'], IN_APPEAL: ['In appeal', 'chip-amber'], NOT_SENT: ['Not sent yet', 'chip-muted'],
  REJECTED: ['Rejected', 'chip-red'], ERROR: ['Not accepted', 'chip-red'], PAUSED: ['Paused by Meta', 'chip-amber'], DISABLED: ['Disabled by Meta', 'chip-red'],
}
function MetaTemplates({ studioId }: { studioId: string }) {
  const toast = useToast()
  const qc = useQueryClient()
  const q = useQuery({ queryKey: ['wa-templates', studioId], queryFn: () => waTemplates(studioId, true), refetchInterval: 120_000 })
  const create = useMutation({
    mutationFn: () => waTemplatesCreate(studioId),
    onSuccess: (d) => { qc.setQueryData(['wa-templates', studioId], d); toast(d.sent ? `${d.sent} template${d.sent === 1 ? '' : 's'} sent to Meta for review` : 'Meta already has every template') },
    onError: (e: Error) => toast(e.message),
  })
  const check = useMutation({
    mutationFn: () => waTemplates(studioId, true),
    onSuccess: (d) => { qc.setQueryData(['wa-templates', studioId], d); toast(d.error ? 'Meta couldn’t be asked' : 'Approval checked') },
  })
  const d = q.data
  const list = d?.templates ?? []
  const approved = list.filter((t) => t.status === 'APPROVED').length
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="wa-templates" data-meta-templates>
      <h2 id="wa-templates" className="m-0 text-[17px] font-bold">Message templates</h2>
      <p className="m-0 text-[14px] text-muted">
        Meta delivers automatic messages only as templates it has approved. Each message the app sends on its own has one: {approved} of {list.length} approved.
        Until a template is approved, its messages wait in the queue (codes are skipped, so nobody is stopped). Messages you type go as they are, and Meta delivers
        those only within 24 hours of the client’s last message to the gym.
      </p>
      {d && !d.waba && <Notice>Save the WhatsApp Business Account ID above first.</Notice>}
      {d?.error && <Notice tone="error">Meta couldn’t be asked: {d.error}</Notice>}
      <div className="flex flex-wrap gap-2">
        <button type="button" className="btn-gold btn-sm" disabled={!d?.waba || create.isPending} onClick={() => create.mutate()} data-send-templates>
          {create.isPending ? 'Sending…' : 'Send the templates to Meta'}</button>
        <button type="button" className="btn btn-sm" disabled={!d?.waba || check.isPending} onClick={() => check.mutate()}>Check approval</button>
      </div>
      {q.isLoading ? <p className="m-0 text-[13px] text-muted">Loading…</p> : (
        <ul className="m-0 flex list-none flex-col gap-2 p-0">
          {list.map((t) => {
            const [label, chip] = STATUS[t.status] ?? [t.status, 'chip-muted']
            return (
              <li key={t.name} className="rounded-xl border border-line p-3" data-template={t.name}>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="text-[14px] font-semibold">{t.for}</span>
                  <span className={`chip ${chip}`} data-template-status={t.status}>{label}</span>
                </div>
                <p className="m-0 mt-1 text-[12px] text-muted">{t.category === 'AUTHENTICATION' ? 'Meta’s own words: “123456 is your verification code. For your security, do not share this code.” with a Copy code button. Expires in 10 minutes.' : t.body}</p>
                <p className="m-0 mt-1 text-[11px] text-muted">{t.name} · {t.category.toLowerCase()}{t.checked ? ` · checked ${fmtDateTime(t.checked)}` : ''}</p>
                {t.reason && <p className="m-0 mt-1 text-[12px] text-red">{t.reason}</p>}
              </li>
            )
          })}
        </ul>
      )}
    </section>
  )
}

// QR Manager ------------------------------------------------------------------------------------------
export function QrManager() {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const { data: studio } = useStudio()
  const wa = useWhatsApp()
  const owner = me.role === 'owner'
  const stats = useQuery({ queryKey: ['message-stats', me.studioId, 'whatsapp'], queryFn: () => messageStats(me.studioId, 'whatsapp') })
  const [conn, setConn] = useState<{ provider: string; instance_id: string; number: string; api_url: string; waba_id: string } | null>(null)
  const c = conn ?? { provider: wa.provider, instance_id: wa.instance_id ?? '', number: wa.number ?? '', api_url: wa.api_url ?? '', waba_id: wa.waba_id ?? '' }
  const [test, setTest] = useState({ cc: '91', mobile: '', body: 'Test message from Shaan Fitness.' })
  const [testId, setTestId] = useState<string | null>(null)
  const scope = useMutation({
    mutationFn: (v: 'website' | 'app' | 'all') => saveMessageSettings(me.studioId, 'whatsapp', { send_scope: v }),
    onSuccess: async () => { await qc.invalidateQueries({ queryKey: ['studio'] }); toast('Saved') },
    onError: (e: Error) => toast(e.message),
  })
  const save = useMutation({
    mutationFn: () => saveMessageSettings(me.studioId, 'whatsapp', { provider: c.provider, instance_id: c.instance_id.trim() || null, number: c.number.trim() || null,
      ...(c.provider === 'greenapi' ? { api_url: c.api_url.trim() || null } : {}), ...(c.provider === 'cloud_api' ? { waba_id: c.waba_id.replace(/\D/g, '') || null } : {}) }),
    onSuccess: async () => { await qc.invalidateQueries({ queryKey: ['studio'] }); setConn(null); toast('WhatsApp connection saved') },
    onError: (e: Error) => toast(e.message),
  })
  const send = useMutation({
    mutationFn: () => sendTestMessage(me.studioId, 'whatsapp', `${test.cc}${test.mobile}`, test.body),
    onSuccess: (id) => { setTestId(id); qc.invalidateQueries({ queryKey: ['messages'] }); qc.invalidateQueries({ queryKey: ['message-stats'] }) },
    onError: (e: Error) => toast(e.message),
  })
  if (!studio) return <Loading />
  const connected = wa.provider !== 'none'
  const meta = c.provider === 'cloud_api'
  return (
    <>
      <PageHeader title={wa.provider === 'cloud_api' ? 'WhatsApp (Meta, official)' : 'Unofficial WhatsApp Services'} sub={studioLine(studio)} />
      <div className="flex max-w-[960px] flex-col gap-4 px-5 pt-5 pb-10 lg:px-8">
        {wa.provider !== 'cloud_api' && <Notice tone="warn">DISCLAIMER: A QR-linked WhatsApp is an unofficial service run by a third-party vendor. Use it for transactional alerts only (bills, reminders, birthdays), not for promotions, or WhatsApp may block the number. Meta’s official Cloud API (choose it below) can’t get the number blocked.</Notice>}
        <section className="card flex flex-col gap-2 p-5">
          <h2 className="m-0 text-[17px] font-bold">{connected ? 'WhatsApp Connected' : 'WhatsApp Not Connected'}</h2>
          <p className="m-0 text-[14px] text-muted">{connected
            ? `Service: ${PROVIDERS.find((p) => p.value === wa.provider)?.label}${wa.number ? ` · Number: ${wa.number}` : ''}`
            : 'Automatic messages (birthdays, expiry reminders, bills, new enquiries) are being prepared and wait in the queue until a WhatsApp number is linked.'}</p>
          <p className="m-0 text-[13px] text-muted">{stats.data ? `${stats.data.queued} message${stats.data.queued === 1 ? '' : 's'} waiting to send.` : ''}</p>
        </section>
        <section className="card flex flex-col gap-4 p-5" aria-labelledby="wa-connect">
          <h2 id="wa-connect" className="m-0 text-[17px] font-bold">How to Connect</h2>
          {meta ? (
            <ol className="m-0 flex flex-col gap-1.5 pl-5 text-[14px]" data-meta-steps>
              <li>In Meta (developers.facebook.com › My Apps), make a Business app and add the WhatsApp product. Add the gym’s number for the Cloud API and verify it by SMS or call.</li>
              <li>From WhatsApp › API Setup, copy the <b>Phone number ID</b> and the <b>WhatsApp Business Account ID</b>, and paste them below. Save.</li>
              <li>In Meta Business Settings › System users, make a system user (Admin), add the app and the WhatsApp account to it, and generate a <b>permanent token</b> with whatsapp_business_messaging and whatsapp_business_management. Paste it in Service token below (stored privately, never shown again).</li>
              <li>Add a payment method in Meta (WhatsApp Manager › Payment settings), then press <b>Send the templates to Meta</b> under Message templates. Meta reviews them, usually within minutes to a day.</li>
              <li>Once they show Approved, messages that were waiting go out within a minute. Send a test below.</li>
            </ol>
          ) : (
            <ol className="m-0 flex flex-col gap-1.5 pl-5 text-[14px]">
              <li>Make a Green API account (green-api.com) and create an instance. Copy its idInstance, apiTokenInstance and API URL.</li>
              <li>Choose Green API below, paste the instance ID and API URL, save, then save the token. The token is stored privately and never shown again.</li>
              <li>A QR appears under “Link the gym’s WhatsApp”. On the gym’s phone: WhatsApp › Linked devices › Link a device, and scan it.</li>
              <li>Send a test message below, and check Messages History.</li>
            </ol>
          )}
          {!owner ? <Notice>Only the owner can connect or change the WhatsApp service.</Notice> : (
            <>
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
                <Field label="WhatsApp service" id="wa-provider">
                  <Select id="wa-provider" value={c.provider} onChange={(v) => setConn({ ...c, provider: v })} options={PROVIDERS} />
                </Field>
                <Field label={meta ? 'Phone number ID' : 'Instance ID'} id="wa-instance">
                  <TextInput id="wa-instance" value={c.instance_id} onChange={(v) => setConn({ ...c, instance_id: v })} placeholder={meta ? 'e.g. 106540352242922' : 'e.g. instance12345'} />
                </Field>
                {meta && (
                  <Field label="WhatsApp Business Account ID" id="wa-waba">
                    <TextInput id="wa-waba" inputMode="numeric" value={c.waba_id} onChange={(v) => setConn({ ...c, waba_id: v })} placeholder="e.g. 102290129340398" />
                  </Field>
                )}
                <Field label="Gym WhatsApp number" id="wa-number">
                  <TextInput id="wa-number" type="tel" value={c.number} onChange={(v) => setConn({ ...c, number: v })} placeholder="+91 …" />
                </Field>
                {c.provider === 'greenapi' && (
                  <Field label="API URL (Green API)" id="wa-api" hint="As Green API shows it for the instance, e.g. https://7103.api.greenapi.com">
                    <TextInput id="wa-api" value={c.api_url} onChange={(v) => setConn({ ...c, api_url: v })} placeholder="https://api.green-api.com" plain />
                  </Field>
                )}
              </div>
              <button type="button" className="btn-gold self-start px-6" disabled={save.isPending || !conn} onClick={() => save.mutate()}>Save connection</button>
              <SecretField label="Service token" secretKey="whatsapp_token" hint="From the service's dashboard (UltraMsg: Token; Green API: apiTokenInstance; Cloud API: a permanent access token)." />
              <p className="m-0 text-[12px] text-muted">Once connected, waiting messages go out within a minute. A message that waited more than 2 days is not sent by itself (resend it from Messages History if it still matters).</p>
            </>
          )}
        </section>
        {owner && connected && wa.provider !== 'cloud_api' && <LinkWhatsApp studioId={me.studioId} />}
        {owner && wa.provider === 'cloud_api' && <MetaTemplates studioId={me.studioId} />}
        <ByHandPanel studioId={me.studioId} compact />
        <section className="card flex flex-col gap-3 p-5" aria-labelledby="wa-scope">
          <h2 id="wa-scope" className="m-0 text-[17px] font-bold">Messages this app sends</h2>
          <RadioGroup name="wa-scope-choice" legend="Send automatically" value={wa.send_scope} onChange={(v) => owner && scope.mutate(v as 'website' | 'app' | 'all')}
            options={[
              { value: 'app', label: 'This app’s messages: receipts for every bill made here (with the client’s receipt link), welcomes for every enquiry added here, payments, login links. YDL keeps sending the daily reminders until switch day.' },
              { value: 'all', label: 'All automatic messages: this app’s, plus birthdays, renewal, expiry and balance reminders and “we miss you” (once YDL is switched off)' },
              { value: 'website', label: 'Website messages only: receipts for online payments, welcomes for website enquiries (YDL sends the rest)' },
            ]} />
          <p className="m-0 text-[12px] text-muted">{owner ? 'Messages you send by hand (tests, bulk, to one client) always go.' : 'Only the owner changes this.'} Emails follow the same choice.</p>
        </section>
        <section className="card flex flex-col gap-4 p-5" aria-labelledby="wa-test">
          <h2 id="wa-test" className="m-0 text-[17px] font-bold">Test Functionality</h2>
          <div className="grid grid-cols-[90px_1fr] gap-3">
            <Field label="Code" id="wa-cc"><TextInput id="wa-cc" inputMode="numeric" value={test.cc} onChange={(v) => setTest({ ...test, cc: v.replace(/\D/g, '') })} /></Field>
            <Field label="Mobile Number" id="wa-mobile"><TextInput id="wa-mobile" type="tel" inputMode="tel" value={test.mobile} onChange={(v) => setTest({ ...test, mobile: v })} placeholder="98480 12345" /></Field>
          </div>
          <Field label="Message Content" id="wa-body"><TextArea id="wa-body" value={test.body} onChange={(v) => setTest({ ...test, body: v })} /></Field>
          <button type="button" className="btn-gold self-start px-6" disabled={send.isPending || !test.mobile.trim()} onClick={() => send.mutate()}>Send Test Message</button>
          <SendResult id={testId} />
        </section>
        <section className="card flex flex-col gap-2 p-5">
          <h2 className="m-0 text-[17px] font-bold">Knowledge Base</h2>
          <ul className="m-0 flex flex-col gap-1 pl-5 text-[14px] text-muted">
            <li>Keep the linked phone charged and online; WhatsApp unlinks devices that stay offline for about 14 days.</li>
            <li>Failed messages are retried automatically a few hours later when “Auto Resend” is on (WhatsApp Settings).</li>
            <li>The official Cloud API needs Meta business verification and approved templates, but the number can’t be blocked for using it.</li>
          </ul>
        </section>
      </div>
    </>
  )
}

// Link the gym's WhatsApp: the service's QR, shown here and refreshed, until the gym's phone has scanned it.
function LinkWhatsApp({ studioId }: { studioId: string }) {
  const [tick, setTick] = useState(0)
  const q = useQuery({ queryKey: ['wa-link', studioId, tick], queryFn: () => whatsappLinkStatus(studioId), retry: false, staleTime: 0 })
  const s = q.data
  const fault = useQuery({ queryKey: ['wa-fault', studioId, tick], queryFn: () => whatsappFault(studioId), retry: false })
  const waiting = !s || ['qr', 'waiting'].includes(s.state)
  useEffect(() => {
    if (!waiting) return
    const t = window.setTimeout(() => setTick((n) => n + 1), s?.state === 'qr' ? 5000 : 4000)
    return () => window.clearTimeout(t)
  }, [waiting, s?.state, q.dataUpdatedAt])
  return (
    <section className="card flex flex-col gap-3 p-5" aria-labelledby="wa-link" aria-live="polite">
      <h2 id="wa-link" className="m-0 text-[17px] font-bold">Link the gym’s WhatsApp</h2>
      {q.isLoading && !s ? <p className="m-0 text-[14px] text-muted">Asking the WhatsApp service…</p>
        : q.error ? <Notice tone="error">{(q.error as Error).message}</Notice>
        : s?.state === 'connected' ? <Notice tone="success">The gym’s WhatsApp is linked. Receipts, codes and reminders go out from it.</Notice>
        : s?.state === 'qr' && s.qr_png ? (
          <div className="flex flex-wrap items-start gap-5">
            <img src={`data:image/png;base64,${s.qr_png}`} alt="WhatsApp link QR" width={240} height={240} className="rounded-xl bg-white p-2" data-wa-qr />
            <ol className="m-0 flex max-w-[360px] flex-col gap-1.5 pl-5 text-[14px]">
              <li>Open WhatsApp (or WhatsApp Business) on the gym’s phone.</li>
              <li>Settings › Linked devices › Link a device.</li>
              <li>Point the phone at this QR. It refreshes by itself every few seconds.</li>
            </ol>
          </div>
        )
        : s?.state === 'elsewhere' ? <Notice>{s.note}. Scan the QR in UltraMsg’s dashboard{s.url ? <>: <a href={s.url} target="_blank" rel="noreferrer">open UltraMsg</a></> : ''}.</Notice>
        : s?.state === 'official' ? <Notice>Meta’s Cloud API doesn’t use a QR: the number is linked in Meta’s Business Manager.</Notice>
        : <Notice tone={s?.state === 'error' ? 'error' : undefined}>{s?.note ?? 'Save the service, instance ID and token above.'}</Notice>}
      {fault.data?.down && (
        <Notice tone="error">
          <span className="block font-semibold">Messages aren’t going out (since {fmtDateTime(fault.data.since)}, last tried {fmtDateTime(fault.data.last_at)}).</span>
          <span className="block">{plainWaError(fault.data.error)}</span>
          <span className="mt-1 block text-[13px]">Meanwhile the website lets new clients book without a WhatsApp code, and password resets go by email where the client has one.</span>
        </Notice>
      )}
      {!waiting && s?.state !== 'connected' && <button type="button" className="btn btn-sm self-start" onClick={() => setTick((n) => n + 1)}>Check again</button>}
    </section>
  )
}

// WhatsApp Settings --------------------------------------------------------------------------------------
type Bool = 'birthday' | 'balance_due' | 'on_expiry' | 'before_expiry' | 'after_expiry' | 'irregular' | 'on_enquiry' | 'on_bill' | 'on_paid_balance' | 'auto_resend' | 'internationalization' | 'customized_bill'
type Text = 'birthday_template' | 'irregular_template' | 'enquiry_template' | 'customized_bill_template' | 'suffix_bill' | 'suffix_before_expiry' | 'suffix_after_expiry' | 'suffix_on_expiry' | 'suffix_balance_due' | 'suffix_paid_balance'

export function WhatsAppSettings() {
  const { data: studio } = useStudio()
  const wa = useWhatsApp()
  if (!studio) return <Loading />
  return <WaSettingsForm key={studio.id} initial={wa} sub={studioLine(studio)} />
}

function WaSettingsForm({ initial, sub }: { initial: WaSettings; sub: string }) {
  const me = useMe()
  const toast = useToast()
  const qc = useQueryClient()
  const [f, setF] = useState(initial)
  const save = useMutation({
    mutationFn: () => {
      const { provider: _p, instance_id: _i, number: _n, send_scope: _s, api_url: _a, ...rest } = f
      return saveMessageSettings(me.studioId, 'whatsapp', { ...rest, before_expiry_days: Number(f.before_expiry_days), after_expiry_days: Number(f.after_expiry_days), irregular_days: Number(f.irregular_days) })
    },
    onSuccess: async () => { await qc.invalidateQueries({ queryKey: ['studio'] }); toast('WhatsApp settings saved') },
    onError: (e: Error) => toast(e.message),
  })
  const check = (k: Bool, label: string) => <Checkbox key={k} id={`wa-${k}`} checked={!!f[k]} onChange={(v) => setF({ ...f, [k]: v })} label={label} />
  const text = (k: Text, label: string, hint: string, placeholder?: string) => (
    <Field key={k} label={label} id={`wa-${k}`} hint={hint}><TextArea id={`wa-${k}`} rows={k.endsWith('template') ? 4 : 2} value={String(f[k] ?? '')} onChange={(v) => setF({ ...f, [k]: v })} placeholder={placeholder} /></Field>
  )
  const days = (k: 'before_expiry_days' | 'after_expiry_days' | 'irregular_days', label: string) => (
    <Field label={label} id={`wa-${k}`}><TextInput id={`wa-${k}`} type="number" inputMode="numeric" value={String(f[k])} onChange={(v) => setF({ ...f, [k]: v as unknown as number })} className="w-24" /></Field>
  )
  const suffixTip = 'The Suffix message will be appended immediately after the system prefix in the final WhatsApp message.'
  return (
    <>
      <PageHeader title="WhatsApp Settings" sub={sub} actions={<button type="button" className="btn-gold min-h-10 px-6" disabled={save.isPending} onClick={() => save.mutate()}>Save WhatsApp Settings</button>} />
      <div className="flex max-w-[960px] flex-col gap-4 px-5 pt-5 pb-10 lg:px-8">
        <p className="m-0 text-[14px] text-muted">Manage automated WhatsApp triggers, templates, and delivery preferences.</p>
        <section className="card flex flex-col gap-2 p-5">
          <h2 className="eyebrow">Scheduled Automatic Messages</h2>
          <div className="grid gap-x-6 sm:grid-cols-2">
            {check('birthday', 'Birthday 04:00 AM')}{check('balance_due', 'Balance Due 05:00 AM')}{check('on_expiry', 'On Expiry 08:00 AM')}
            {check('before_expiry', 'Before Expiry 06:00 AM')}{check('after_expiry', 'After Expiry 07:00 AM')}{check('irregular', 'Irregular Members 08:00 AM')}
          </div>
          <div className="mt-2 flex flex-wrap gap-4">
            {days('before_expiry_days', 'Days before expiry')}{days('after_expiry_days', 'Days after expiry')}{days('irregular_days', 'Irregular after (days absent)')}
          </div>
          <p className="m-0 text-[12px] text-muted">Balance Due goes on the payment date set on the bill (or a week after the bill), then every 7 days while a balance remains.</p>
        </section>
        <section className="card flex flex-col gap-2 p-5">
          <h2 className="eyebrow">Event Triggered Messages</h2>
          <div className="grid gap-x-6 sm:grid-cols-3">{check('on_enquiry', 'Enquiry')}{check('on_bill', 'Subscription Bill')}{check('on_paid_balance', 'Paid Balance')}</div>
        </section>
        <section className="card flex flex-col gap-2 p-5">
          <h2 className="eyebrow">Important WhatsApp Settings</h2>
          <div className="grid gap-x-6 sm:grid-cols-3">{check('auto_resend', 'Auto Resend')}{check('internationalization', 'Internationalization')}{check('customized_bill', 'Customized Bill Message')}</div>
        </section>
        <section className="card flex flex-col gap-3 p-5">
          <RadioGroup name="wa-salutation" legend="Customer Salutation" value={f.salutation} onChange={(v) => setF({ ...f, salutation: v })}
            options={['Dear', 'Hello', 'Respected', 'Hi', 'Hey', 'Greetings'].map((v) => ({ value: v, label: v }))} />
          <p className="m-0 text-[12px] text-muted">Tip: This will be added to all templates.</p>
        </section>
        <section className="card flex flex-col gap-4 p-5">
          {text('birthday_template', 'Birthday Template', 'Leave empty to send the standard birthday wish.', 'Happy Birthday {cust_first_name} {cust_last_name} from {fitness_center_name} Family.')}
          {text('irregular_template', 'Irregular Members Template', 'Leave empty to send the standard message.', 'Hi {cust_first_name} {cust_last_name}, \n\nIt has been long time you have visited our center. \n\nPlease visit us and let us restart this wonderful journey together - {fitness_center_name}')}
          {text('enquiry_template', 'New Enquiry Welcome Message Template', 'Leave empty to send the standard welcome.', 'Hi {cust_first_name} {cust_last_name},\n\nWelcome to {fitness_center_name}!\n\nCall: {fitness_center_phone}\nWeb: {website_url}')}
          {text('customized_bill_template', 'Fully Customized Bill Creation Template', 'Used when “Customized Bill Message” is on. Also: {membership}, {total_amount}, {start_date}, {end_date}, {balance_amount}, {receipt_link}.',
            'Dear {cust_first_name} {cust_last_name}, Thanking you for subscribing {membership} for Rs. {total_amount}. Your subscription duration is between {start_date} - {end_date}.')}
          {text('suffix_bill', 'Subscription Bill Creation Message', suffixTip)}
          {text('suffix_before_expiry', 'Before Expiry Message', suffixTip)}
          {text('suffix_after_expiry', 'After Expiry Message', suffixTip)}
          {text('suffix_on_expiry', 'On Day Of Expiry Message', suffixTip)}
          {text('suffix_balance_due', 'Renewal Balance Due Message', suffixTip)}
          {text('suffix_paid_balance', 'Balance Paid Message', suffixTip)}
        </section>
        <button type="button" className="btn-gold self-start px-8" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save WhatsApp Settings'}</button>
      </div>
    </>
  )
}

// Messages History -----------------------------------------------------------------------------------------
export function WhatsAppHistory() {
  const wa = useWhatsApp()
  return <MessageHistory channel="whatsapp" title="Unofficial WhatsApp Message History" connected={wa.provider !== 'none'} />
}

