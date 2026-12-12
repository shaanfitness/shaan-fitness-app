import { useEffect, useLayoutEffect, useMemo, useRef, useState, type KeyboardEvent, type PointerEvent as RPointerEvent } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../auth'
import {
  chatBase, chatDelete, chatInbox, chatPeople, chatReport, chatSend, chatSet, chatThread,
  type ChatMessage, type ChatPerson, type ChatRow,
} from '../db/chat'
import { haptic } from '../lib/haptics'
import { useToast } from '../components/toast'
import { Icon, Loading, Sheet } from '../components/ui'
import { Notice } from '../components/controls'
import { ago, Face, useLinks } from './member/socialBits'

// Chat, for clients (/app/chat) and the team (/chat): a list of conversations with requests apart, a picker to start
// one (the team first), and the conversation itself with bubbles by day, "Seen", sending in place, and a hold (or
// right-click) on a message to copy, delete or report it. New messages arrive by checking every few seconds while the
// screen is open.

type T = (k: string, o?: Record<string, unknown>) => string

function roleLabel(p: ChatPerson, t: T) {
  if (!p.staff) return null
  if (p.title) return p.title
  return ({ owner: t('chat.roleOwner'), front_desk: t('chat.roleDesk'), coach: t('chat.roleCoach'), doctor: t('chat.roleDoctor') } as Record<string, string>)[p.role ?? ''] ?? null
}

function dayOf(iso: string, t: T) {
  const d = new Date(iso)
  const today = new Date()
  const y = new Date(); y.setDate(y.getDate() - 1)
  if (d.toDateString() === today.toDateString()) return t('chat.today')
  if (d.toDateString() === y.toDateString()) return t('chat.yesterday')
  return d.toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short', ...(d.getFullYear() !== today.getFullYear() ? { year: 'numeric' } : {}) })
}
const clock = (iso: string) => new Date(iso).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' })

// Starting a chat ---------------------------------------------------------------------------------------------------------
function NewChat({ open, onClose }: { open: boolean; onClose: () => void }) {
  const { t } = useTranslation()
  const me = useMe()
  const navigate = useNavigate()
  const [text, setText] = useState('')
  const [q, setQ] = useState('')
  useEffect(() => { const x = window.setTimeout(() => setQ(text), 250); return () => window.clearTimeout(x) }, [text])
  const people = useQuery({ queryKey: ['chat-people', me.studioId, q], queryFn: () => chatPeople(me.studioId, q), enabled: open, staleTime: 60_000 })
  const list = people.data ?? []
  const links = useLinks(list.map((p) => p.avatar))
  const team = list.filter((p) => p.staff)
  const members = list.filter((p) => !p.staff)
  const go = (p: ChatPerson) => { onClose(); navigate(`${chatBase(me.role)}/with/${encodeURIComponent(p.key)}`) }
  const row = (p: ChatPerson) => (
    <li key={p.key}>
      <button type="button" className="flex min-h-[60px] w-full items-center gap-3 rounded-2xl px-2 text-left hover:bg-surface-2" onClick={() => go(p)} data-chat-person={p.key}>
        <Face p={p} url={p.avatar ? links[p.avatar] : undefined} size={44} />
        <span className="min-w-0 flex-1">
          <span className="block truncate text-[15px] font-semibold">{p.name}</span>
          {roleLabel(p, t as T) && <span className="block truncate text-[12px] text-muted">{roleLabel(p, t as T)}</span>}
        </span>
        <Icon name="chevronRight" size={16} className="text-faint" />
      </button>
    </li>
  )
  return (
    <Sheet open={open} onClose={onClose} title={t('chat.newMessage')}>
      <div className="flex flex-col gap-3" data-new-chat>
        <label className="relative block">
          <span className="pointer-events-none absolute top-1/2 left-3.5 -translate-y-1/2 text-muted"><Icon name="search" size={18} /></span>
          <input className="input pl-10" type="search" value={text} onChange={(e) => setText(e.target.value)} placeholder={t('chat.search')} aria-label={t('chat.search')} autoComplete="off" />
        </label>
        {people.isLoading ? <Loading /> : people.error ? <Notice tone="error">{(people.error as Error).message}</Notice> : (
          <div className="flex max-h-[60dvh] flex-col gap-3 overflow-y-auto">
            {team.length > 0 && <section><h3 className="m-0 mb-1 px-2 text-[12px] font-semibold text-muted">{t('chat.team')}</h3><ul className="m-0 list-none p-0">{team.map(row)}</ul></section>}
            {members.length > 0 && <section><h3 className="m-0 mb-1 px-2 text-[12px] font-semibold text-muted">{t('chat.members')}</h3><ul className="m-0 list-none p-0">{members.map(row)}</ul></section>}
            {list.length === 0 && <p className="m-0 px-2 py-6 text-center text-[14px] text-muted">{t('chat.noOne')}<br />{q ? null : t('chat.noOneSub')}</p>}
          </div>
        )}
      </div>
    </Sheet>
  )
}

