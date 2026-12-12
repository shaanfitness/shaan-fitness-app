import { useCallback, useEffect, useMemo, useRef, useState, type PointerEvent as RPointerEvent } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { useInfiniteQuery, useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import {
  addComment, addStory, commentList, deleteComment, deleteSocialPost, deleteStory, follow, followCounts, reportPost, saveSocialProfile, setLike, signedLinks, socialFeed,
  socialFollowingFeed, socialPost,
  socialProfile, storyRings, storySeen, uploadSocialPhoto, type Person, type Photo, type SocialPost, type StoryRing,
} from '../../db/social'
import { haptic } from '../../lib/haptics'
import { chatBase } from '../../db/chat'
import { useToast } from '../../components/toast'
import { Avatar, Icon, Loading, Sheet } from '../../components/ui'
import { Notice } from '../../components/controls'

// Member app › Community, like Instagram but only for the gym: stories at the top (24 hours), a feed of posts with up
// to 10 photos (swipe), double-tap to like, comments, and each person's profile with their posts and training this
// month. Pictures are made small before upload and shown through links that last an hour.

type T = (k: string, o?: Record<string, unknown>) => string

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
function Pic({ src, alt, className, style }: { src?: string; alt: string; className?: string; style?: React.CSSProperties }) {
  const [ok, setOk] = useState(false)
  return <img src={src} alt={alt} decoding="async" loading="lazy" onLoad={() => setOk(true)} className={`transition-opacity duration-500 ${ok ? 'opacity-100' : 'opacity-0'} ${className ?? ''}`} style={style} />
}

// Stories -------------------------------------------------------------------------------------------------------------
function StoriesRow({ studioId, myName, links, onOpen, onAdd }: { studioId: string; myName: string; links: Record<string, string>; onOpen: (i: number) => void; onAdd: () => void }) {
  const { t } = useTranslation()
  const q = useQuery({ queryKey: ['story-rings', studioId], queryFn: () => storyRings(studioId), refetchInterval: 60_000 })
  const rings = q.data ?? []
  const mineIdx = rings.findIndex((r) => r.author.mine)
  return (
    <div className="flex gap-3.5 overflow-x-auto px-5 pt-1 pb-3 [scrollbar-width:none]" role="list" aria-label={t('social.stories')} data-stories>
      {mineIdx < 0 && (
        <button type="button" role="listitem" className="flex w-[70px] flex-none flex-col items-center gap-1.5" onClick={onAdd} data-add-story>
          <span className="relative">
            <Face p={{ name: myName }} size={62} ring="seen" />
            <span className="absolute right-0 bottom-0 flex h-6 w-6 items-center justify-center rounded-full border-2 border-ground bg-gold text-on-gold"><Icon name="plus" size={14} /></span>
          </span>
          <span className="w-full truncate text-center text-[12px] text-muted">{t('social.yourStory')}</span>
        </button>
      )}
      {rings.map((r, i) => (
        <button key={r.author.key} type="button" role="listitem" className="flex w-[70px] flex-none flex-col items-center gap-1.5" onClick={() => onOpen(i)} data-ring={r.seen ? 'seen' : 'new'}>
          <Face p={r.author} url={r.author.avatar ? links[r.author.avatar] : undefined} size={62} ring={r.seen ? 'seen' : 'new'} />
          <span className="w-full truncate text-center text-[12px]">{r.author.mine ? t('social.yourStory') : r.author.name.split(' ')[0]}</span>
        </button>
      ))}
    </div>
  )
}

const STORY_MS = 5000
function StoryViewer({ rings, start, links, onClose, onAddMore }: { rings: StoryRing[]; start: number; links: Record<string, string>; onClose: () => void; onAddMore: () => void }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const ref = useRef<HTMLDialogElement>(null)
  const [ri, setRi] = useState(start)
  const [ii, setIi] = useState(0)
  const [paused, setPaused] = useState(false)
  const ring = rings[ri]
  const item = ring?.items[ii]
  const stLinks = useLinks(ring?.items.map((x) => x.path) ?? [])
  useEffect(() => { const d = ref.current; if (d && !d.open) d.showModal(); return () => { if (d?.open) d.close() } }, [])
  useEffect(() => { if (item) void storySeen(item.id).catch(() => null) }, [item?.id]) // eslint-disable-line react-hooks/exhaustive-deps
  const next = useCallback(() => {
    if (!ring) return onClose()
    if (ii < ring.items.length - 1) setIi(ii + 1)
    else if (ri < rings.length - 1) { setRi(ri + 1); setIi(0) }
    else onClose()
  }, [ring, ii, ri, rings.length, onClose])
  const prev = () => { if (ii > 0) setIi(ii - 1); else if (ri > 0) { setRi(ri - 1); setIi(0) } }
  useEffect(() => {
    if (paused || !item) return
    const x = window.setTimeout(next, STORY_MS)
    return () => window.clearTimeout(x)
  }, [item?.id, paused, next]) // eslint-disable-line react-hooks/exhaustive-deps
  const close = () => { void qc.invalidateQueries({ queryKey: ['story-rings'] }); onClose() }
  const del = useMutation({ mutationFn: () => deleteStory(item!.id), onSuccess: () => { haptic('success'); close() } })
  const down = useRef(0)
  const onUp = (e: RPointerEvent<HTMLDivElement>) => {
    setPaused(false)
    if (Date.now() - down.current > 350) return   // a hold pauses; letting go goes on
    const x = e.clientX / window.innerWidth
    if (x < 0.33) prev(); else next()
  }
  if (!ring || !item) return null
  return (
    <dialog ref={ref} onCancel={(e) => { e.preventDefault(); close() }} aria-label={t('social.storyOf', { name: ring.author.name })}
      className="m-0 h-dvh max-h-none w-full max-w-none bg-black p-0 text-white backdrop:bg-black sm:m-auto sm:h-[92dvh] sm:max-w-[440px] sm:rounded-[22px]" data-story-viewer>
      <div className="relative flex h-full w-full flex-col">
        <div className="absolute inset-x-0 top-0 z-10 flex flex-col gap-2.5 bg-gradient-to-b from-black/60 to-transparent px-3 pt-3 pb-6">
          <div className="flex gap-1">
            {ring.items.map((x, k) => (
              <span key={x.id} className="h-[3px] flex-1 overflow-hidden rounded-full bg-white/30">
                <span className={`block h-full bg-white ${k === ii ? 'story-bar' : ''}`} style={{ width: k < ii ? '100%' : k === ii ? undefined : '0%', animationDuration: `${STORY_MS}ms`, animationPlayState: paused ? 'paused' : 'running' }} />
              </span>
            ))}
          </div>
          <div className="flex items-center gap-2.5">
            <Face p={ring.author} url={ring.author.avatar ? links[ring.author.avatar] : undefined} size={32} />
            <span className="text-[14px] font-semibold">{ring.author.mine ? t('social.yourStory') : ring.author.name}</span>
            <span className="text-[13px] text-white/70">{ago(item.at, t as T)}</span>
            <button type="button" className="ml-auto flex h-10 w-10 items-center justify-center" aria-label={t('social.close')} onClick={close}><Icon name="close" size={22} /></button>
          </div>
        </div>
        <div className="relative flex flex-1 items-center justify-center overflow-hidden" onPointerDown={() => { down.current = Date.now(); setPaused(true) }} onPointerUp={onUp}
          onPointerCancel={() => setPaused(false)} style={{ touchAction: 'manipulation' }}>
          <Pic key={item.id} src={stLinks[item.path]} alt={item.caption ?? t('social.story')} className="max-h-full w-full object-contain" />
          {item.caption && <p className="absolute inset-x-6 bottom-24 m-0 rounded-2xl bg-black/45 px-4 py-3 text-center text-[16px] leading-snug font-semibold backdrop-blur-sm">{item.caption}</p>}
        </div>
        {ring.author.mine && (
          <div className="absolute inset-x-0 bottom-0 flex items-center justify-between gap-3 bg-gradient-to-t from-black/70 to-transparent px-4 pt-8 pb-[calc(16px+env(safe-area-inset-bottom))]">
            <span className="flex items-center gap-1.5 text-[13px]"><Icon name="eye" size={16} />{t('social.views', { count: item.views ?? 0 })}{item.status === 'pending' ? ` · ${t('social.waiting')}` : ''}</span>
            <span className="flex gap-2">
              <button type="button" className="rounded-full bg-white/15 px-4 py-2 text-[13px] font-semibold" onClick={onAddMore}>{t('social.addStory')}</button>
              <button type="button" className="rounded-full bg-white/15 px-4 py-2 text-[13px] font-semibold" onClick={() => { if (window.confirm(t('social.deleteStory'))) del.mutate() }}>{t('social.delete')}</button>
            </span>
          </div>
        )}
      </div>
    </dialog>
  )
}

// A post --------------------------------------------------------------------------------------------------------------
function Carousel({ media, links, onDouble, label }: { media: Photo[]; links: Record<string, string>; onDouble: () => void; label: string }) {
  const [idx, setIdx] = useState(0)
  const [burst, setBurst] = useState(0)
  const last = useRef(0)
  const box = useRef<HTMLDivElement>(null)
  const first = media[0]
  const ratio = first?.w && first?.h ? Math.min(Math.max(first.w / first.h, 0.8), 1.91) : 0.8
  const tap = () => {
    const now = Date.now()
    if (now - last.current < 300) { onDouble(); setBurst((b) => b + 1); haptic('success'); last.current = 0 } else last.current = now
  }
  return (
    <div className="relative bg-surface-2" style={{ aspectRatio: String(ratio) }}>
      <div ref={box} className="flex h-full snap-x snap-mandatory overflow-x-auto [scrollbar-width:none]" onPointerUp={tap} style={{ touchAction: 'pan-x pan-y' }}
        onScroll={(e) => { const el = e.currentTarget; setIdx(Math.round(el.scrollLeft / Math.max(1, el.clientWidth))) }} aria-roledescription="carousel" aria-label={label}>
        {media.map((m, i) => (
          <div key={m.path} className="h-full w-full flex-none snap-center" aria-label={`${i + 1} / ${media.length}`}>
            <Pic src={links[m.path]} alt="" className="h-full w-full object-cover" />
          </div>
        ))}
      </div>
      {burst > 0 && <span key={burst} className="heart-burst pointer-events-none absolute inset-0 flex items-center justify-center text-white" aria-hidden="true"><Icon name="heart" size={96} /></span>}
      {media.length > 1 && (
        <>
          <span className="absolute top-3 right-3 rounded-full bg-black/55 px-2.5 py-1 text-[12px] font-semibold text-white">{idx + 1}/{media.length}</span>
          <span className="absolute inset-x-0 -bottom-5 flex justify-center gap-1" aria-hidden="true">
            {media.map((m, i) => <span key={m.path} className={`h-1.5 w-1.5 rounded-full ${i === idx ? 'bg-gold' : 'bg-line-strong'}`} />)}
          </span>
        </>
      )}
    </div>
  )
}

function PostCard({ p, links, onComments, onChanged }: { p: SocialPost; links: Record<string, string>; onComments: (p: SocialPost) => void; onChanged: () => void }) {
  const { t } = useTranslation()
  const toast = useToast()
  const [liked, setLiked] = useState(p.liked)
  const [likes, setLikes] = useState(p.likes)
  const [more, setMore] = useState(false)
  const [menu, setMenu] = useState(false)
  useEffect(() => { setLiked(p.liked); setLikes(p.likes) }, [p.liked, p.likes])
  const like = useMutation({ mutationFn: (on: boolean) => setLike(p.id, on), onError: () => { setLiked(p.liked); setLikes(p.likes) } })
  const toggle = (on = !liked) => {
    if (p.status !== 'active' || on === liked) return
    setLiked(on); setLikes((n) => n + (on ? 1 : -1)); like.mutate(on)
    if (on) haptic('select')
  }
  const del = useMutation({ mutationFn: () => deleteSocialPost(p.id), onSuccess: () => { toast(t('social.deleted')); onChanged() } })
  const report = useMutation({ mutationFn: () => reportPost(p.id, ''), onSuccess: () => toast(t('social.reported')) })
  const body = p.body ?? ''
  const long = body.length > 140
  return (
    <article className="flex flex-col gap-0 border-b border-line pb-4 lg:card lg:border lg:pb-4" data-post={p.id} aria-label={t('social.postBy', { name: p.author.name })}>
      <header className="flex items-center gap-3 px-4 py-3">
        <Link to={`/app/community/p/${p.author.key}`} className="flex min-w-0 items-center gap-3 text-ink no-underline">
          <Face p={p.author} url={p.author.avatar ? links[p.author.avatar] : undefined} size={36} />
          <span className="min-w-0">
            <span className="flex items-center gap-1.5 text-[14px] font-bold">{p.author.name}{p.author.staff && <span className="rounded-full bg-accent-tint px-2 py-0.5 text-[10px] font-bold text-gold">{t('social.coach')}</span>}</span>
            <span className="block text-[12px] text-muted">{ago(p.at, t as T)}{p.status === 'pending' ? ` · ${t('social.waiting')}` : p.status === 'declined' ? ` · ${t('social.declined')}` : ''}</span>
          </span>
        </Link>
        <button type="button" className="ml-auto flex h-10 w-10 items-center justify-center text-muted" aria-label={t('social.more')} onClick={() => setMenu(true)}><Icon name="more" size={20} /></button>
      </header>
      {p.media.length > 0 && <Carousel media={p.media} links={links} onDouble={() => toggle(true)} label={t('social.photos', { count: p.media.length })} />}
      <div className={`flex items-center gap-1 px-2 ${p.media.length > 1 ? 'pt-6' : 'pt-2'}`}>
        <button type="button" className={`flex h-11 w-11 items-center justify-center ${liked ? 'text-red' : ''}`} aria-pressed={liked} aria-label={t('social.like')} onClick={() => toggle()} disabled={p.status !== 'active'} data-like>
          <Icon name="heart" size={24} />
        </button>
        <button type="button" className="flex h-11 w-11 items-center justify-center" aria-label={t('social.comment')} onClick={() => onComments(p)} disabled={p.status !== 'active'}><Icon name="chat" size={23} /></button>
      </div>
      <div className="flex flex-col gap-1 px-4">
        {likes > 0 && <span className="text-[14px] font-bold" data-likes>{t('social.likes', { count: likes })}</span>}
        {body && (
          <p className="m-0 text-[14px] leading-relaxed whitespace-pre-line">
            {p.media.length > 0 && <span className="mr-1.5 font-bold">{p.author.name}</span>}
            {long && !more ? `${body.slice(0, 140).trimEnd()}… ` : body}
            {long && !more && <button type="button" className="text-muted" onClick={() => setMore(true)}>{t('social.moreText')}</button>}
          </p>
        )}
        {p.comments > 0 && <button type="button" className="self-start text-[14px] text-muted" onClick={() => onComments(p)}>{t('social.viewComments', { count: p.comments })}</button>}
      </div>
      <Sheet open={menu} onClose={() => setMenu(false)} title={t('social.post')}>
        <div className="flex flex-col gap-2">
          {p.author.mine
            ? <button type="button" className="btn min-h-12 w-full text-red" onClick={() => { setMenu(false); if (window.confirm(t('social.confirmDelete'))) del.mutate() }}>{t('social.delete')}</button>
            : <button type="button" className="btn min-h-12 w-full" onClick={() => { setMenu(false); report.mutate() }}>{t('social.report')}</button>}
          <Link to={`/app/community/p/${p.author.key}`} className="btn min-h-12 w-full no-underline">{t('social.viewProfile')}</Link>
        </div>
      </Sheet>
    </article>
  )
}

function Comments({ post, links, onClose }: { post: SocialPost; links: Record<string, string>; onClose: () => void }) {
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

// New post and new story ------------------------------------------------------------------------------------------------
function Composer({ studioId, story, onClose }: { studioId: string; story: boolean; onClose: () => void }) {
  const { t } = useTranslation()
  const toast = useToast()
  const qc = useQueryClient()
  const pick = useRef<HTMLInputElement>(null)
  const [files, setFiles] = useState<File[]>([])
  const [text, setText] = useState('')
  const urls = useMemo(() => files.map((f) => URL.createObjectURL(f)), [files])
  useEffect(() => () => urls.forEach((u) => URL.revokeObjectURL(u)), [urls])
  useEffect(() => { pick.current?.click() }, [])
  const max = story ? 1 : 10
  const go = useMutation({
    mutationFn: async () => {
      const media: Photo[] = []
      for (const f of files) media.push(await uploadSocialPhoto(studioId, f))
      return story ? addStory(studioId, media[0], text) : socialPost(studioId, text, media)
    },
    onSuccess: (r) => {
      haptic('success')
      toast(r.status === 'active' ? (story ? t('social.storyShared') : t('social.posted')) : t('social.sentForApproval'))
      void qc.invalidateQueries({ queryKey: story ? ['story-rings'] : ['social-feed'] })
      onClose()
    },
  })
  return (
    <Sheet open onClose={onClose} title={story ? t('social.newStory') : t('social.newPost')}>
      <div className="flex flex-col gap-4" data-composer={story ? 'story' : 'post'}>
        <input ref={pick} type="file" accept="image/*" multiple={!story} className="sr-only" aria-label={t('social.choosePhotos')}
          onChange={(e) => { const list = Array.from(e.target.files ?? []).filter((f) => f.type.startsWith('image/')).slice(0, max); if (list.length) setFiles(list) }} />
        {files.length > 0 ? (
          <div className={`grid gap-1.5 ${files.length === 1 ? 'grid-cols-1' : 'grid-cols-3'}`}>
            {urls.map((u, i) => <img key={u} src={u} alt="" className={`w-full rounded-xl object-cover ${files.length === 1 ? (story ? 'aspect-[9/16] max-h-[50dvh]' : 'aspect-[4/5]') : 'aspect-square'}`} data-preview={i} />)}
          </div>
        ) : (
          <button type="button" className="flex aspect-[4/3] w-full flex-col items-center justify-center gap-2 rounded-2xl border border-dashed border-line-strong text-muted" onClick={() => pick.current?.click()}>
            <Icon name="image" size={32} /><span className="text-[14px] font-semibold">{story ? t('social.choosePhoto') : t('social.choosePhotos')}</span>
          </button>
        )}
        {files.length > 0 && <button type="button" className="self-start text-[13px] font-semibold text-gold" onClick={() => pick.current?.click()}>{t('social.change')}</button>}
        <textarea className="input min-h-[96px] resize-none py-3" maxLength={story ? 200 : 2200} placeholder={story ? t('social.storyPlaceholder') : t('community.placeholder')}
          aria-label={story ? t('social.storyPlaceholder') : t('community.placeholder')} value={text} onChange={(e) => setText(e.target.value)} />
        {go.error && <Notice tone="error">{(go.error as Error).message}</Notice>}
        <button type="button" className="btn-gold min-h-[52px] w-full text-[15px]" disabled={go.isPending || (story ? files.length === 0 : files.length === 0 && !text.trim())} onClick={() => go.mutate()}>
          {go.isPending ? t('social.sharing') : t('social.share')}
        </button>
      </div>
    </Sheet>
  )
}

// The community page --------------------------------------------------------------------------------------------------------
export function SocialHome() {
  const { t } = useTranslation()
  const me = useMe()
  const studioId = me.studioId
  const qc = useQueryClient()
  const [which, setWhich] = useState<'all' | 'following'>('all')
  const feed = useInfiniteQuery({
    queryKey: ['social-feed', studioId, null, which],
    queryFn: ({ pageParam }) => (which === 'following' ? socialFollowingFeed(studioId, pageParam as string | null) : socialFeed(studioId, pageParam as string | null)),
    initialPageParam: null as string | null,
    getNextPageParam: (last) => (last.length >= 12 ? last[last.length - 1].at : undefined),
  })
  const rings = useQuery({ queryKey: ['story-rings', studioId], queryFn: () => storyRings(studioId) })
  const posts = feed.data?.pages.flat() ?? []
  const links = useLinks([...posts.flatMap((p) => [...p.media.map((m) => m.path), p.author.avatar]), ...(rings.data ?? []).map((r) => r.author.avatar)])
  const [compose, setCompose] = useState<'post' | 'story' | null>(null)
  const [comments, setComments] = useState<SocialPost | null>(null)
  const [story, setStory] = useState<number | null>(null)
  const more = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const el = more.current
    if (!el) return
    const io = new IntersectionObserver((e) => { if (e[0].isIntersecting && feed.hasNextPage && !feed.isFetchingNextPage) void feed.fetchNextPage() }, { rootMargin: '600px' })
    io.observe(el)
    return () => io.disconnect()
  }, [feed.hasNextPage, feed.isFetchingNextPage]) // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <div className="pb-8 lg:mx-auto lg:max-w-[560px] lg:pt-4" data-social>
      <header className="sticky top-0 z-30 flex items-center gap-1.5 bg-ground/90 px-4 pt-5 pb-3 backdrop-blur sm:gap-2 sm:px-5 lg:static lg:bg-transparent">
        <h1 className="title m-0 min-w-0 flex-1 truncate text-[clamp(22px,7.5vw,30px)]">{t('community.title')}</h1>
        <button type="button" className="icon-btn" aria-label={t('social.newPost')} onClick={() => setCompose('post')} data-new-post><Icon name="plus" size={20} /></button>
        <Link to="/app/challenges" className="icon-btn" aria-label={t('community.challenges')}><Icon name="trophy" size={19} /></Link>
        <Link to="/app/community/me" className="icon-btn" aria-label={t('social.myProfile')}><Icon name="person" size={19} /></Link>
        <Link to="/app/chat" className="icon-btn hidden lg:inline-flex" aria-label={t('nav.chat')}><Icon name="chat" size={19} /></Link>
      </header>
      <StoriesRow studioId={studioId} myName={me.name} links={links} onOpen={setStory} onAdd={() => setCompose('story')} />
      <div role="tablist" aria-label={t('social.feedTabs')} className="mx-5 mb-3 flex gap-1 rounded-2xl border border-line bg-surface p-1">
        {(['all', 'following'] as const).map((k) => (
          <button key={k} type="button" role="tab" aria-selected={which === k} onClick={() => setWhich(k)} data-feed-tab={k}
            className={`flex-1 rounded-xl px-3 py-2 text-[13px] font-semibold ${which === k ? 'bg-surface-3 text-gold' : 'text-muted'}`}>{t(k === 'all' ? 'social.everyone' : 'social.following')}</button>
        ))}
      </div>
      <div className="flex flex-col gap-2 lg:gap-5">
        {feed.isLoading ? <Loading /> : posts.length === 0 && which === 'following' ? (
          <p className="mx-5 rounded-2xl border border-dashed border-line-strong p-6 text-center text-[14px] text-muted" data-following-empty>{t('social.followingEmpty')}</p>
        ) : posts.length === 0 ? (
          <div className="mx-5 flex flex-col items-center gap-3 rounded-2xl border border-dashed border-line-strong p-8 text-center">
            <Icon name="image" size={32} />
            <p className="m-0 text-[15px] font-semibold">{t('community.empty')}</p>
            <button type="button" className="btn-gold btn-sm" onClick={() => setCompose('post')}>{t('social.newPost')}</button>
          </div>
        ) : posts.map((p) => <PostCard key={p.id} p={p} links={links} onComments={setComments} onChanged={() => void qc.invalidateQueries({ queryKey: ['social-feed'] })} />)}
        <div ref={more} aria-hidden="true" />
        {feed.isFetchingNextPage && <Loading />}
      </div>
      {compose && <Composer studioId={studioId} story={compose === 'story'} onClose={() => setCompose(null)} />}
      {comments && <Comments post={comments} links={links} onClose={() => setComments(null)} />}
      {story != null && rings.data && <StoryViewer rings={rings.data} start={story} links={links} onClose={() => setStory(null)} onAddMore={() => { setStory(null); setCompose('story') }} />}
    </div>
  )
}

