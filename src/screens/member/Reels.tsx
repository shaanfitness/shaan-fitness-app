import { useEffect, useMemo, useRef, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { useInfiniteQuery, useMutation, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { useMe } from '../../auth'
import { deleteSocialPost, postReel, reportPost, setLike, socialReels, type Photo, type SocialPost } from '../../db/social'
import { packVideo, REEL_MAX_SECONDS, type PackedVideo } from '../../lib/video'
import { haptic } from '../../lib/haptics'
import { useToast } from '../../components/toast'
import { Icon, Loading, Sheet } from '../../components/ui'
import { Notice } from '../../components/controls'
import { Comments, Face, Pic, useLinks } from './socialBits'

// Reels: short videos in the community. They're made small on the phone before upload (lib/video). In the feed a reel
// plays without sound while it's on screen; the Reels tab shows them as a grid, and a tap opens them full screen, one
// after another with a swipe up, sound on a tap, double-tap to like, and comments.

const mb = (n: number) => `${(n / 1024 / 1024).toFixed(n < 10 * 1024 * 1024 ? 1 : 0)} MB`

// In the feed -------------------------------------------------------------------------------------------------------------
export function FeedVideo({ post, m, links }: { post: SocialPost; m: Photo; links: Record<string, string> }) {
  const { t } = useTranslation()
  const navigate = useNavigate()
  const ref = useRef<HTMLVideoElement>(null)
  const [muted, setMuted] = useState(true)
  const ratio = m.w && m.h ? Math.min(Math.max(m.w / m.h, 0.8), 1.91) : 0.8
  useEffect(() => {
    const el = ref.current
    if (!el) return
    const io = new IntersectionObserver(([e]) => { if (e.isIntersecting && e.intersectionRatio >= 0.6) void el.play().catch(() => null); else el.pause() }, { threshold: [0, 0.6] })
    io.observe(el)
    return () => io.disconnect()
  }, [links[m.path]])
  return (
    <div className="relative overflow-hidden bg-black" style={{ aspectRatio: String(ratio) }} data-feed-reel={post.id}>
      <video ref={ref} src={links[m.path]} poster={m.poster ? links[m.poster] : undefined} muted={muted} loop playsInline preload="metadata"
        className="h-full w-full object-cover" onClick={() => navigate(`/app/community/reels?id=${post.id}`)} aria-label={t('reels.reelBy', { name: post.author.name })} />
      <span className="pointer-events-none absolute top-3 right-3 rounded-full bg-black/55 p-1.5 text-white"><Icon name="play" size={14} /></span>
      <button type="button" className="absolute right-3 bottom-3 flex h-9 w-9 items-center justify-center rounded-full bg-black/55 text-white" onClick={() => setMuted((x) => !x)}
        aria-label={muted ? t('reels.sound') : t('reels.mute')} aria-pressed={!muted}><Icon name={muted ? 'soundOff' : 'sound'} size={17} /></button>
    </div>
  )
}

// The Reels tab: a grid ------------------------------------------------------------------------------------------------------
export function ReelsGrid({ studioId }: { studioId: string }) {
  const { t } = useTranslation()
  const [compose, setCompose] = useState(false)
  const q = useInfiniteQuery({
    queryKey: ['social-reels', studioId],
    queryFn: ({ pageParam }) => socialReels(studioId, pageParam as string | null),
    initialPageParam: null as string | null,
    getNextPageParam: (last) => (last.length >= 12 ? last[last.length - 1].at : undefined),
  })
  const reels = q.data?.pages.flat() ?? []
  const links = useLinks(reels.map((r) => r.media[0]?.poster))
  return (
    <div className="px-5" data-reels-grid>
      {q.isLoading ? <Loading /> : (
        <div className="grid grid-cols-3 gap-1">
          <button type="button" className="flex aspect-[9/16] flex-col items-center justify-center gap-2 rounded-xl border border-dashed border-line-strong text-muted hover:text-ink" onClick={() => setCompose(true)} data-new-reel>
            <Icon name="plus" size={26} /><span className="px-2 text-center text-[12px] font-semibold">{t('reels.newReel')}</span>
          </button>
          {reels.map((r) => {
            const m = r.media[0]
            return (
              <Link key={r.id} to={`/app/community/reels?id=${r.id}`} className="relative aspect-[9/16] overflow-hidden rounded-xl bg-surface-2" aria-label={t('reels.reelBy', { name: r.author.name })} data-reel-tile={r.id}>
                {m?.poster && <Pic src={links[m.poster]} alt="" className="h-full w-full object-cover" />}
                <span className="absolute inset-x-0 bottom-0 flex items-center gap-1 bg-gradient-to-t from-black/70 to-transparent px-2 pt-6 pb-1.5 text-[12px] font-semibold text-white">
                  <Icon name="play" size={12} />{m?.duration ? `0:${String(Math.round(m.duration)).padStart(2, '0')}`.replace('0:60', '1:00') : ''}
                  {r.likes > 0 && <span className="ml-auto flex items-center gap-0.5"><Icon name="heart" size={12} />{r.likes}</span>}
                </span>
                {r.status === 'pending' && <span className="absolute top-1.5 left-1.5 rounded-full bg-black/60 px-2 py-0.5 text-[10px] font-semibold text-white">{t('social.waiting')}</span>}
              </Link>
            )
          })}
        </div>
      )}
      {!q.isLoading && reels.length === 0 && <p className="m-0 mt-4 text-center text-[14px] text-muted" data-reels-empty>{t('reels.emptySub')}</p>}
      {q.hasNextPage && <div className="mt-4 flex justify-center"><button type="button" className="btn btn-sm" disabled={q.isFetchingNextPage} onClick={() => void q.fetchNextPage()}>{t('reels.more')}</button></div>}
      {compose && <ReelComposer studioId={studioId} onClose={() => setCompose(false)} />}
    </div>
  )
}

// Making a reel -----------------------------------------------------------------------------------------------------------------
export function ReelComposer({ studioId, onClose }: { studioId: string; onClose: () => void }) {
  const { t } = useTranslation()
  const toast = useToast()
  const qc = useQueryClient()
  const pick = useRef<HTMLInputElement>(null)
  const [file, setFile] = useState<File | null>(null)
  const [packed, setPacked] = useState<PackedVideo | null>(null)
  const [progress, setProgress] = useState(0)
  const [error, setError] = useState<string | null>(null)
  const [text, setText] = useState('')
  const [sending, setSending] = useState<number | null>(null)
  const preview = useMemo(() => (packed ? URL.createObjectURL(packed.blob) : null), [packed])
  useEffect(() => () => { if (preview) URL.revokeObjectURL(preview) }, [preview])
  useEffect(() => { pick.current?.click() }, [])
  const choose = async (f: File) => {
    setFile(f); setPacked(null); setError(null); setProgress(0)
    try { setPacked(await packVideo(f, setProgress)) } catch (e) { setError((e as Error).message); setFile(null) }
  }
  const share = useMutation({
    mutationFn: () => postReel(studioId, packed!, text, setSending),
    onSuccess: (r) => {
      haptic('success')
      toast(r.status === 'active' ? t('reels.posted') : t('social.sentForApproval'))
      void qc.invalidateQueries({ queryKey: ['social-reels'] })
      void qc.invalidateQueries({ queryKey: ['social-feed'] })
      onClose()
    },
    onError: () => setSending(null),
  })
  const packing = !!file && !packed && !error
  return (
    <Sheet open onClose={() => { if (!share.isPending) onClose() }} title={t('reels.newReel')}>
      <div className="flex flex-col gap-4" data-reel-composer>
        <input ref={pick} type="file" accept="video/*" className="sr-only" aria-label={t('reels.choose', { n: REEL_MAX_SECONDS })}
          onChange={(e) => { const f = e.target.files?.[0]; e.target.value = ''; if (f) void choose(f) }} />
        {!file && !packed && (
          <button type="button" className="flex aspect-[4/3] w-full flex-col items-center justify-center gap-2 rounded-2xl border border-dashed border-line-strong text-muted" onClick={() => pick.current?.click()}>
            <Icon name="play" size={30} /><span className="text-[14px] font-semibold">{t('reels.choose', { n: REEL_MAX_SECONDS })}</span>
          </button>
        )}
        {packing && (
          <div className="flex flex-col gap-2.5 rounded-2xl bg-surface-2 p-5" role="status" data-reel-packing>
            <span className="text-[15px] font-semibold">{t('reels.packing', { pct: Math.round(progress * 100) })}</span>
            <span className="h-1.5 overflow-hidden rounded-full bg-line"><span className="block h-full rounded-full bg-gold transition-[width] duration-300" style={{ width: `${Math.max(4, progress * 100)}%` }} /></span>
            <span className="text-[13px] text-muted">{t('reels.packingNote')}</span>
          </div>
        )}
        {packed && preview && (
          <>
            <video src={preview} controls playsInline loop className="max-h-[46dvh] w-full rounded-2xl bg-black object-contain" data-reel-preview />
            <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-[12px] text-muted" data-reel-sizes>
              {file && packed.packed && <span>{t('reels.sizes', { from: mb(file.size), to: mb(packed.blob.size) })}</span>}
              <span>{Math.round(packed.duration)} s</span>
              <button type="button" className="ml-auto font-semibold text-gold" disabled={share.isPending} onClick={() => pick.current?.click()}>{t('reels.change')}</button>
            </div>
            {packed.trimmed && <Notice>{t('reels.trimmed', { n: REEL_MAX_SECONDS })}</Notice>}
            <textarea className="input min-h-[80px] resize-none py-3" maxLength={2200} placeholder={t('reels.caption')} aria-label={t('reels.caption')} value={text} onChange={(e) => setText(e.target.value)} />
          </>
        )}
        {error && <Notice tone="error">{error}</Notice>}
        {share.error && <Notice tone="error">{(share.error as Error).message}</Notice>}
        {packed && (
          <button type="button" className="btn-gold min-h-[52px] w-full text-[15px]" disabled={share.isPending} onClick={() => share.mutate()} data-share-reel>
            {share.isPending ? t('reels.uploading', { pct: Math.round((sending ?? 0) * 100) }) : t('reels.share')}
          </button>
        )}
      </div>
    </Sheet>
  )
}

// Full screen, one after another ---------------------------------------------------------------------------------------------------
export default function ReelsPage() {
  const { t } = useTranslation()
  const me = useMe()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const startId = params.get('id')
  const q = useInfiniteQuery({
    queryKey: ['social-reels', me.studioId],
    queryFn: ({ pageParam }) => socialReels(me.studioId, pageParam as string | null),
    initialPageParam: null as string | null,
    getNextPageParam: (last) => (last.length >= 12 ? last[last.length - 1].at : undefined),
  })
  const reels = useMemo(() => q.data?.pages.flat() ?? [], [q.data])
  const links = useLinks(reels.flatMap((r) => [r.media[0]?.path, r.media[0]?.poster, r.author.avatar]))
  const box = useRef<HTMLDivElement>(null)
  const [cur, setCur] = useState(0)
  const [muted, setMuted] = useState(true)
  const [compose, setCompose] = useState(false)
  const [comments, setComments] = useState<SocialPost | null>(null)
  const placed = useRef(false)
  useEffect(() => {
    if (placed.current || !reels.length || !box.current) return
    const i = Math.max(0, reels.findIndex((r) => r.id === startId))
    box.current.scrollTop = i * box.current.clientHeight
    setCur(i)
    placed.current = true
  }, [reels, startId])
  useEffect(() => { if (cur >= reels.length - 3 && q.hasNextPage && !q.isFetchingNextPage) void q.fetchNextPage() }, [cur, reels.length, q])
  const close = () => (window.history.length > 1 ? navigate(-1) : navigate('/app/community'))
  return (
    <div className="fixed inset-0 z-50 bg-black text-white" data-reels-viewer>
      <div ref={box} className="h-full snap-y snap-mandatory overflow-y-auto overscroll-contain [scrollbar-width:none]"
        onScroll={(e) => { const el = e.currentTarget; const i = Math.round(el.scrollTop / Math.max(1, el.clientHeight)); if (i !== cur) setCur(i) }}>
        {q.isLoading ? <div className="flex h-full items-center justify-center"><Loading /></div> : reels.length === 0 ? (
          <div className="flex h-full flex-col items-center justify-center gap-3 px-8 text-center" data-reels-empty>
            <Icon name="play" size={36} />
            <p className="m-0 text-[17px] font-semibold">{t('reels.empty')}</p>
            <p className="m-0 text-[14px] text-white/70">{t('reels.emptySub')}</p>
            <button type="button" className="btn-gold btn-sm mt-1" onClick={() => setCompose(true)}>{t('reels.first')}</button>
          </div>
        ) : reels.map((r, i) => (
          <ReelItem key={r.id} r={r} links={links} active={i === cur} near={Math.abs(i - cur) <= 1} muted={muted} onMuted={setMuted} onComments={() => setComments(r)}
            onGone={() => void q.refetch()} />
        ))}
      </div>
      <div className="pointer-events-none absolute inset-x-0 top-0 flex items-center gap-2 bg-gradient-to-b from-black/60 to-transparent px-3 pt-[calc(10px+env(safe-area-inset-top))] pb-8">
        <button type="button" className="pointer-events-auto flex h-11 w-11 items-center justify-center rounded-full" aria-label={t('reels.back')} onClick={close}><Icon name="chevronLeft" size={24} /></button>
        <h1 className="m-0 flex-1 text-[18px] font-bold">{t('reels.title')}</h1>
        <button type="button" className="pointer-events-auto flex h-11 w-11 items-center justify-center rounded-full" aria-label={muted ? t('reels.sound') : t('reels.mute')} aria-pressed={!muted}
          onClick={() => setMuted((x) => !x)} data-reels-sound><Icon name={muted ? 'soundOff' : 'sound'} size={22} /></button>
        <button type="button" className="pointer-events-auto flex h-11 w-11 items-center justify-center rounded-full" aria-label={t('reels.newReel')} onClick={() => setCompose(true)}><Icon name="plus" size={24} /></button>
      </div>
      {compose && <ReelComposer studioId={me.studioId} onClose={() => setCompose(false)} />}
      {comments && <Comments post={comments} links={links} onClose={() => { setComments(null); void q.refetch() }} />}
    </div>
  )
}

function ReelItem({ r, links, active, near, muted, onMuted, onComments, onGone }: {
  r: SocialPost; links: Record<string, string>; active: boolean; near: boolean; muted: boolean; onMuted: (m: boolean) => void; onComments: () => void; onGone: () => void
}) {
  const { t } = useTranslation()
  const toast = useToast()
  const ref = useRef<HTMLVideoElement>(null)
  const bar = useRef<HTMLSpanElement>(null)
  const m = r.media[0]
  const [liked, setLiked] = useState(r.liked)
  const [likes, setLikes] = useState(r.likes)
  const [paused, setPaused] = useState(false)
  const [burst, setBurst] = useState(0)
  const [menu, setMenu] = useState(false)
  const [more, setMore] = useState(false)
  const last = useRef(0)
  const tapTimer = useRef<number | null>(null)
  useEffect(() => { setLiked(r.liked); setLikes(r.likes) }, [r.liked, r.likes])
  useEffect(() => {
    const el = ref.current
    if (!el) return
    if (active) { el.currentTime = 0; setPaused(false); void el.play().catch(() => { el.muted = true; onMuted(true); void el.play().catch(() => setPaused(true)) }) }
    else el.pause()
  }, [active, links[m?.path ?? '']]) // eslint-disable-line react-hooks/exhaustive-deps
  const like = useMutation({ mutationFn: (on: boolean) => setLike(r.id, on), onError: () => { setLiked(r.liked); setLikes(r.likes) } })
  const toggleLike = (on = !liked) => {
    if (r.status !== 'active' || on === liked) return
    setLiked(on); setLikes((n) => n + (on ? 1 : -1)); like.mutate(on)
    if (on) haptic('select')
  }
  const del = useMutation({ mutationFn: () => deleteSocialPost(r.id), onSuccess: () => { toast(t('social.deleted')); onGone() } })
  const report = useMutation({ mutationFn: () => reportPost(r.id, ''), onSuccess: () => toast(t('social.reported')) })
  const tap = () => {
    const now = Date.now()
    if (now - last.current < 300) {
      if (tapTimer.current) window.clearTimeout(tapTimer.current)
      tapTimer.current = null; last.current = 0
      toggleLike(true); setBurst((b) => b + 1); haptic('success')
      return
    }
    last.current = now
    tapTimer.current = window.setTimeout(() => {
      tapTimer.current = null
      const el = ref.current
      if (!el) return
      if (muted) { onMuted(false); el.muted = false; if (el.paused) void el.play(); return }   // the first tap turns the sound on
      if (el.paused) { void el.play(); setPaused(false) } else { el.pause(); setPaused(true) }
    }, 300)
  }
  const body = r.body ?? ''
  return (
    <section className="relative h-full w-full snap-start snap-always overflow-hidden" aria-label={t('reels.reelBy', { name: r.author.name })} data-reel={r.id} data-active={active || undefined}>
      <video ref={ref} src={near ? links[m?.path ?? ''] : undefined} poster={m?.poster ? links[m.poster] : undefined} muted={muted} loop playsInline preload={active ? 'auto' : 'metadata'}
        className="absolute inset-0 h-full w-full object-contain" onClick={tap}
        onTimeUpdate={(e) => { const el = e.currentTarget; if (bar.current && el.duration) bar.current.style.width = `${(el.currentTime / el.duration) * 100}%` }} />
      {burst > 0 && <span key={burst} className="heart-burst pointer-events-none absolute inset-0 flex items-center justify-center text-white" aria-hidden="true"><Icon name="heart" size={110} /></span>}
      {paused && <span className="pointer-events-none absolute inset-0 flex items-center justify-center" aria-hidden="true"><span className="rounded-full bg-black/45 p-5"><Icon name="play" size={40} /></span></span>}
      <div className="absolute right-2 bottom-[calc(96px+env(safe-area-inset-bottom))] z-10 flex flex-col items-center gap-4">
        <button type="button" className={`flex flex-col items-center gap-1 text-[12px] font-semibold ${liked ? 'text-red' : ''}`} aria-pressed={liked} aria-label={t('social.like')} disabled={r.status !== 'active'} onClick={() => toggleLike()} data-reel-like>
          <span className="flex h-11 w-11 items-center justify-center rounded-full bg-black/30"><Icon name="heart" size={26} /></span><span className="text-white">{likes}</span>
        </button>
        <button type="button" className="flex flex-col items-center gap-1 text-[12px] font-semibold" aria-label={t('social.comment')} disabled={r.status !== 'active'} onClick={onComments} data-reel-comments>
          <span className="flex h-11 w-11 items-center justify-center rounded-full bg-black/30"><Icon name="chat" size={25} /></span>{r.comments}
        </button>
        <button type="button" className="flex h-11 w-11 items-center justify-center rounded-full bg-black/30" aria-label={t('social.more')} onClick={() => setMenu(true)} data-reel-menu><Icon name="more" size={22} /></button>
      </div>
      <div className="absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/75 via-black/30 to-transparent px-4 pt-16 pr-16 pb-[calc(18px+env(safe-area-inset-bottom))]">
        <Link to={`/app/community/p/${r.author.key}`} className="flex items-center gap-2.5 text-white no-underline">
          <Face p={r.author} url={r.author.avatar ? links[r.author.avatar] : undefined} size={34} />
          <span className="text-[15px] font-bold">{r.author.name}</span>
          {r.author.staff && <span className="rounded-full bg-white/20 px-2 py-0.5 text-[10px] font-bold">{t('social.coach')}</span>}
          {r.status === 'pending' && <span className="rounded-full bg-white/20 px-2 py-0.5 text-[10px] font-semibold">{t('social.waiting')}</span>}
        </Link>
        {body && (
          <p className={`m-0 mt-2 text-[14px] leading-snug whitespace-pre-line ${more ? '' : 'line-clamp-2'}`} onClick={() => setMore((x) => !x)}>{body}</p>
        )}
        <span className="absolute inset-x-0 bottom-0 h-0.5 bg-white/20"><span ref={bar} className="block h-full bg-white" style={{ width: 0 }} /></span>
      </div>
      <Sheet open={menu} onClose={() => setMenu(false)} title={t('reels.reel')}>
        <div className="flex flex-col gap-2">
          {r.author.mine
            ? <button type="button" className="btn min-h-12 w-full text-red" onClick={() => { setMenu(false); if (window.confirm(t('reels.confirmDelete'))) del.mutate() }} data-reel-delete>{t('social.delete')}</button>
            : <button type="button" className="btn min-h-12 w-full" onClick={() => { setMenu(false); report.mutate() }}>{t('reels.report')}</button>}
          <Link to={`/app/community/p/${r.author.key}`} className="btn min-h-12 w-full no-underline">{t('social.viewProfile')}</Link>
        </div>
      </Sheet>
    </section>
  )
}