// The list -------------------------------------------------------------------------------------------------------------------
function InboxRow({ r, url, base }: { r: ChatRow; url?: string; base: string }) {
  const { t } = useTranslation()
  const role = roleLabel(r.with, t as T)
  return (
    <li>
      <Link to={`${base}/${r.id}`} className="flex min-h-[72px] items-center gap-3 rounded-2xl px-3 no-underline hover:bg-surface-2" data-chat-row={r.id} data-unread={r.unread || undefined}>
        <Face p={r.with} url={url} size={52} />
        <span className="min-w-0 flex-1">
          <span className="flex items-center gap-2">
            <span className={`truncate text-[15px] ${r.unread ? 'font-bold text-ink' : 'font-semibold text-ink'}`}>{r.with.name}</span>
            {role && <span className="flex-none rounded-full bg-accent-tint px-2 py-0.5 text-[10px] font-bold text-gold">{role}</span>}
          </span>
          <span className={`block truncate text-[13px] ${r.unread ? 'font-semibold text-ink' : 'text-muted'}`}>
            {r.blocked_them ? t('chat.blockedThem', { name: r.with.name.split(' ')[0] }) : <>{r.last_mine ? t('chat.you') : ''}{r.last_text}</>}
          </span>
        </span>
        <span className="flex flex-none flex-col items-end gap-1.5">
          <span className={`text-[12px] ${r.unread ? 'font-semibold text-gold' : 'text-faint'}`}>{ago(r.last_at, t as T)}</span>
          {r.unread ? <span className="h-2.5 w-2.5 rounded-full bg-gold" aria-label={t('chat.unread', { count: 1 })} /> : <span className="h-2.5" />}
        </span>
      </Link>
    </li>
  )
}

