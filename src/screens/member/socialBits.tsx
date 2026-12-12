import { useMemo, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { addComment, commentList, deleteComment, signedLinks, type Person, type SocialPost } from '../../db/social'
import { haptic } from '../../lib/haptics'
import { Avatar, Loading, Sheet } from '../../components/ui'
import { Notice } from '../../components/controls'

// Pieces the community, reels and chat share: time ago, picture links, faces, fading pictures and the comments sheet.

export type T = (k: string, o?: Record<string, unknown>) => string

export function ago(iso: string, t: T) {
  const s = Math.max(1, (Date.now() - new Date(iso).getTime()) / 1000)
  if (s < 60) return t('social.now')
  if (s < 3600) return t('social.m', { n: Math.floor(s / 60) })
  if (s < 86400) return t('social.h', { n: Math.floor(s / 3600) })
  if (s < 604800) return t('social.d', { n: Math.floor(s / 86400) })
  return new Date(iso).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })
}

export function useLinks(paths: (string | null | undefined)[]) {
  const list = useMemo(() => [...new Set(paths.filter(Boolean) as string[])].sort(), [paths])
  const q = useQuery({ queryKey: ['social-links', list], queryFn: () => signedLinks(list), enabled: list.length > 0, staleTime: 50 * 60_000 })
  return q.data ?? {}
}

export function Face({ p, url, size = 36, ring }: { p: Pick<Person, 'name'>; url?: string; size?: number; ring?: 'new' | 'seen' }) {
  const inner = url
    ? <img src={url} alt="" width={size} height={size} className="rounded-full object-cover" style={{ width: size, height: size }} decoding="async" />
    : <Avatar name={p.name} size={size} />
  if (!ring) return inner
  return (
    <span className={`inline-flex rounded-full p-[2.5px] ${ring === 'new' ? 'story-ring' : 'bg-line'}`}>
      <span className="inline-flex rounded-full bg-ground p-[2px]">{inner}</span>
    </span>
  )
}

/** A picture that fades in once loaded (no hard pop-in). */
export function Pic({ src, alt, className, style }: { src?: string; alt: string; className?: string; style?: React.CSSProperties }) {
  const [ok, setOk] = useState(false)
  return <img src={src} alt={alt} decoding="async" loading="lazy" onLoad={() => setOk(true)} className={`transition-opacity duration-500 ${ok ? 'opacity-100' : 'opacity-0'} ${className ?? ''}`} style={style} />
}

export function Comments({ post, links, onClose }: { post: SocialPost; links: Record<string, string>; onClose: () => void }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const q = useQuery({ queryKey: ['comments', post.id], queryFn: () => commentList(post.id) })
  const [text, setText] = useState('')
  const avatars = useLinks((q.data ?? []).map((c) => c.author.avatar))
  const add = useMutation({
    mutationFn: () => addComment(post.id, text),
    onSuccess: (d) => { qc.setQueryData(['comments', post.id], d); setText(''); haptic('success'); void qc.invalidateQueries({ queryKey: ['social-feed'] }) },
  })
  const del = useMutation({ mutationFn: (id: string) => deleteComment(id), onSuccess: () => { void q.refetch(); void qc.invalidateQueries({ queryKey: ['social-feed'] }) } })
  const all = { ...links, ...avatars }
  return (
    <Sheet open onClose={onClose} title={t('social.comments')}>
      <div className="flex flex-col gap-4" data-comments>
        {q.isLoading ? <Loading /> : (q.data ?? []).length === 0 ? <p className="m-0 text-[14px] text-muted">{t('social.noComments')}</p> : (
          <ul className="m-0 flex list-none flex-col gap-3.5 p-0">
            {q.data!.map((c) => (
              <li key={c.id} className="flex gap-3">
                <Face p={c.author} url={c.author.avatar ? all[c.author.avatar] : undefined} size={32} />
                <div className="min-w-0 flex-1">
                  <p className="m-0 text-[14px] leading-snug"><span className="mr-1.5 font-bold">{c.author.name}</span>{c.body}</p>
                  <span className="text-[12px] text-muted">{ago(c.at, t as T)}</span>
                  {c.mine && <button type="button" className="ml-3 text-[12px] text-muted" onClick={() => del.mutate(c.id)}>{t('social.delete')}</button>}
                </div>
              </li>
            ))}
          </ul>
        )}
        <form className="flex items-end gap-2" onSubmit={(e) => { e.preventDefault(); if (text.trim()) add.mutate() }}>
          <textarea className="input min-h-11 flex-1 resize-none py-2.5" rows={1} maxLength={1000} placeholder={t('social.addComment')} aria-label={t('social.addComment')}
            value={text} onChange={(e) => setText(e.target.value)} />
          <button type="submit" className="btn-gold min-h-11 px-4" disabled={!text.trim() || add.isPending}>{t('social.send')}</button>
        </form>
        {add.error && <Notice tone="error">{(add.error as Error).message}</Notice>}
      </div>
    </Sheet>
  )
}