// A profile ---------------------------------------------------------------------------------------------------------------
export function SocialProfilePage() {
  const { t } = useTranslation()
  const me = useMe()
  const studioId = me.studioId
  const { key } = useParams()
  const person = key && key !== 'me' ? key : null
  const navigate = useNavigate()
  const qc = useQueryClient()
  const toast = useToast()
  const prof = useQuery({ queryKey: ['social-profile', studioId, person], queryFn: () => socialProfile(studioId, person) })
  const posts = useQuery({ queryKey: ['social-feed', studioId, prof.data?.key ?? person], queryFn: () => socialFeed(studioId, null, prof.data?.key ?? person), enabled: !!prof.data })
  const fc = useQuery({ queryKey: ['follow-counts', studioId, person], queryFn: () => followCounts(studioId, person) })
  const toggle = useMutation({
    mutationFn: (on: boolean) => follow(studioId, prof.data!.key, on),
    onSuccess: (r) => {
      haptic('tap')
      qc.setQueryData(['follow-counts', studioId, person], (x: { followers: number; following: number; followed: boolean } | null | undefined) => (x ? { ...x, followed: r.followed, followers: r.followers } : x))
      void qc.invalidateQueries({ queryKey: ['social-feed', studioId, null, 'following'] })
    },
    onError: (e: Error) => toast(e.message),
  })
  const links = useLinks([prof.data?.avatar, ...(posts.data ?? []).flatMap((p) => [p.media[0]?.path, p.author.avatar])])
  const [edit, setEdit] = useState(false)
  const [bio, setBio] = useState('')
  const [open, setOpen] = useState<SocialPost | null>(null)
  const [comments, setComments] = useState<SocialPost | null>(null)
  const pick = useRef<HTMLInputElement>(null)
  const save = useMutation({
    mutationFn: async (v: { file?: File; bio?: string }) => saveSocialProfile(studioId, { avatar: v.file ? (await uploadSocialPhoto(studioId, v.file, 'avatar')).path : null, bio: v.bio ?? null }),
    onSuccess: (d) => { qc.setQueryData(['social-profile', studioId, person], d); void qc.invalidateQueries({ queryKey: ['social-feed'] }); toast(t('social.profileSaved')); setEdit(false) },
  })
  if (prof.isLoading) return <Loading />
  const p = prof.data
  if (!p) return <div className="p-6"><Notice>{t('social.noProfile')}</Notice></div>
  const stats = [
    { k: 'posts', n: p.posts, l: t('social.statPosts') },
    ...(fc.data ? [{ k: 'followers', n: fc.data.followers, l: t('social.statFollowers') }, { k: 'following', n: fc.data.following, l: t('social.statFollowing') }] : []),
    { k: 'likes', n: p.likes, l: t('social.statLikes') },
    { k: 'days', n: p.days, l: t('social.statDays') }, ...(p.staff ? [] : [{ k: 'challenges', n: p.challenges, l: t('social.statChallenges') }]),
  ]
  return (
    <div className="flex flex-col gap-5 px-5 pt-5 pb-8 lg:mx-auto lg:max-w-[720px]" data-profile>
      <div className="flex items-center gap-2">
        <button type="button" className="icon-btn" aria-label={t('social.back')} onClick={() => navigate(-1)}><Icon name="chevronLeft" size={18} /></button>
        <h1 className="m-0 flex-1 truncate text-[18px] font-bold">{p.name}</h1>
      </div>
      <div className="flex items-center gap-5">
        <Face p={p} url={p.avatar ? links[p.avatar] : undefined} size={86} />
        <div className={`grid flex-1 gap-x-1 gap-y-3 text-center ${stats.length > 4 ? 'grid-cols-3' : 'grid-cols-4'}`}>
          {stats.map((s) => <div key={s.k} data-stat={s.k}><div className="text-[18px] font-bold tabular-nums">{s.n.toLocaleString('en-IN')}</div><div className="text-[11px] leading-tight text-muted">{s.l}</div></div>)}
        </div>
      </div>
      <div className="flex flex-col gap-1">
        <span className="flex items-center gap-2 text-[15px] font-bold">{p.name}{p.staff && <span className="rounded-full bg-accent-tint px-2 py-0.5 text-[10px] font-bold text-gold">{p.title}</span>}</span>
        {p.bio && <p className="m-0 text-[14px] leading-relaxed">{p.bio}</p>}
      </div>
      {p.mine && <button type="button" className="btn min-h-11 w-full" onClick={() => { setBio(p.bio ?? ''); setEdit(true) }}>{t('social.editProfile')}</button>}
      {!p.mine && (
        <div className="flex gap-2">
          {fc.data && (
            <button type="button" className={`${fc.data.followed ? 'btn' : 'btn-gold'} min-h-11 flex-1`} disabled={toggle.isPending} onClick={() => toggle.mutate(!fc.data!.followed)}
              aria-pressed={fc.data.followed} data-follow>{fc.data.followed ? t('social.followingBtn') : t('social.follow')}</button>
          )}
          <Link to={`${chatBase(me.role)}/with/${encodeURIComponent(p.key)}`} className="btn min-h-11 flex-1" data-message-person><Icon name="chat" size={17} />{t('chat.message')}</Link>
        </div>
      )}
      <div className="grid grid-cols-3 gap-1" data-grid>
        {(posts.data ?? []).map((x) => (
          <button key={x.id} type="button" className="relative aspect-square overflow-hidden bg-surface-2" onClick={() => setOpen(x)} aria-label={x.body ?? t('social.post')}>
            {x.media[0] ? <Pic src={links[x.media[0].path]} alt="" className="h-full w-full object-cover" /> : <span className="flex h-full w-full items-center p-2 text-left text-[12px] leading-snug">{x.body}</span>}
            {x.media.length > 1 && <span className="absolute top-1.5 right-1.5 text-white drop-shadow"><Icon name="copy" size={16} /></span>}
          </button>
        ))}
      </div>
      {posts.data && posts.data.length === 0 && <p className="m-0 text-center text-[14px] text-muted">{t('social.noPosts')}</p>}
      {open && (
        <Sheet open onClose={() => setOpen(null)} title={t('social.post')}>
          <PostCard p={open} links={links} onComments={(x) => { setOpen(null); setComments(x) }} onChanged={() => { setOpen(null); void posts.refetch(); void prof.refetch() }} />
        </Sheet>
      )}
      {comments && <Comments post={comments} links={links} onClose={() => setComments(null)} />}
      <Sheet open={edit} onClose={() => setEdit(false)} title={t('social.editProfile')}>
        <div className="flex flex-col gap-4">
          <input ref={pick} type="file" accept="image/*" className="sr-only" onChange={(e) => { const f = e.target.files?.[0]; if (f) save.mutate({ file: f }) }} aria-label={t('social.changePhoto')} />
          <button type="button" className="flex items-center gap-4 text-left" onClick={() => pick.current?.click()}>
            <Face p={p} url={p.avatar ? links[p.avatar] : undefined} size={64} />
            <span className="text-[14px] font-semibold text-gold">{t('social.changePhoto')}</span>
          </button>
          <label className="flex flex-col gap-1.5 text-[13px] font-semibold">{t('social.bio')}
            <textarea className="input min-h-[80px] resize-none py-2.5 font-normal" maxLength={150} value={bio} onChange={(e) => setBio(e.target.value)} placeholder={t('social.bioPlaceholder')} />
          </label>
          {save.error && <Notice tone="error">{(save.error as Error).message}</Notice>}
          <button type="button" className="btn-gold min-h-12 w-full" disabled={save.isPending} onClick={() => save.mutate({ bio })}>{t('social.save')}</button>
        </div>
      </Sheet>
    </div>
  )
}