export function ChatInbox() {
  const { t } = useTranslation()
  const me = useMe()
  const base = chatBase(me.role)
  const staff = me.role !== 'member'
  const inbox = useQuery({ queryKey: ['chat-inbox', me.studioId], queryFn: () => chatInbox(me.studioId), refetchInterval: 15_000 })
  const rows = useMemo(() => inbox.data ?? [], [inbox.data])
  const requests = rows.filter((r) => r.request)
  const chats = rows.filter((r) => !r.request)
  const [tab, setTab] = useState<'chats' | 'requests'>('chats')
  const [pick, setPick] = useState(false)
  const links = useLinks(rows.map((r) => r.with.avatar))
  const shown = tab === 'requests' ? requests : chats
  const unreadReq = requests.filter((r) => r.unread).length
  return (
    <div className="pb-8 lg:mx-auto lg:max-w-[640px] lg:pt-4" data-chat-inbox>
      <header className="sticky top-0 z-30 flex items-center gap-2 bg-ground/90 px-4 pt-5 pb-3 backdrop-blur sm:px-5 lg:static lg:bg-transparent">
        <h1 className="title m-0 min-w-0 flex-1 truncate text-[clamp(22px,7.5vw,30px)]">{staff ? t('chat.titleStaff') : t('chat.title')}</h1>
        <button type="button" className="icon-btn" aria-label={t('chat.newMessage')} onClick={() => setPick(true)} data-chat-new><Icon name="edit" size={19} /></button>
      </header>
      {(requests.length > 0 || tab === 'requests') && (
        <div role="tablist" aria-label={t('chat.tabs')} className="mx-5 mb-2 flex gap-1 rounded-2xl border border-line bg-surface p-1">
          {(['chats', 'requests'] as const).map((k) => (
            <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setTab(k)} data-chat-tab={k}
              className={`flex flex-1 items-center justify-center gap-1.5 rounded-xl px-3 py-2 text-[13px] font-semibold ${tab === k ? 'bg-surface-3 text-gold' : 'text-muted'}`}>
              {t(`chat.${k}`)}
              {k === 'requests' && requests.length > 0 && <span className={`rounded-full px-1.5 text-[11px] font-bold ${unreadReq ? 'bg-gold text-on-gold' : 'bg-surface-2 text-muted'}`}>{requests.length}</span>}
            </button>
          ))}
        </div>
      )}
      {inbox.isLoading ? <InboxSkeleton /> : inbox.error ? <div className="px-5"><Notice tone="error">{(inbox.error as Error).message}</Notice></div> : shown.length === 0 ? (
        tab === 'requests' ? <p className="mx-5 rounded-2xl border border-dashed border-line-strong p-6 text-center text-[14px] text-muted">{t('chat.emptyRequests')}</p> : (
          <div className="mx-5 flex flex-col items-center gap-3 rounded-2xl border border-dashed border-line-strong p-8 text-center" data-chat-empty>
            <span className="text-gold"><Icon name="chat" size={34} /></span>
            <p className="m-0 text-[16px] font-semibold">{t('chat.empty')}</p>
            <p className="m-0 max-w-[32ch] text-[14px] text-muted">{staff ? t('chat.emptyStaff') : t('chat.emptySub')}</p>
            <button type="button" className="btn-gold btn-sm mt-1" onClick={() => setPick(true)}>{staff ? t('chat.startStaff') : t('chat.start')}</button>
          </div>
        )
      ) : (
        <ul className="m-0 flex list-none flex-col px-2 sm:px-3" data-chat-list={tab}>
          {shown.map((r) => <InboxRow key={r.id} r={r} url={r.with.avatar ? links[r.with.avatar] : undefined} base={base} />)}
        </ul>
      )}
      <NewChat open={pick} onClose={() => setPick(false)} />
    </div>
  )
}

function InboxSkeleton() {
  return (
    <ul className="m-0 flex list-none flex-col gap-1 px-5" aria-hidden="true">
      {[0, 1, 2, 3].map((i) => (
        <li key={i} className="flex min-h-[72px] items-center gap-3">
          <span className="skeleton h-[52px] w-[52px] rounded-full" />
          <span className="flex flex-1 flex-col gap-2"><span className="skeleton h-3.5 w-2/5 rounded" /><span className="skeleton h-3 w-4/5 rounded" /></span>
        </li>
      ))}
    </ul>
  )
}

