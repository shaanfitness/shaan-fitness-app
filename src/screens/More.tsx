import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { ROLE_LABEL, useAuth, useMe } from '../auth'
import { usePlans, useStudio } from '../db/studio'
import { useSwitches } from '../lib/switches'
import { useTrainsOnline } from '../db/healthCheck'
import { money } from '../lib/format'
import { setLanguage } from '../i18n'
import { CLIENT_LOOKS, LOOKS, useClientLook, type ClientLookId } from '../looks/look'
import { ClientLookPicker } from '../looks/ClientLookPicker'
import { LookPicker } from '../looks/LookPicker'
import { useMyLook } from '../looks/useMyLook'
import { GROUP_LABEL, THEMES, groupOf, useTheme, type ThemeGroup, type ThemeId } from '../theme'
import { useToast } from '../components/toast'
import { Avatar, Icon, PageHeader, Section, Sheet } from '../components/ui'
import { useOpenAs } from '../components/AppShell'
import { DoorScanner } from '../components/DoorScanner'
import { MyBookingLink } from '../components/BookingLinks'
import { PartnerCard } from '../components/PartnerCard'
import { haptic, hapticsOn, setHaptics } from '../lib/haptics'
import { PushSettings } from '../components/PushCard'

// Profile and settings: language, look, the studio's default looks and rules, sign out.
export default function More() {
  const me = useMe()
  const [scan, setScan] = useState(false)
  const { signOut } = useAuth()
  const openAs = useOpenAs()
  const toast = useToast()
  const { t, i18n } = useTranslation()
  const isMember = me.role === 'member'
  const { data: studio } = useStudio()
  const { data: plans } = usePlans()
  const { theme, personal, defaults, setPersonal, setDefault, clientLook, setClientDefault } = useTheme()
  const mine = useClientLook(clientLook)
  const look = useMyLook()
  const [buzz, setBuzz] = useState(hapticsOn)
  const s = studio?.settings
  const save = (p: Promise<void>, msg: string) => p.then(() => toast(msg)).catch((e: Error) => toast(e.message))
  // Member menu entries the gym's App Settings › On/Off Permission switch on.
  const sw = useSwitches()
  const on = (k: string, fallback = true) => sw.app(k, fallback)
  // Clients who train online (part 90): online training first; nothing that's about coming to the studio (attendance,
  // classes, appointments, the studio's plans and trainers, gym traffic), and a way to choose the studio.
  const online = useTrainsOnline(isMember)
  const studioOnly = new Set(['/app/attendance', '/app/book', '/app/appointments', '/app/plans', '/app/coaches', '/app/traffic'])
  const health = ([
    ...(on('allow_workout') || sw.diet ? [['/app/analysis', t('analysis.title'), 'chart']] : []),
    ...(sw.workout || sw.diet ? [['/app/free-plans', t('free.title'), 'dumbbell']] : []),
    ...(on('allow_recipes') ? [['/app/recipes', t('recipes.title'), 'plate']] : []),
    ...(on('show_diary') ? [['/app/diary', t('diary.title'), 'edit']] : []),
    ['/app/health-check', t('hc.open'), 'heart'],
    ['/app/upgrade', t('up.title'), 'sparkle'],
    ...(on('is_online_training', false) && !online ? [['/app/online', t('onl.menu'), 'globe']] : []),
    ...(sw.diet ? [['/app/recipe-maker', t('rm.title'), 'plate']] : []),
    ...(sw.workout ? [['/app/train', t('train.title'), 'bolt']] : []),
    ...(on('allow_ydl_articles') ? [['/app/articles', t('articles.title'), 'doc']] : []),
    ['/app/library', t('lib.title'), 'play'],
    ['/app/tools', t('tools.title'), 'sparkle'],
  ] as [string, string, string][])

  return (
    <>
      <PageHeader title={isMember ? t('nav.profile') : 'Settings'} />
      <Section>
        <div className="card flex items-center gap-4 p-4">
          <Avatar name={me.name} size={52} gold />
          <div className="min-w-0 flex-1"><div className="text-[17px] font-bold">{me.name}</div><div className="text-[13px] text-muted">{ROLE_LABEL[me.role]}{me.email ? ` · ${me.email}` : ''}</div></div>
        </div>
        {me.roles.length > 1 && (
          <div className="flex flex-wrap gap-2">
            {me.roles.map((r) => (
              <button key={r.role} type="button" aria-pressed={r.role === me.role} onClick={() => openAs(r.role)}
                className={`min-h-11 rounded-xl border px-4 text-[13px] font-semibold ${r.role === me.role ? 'border-gold bg-gold text-on-gold' : 'border-line text-ink'}`}>
                Open as {ROLE_LABEL[r.role]}
              </button>
            ))}
          </div>
        )}
      </Section>

      {!isMember && me.studioId && (
        <Section>
          <button type="button" className="btn max-w-[320px] justify-start" onClick={() => setScan(true)}><Icon name="qr" size={18} />{t('door.scan')}</button>
          <MyBookingLink studioId={me.studioId} />
        </Section>
      )}
      <Sheet open={scan} onClose={() => setScan(false)} title={t('door.scan')}>{scan && <DoorScanner onClose={() => setScan(false)} />}</Sheet>
      {isMember && <PartnerCard className="px-5 pt-1 lg:px-0" />}

      {isMember && (
        <Section>
          <nav aria-label={t('nav.more')} className="card flex flex-col">
            {([...(online ? [['/app/online', t('onl.menu'), 'globe'], ['/app?studio=1', t('onl.studioTitle'), 'dumbbell']] : []),
              ...(on('show_my_subscriptions') ? [['/app/memberships', t('account.memberships'), 'receipt']] : []),
              ...(on('is_attendance_report_visible', false) ? [['/app/attendance', t('account.attendance'), 'calendar']] : []), ['/app/notifications', t('app.notifications'), 'bell'],
              ['/app/track', t('track.title'), 'heart'], ...health, ['/app/community', t('community.title'), 'people'],
              ...(on('show_class') ? [['/app/book', t('times.title'), 'clock']] : []), ['/app/challenges', t('community.challenges'), 'trophy'],
              ...(on('allow_ecommerce') ? [['/app/store', t('shop.title'), 'receipt']] : []), ['/app/wallet', t('wallet.title'), 'rupee'],
              ...(on('show_appointment', false) ? [['/app/appointments', t('appt.title'), 'clock']] : []),
              ['/app/notices', t('app.notices'), 'doc'], ['/app/rules', t('app.rules'), 'doc'],
              ...(on('show_browse_planoption') && on('show_membership_plans') ? [['/app/plans', t('app.plans'), 'list']] : []),
              ...(on('is_allow_PT') ? [['/app/coaches', t('app.coaches'), 'person']] : []),
              ...(on('can_refer_friend') ? [['/app/refer', t('refer.title'), 'userPlus']] : []),
              ...(sw.traffic ? [['/app/traffic', t('traffic.title'), 'chart']] : []), ['/app/videos', t('help.videos'), 'help'], ['/app/feedback', t('app.feedback'), 'chat'], ['/app/contact', t('app.contact'), 'phone']] as [string, string, string][])
              .filter(([to]) => !online || !studioOnly.has(to))
              .map(([to, label, icon]) => (
              <Link key={to} to={to} className="row text-ink no-underline hover:text-gold"><Icon name={icon} size={20} /><span className="flex-1 text-[15px] font-semibold">{label}</span><Icon name="chevronRight" size={16} /></Link>
            ))}
          </nav>
        </Section>
      )}

      <Section title={t('common.language')} id="lang-h">
        <div role="radiogroup" aria-labelledby="lang-h" className="grid max-w-[420px] grid-cols-2 gap-2.5">
          {(['en', 'te'] as const).map((l) => (
            <button key={l} type="button" role="radio" aria-checked={i18n.language === l} onClick={() => setLanguage(l)}
              className={`min-h-12 rounded-[14px] border text-[14px] font-semibold ${i18n.language === l ? 'border-gold bg-gold text-on-gold' : 'border-line text-ink'}`}>{l === 'en' ? 'English' : 'తెలుగు'}</button>
          ))}
        </div>
      </Section>

      <Section title="Look" id="look-h">
        {me.role !== 'member' && (
          <div className="card flex max-w-[560px] flex-wrap items-center justify-between gap-3 p-4" data-more-look>
            <span className="min-w-0 flex-1 text-[14px]"><strong className="block text-[16px]">{LOOKS.find((l) => l.id === look)?.name}</strong>{look === 'classic' ? 'Classic wears the colours you pick below.' : 'On every page. The colours below are for Classic.'}</span>
            <LookPicker look={look}>Change</LookPicker>
          </div>
        )}
        {me.role === 'member' && <><ClientLookPicker look={mine} /><p className="m-0 text-[13px] text-muted">{t('spot.lookHint')}</p></>}
        {(me.role !== 'member' || mine === 'classic') && <div role="radiogroup" aria-labelledby="look-h" className="grid max-w-[560px] grid-cols-3 gap-2.5">
          {(Object.keys(THEMES) as ThemeId[]).map((id) => {
            const th = THEMES[id]
            const on = theme === id
            return (
              <button key={id} type="button" role="radio" aria-checked={on} onClick={() => save(setPersonal(id), 'Look saved')}
                className={`flex flex-col overflow-hidden rounded-2xl border-2 text-left ${on ? 'border-gold' : 'border-line'}`}>
                <span aria-hidden="true" className="flex h-[92px] flex-col justify-between p-2.5" style={{ background: th.ground }}>
                  <span className="text-[19px] leading-none" style={{ fontFamily: th.font, color: th.ink, fontWeight: id === 'club' ? 800 : id === 'clinic' ? 600 : 500, fontStyle: id === 'club' ? 'italic' : undefined }}>Aa</span>
                  <span className="flex flex-col gap-1.5 rounded-lg p-1.5" style={{ background: th.surface, border: `1px solid ${id === 'clinic' ? '#E1E6EB' : id === 'club' ? '#22304D' : '#26262C'}` }}>
                    <span className="h-1.5 w-3/5 rounded-full" style={{ background: th.ink, opacity: 0.5 }} />
                    <span className="h-3 rounded-[5px]" style={{ background: th.accent }} />
                  </span>
                </span>
                <span className="flex flex-col gap-0.5 bg-surface px-2.5 py-2">
                  <span className="text-[12px] leading-tight font-bold">{th.name}</span>
                  <span className="text-[11px] leading-tight text-muted">{th.note}</span>
                </span>
              </button>
            )
          })}
        </div>}
        {personal && (me.role !== 'member' || mine === 'classic') && (
          <button type="button" className="self-start text-[13px] font-semibold text-gold" onClick={() => save(setPersonal(null), 'Using the studio default')}>
            Use the studio's default ({THEMES[defaults[groupOf(me.role)]].name})
          </button>
        )}
      </Section>

      <Section title={t('haptics.title')} id="haptics-h">
        <label className="flex max-w-[560px] items-center justify-between gap-4 rounded-2xl border border-line p-4">
          <span className="flex flex-col gap-0.5">
            <span className="text-[15px] font-semibold">{t('haptics.label')}</span>
            <span className="text-[13px] text-muted">{t('haptics.note')}</span>
          </span>
          <input type="checkbox" role="switch" className="h-6 w-6 flex-none accent-[var(--color-gold)]" checked={buzz} data-haptic="off"
            onChange={(e) => { setHaptics(e.target.checked); setBuzz(e.target.checked); if (e.target.checked) haptic('success') }} />
        </label>
      </Section>

      <Section title={t('push.title')} id="push-h">
        <PushSettings role={me.role} />
      </Section>

      {me.role === 'owner' && (
        <Section title="Default look for each login" id="defaults-h">
          <p className="m-0 text-[13px] text-muted">New people start with these. Everyone can still pick their own look.</p>
          <div className="card max-w-[640px] overflow-hidden">
            {(Object.keys(GROUP_LABEL) as ThemeGroup[]).map((g) => (
              <div key={g} className="row flex-wrap">
                <label htmlFor={`def-${g}`} className="min-w-[140px] flex-1 text-[14px] font-semibold">{GROUP_LABEL[g]}</label>
                <select id={`def-${g}`} className="input h-11 w-auto min-w-[170px]" value={defaults[g]} onChange={(e) => save(setDefault(g, e.target.value as ThemeId), 'Default look saved')}>
                  {(Object.keys(THEMES) as ThemeId[]).map((id) => <option key={id} value={id}>{THEMES[id].name}</option>)}
                </select>
              </div>
            ))}
            <div className="row flex-wrap">
              <label htmlFor="def-client" className="min-w-[140px] flex-1 text-[14px] font-semibold">Client app<span className="block text-[12px] font-normal text-muted">Classic wears the Members colours above.</span></label>
              <select id="def-client" className="input h-11 w-auto min-w-[170px]" value={clientLook ?? 'classic'} onChange={(e) => save(setClientDefault(e.target.value as ClientLookId), 'Client app look saved')}>
                {CLIENT_LOOKS.map((l) => <option key={l.id} value={l.id}>{t(`spot.look.${l.id}`)}</option>)}
              </select>
            </div>
          </div>
        </Section>
      )}

      {me.role === 'owner' && s && (
        <Section title="Studio rules" id="rules-h">
          <p className="m-0 text-[13px] text-muted">Every rule is a setting. The settings pages (plans, invoices and receipts, freezes) come next; <Link to="/settings/lists">dropdown lists</Link> are editable now.</p>
          <div className="card max-w-[720px] overflow-hidden text-[14px]">
            {plans?.map((p) => <div key={p.id} className="row"><span className="flex-1">{p.name}</span><span className="text-muted">{money(p.total_price)} · {p.session_count ?? 'unlimited'} sessions · {p.tenure_value} {p.tenure_unit}</span></div>)}
            <div className="row"><span className="flex-1">Invoice numbers</span><span className="text-muted">{s.invoice.prefix}0001, restart every {s.invoice.restart}</span></div>
            <div className="row"><span className="flex-1">Receipt numbers</span><span className="text-muted">{s.receipt.prefix}0001, restart every {s.receipt.restart}</span></div>
            <div className="row"><span className="flex-1">Member and enquiry codes</span><span className="text-muted">{s.member_code.prefix}0001 · {s.enquiry_code.prefix}0001</span></div>
            <div className="row"><span className="flex-1">GST</span><span className="text-muted">{s.gst.enabled ? `${s.gst.rate}%` : 'Off (not registered)'}</span></div>
            <div className="row"><span className="flex-1">About to expire</span><span className="text-muted">{s.about_to_expire_days} days before the end date</span></div>
          </div>
        </Section>
      )}

      <Section>
        <button type="button" className="btn max-w-[320px] justify-start" onClick={() => signOut()}><Icon name="logout" size={18} />{t('common.signOut')}</button>
      </Section>
    </>
  )
}
