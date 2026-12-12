import { olderDb, supabase } from '../lib/supabase'
import { packImage } from '../lib/image'

// The gym's community, like Instagram: posts with up to 10 photos, likes, comments, stories for 24 hours, profiles.
// Pictures live in the private "community-media" bucket and are shown through links valid for an hour.

async function rpc<T>(fn: string, args: Record<string, unknown>) {
  const res = await supabase.rpc(fn, args)
  if (res.error) throw new Error(res.error.message)
  return res.data as T
}

export interface Person { key: string; name: string; avatar: string | null; staff: boolean; mine: boolean }
export interface Photo { path: string; w?: number; h?: number; kind?: 'video'; poster?: string; duration?: number }
export const isVideo = (m?: Photo | null) => m?.kind === 'video'
export interface SocialPost { id: string; author: Person; body: string | null; media: Photo[]; likes: number; liked: boolean; comments: number; status: 'pending' | 'active' | 'declined'; at: string }
export interface SocialComment { id: string; author: Person; body: string; at: string; mine: boolean }
export interface StoryItem { id: string; path: string; w: number | null; h: number | null; caption: string | null; at: string; status: string; views: number | null }
export interface StoryRing { author: Person; seen: boolean; last: string; items: StoryItem[] }
export interface Profile extends Person { bio: string | null; title: string | null; posts: number; likes: number; days: number; challenges: number }

export const socialFeed = (studioId: string, before?: string | null, person?: string | null) =>
  rpc<SocialPost[]>('social_feed', { p_studio: studioId, p_before: before ?? null, p_limit: 12, p_person: person ?? null })
/** The people they follow, and theirs (part 46). An older database without it gives an empty list. */
export async function socialFollowingFeed(studioId: string, before?: string | null) {
  const res = await supabase.rpc('social_following_feed', { p_studio: studioId, p_before: before ?? null, p_limit: 12 })
  if (res.error) { if (olderDb(res.error.message)) return [] as SocialPost[]; throw new Error(res.error.message) }
  return res.data as SocialPost[]
}
export interface FollowCounts { followers: number; following: number; followed: boolean }
export async function followCounts(studioId: string, person?: string | null) {
  const res = await supabase.rpc('social_follow_counts', { p_studio: studioId, p_person: person ?? null })
  if (res.error) { if (olderDb(res.error.message)) return null; throw new Error(res.error.message) }
  return res.data as FollowCounts
}
export const follow = (studioId: string, person: string, on: boolean) => rpc<{ followed: boolean; followers: number }>('social_follow', { p_studio: studioId, p_person: person, p_on: on })
export const socialPost = (studioId: string, body: string, media: Photo[]) => rpc<{ id: string; status: string }>('social_post', { p_studio: studioId, p_body: body, p_media: media })
export const deleteSocialPost = (id: string) => rpc<void>('social_delete_post', { p_post: id })
export const reportPost = (id: string, reason: string) => rpc<void>('report_post', { p_post: id, p_reason: reason })
export async function setLike(postId: string, on: boolean) {
  const res = on ? await supabase.from('post_claps').insert({ post_id: postId }) : await supabase.from('post_claps').delete().eq('post_id', postId)
  if (res.error && !/duplicate/i.test(res.error.message)) throw new Error(res.error.message)
}
export const commentList = (postId: string) => rpc<SocialComment[]>('post_comment_list', { p_post: postId })
export const addComment = (postId: string, body: string) => rpc<SocialComment[]>('post_comment', { p_post: postId, p_body: body })
export const deleteComment = (id: string) => rpc<void>('post_comment_delete', { p_comment: id })
export const storyRings = (studioId: string) => rpc<StoryRing[]>('story_rings', { p_studio: studioId })
export const addStory = (studioId: string, p: Photo, caption: string) => rpc<{ id: string; status: string }>('story_add', { p_studio: studioId, p_path: p.path, p_w: p.w ?? null, p_h: p.h ?? null, p_caption: caption })
export const storySeen = (id: string) => rpc<void>('story_seen', { p_story: id })
export const deleteStory = (id: string) => rpc<void>('story_delete', { p_story: id })
export const socialProfile = (studioId: string, person?: string | null) => rpc<Profile | null>('social_profile', { p_studio: studioId, p_person: person ?? null })
export const saveSocialProfile = (studioId: string, p: { avatar?: string | null; bio?: string | null }) =>
  rpc<Profile>('save_social_profile', { p_studio: studioId, p_avatar: p.avatar ?? null, p_bio: p.bio ?? null, p_clear_avatar: false })

/** Reels (part 57): community posts with one short video. An older database without them gives an empty list. */
export async function socialReels(studioId: string, before?: string | null) {
  const res = await supabase.rpc('social_reels', { p_studio: studioId, p_before: before ?? null, p_limit: 12 })
  if (res.error) { if (olderDb(res.error.message)) return [] as SocialPost[]; throw new Error(res.error.message) }
  return res.data as SocialPost[]
}

/** Upload a reel made small on the phone (lib/video), with its still, then post it. */
export async function postReel(studioId: string, v: { blob: Blob; poster: Blob | null; width: number; height: number; duration: number }, caption: string,
  onUpload?: (share: number) => void) {
  const id = crypto.randomUUID()
  const path = `${studioId}/${id}.mp4`
  onUpload?.(0.05)
  let poster: string | null = null
  if (v.poster) {
    const up = await supabase.storage.from('community-media').upload(`${studioId}/${id}.jpg`, v.poster, { contentType: 'image/jpeg', upsert: false, cacheControl: '31536000' })
    if (!up.error) poster = `${studioId}/${id}.jpg`
  }
  onUpload?.(0.15)
  const up = await supabase.storage.from('community-media').upload(path, v.blob, { contentType: v.blob.type || 'video/mp4', upsert: false, cacheControl: '31536000' })
  if (up.error) throw new Error(`The video couldn't be uploaded: ${up.error.message}`)
  onUpload?.(0.95)
  return rpc<{ id: string; status: string }>('social_reel', {
    p_studio: studioId, p_body: caption, p_video: { path, poster, w: v.width, h: v.height, duration: Math.round(v.duration * 10) / 10, size: v.blob.size },
  })
}

/** A picture for the community, made small first (see lib/image). */
export async function uploadSocialPhoto(studioId: string, file: File, use: 'photo' | 'avatar' = 'photo'): Promise<Photo> {
  const img = await packImage(file, use)
  const path = `${studioId}/${crypto.randomUUID()}.${img.ext}`
  const up = await supabase.storage.from('community-media').upload(path, img.blob, { contentType: img.type || 'image/jpeg', upsert: false, cacheControl: '31536000' })
  if (up.error) throw new Error(`The picture couldn't be uploaded: ${up.error.message}`)
  return { path, w: img.width, h: img.height }
}

/** Links for pictures, an hour each, fetched together. */
export async function signedLinks(paths: string[]) {
  const list = [...new Set(paths.filter(Boolean))]
  if (!list.length) return {} as Record<string, string>
  const res = await supabase.storage.from('community-media').createSignedUrls(list, 3600)
  if (res.error) return {} as Record<string, string>
  return Object.fromEntries((res.data ?? []).filter((x) => x.signedUrl && x.path).map((x) => [x.path!, x.signedUrl])) as Record<string, string>
}