// A conversation -----------------------------------------------------------------------------------------------------------
export function ChatThreadPage() {
  const { t } = useTranslation()
  const me = useMe()
  const base = chatBase(me.role)
  const { id, key } = useParams()
  const navigate = useNavigate()
  const qc = useQueryClient()
  const toast = useToast()
  const qk = useMemo(() => ['chat-thread', me.studioId, id ?? null, key ?? null], [me.studioId, id, key])
  const q = useQuery({
    queryKey: qk, queryFn: () => chatThread(me.studioId, { id, with: key }),
    refetchInterval: () => (typeof document !== 'undefined' && document.visibilityState === 'visible' ? 4000 : false),
  })
  const data = q.data
  const other = data?.with
  const thread = data?.thread ?? null
  const [older, setOlder] = useState<ChatMessage[]>([])
  const [hasOlder, setHasOlder] = useState<boolean | null>(null)
  const [local, setLocal] = useState<ChatMessage[]>([])
  const [menu, setMenu] = useState(false)
  const [msgMenu, setMsgMenu] = useState<ChatMessage | null>(null)
  const [reporting, setReporting] = useState<ChatMessage | null>(null)
  const links = useLinks([other?.avatar])
  useEffect(() => { setOlder([]); setHasOlder(null); setLocal([]) }, [id, key])

  // Reading it clears the badge and the list's bold.
  const lastIncoming = data?.messages.filter((m) => !m.mine).at(-1)?.id
  useEffect(() => {
    if (!lastIncoming) return
    void qc.invalidateQueries({ queryKey: ['chat-unread'] })
    void qc.invalidateQueries({ queryKey: ['chat-inbox'] })
  }, [lastIncoming, qc])

  const messages = useMemo(() => {
    const server = data?.messages ?? []
    const seen = new Set(server.map((m) => m.id))
    const all = [...older.filter((m) => !seen.has(m.id)), ...server]
    const ids = new Set(all.map((m) => m.id))
    return [...all, ...local.filter((m) => !ids.has(m.id))]
  }, [data?.messages, older, local])

  const loadOlder = useMutation({
    mutationFn: () => chatThread(me.studioId, { id: thread?.id, before: messages[0]?.at }),
    onSuccess: (r) => { setOlder((o) => [...r.messages, ...o]); setHasOlder(r.more); keepPlace.current = true },
  })
  const more = hasOlder ?? data?.more ?? false

  const send = useMutation({
    mutationFn: (m: ChatMessage) => chatSend(me.studioId, other!.key, m.body ?? ''),
    onMutate: (m) => { setLocal((l) => [...l.filter((x) => x.id !== m.id), { ...m, sending: true, failed: false }]) },
    onSuccess: (r, m) => {
      haptic('tap')
      setLocal((l) => l.map((x) => (x.id === m.id ? r.message : x)))
      if (!id) navigate(`${base}/${r.thread}`, { replace: true })
      else void q.refetch()
      void qc.invalidateQueries({ queryKey: ['chat-inbox'] })
    },
    onError: (e: Error, m) => { setLocal((l) => l.map((x) => (x.id === m.id ? { ...x, sending: false, failed: true } : x))); toast(e.message) },
  })
  const doSend = (body: string) => {
    const text = body.trim()
    if (!text || !other) return
    send.mutate({ id: `tmp-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`, mine: true, body: text, deleted: false, at: new Date().toISOString() })
  }

  const set = useMutation({
    mutationFn: (a: 'accept' | 'block' | 'unblock' | 'hide') => chatSet(thread!.id, a),
    onSuccess: (_r, a) => {
      haptic('success')
      void qc.invalidateQueries({ queryKey: ['chat-inbox'] })
      void qc.invalidateQueries({ queryKey: ['chat-unread'] })
      if (a === 'hide') { toast(t('chat.removed')); navigate(base, { replace: true }); return }
      if (a === 'block') toast(t('chat.blocked'))
      if (a === 'unblock') toast(t('chat.unblocked'))
      setMenu(false)
      void q.refetch()
    },
    onError: (e: Error) => toast(e.message),
  })
  const del = useMutation({
    mutationFn: (m: ChatMessage) => chatDelete(m.id),
    onSuccess: (_r, m) => { setMsgMenu(null); setOlder((o) => o.map((x) => (x.id === m.id ? { ...x, deleted: true, body: null } : x))); setLocal((l) => l.filter((x) => x.id !== m.id)); void q.refetch() },
    onError: (e: Error) => toast(e.message),
  })

  // Stay at the latest message as new ones arrive, unless they've scrolled up to read.
  const box = useRef<HTMLDivElement>(null)
  const atEnd = useRef(true)
  const keepPlace = useRef(false)
  const prevHeight = useRef(0)
  useLayoutEffect(() => {
    const el = box.current
    if (!el) return
    if (keepPlace.current) { el.scrollTop = el.scrollHeight - prevHeight.current + el.scrollTop; keepPlace.current = false }
    else if (atEnd.current) el.scrollTop = el.scrollHeight
    prevHeight.current = el.scrollHeight
  }, [messages.length, data?.thread?.request, data?.cant_send])

  if (q.isLoading) return <div className="flex h-dvh flex-col lg:h-[calc(100dvh-4rem)]"><Loading /></div>
  if (q.error || !data || !other) {
    return (
      <div className="flex flex-col gap-4 px-5 pt-5">
        <Link to={base} className="icon-btn" aria-label={t('chat.back')}><Icon name="chevronLeft" size={18} /></Link>
        <Notice tone="error">{q.error ? (q.error as Error).message : t('social.noProfile')}</Notice>
      </div>
    )
  }
  const first = other.name.split(' ')[0]
  const role = roleLabel(other, t as T)
  const profile = me.role === 'member' ? `/app/community/p/${encodeURIComponent(other.key)}` : null
  const lastMine = [...messages].reverse().find((m) => m.mine && !m.sending && !m.failed)
  const seenMine = lastMine && data.read_upto && new Date(data.read_upto) >= new Date(lastMine.at) ? lastMine.id : null
  const request = !!thread?.request
  const shell = me.role === 'member' ? 'h-dvh lg:h-[calc(100dvh-4rem)]' : 'h-dvh'

  return (
    <div className={`flex ${shell} flex-col lg:mx-auto lg:max-w-[760px]`} data-chat-thread={thread?.id ?? 'new'}>
      <header className="flex flex-none items-center gap-2 border-b border-line bg-ground/95 px-2 pt-[calc(10px+env(safe-area-inset-top))] pb-2.5 backdrop-blur sm:px-3 lg:pt-3">
        <button type="button" className="icon-btn" aria-label={t('chat.back')} onClick={() => (window.history.length > 1 ? navigate(-1) : navigate(base))}><Icon name="chevronLeft" size={18} /></button>
        {profile ? (
          <Link to={profile} className="flex min-w-0 flex-1 items-center gap-2.5 no-underline" data-chat-with={other.key}>
            <Face p={other} url={other.avatar ? links[other.avatar] : undefined} size={40} />
            <span className="min-w-0"><span className="block truncate text-[16px] font-bold text-ink">{other.name}</span>{role && <span className="block truncate text-[12px] text-gold">{role}</span>}</span>
          </Link>
        ) : (
          <span className="flex min-w-0 flex-1 items-center gap-2.5" data-chat-with={other.key}>
            <Face p={other} url={other.avatar ? links[other.avatar] : undefined} size={40} />
            <span className="min-w-0"><span className="block truncate text-[16px] font-bold">{other.name}</span>{role && <span className="block truncate text-[12px] text-gold">{role}</span>}</span>
          </span>
        )}
        {thread && <button type="button" className="icon-btn" aria-label={t('chat.menu')} onClick={() => setMenu(true)} data-chat-menu><Icon name="more" size={20} /></button>}
      </header>

      <div ref={box} className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-3 py-4 sm:px-5" role="log" aria-live="polite" aria-label={other.name}
        onScroll={(e) => { const el = e.currentTarget; atEnd.current = el.scrollHeight - el.scrollTop - el.clientHeight < 80 }} data-chat-log>
        {more && (
          <div className="mb-3 flex justify-center">
            <button type="button" className="btn btn-sm" disabled={loadOlder.isPending} onClick={() => { prevHeight.current = box.current?.scrollHeight ?? 0; loadOlder.mutate() }} data-chat-older>{t('chat.older')}</button>
          </div>
        )}
        {messages.length === 0 && (
          <div className="flex flex-col items-center gap-3 pt-10 text-center" data-chat-hello>
            <Face p={other} url={other.avatar ? links[other.avatar] : undefined} size={84} />
            <p className="m-0 text-[17px] font-bold">{other.name}</p>
            {role && <p className="m-0 -mt-2 text-[13px] text-gold">{role}</p>}
            {!data.cant_send && <p className="m-0 text-[14px] text-muted">{t('chat.firstMessage', { name: first })}</p>}
          </div>
        )}
        {thread?.pending && <p className="mx-auto mb-3 max-w-[40ch] rounded-2xl bg-surface-2 px-4 py-2.5 text-center text-[13px] text-muted" data-chat-pending>{t('chat.pending', { name: first })}</p>}
        <Bubbles messages={messages} seenId={seenMine} onMenu={setMsgMenu} onRetry={(m) => send.mutate(m)} />
      </div>

      <div className="flex-none border-t border-line bg-ground px-3 pt-2.5 pb-[calc(10px+env(safe-area-inset-bottom))] sm:px-4">
        {request ? (
          <div className="flex flex-col gap-3 py-1" data-chat-request>
            <div className="text-center">
              <p className="m-0 text-[15px] font-semibold">{t('chat.requestFrom', { name: first })}</p>
              <p className="m-0 mt-0.5 text-[13px] text-muted">{t('chat.requestSub')}</p>
            </div>
            <div className="grid grid-cols-3 gap-2">
              <button type="button" className="btn min-h-11" disabled={set.isPending} onClick={() => { if (window.confirm(t('chat.blockConfirm', { name: first }))) set.mutate('block') }} data-chat-block>{t('chat.block')}</button>
              <button type="button" className="btn min-h-11" disabled={set.isPending} onClick={() => set.mutate('hide')} data-chat-decline>{t('chat.delete')}</button>
              <button type="button" className="btn-gold min-h-11" disabled={set.isPending} onClick={() => set.mutate('accept')} data-chat-accept>{t('chat.accept')}</button>
            </div>
          </div>
        ) : data.cant_send ? (
          <div className="flex flex-wrap items-center justify-center gap-3 py-2 text-center text-[14px] text-muted" data-chat-cant>
            <span>{thread?.blocked_them ? t('chat.blockedThem', { name: first }) : data.cant_send}</span>
            {thread?.blocked_them && <button type="button" className="btn btn-sm" disabled={set.isPending} onClick={() => set.mutate('unblock')}>{t('chat.unblock')}</button>}
          </div>
        ) : <Composer onSend={doSend} />}
      </div>

      <Sheet open={menu} onClose={() => setMenu(false)} title={other.name}>
        <div className="flex flex-col gap-1" data-chat-options>
          {profile && <Link to={profile} className="flex min-h-12 items-center gap-3 rounded-xl px-3 text-[15px] font-semibold text-ink no-underline hover:bg-surface-2"><Icon name="person" size={19} />{t('chat.viewProfile')}</Link>}
          {thread && (thread.blocked_them
            ? <button type="button" className="flex min-h-12 items-center gap-3 rounded-xl px-3 text-left text-[15px] font-semibold hover:bg-surface-2" onClick={() => set.mutate('unblock')}><Icon name="block" size={19} />{t('chat.unblock')}</button>
            : <button type="button" className="flex min-h-12 items-center gap-3 rounded-xl px-3 text-left text-[15px] font-semibold text-red hover:bg-surface-2" data-chat-block-menu
                onClick={() => { if (window.confirm(t('chat.blockConfirm', { name: first }))) set.mutate('block') }}><Icon name="block" size={19} />{t('chat.block')}</button>)}
          {thread && <button type="button" className="flex min-h-12 items-center gap-3 rounded-xl px-3 text-left text-[15px] font-semibold hover:bg-surface-2" data-chat-hide
            onClick={() => { if (window.confirm(t('chat.deleteChatConfirm'))) set.mutate('hide') }}><Icon name="trash" size={19} />{t('chat.deleteChat')}</button>}
        </div>
      </Sheet>

      <Sheet open={!!msgMenu} onClose={() => setMsgMenu(null)} title={t('chat.msgMenu')}>
        {msgMenu && (
          <div className="flex flex-col gap-1" data-chat-msg-menu>
            {msgMenu.body && <p className="m-0 mb-2 line-clamp-3 rounded-2xl bg-surface-2 px-4 py-3 text-[14px] whitespace-pre-wrap">{msgMenu.body}</p>}
            {msgMenu.body && (
              <button type="button" className="flex min-h-12 items-center gap-3 rounded-xl px-3 text-left text-[15px] font-semibold hover:bg-surface-2"
                onClick={() => { void navigator.clipboard?.writeText(msgMenu.body ?? '').then(() => toast(t('chat.copied')), () => null); setMsgMenu(null) }}><Icon name="copy" size={19} />{t('chat.copy')}</button>
            )}
            {msgMenu.mine && !msgMenu.deleted && !msgMenu.id.startsWith('tmp-') && (
              <button type="button" className="flex min-h-12 items-center gap-3 rounded-xl px-3 text-left text-[15px] font-semibold text-red hover:bg-surface-2" disabled={del.isPending} data-chat-delete-msg
                onClick={() => { if (window.confirm(t('chat.deleteMsgConfirm'))) del.mutate(msgMenu) }}><Icon name="trash" size={19} />{t('chat.deleteMsg')}</button>
            )}
            {!msgMenu.mine && !msgMenu.deleted && (
              <button type="button" className="flex min-h-12 items-center gap-3 rounded-xl px-3 text-left text-[15px] font-semibold hover:bg-surface-2" data-chat-report
                onClick={() => { setReporting(msgMenu); setMsgMenu(null) }}><Icon name="flag" size={19} />{t('chat.report')}</button>
            )}
          </div>
        )}
      </Sheet>
      {reporting && <ReportSheet m={reporting} onClose={() => setReporting(null)} />}
    </div>
  )
}

