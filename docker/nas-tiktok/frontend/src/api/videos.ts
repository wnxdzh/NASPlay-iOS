export interface Video {
  id: number
  title: string
  path?: string | null
  cover: string | null
  duration: number | null
  size: number | null
  codec: string | null
  resolution: string | null
  hlsReady: boolean
  createdAt: string
}

export interface PlayHistory {
  id: number
  videoId: number
  progress: number
  updatedAt: string
}

const BASE = ''

export async function fetchVideos(): Promise<Video[]> {
  const res = await fetch(`${BASE}/api/videos`)
  if (!res.ok) throw new Error('Failed to fetch videos')
  return res.json()
}

export async function fetchHlsUrl(id: number): Promise<string> {
  const res = await fetch(`${BASE}/api/video/${id}/hls`)
  if (!res.ok) throw new Error('Failed to get HLS URL')
  const data = await res.json()
  return data.url as string
}

/**
 * Serves local /videos/... files directly via Nginx zero-copy sendfile + aio threads,
 * bypassing Tomcat & SQLite completely for <2ms Range latency on iPhone AVPlayer.
 * Falls back to /api/video/{id} for SMB or custom paths.
 */
export function getVideoStreamUrl(videoOrId: Video | number): string {
  if (typeof videoOrId === 'object' && videoOrId !== null) {
    if (videoOrId.path && videoOrId.path.startsWith('/videos/')) {
      const rel = videoOrId.path.slice('/videos/'.length)
      const encoded = rel.split('/').map(encodeURIComponent).join('/')
      return `${BASE}/direct-videos/${encoded}`
    }
    return `${BASE}/api/video/${videoOrId.id}`
  }
  return `${BASE}/api/video/${videoOrId}`
}

export async function deleteVideo(videoId: number): Promise<boolean> {
  const res = await fetch(`${BASE}/api/video/${videoId}`, { method: 'DELETE' })
  if (!res.ok) throw new Error('Failed to delete video')
  const data = await res.json()
  return data.success as boolean
}

export async function saveProgress(videoId: number, progress: number): Promise<void> {
  await fetch(`${BASE}/api/history/${videoId}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ progress: Math.floor(progress) }),
  })
}

export async function fetchHistory(): Promise<PlayHistory[]> {
  const res = await fetch(`${BASE}/api/history`)
  if (!res.ok) throw new Error('Failed to fetch history')
  return res.json()
}

export async function triggerScan(): Promise<void> {
  await fetch(`${BASE}/api/scan`, { method: 'POST' })
}

export async function fetchFavoriteIds(): Promise<number[]> {
  const res = await fetch(`${BASE}/api/favorites/ids`)
  if (!res.ok) return []
  return res.json()
}

export async function fetchFavoriteVideos(): Promise<Video[]> {
  const res = await fetch(`${BASE}/api/favorites`)
  if (!res.ok) return []
  return res.json()
}

export async function toggleFavorite(videoId: number): Promise<boolean> {
  const res = await fetch(`${BASE}/api/favorites/${videoId}`, { method: 'POST' })
  const data = await res.json()
  return data.favorited as boolean
}

export interface SmbSettings {
  enabled: boolean
  host: string
  share: string
  path: string
  domain: string
  username: string
  password: string
  videoDir: string
}

export async function fetchSmbSettings(): Promise<SmbSettings> {
  const res = await fetch(`${BASE}/api/settings/smb`)
  if (!res.ok) throw new Error('Failed to fetch settings')
  return res.json()
}

export async function saveAndScan(settings: SmbSettings): Promise<void> {
  const res = await fetch(`${BASE}/api/settings/smb/scan`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(settings),
  })
  if (!res.ok) throw new Error('Failed to save settings')
}

export interface DayStat {
  date: string
  seconds: number
  count: number
}

export interface WatchSummary {
  totalSeconds: number
  totalCount: number
  byDay: DayStat[]
}

export async function fetchWatchSummary(): Promise<WatchSummary> {
  const res = await fetch(`${BASE}/api/stats/watch-summary`)
  if (!res.ok) throw new Error('Failed to fetch stats')
  return res.json()
}

export function formatWatchTime(seconds: number): string {
  if (seconds === 0) return '0 分钟'
  if (seconds < 60) return `${seconds} 秒`
  if (seconds < 3600) return `${Math.floor(seconds / 60)} 分钟`
  const h = Math.floor(seconds / 3600)
  const m = Math.floor((seconds % 3600) / 60)
  return m > 0 ? `${h} 小时 ${m} 分钟` : `${h} 小时`
}

export function formatDuration(seconds: number | null): string {
  if (!seconds) return '0:00'
  const h = Math.floor(seconds / 3600)
  const m = Math.floor((seconds % 3600) / 60)
  const s = Math.floor(seconds % 60)
  if (h > 0) return `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`
  return `${m}:${String(s).padStart(2, '0')}`
}

// ── Deduplication ───────────────────────────────────────────────────────────
export interface DedupItem {
  id: number
  title: string
  path: string
  fileName: string
  size: number | null
  duration: number | null
  createdAt: string
  favorited: boolean
  fileMissing: boolean
}

export interface DedupGroup {
  key: string
  label: string
  keep: DedupItem
  remove: DedupItem[]
  reclaimBytes: number
  verified: boolean
}

export interface DedupPreview {
  totalVideos: number
  groupCount: number
  removableCount: number
  reclaimableBytes: number
  groups: DedupGroup[]
  trashPath: string
  trashFileCount: number
  trashBytes: number
  smbMode: boolean
}

export interface DedupApplyResult {
  removed: number
  reclaimedBytes: number
  skipped: number
  trashPath: string
}

export interface TrashInfo {
  fileCount: number
  bytes: number
  path: string
}

export async function fetchDedupPreview(): Promise<DedupPreview> {
  const res = await fetch(`${BASE}/api/dedup/preview`)
  if (!res.ok) throw new Error('Failed to fetch dedup preview')
  return res.json()
}

export async function applyDedup(ids: number[]): Promise<DedupApplyResult> {
  const res = await fetch(`${BASE}/api/dedup/apply`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ ids }),
  })
  if (!res.ok) throw new Error('Failed to apply dedup')
  return res.json()
}

export async function fetchDedupTrash(): Promise<TrashInfo> {
  const res = await fetch(`${BASE}/api/dedup/trash`)
  if (!res.ok) throw new Error('Failed to fetch trash info')
  return res.json()
}

export async function emptyDedupTrash(): Promise<TrashInfo> {
  const res = await fetch(`${BASE}/api/dedup/trash/empty`, { method: 'POST' })
  if (!res.ok) throw new Error('Failed to empty trash')
  return res.json()
}

export function formatBytes(bytes: number | null): string {
  if (!bytes) return '0 B'
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / 1024 / 1024).toFixed(1)} MB`
  return `${(bytes / 1024 / 1024 / 1024).toFixed(2)} GB`
}
