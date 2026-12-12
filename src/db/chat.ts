import { useQuery } from '@tanstack/react-query'
import { olderDb, supabase } from '../lib/supabase'
import type { Person } from './social'

// Chat: one-to-one messages between people in the gym (supabase/migrations/20261212000070_messages.sql).
// People are known by their community profile key. Members and the team message each other freely; a member writing
// to a member who doesn't follow them sends a request (3 messages until it's accepted).

async function rpc<T>(fn: string, args: Record<string, unknown>) {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}

export interface ChatPerson extends Person { role?: string; title?: string | null; reachable?: boolean }
export interface ChatRow {
  id: string; with: ChatPerson; last_text: string | null; last_at: string; last_mine: boolean; unread: boolean
  request: boolean; pending: boolean; blocked_me: boolean; blocked_them: boolean
}
export interface ChatMessage { id: string; mine: boolean; body: string | null; deleted: boolean; at: string; sending?: boolean; failed?: boolean }
export interface ChatThread { thread: ChatRow | null; with: ChatPerson; cant_send: string | null; read_upto: string | null; messages: ChatMessage[]; more: boolean }

export const chatInbox = (studioId: string) => rpc<ChatRow[]>('dm_inbox', { p_studio: studioId })
export const chatThread = (studioId: string, p: { id?: string | null; with?: string | null; before?: string | null }) =>
  rpc<ChatThread>('dm_thread', { p_studio: studioId, p_thread: p.id ?? null, p_with: p.with ?? null, p_before: p.before ?? null })
export const chatSend = (studioId: string, withKey: string, body: string) =>
  rpc<{ thread: string; new: boolean; message: ChatMessage }>('dm_send', { p_studio: studioId, p_with: withKey, p_body: body })
export const chatSet = (threadId: string, action: 'accept' | 'block' | 'unblock' | 'hide') => rpc<ChatRow>('dm_set', { p_thread: threadId, p_action: action })
export const chatDelete = (messageId: string) => rpc<{ ok: boolean }>('dm_message', { p_message: messageId, p_action: 'delete', p_reason: null })
export const chatReport = (messageId: string, reason: string) => rpc<{ ok: boolean }>('dm_message', { p_message: messageId, p_action: 'report', p_reason: reason })
export const chatPeople = (studioId: string, q: string) => rpc<ChatPerson[]>('dm_people', { p_studio: studioId, p_q: q.trim() || null })
export const memberChatKey = (studioId: string, memberId: string) => rpc<string | null>('dm_member_key', { p_studio: studioId, p_member: memberId })

/** Conversations with something new, for the Chat tab. 0 on a database without chat yet. */
export async function chatUnread(studioId: string) {
  const res = await supabase.rpc('dm_unread', { p_studio: studioId })
  if (res.error) { if (olderDb(res.error.message)) return 0; throw new Error(res.error.message) }
  return (res.data as number) ?? 0
}

/** Where chat lives: /app/chat in the client app, /chat for the team. */
export const chatBase = (role: string) => (role === 'member' ? '/app/chat' : '/chat')

/** The Chat tab's count, checked every 30 seconds (and right after reading a chat). */
export function useChatUnread(studioId: string | null | undefined) {
  const q = useQuery({ queryKey: ['chat-unread', studioId], queryFn: () => chatUnread(studioId!), enabled: !!studioId, refetchInterval: 30_000, retry: false })
  return q.data ?? 0
}