function Bubbles({ messages, seenId, onMenu, onRetry }: { messages: ChatMessage[]; seenId: string | null; onMenu: (m: ChatMessage) => void; onRetry: (m: ChatMessage) => void }) {
  const { t } = useTranslation()
  const hold = useRef<number | null>(null)
  const held = useRef(false)
  const startHold = (m: ChatMessage) => (e: RPointerEvent) => {
    if (e.pointerType === 'mouse') return
    held.current = false
    hold.current = window.setTimeout(() => { held.current = true; haptic('tap'); onMenu(m) }, 450)
  }
  const endHold = () => { if (hold.current) window.clearTimeout(hold.current); hold.current = null }
  let lastDay = ''
  return (
    <ol className="m-0 flex list-none flex-col p-0" data-chat-messages>
      {messages.map((m, i) => {
        const prev = messages[i - 1]
        const next = messages[i + 1]
        const day = dayOf(m.at, t as T)
        const newDay = day !== lastDay
        lastDay = day
        const near = (a?: ChatMessage, b?: ChatMessage) => !!a && !!b && a.mine === b.mine && Math.abs(new Date(a.at).getTime() - new Date(b.at).getTime()) < 5 * 60_000 && dayOf(a.at, t as T) === dayOf(b.at, t as T)
        const joinUp = !newDay && near(prev, m)
        const joinDown = near(m, next)
        const corner = m.mine ? `${joinUp ? 'rounded-tr-md' : ''} ${joinDown ? 'rounded-br-md' : ''}` : `${joinUp ? 'rounded-tl-md' : ''} ${joinDown ? 'rounded-bl-md' : ''}`
        return (
          <li key={m.id} className={`flex flex-col ${m.mine ? 'items-end' : 'items-start'} ${joinUp ? 'mt-0.5' : 'mt-3'}`} data-msg={m.id} data-mine={m.mine || undefined}>
            {newDay && <span className="my-3 self-center rounded-full bg-surface-2 px-3 py-1 text-[12px] font-semibold text-muted" data-chat-day>{day}</span>}
            <button type="button"
              className={`max-w-[80%] rounded-[20px] px-3.5 py-2 text-left text-[15px] leading-snug break-words whitespace-pre-wrap select-text sm:max-w-[70%] ${corner}
                ${m.deleted ? 'border border-line-strong bg-transparent text-muted italic' : m.mine ? 'bg-gold text-on-gold' : 'bg-surface-2 text-ink'} ${m.sending ? 'opacity-70' : ''} ${m.failed ? 'ring-2 ring-red' : ''}`}
              onClick={() => { if (held.current) { held.current = false; return } if (m.failed) onRetry(m) }}
              onContextMenu={(e) => { e.preventDefault(); onMenu(m) }} onPointerDown={startHold(m)} onPointerUp={endHold} onPointerLeave={endHold} onPointerCancel={endHold}
              onKeyDown={(e) => { if (e.key === 'ContextMenu' || (e.shiftKey && e.key === 'F10')) { e.preventDefault(); onMenu(m) } }}
              aria-label={`${m.deleted ? t('chat.deletedMsg') : m.body ?? ''}, ${clock(m.at)}`} style={{ WebkitTouchCallout: 'none' }}>
              {m.deleted ? t('chat.deletedMsg') : m.body}
            </button>
            {m.failed ? <span className="mt-1 text-[11px] font-semibold text-red" data-chat-failed>{t('chat.failed')}</span>
              : (!joinDown || m.id === seenId) && <span className="mt-1 px-1 text-[11px] text-faint">{clock(m.at)}{m.id === seenId ? ` · ${t('chat.seen')}` : ''}</span>}
          </li>
        )
      })}
    </ol>
  )
}

