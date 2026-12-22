import { unzipSync } from 'fflate'
import { supabase } from '../lib/supabase'
import { throwIf } from './studio'
import { uploadPhoto } from './profile'
import { packImage } from '../lib/image'

// Photos from YDL: one ZIP ("YDL photos ….zip") with clients/SF-<code>.jpg, staff/YDL-<code>.jpg and
// trainers/SFT-<code>.jpg. Each photo goes on the client, staff or trainer record with that code (a client's member or
// enquiry code; a staff or trainer code). A record that already has a photo keeps it unless "replace" is ticked.

export type PhotoKind = 'clients' | 'staff' | 'trainers'
export interface PhotoFile { kind: PhotoKind; code: string; data: Uint8Array }
export interface PhotoResult { added: number; kept: number; notFound: { kind: PhotoKind; code: string }[]; failed: { kind: PhotoKind; code: string; message: string }[] }

export function readPhotoZip(buf: ArrayBuffer): PhotoFile[] {
  const files = unzipSync(new Uint8Array(buf))
  const out: PhotoFile[] = []
  for (const [name, data] of Object.entries(files)) {
    const m = name.match(/^(?:.*\/)?(clients|staff|trainers)\/([A-Za-z]+-\d+)\.(?:jpe?g|png|webp)$/i)
    if (m && data.length > 200) out.push({ kind: m[1].toLowerCase() as PhotoKind, code: m[2].toUpperCase(), data })
  }
  return out
}

const chunk = <T,>(a: T[], n: number) => Array.from({ length: Math.ceil(a.length / n) }, (_, i) => a.slice(i * n, i * n + n))

interface Target { id: string; has: boolean; table: 'members' | 'staff' }

async function findTargets(studioId: string, files: PhotoFile[]) {
  const map = new Map<string, Target>()
  const clientCodes = files.filter((f) => f.kind === 'clients').map((f) => f.code)
  for (const part of chunk(clientCodes, 150)) {
    const list = part.map((c) => `"${c}"`).join(',')
    const rows = throwIf(await supabase.from('members').select('id, member_code, enquiry_code, photo_url, deleted_at')
      .eq('studio_id', studioId).or(`member_code.in.(${list}),enquiry_code.in.(${list})`)) as { id: string; member_code: string | null; enquiry_code: string | null; photo_url: string | null; deleted_at: string | null }[]
    // A live record wins over a deleted one with the same code.
    for (const r of [...rows].sort((a, b) => Number(!!b.deleted_at) - Number(!!a.deleted_at))) {
      for (const c of [r.member_code, r.enquiry_code]) if (c && part.includes(c.toUpperCase())) map.set(`clients:${c.toUpperCase()}`, { id: r.id, has: !!r.photo_url, table: 'members' })
    }
  }
  const staffCodes = files.filter((f) => f.kind !== 'clients').map((f) => f.code)
  if (staffCodes.length) {
    // By the YDL code kept on the record (part 80), or a staff code that is the YDL code.
    const list = staffCodes.map((c) => `"${c}"`).join(',')
    let res = await supabase.from('staff').select('id, staff_code, ydl_code, role, photo_url, active, deleted_at').eq('studio_id', studioId).or(`staff_code.in.(${list}),ydl_code.in.(${list})`)
    if (res.error && /ydl_code/.test(res.error.message)) res = await supabase.from('staff').select('id, staff_code, role, photo_url, active, deleted_at').eq('studio_id', studioId).in('staff_code', staffCodes) as typeof res
    const rows = throwIf(res) as { id: string; staff_code: string | null; ydl_code?: string | null; role: string; photo_url: string | null; active: boolean; deleted_at: string | null }[]
    for (const r of rows.filter((x) => !x.deleted_at).sort((a, b) => Number(a.active) - Number(b.active))) {
      const kind: PhotoKind = r.role === 'coach' ? 'trainers' : 'staff'
      for (const c of [r.staff_code, r.ydl_code]) if (c && staffCodes.includes(c.toUpperCase())) map.set(`${kind}:${c.toUpperCase()}`, { id: r.id, has: !!r.photo_url, table: 'staff' })
    }
  }
  return map
}

async function uploadStaffPhoto(studioId: string, staffId: string, blob: Blob) {
  const img = await packImage(blob, 'avatar')
  const path = `${studioId}/staff/${staffId}-${Date.now()}.${img.ext}`
  const up = await supabase.storage.from('studio-media').upload(path, img.blob, { contentType: img.type || 'image/jpeg', upsert: true, cacheControl: '31536000' })
  if (up.error) throw new Error(up.error.message)
  const url = supabase.storage.from('studio-media').getPublicUrl(path).data.publicUrl
  throwIf(await supabase.from('staff').update({ photo_url: url }).eq('id', staffId).select('id'))
}

export async function sendPhotos(studioId: string, files: PhotoFile[], replace: boolean, onProgress: (n: number) => void): Promise<PhotoResult> {
  const targets = await findTargets(studioId, files)
  const res: PhotoResult = { added: 0, kept: 0, notFound: [], failed: [] }
  let done = 0
  const queue = [...files]
  async function worker() {
    for (let f = queue.shift(); f; f = queue.shift()) {
      const t = targets.get(`${f.kind}:${f.code}`)
      try {
        if (!t) res.notFound.push({ kind: f.kind, code: f.code })
        else if (t.has && !replace) res.kept++
        else {
          const blob = new Blob([f.data as BlobPart], { type: 'image/jpeg' })
          if (t.table === 'members') await uploadPhoto(studioId, t.id, blob)
          else await uploadStaffPhoto(studioId, t.id, blob)
          res.added++
        }
      } catch (e) {
        res.failed.push({ kind: f.kind, code: f.code, message: (e as Error).message })
      }
      onProgress(++done)
    }
  }
  await Promise.all([1, 2, 3, 4].map(worker))
  return res
}