function Composer({ onSend }: { onSend: (text: string) => void }) {
  const { t } = useTranslation()
  const [text, setText] = useState('')
  const ref = useRef<HTMLTextAreaElement>(null)
  useLayoutEffect(() => {
    const el = ref.current
    if (!el) return
    el.style.height = 'auto'
    el.style.height = `${Math.min(el.scrollHeight, 140)}px`
  }, [text])
  const go = () => { if (!text.trim()) return; onSend(text); setText(''); ref.current?.focus() }
  const fine = typeof window !== 'undefined' && window.matchMedia?.('(pointer: fine)').matches
  const onKey = (e: KeyboardEvent<HTMLTextAreaElement>) => { if (fine && e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing) { e.preventDefault(); go() } }
  return (
    <form className="flex items-end gap-2" onSubmit={(e) => { e.preventDefault(); go() }} data-chat-composer>
      <textarea ref={ref} rows={1} className="input min-h-[46px] flex-1 resize-none rounded-[23px] py-3 leading-snug" maxLength={2000} value={text} onChange={(e) => setText(e.target.value)}
        onKeyDown={onKey} placeholder={t('chat.write')} aria-label={t('chat.write')} enterKeyHint="send" />
      <button type="submit" className="flex h-[46px] w-[46px] flex-none items-center justify-center rounded-full bg-gold text-on-gold transition-transform active:scale-95 disabled:opacity-40"
        disabled={!text.trim()} aria-label={t('chat.send')} data-chat-send><Icon name="send" size={20} stroke={2} /></button>
    </form>
  )
}

function ReportSheet({ m, onClose }: { m: ChatMessage; onClose: () => void }) {
  const { t } = useTranslation()
  const toast = useToast()
  const [why, setWhy] = useState('')
  const go = useMutation({ mutationFn: () => chatReport(m.id, why), onSuccess: () => { haptic('success'); toast(t('chat.reported')); onClose() }, onError: (e: Error) => toast(e.message) })
  return (
    <Sheet open onClose={onClose} title={t('chat.report')}>
      <div className="flex flex-col gap-3" data-chat-report-sheet>
        {m.body && <p className="m-0 line-clamp-3 rounded-2xl bg-surface-2 px-4 py-3 text-[14px]">{m.body}</p>}
        <textarea className="input min-h-[80px] resize-none py-2.5" maxLength={200} value={why} onChange={(e) => setWhy(e.target.value)} placeholder={t('chat.reportReason')} aria-label={t('chat.reportReason')} />
        <button type="button" className="btn-gold min-h-12 w-full" disabled={go.isPending} onClick={() => go.mutate()}>{t('chat.reportSend')}</button>
      </div>
    </Sheet>
  )
}

export default ChatInbox
