<script setup lang="ts">
import { ref, watch, onMounted, onUnmounted, computed, inject, type Ref } from 'vue'
import Hls from 'hls.js'
import { type Video, getVideoStreamUrl, saveProgress, formatDuration, deleteVideo } from '../api/videos'

const props = defineProps<{
  video: Video
  slotOffsetPercent: -100 | 0 | 100
  isActive: boolean
  isMuted: boolean
  isDraggingVertical: boolean
  isFavorited?: boolean
}>()

const emit = defineEmits<{
  'register-video': [videoId: number, el: HTMLVideoElement | null]
  'toggle-favorite': [videoId: number]
  'toggle-mute': []
  'force-muted': []
  'delete': [videoId: number]
}>()

// ── Injected app state ────────────────────────────────────────────────────
const isTv          = typeof window !== 'undefined' && !!(window as any).AndroidTV
// All iPhone browsers use WebKit. Multiple preloaded MP4s can exhaust its media
// connections, leaving later videos permanently seeking after currentTime changes.
const isIOS         = typeof navigator !== 'undefined' && (
  /iPad|iPhone|iPod/.test(navigator.userAgent) ||
  (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)
)
interface TvCommand { action: string; seq: number }
const tvCommand     = inject<Ref<TvCommand>>('tvCommand', ref({ action: 'ok', seq: 0 }))
const tvModalOpen   = inject<Ref<boolean>>('tvModalOpen', ref(false))
const revealNav     = inject<() => void>('revealNav', () => {})
const showRightBar  = inject<Ref<boolean>>('showRightBar', ref(true))
const showBottomNav = inject<Ref<boolean>>('showBottomNav', ref(false))
const isAppPaused   = inject<Ref<boolean>>('isAppPaused', ref(false))

const isFullscreenRef = inject<Ref<boolean>>('isFullscreen', ref(false))
const setFullscreen   = inject<(v: boolean) => void>('setFullscreen', () => {})
const isFullscreen    = computed(() => isFullscreenRef.value)
function toggleFullscreen() { setFullscreen(!isFullscreen.value) }

// ── Slide Player State (ReelDeck-style persistent <video> per video.id) ───
const videoRef          = ref<HTMLVideoElement | null>(null)
const isBuffering       = ref(true)
const userPaused        = ref(false)
const currentTime       = ref(0)
const duration          = ref(props.video.duration ?? 0)
const showPauseIcon     = ref(false)
const bufferedPercent   = ref(0)
const showDeleteConfirm = ref(false)
const showMoreMenu      = ref(false)
const isDeleting        = ref(false)
const deleteError       = ref('')

// Proportional seek HUD state
const seekHudMain       = ref('')
const seekHudSub        = ref('')
const scrubbing         = ref(false)
const previewTime       = ref<number | null>(null)

let hls: Hls | null = null
let progressTimer: ReturnType<typeof setInterval> | null = null
let deferredSaveTimer: ReturnType<typeof setTimeout> | null = null
let pauseIconTimer: ReturnType<typeof setTimeout> | null = null
let seekHudTimer: ReturnType<typeof setTimeout> | null = null
let seekWatchdog: ReturnType<typeof setTimeout> | null = null
let pendingSeekTime: number | null = null
let resumeTime = 0
let seekRecoveryUsed = false

const streamSrc = computed(() =>
  props.video.hlsReady ? undefined : getVideoStreamUrl(props.video)
)

const effectiveTime = computed(() =>
  previewTime.value !== null ? previewTime.value : currentTime.value
)

const progressPercent = computed(() =>
  duration.value > 0 ? Math.max(0, Math.min(100, (effectiveTime.value / duration.value) * 100)) : 0
)

const showQuickSeekPills = computed(() =>
  !isTv && props.isActive && (userPaused.value || showBottomNav.value) && duration.value > 0
)

function queueSaveProgress(vid: number, sec: number) {
  if (sec <= 0.5) return
  if (deferredSaveTimer) clearTimeout(deferredSaveTimer)
  deferredSaveTimer = setTimeout(() => {
    deferredSaveTimer = null
    saveProgress(vid, sec).catch(() => {})
  }, 800)
}

// ── ReelDeck Prime Frame on Adjacent Slides ───────────────────────────────
function primeFrame() {
  const vid = videoRef.value
  if (!vid || props.isActive || isIOS) return
  if (vid.currentTime === 0 && vid.duration > 0.2) {
    try {
      vid.currentTime = 0.05
    } catch {
      // Ignore seek errors while loading
    }
  }
}

function playWithMutedFallback(vid: HTMLVideoElement) {
  vid.muted = props.isMuted
  const p = vid.play()
  if (p && typeof p.catch === 'function') {
    p.catch((err: unknown) => {
      const name = (err as { name?: string })?.name || ''
      if (name === 'AbortError') return
      vid.muted = true
      emit('force-muted')
      vid.play().catch(() => {})
    })
  }
}

function clearSeekWatchdog() {
  if (seekWatchdog) {
    clearTimeout(seekWatchdog)
    seekWatchdog = null
  }
}

// pause() does not stop WebKit's background MP4 download. Detaching an inactive
// source does, keeping the connection pool free for the visible video's seeks.
function releaseInactiveVideo(vid: HTMLVideoElement) {
  clearSeekWatchdog()
  vid.pause()
  vid.muted = true
  if (!isIOS || hls || !streamSrc.value) return
  resumeTime = vid.currentTime
  vid.preload = 'none'
  vid.removeAttribute('src')
  vid.load()
}

function attachActiveVideo(vid: HTMLVideoElement): boolean {
  if (!isIOS || hls || !streamSrc.value || vid.getAttribute('src') === streamSrc.value) return false
  if (pendingSeekTime === null && resumeTime > 0.5) pendingSeekTime = resumeTime
  resumeTime = 0
  seekRecoveryUsed = false
  vid.src = streamSrc.value
  vid.preload = 'auto'
  vid.load()
  return true
}

function recoverStalledSeek(vid: HTMLVideoElement, targetSec: number) {
  if (!props.isActive || seekRecoveryUsed || !streamSrc.value) return
  seekRecoveryUsed = true
  pendingSeekTime = targetSec
  isBuffering.value = true
  vid.pause()
  // load() aborts the Range request WebKit left stuck, then loadedmetadata
  // reapplies the exact target instead of merely moving the progress label.
  vid.src = streamSrc.value
  vid.load()
}

function armSeekWatchdog(targetSec: number) {
  clearSeekWatchdog()
  if (!isIOS || hls || !streamSrc.value) return
  seekWatchdog = setTimeout(() => {
    seekWatchdog = null
    const vid = videoRef.value
    if (!vid || !props.isActive) return
    if (!vid.seeking && vid.readyState >= 3) {
      isBuffering.value = false
      return
    }
    recoverStalledSeek(vid, targetSec)
  }, 3000)
}

// Manage play/pause when slide becomes active or inactive (matching ReelDeck ReelSlide)
watch(
  () => props.isActive,
  (active) => {
    const vid = videoRef.value
    if (!vid) return

    if (!active) {
      showDeleteConfirm.value = false
      showMoreMenu.value = false
      deleteError.value = ''
      seekHudMain.value = ''
      seekHudSub.value = ''
      showPauseIcon.value = false
      stopProgressTracking()
      releaseInactiveVideo(vid)
      return
    }

    userPaused.value = false
    vid.muted = props.isMuted
    const reattached = attachActiveVideo(vid)

    const applyAndPlay = () => {
      const dur = vid.duration || 0
      if (dur > 0) duration.value = dur
      if (pendingSeekTime !== null) {
        const t = pendingSeekTime
        pendingSeekTime = null
        applyHardwareSeek(t)
      }
      if (vid.readyState >= 3) isBuffering.value = false
      if (vid.paused && !userPaused.value && !isAppPaused.value) {
        playWithMutedFallback(vid)
      } else if (vid.readyState >= 3 && !vid.seeking) {
        isBuffering.value = false
      }
    }

    if (!reattached && vid.readyState >= 1) {
      applyAndPlay()
    } else {
      isBuffering.value = true
      vid.addEventListener('loadedmetadata', applyAndPlay, { once: true })
    }
    startProgressTracking()
  }
)

watch(() => props.isMuted, (muted) => {
  if (videoRef.value && props.isActive) {
    videoRef.value.muted = muted
  }
})

watch(isAppPaused, (paused) => {
  const vid = videoRef.value
  if (!vid || !props.isActive) return
  if (paused) {
    vid.pause()
  } else if (!userPaused.value) {
    playWithMutedFallback(vid)
  }
})

onMounted(() => {
  const vid = videoRef.value
  emit('register-video', props.video.id, vid)

  if (vid && props.video.hlsReady && Hls.isSupported()) {
    hls = new Hls({
      enableWorker: true,
      lowLatencyMode: false,
      maxBufferLength: 15,
      maxMaxBufferLength: 30,
      backBufferLength: 10,
      startFragPrefetch: true,
      capLevelToPlayerSize: true,
    })
    hls.loadSource(`/hls/${props.video.id}/index.m3u8`)
    hls.attachMedia(vid)
  }

  if (!vid) return

  if (!props.isActive) {
    if (isIOS) releaseInactiveVideo(vid)
    else if (vid.readyState >= 1) primeFrame()
    else vid.addEventListener('loadedmetadata', primeFrame, { once: true })
  } else {
    const startActive = () => {
      const dur = vid.duration || 0
      if (dur > 0) duration.value = dur
      if (vid.readyState >= 3) isBuffering.value = false
      if (vid.paused && !isAppPaused.value) {
        playWithMutedFallback(vid)
      }
    }
    if (vid.readyState >= 1) startActive()
    else {
      isBuffering.value = true
      vid.addEventListener('loadedmetadata', startActive, { once: true })
    }
    startProgressTracking()
  }
})

onUnmounted(() => {
  emit('register-video', props.video.id, null)
  if (deferredSaveTimer) clearTimeout(deferredSaveTimer)
  if (pauseIconTimer) clearTimeout(pauseIconTimer)
  if (seekHudTimer) clearTimeout(seekHudTimer)
  clearSeekWatchdog()
  pendingSeekTime = null
  stopProgressTracking()
  if (hls) { hls.destroy(); hls = null }
})

// ── Proportional Seeking (按视频总时长比例快进/快退) ─────────────────────
function effectiveDuration(): number {
  return duration.value || props.video.duration || 0
}

function applyHardwareSeek(targetSec: number) {
  const v = videoRef.value
  if (!v) return
  if (v.readyState < 1) {
    // Metadata not loaded yet: queue seek so it applies immediately on loadedmetadata
    pendingSeekTime = targetSec
    isBuffering.value = true
    return
  }
  pendingSeekTime = null
  const dur = Number.isFinite(v.duration) && v.duration > 0 ? v.duration : effectiveDuration()
  const maxSeek = dur > 1 ? dur - 0.5 : dur
  const clamped = dur > 0 ? Math.max(0, Math.min(maxSeek, targetSec)) : Math.max(0, targetSec)

  v.currentTime = clamped
  isBuffering.value = true
  currentTime.value = clamped
  armSeekWatchdog(clamped)
}

function showProportionalHud(targetSec: number, deltaRatio: number) {
  const dur = effectiveDuration()
  if (dur <= 0) return
  const pct = Math.round((targetSec / dur) * 100)
  const deltaPct = Math.round(deltaRatio * 100)
  const sign = deltaPct > 0 ? '+' : ''
  seekHudMain.value = `${pct}%`
  seekHudSub.value = `${formatDuration(targetSec)} / ${formatDuration(dur)}${deltaPct !== 0 ? ` (${sign}${deltaPct}%)` : ''}`
  if (seekHudTimer) clearTimeout(seekHudTimer)
  seekHudTimer = setTimeout(() => {
    if (!scrubbing.value) {
      seekHudMain.value = ''
      seekHudSub.value = ''
    }
  }, 850)
}

function seekByRatio(ratioDelta: number) {
  const v = videoRef.value
  const dur = effectiveDuration()
  if (!v || !props.isActive || dur <= 0) return
  const rawDeltaSec = dur * ratioDelta
  const minStep = Math.min(3, dur * 0.25)
  const deltaSec = Math.abs(rawDeltaSec) < minStep
    ? (ratioDelta >= 0 ? minStep : -minStep)
    : rawDeltaSec
  const base = previewTime.value ?? (pendingSeekTime ?? v.currentTime)
  const target = Math.max(0, Math.min(dur, base + deltaSec))
  previewTime.value = null
  seekRecoveryUsed = false
  applyHardwareSeek(target)
  showProportionalHud(target, (target - base) / dur)
  queueSaveProgress(props.video.id, target)
}

let dragBaseTime = 0

function beginHorizontalScrub() {
  const dur = effectiveDuration()
  if (dur <= 0 || !props.isActive) return
  scrubbing.value = true
  dragBaseTime = pendingSeekTime ?? (videoRef.value?.currentTime ?? currentTime.value)
  previewTime.value = dragBaseTime
}

function updateHorizontalScrub(dxPx: number, viewportWidth: number) {
  const dur = effectiveDuration()
  if (!scrubbing.value || dur <= 0) return
  // Full screen width drag = 60% of total video duration
  const ratioDelta = (dxPx / Math.max(280, viewportWidth)) * 0.60
  const target = Math.max(0, Math.min(dur, dragBaseTime + dur * ratioDelta))
  previewTime.value = target
  showProportionalHud(target, (target - dragBaseTime) / dur)
}

function endHorizontalScrub() {
  if (!scrubbing.value) return
  scrubbing.value = false
  const finalTime = previewTime.value
  previewTime.value = null
  if (finalTime !== null) {
    // Commit hardware seek ONCE on release so iOS AVPlayer never aborts its own Range request mid-drag!
    seekRecoveryUsed = false
    applyHardwareSeek(finalTime)
    queueSaveProgress(props.video.id, finalTime)
  }
  if (seekHudTimer) clearTimeout(seekHudTimer)
  seekHudTimer = setTimeout(() => {
    seekHudMain.value = ''
    seekHudSub.value = ''
  }, 650)
}

function handleStageTap(clientX: number, viewportWidth: number, isDouble: boolean) {
  if (!props.isActive) return
  if (showMoreMenu.value) { showMoreMenu.value = false; return }

  if (isDouble) {
    if (clientX < viewportWidth / 3) {
      seekByRatio(-0.10)
    } else if (clientX > (viewportWidth * 2) / 3) {
      seekByRatio(0.10)
    } else {
      togglePlay()
    }
    return
  }

  revealNav()
  togglePlay()
}

defineExpose({
  beginHorizontalScrub,
  updateHorizontalScrub,
  endHorizontalScrub,
  handleStageTap,
})

// ── Video DOM events ──────────────────────────────────────────────────────
function onPlay() {
  const v = videoRef.value
  if (!props.isActive || !v || v.seeking || v.readyState < 3) return
  clearSeekWatchdog()
  isBuffering.value = false
}

function onPause() {
  if (!props.isActive) return
  const v = videoRef.value
  if (v && v.currentTime > 1) {
    queueSaveProgress(props.video.id, v.currentTime)
  }
}

function onWaiting() {
  if (!props.isActive) return
  isBuffering.value = true
}

function onCanPlay() {
  if (!props.isActive) return
  if (!videoRef.value?.seeking) clearSeekWatchdog()
  isBuffering.value = false
}

function onSeeked() {
  if (!props.isActive) return
  const v = videoRef.value
  if (!v) return
  if (v.readyState >= 3) {
    clearSeekWatchdog()
    isBuffering.value = false
  } else {
    isBuffering.value = true
    armSeekWatchdog(v.currentTime)
  }
  if (!scrubbing.value) {
    currentTime.value = v.currentTime
  }
}

function onTimeUpdate() {
  const v = videoRef.value
  if (!v || !props.isActive || scrubbing.value || v.seeking) return
  clearSeekWatchdog()
  isBuffering.value = false
  currentTime.value = v.currentTime
  if (Number.isFinite(v.duration) && v.duration > 0) duration.value = v.duration
}

function onLoadedMetadata() {
  const v = videoRef.value
  if (v && Number.isFinite(v.duration) && v.duration > 0) duration.value = v.duration
  if (props.isActive && pendingSeekTime !== null) {
    const t = pendingSeekTime
    pendingSeekTime = null
    applyHardwareSeek(t)
  }
  if (props.isActive && v && v.paused && !userPaused.value && !isAppPaused.value) {
    playWithMutedFallback(v)
  }
}

function onProgress() {
  const v = videoRef.value
  if (!v || !duration.value || !props.isActive) return
  const buf = v.buffered
  if (buf.length > 0) bufferedPercent.value = (buf.end(buf.length - 1) / duration.value) * 100
}

function togglePlay() {
  const v = videoRef.value
  if (!v || !props.isActive) return
  if (v.paused) {
    userPaused.value = false
    playWithMutedFallback(v)
  } else {
    userPaused.value = true
    v.pause()
    flashPauseIcon()
  }
}

function flashPauseIcon() {
  showPauseIcon.value = true
  if (pauseIconTimer) clearTimeout(pauseIconTimer)
  pauseIconTimer = setTimeout(() => { showPauseIcon.value = false }, 800)
}

// ── Delete video ──────────────────────────────────────────────────────────
function openDeleteConfirm() {
  showMoreMenu.value = false
  deleteError.value = ''
  showDeleteConfirm.value = true
  videoRef.value?.pause()
}

async function confirmDelete() {
  if (isDeleting.value) return
  const targetId = props.video.id
  isDeleting.value = true
  deleteError.value = ''
  try {
    await deleteVideo(targetId)
    showDeleteConfirm.value = false
    emit('delete', targetId)
  } catch {
    deleteError.value = '删除失败，请检查后端服务与目录写入权限'
  } finally {
    isDeleting.value = false
  }
}

// ── TV Remote / Keyboard Left & Right = ±10% proportional seek ────────────
watch([showDeleteConfirm, showMoreMenu], ([confirm, menu]) => {
  if (props.isActive) tvModalOpen.value = confirm || menu
})

watch(() => tvCommand.value.seq, () => {
  if (!props.isActive) return
  const action = tvCommand.value.action
  if (action === 'back') {
    if (showDeleteConfirm.value) { showDeleteConfirm.value = false; return }
    if (showMoreMenu.value) { showMoreMenu.value = false; return }
    return
  }
  if (action === 'forward') {
    seekByRatio(0.10)
  } else if (action === 'backward') {
    seekByRatio(-0.10)
  } else if (action === 'playpause' || action === 'ok') {
    togglePlay()
  }
})

// ── Bottom Progress Bar (0%–100% proportional tap & throttled drag) ───────
function ratioFromBarX(clientX: number, el: HTMLElement): number {
  const rect = el.getBoundingClientRect()
  return Math.max(0, Math.min(1, (clientX - rect.left) / Math.max(1, rect.width)))
}

function onProgressClick(e: MouseEvent) {
  const v = videoRef.value
  const dur = effectiveDuration()
  if (!v || !props.isActive || dur <= 0) return
  const ratio = ratioFromBarX(e.clientX, e.currentTarget as HTMLElement)
  const target = ratio * dur
  seekRecoveryUsed = false
  applyHardwareSeek(target)
  showProportionalHud(target, 0)
  queueSaveProgress(props.video.id, target)
}

function onProgressTouchStart(e: TouchEvent) {
  const dur = effectiveDuration()
  if (dur <= 0 || !props.isActive) return
  scrubbing.value = true
  dragBaseTime = pendingSeekTime ?? currentTime.value
  const ratio = ratioFromBarX(e.touches[0].clientX, e.currentTarget as HTMLElement)
  const target = ratio * dur
  previewTime.value = target
  showProportionalHud(target, (target - dragBaseTime) / dur)
}

function onProgressTouchMove(e: TouchEvent) {
  const dur = effectiveDuration()
  if (!scrubbing.value || dur <= 0) return
  const ratio = ratioFromBarX(e.touches[0].clientX, e.currentTarget as HTMLElement)
  const target = ratio * dur
  previewTime.value = target
  showProportionalHud(target, (target - dragBaseTime) / dur)
}

function onProgressTouchEnd() {
  endHorizontalScrub()
}

function startProgressTracking() {
  stopProgressTracking()
  progressTimer = setInterval(() => {
    const v = videoRef.value
    if (v && !v.paused && props.isActive) {
      saveProgress(props.video.id, v.currentTime).catch(() => {})
    }
  }, 8000)
}
function stopProgressTracking() {
  if (progressTimer) { clearInterval(progressTimer); progressTimer = null }
}
</script>

<template>
  <div
    class="absolute inset-0 flex items-center justify-center overflow-hidden bg-black will-change-transform [backface-visibility:hidden]"
    style="contain: layout style paint;"
    :style="{ transform: `translate3d(0, ${slotOffsetPercent}%, 0)` }"
  >
    <video
      ref="videoRef"
      :src="streamSrc"
      :poster="video.cover ?? undefined"
      playsinline
      webkit-playsinline
      :preload="isActive ? 'auto' : (isIOS ? 'none' : 'metadata')"
      :muted="!isActive || isMuted"
      :loop="isActive"
      class="pointer-events-none h-full w-full object-contain"
      @play="onPlay"
      @playing="onPlay"
      @pause="onPause"
      @waiting="onWaiting"
      @canplay="onCanPlay"
      @seeked="onSeeked"
      @timeupdate="onTimeUpdate"
      @loadedmetadata="onLoadedMetadata"
      @progress="onProgress"
    />

    <!-- Video Title & Duration (shown on all slides so sliding looks seamless) -->
    <div
      class="pointer-events-none absolute left-4 right-20 z-10"
      :class="showBottomNav ? 'bottom-36' : (showQuickSeekPills ? 'bottom-20' : 'bottom-10')"
    >
      <h3 class="text-white font-semibold text-sm leading-snug drop-shadow-lg line-clamp-2">{{ video.title }}</h3>
      <p class="text-white/50 text-xs mt-1 drop-shadow">
        {{ formatDuration((isActive && duration) ? duration : video.duration) }}
        <span v-if="video.resolution" class="ml-2">· {{ video.resolution }}</span>
      </p>
    </div>

    <!-- Active-only Controls & HUD -->
    <template v-if="isActive">
      <!-- Buffering Spinner -->
      <div v-if="isBuffering && !isDraggingVertical"
           class="pointer-events-none absolute inset-0 flex items-center justify-center z-20">
        <div class="w-9 h-9 border-2 border-white/25 border-t-white rounded-full animate-spin"/>
      </div>

      <!-- Pause icon flash -->
      <div v-if="showPauseIcon && !seekHudMain"
           class="pointer-events-none absolute inset-0 flex items-center justify-center z-20">
        <div class="bg-black/55 rounded-full p-5">
          <svg class="w-10 h-10 text-white" fill="currentColor" viewBox="0 0 24 24">
            <path d="M6 19h4V5H6v14zm8-14v14h4V5h-4z"/>
          </svg>
        </div>
      </div>

      <!-- Proportional Seek HUD -->
      <div v-if="seekHudMain"
           class="pointer-events-none absolute inset-0 flex items-center justify-center z-30">
        <div class="bg-black/75 rounded-2xl px-6 py-3.5 text-center shadow-xl">
          <div class="text-white text-3xl font-bold tabular-nums tracking-tight">{{ seekHudMain }}</div>
          <div class="text-white/75 text-xs tabular-nums mt-1">{{ seekHudSub }}</div>
        </div>
      </div>

      <!-- Right action bar -->
      <div v-if="showRightBar && !isTv" data-no-swipe="1" class="pointer-events-auto absolute right-3 bottom-28 flex flex-col gap-5 items-center z-20" @click.stop>
        <!-- Mute -->
        <button class="flex flex-col items-center gap-1" @click="emit('toggle-mute')">
          <div class="bg-black/50 rounded-full p-2.5">
            <svg v-if="!isMuted" class="w-6 h-6 text-white" fill="currentColor" viewBox="0 0 24 24">
              <path d="M3 9v6h4l5 5V4L7 9H3zm13.5 3c0-1.77-1.02-3.29-2.5-4.03v8.05c1.48-.73 2.5-2.25 2.5-4.02zM14 3.23v2.06c2.89.86 5 3.54 5 6.71s-2.11 5.85-5 6.71v2.06c4.01-.91 7-4.49 7-8.77s-2.99-7.86-7-8.77z"/>
            </svg>
            <svg v-else class="w-6 h-6 text-white" fill="currentColor" viewBox="0 0 24 24">
              <path d="M16.5 12c0-1.77-1.02-3.29-2.5-4.03v2.21l2.45 2.45c.03-.2.05-.41.05-.63zm2.5 0c0 .94-.2 1.82-.54 2.64l1.51 1.51C20.63 14.91 21 13.5 21 12c0-4.28-2.99-7.86-7-8.77v2.06c2.89.86 5 3.54 5 6.71zM4.27 3L3 4.27 7.73 9H3v6h4l5 5v-6.73l4.25 4.25c-.67.52-1.42.93-2.25 1.18v2.06c1.38-.31 2.63-.95 3.69-1.81L19.73 21 21 19.73l-9-9L4.27 3zM12 4L9.91 6.09 12 8.18V4z"/>
            </svg>
          </div>
          <span class="text-white text-xs drop-shadow">{{ isMuted ? '静音' : '声音' }}</span>
        </button>

        <!-- Favorite -->
        <button class="flex flex-col items-center gap-1 active:scale-90 transition-transform"
                @click.stop="emit('toggle-favorite', video.id)">
          <div class="rounded-full p-2.5"
               :class="isFavorited ? 'bg-red-500/90' : 'bg-black/50'">
            <svg class="w-6 h-6 text-white"
                 :fill="isFavorited ? 'currentColor' : 'none'"
                 stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round"
                d="M4.318 6.318a4.5 4.5 0 000 6.364L12 20.364l7.682-7.682a4.5 4.5 0
                   00-6.364-6.364L12 7.636l-1.318-1.318a4.5 4.5 0 00-6.364 0z"/>
            </svg>
          </div>
          <span class="text-white text-xs drop-shadow">{{ isFavorited ? '已收藏' : '收藏' }}</span>
        </button>

        <!-- More menu -->
        <div class="relative">
          <button class="flex flex-col items-center gap-1 active:scale-90 transition-transform"
                  :aria-label="'更多操作'"
                  @click.stop="showMoreMenu = !showMoreMenu">
            <div class="bg-black/50 rounded-full p-2.5">
              <svg class="w-6 h-6 text-white" fill="currentColor" viewBox="0 0 24 24">
                <circle cx="12" cy="5" r="2"/>
                <circle cx="12" cy="12" r="2"/>
                <circle cx="12" cy="19" r="2"/>
              </svg>
            </div>
            <span class="text-white text-xs drop-shadow">更多</span>
          </button>

          <div v-if="showMoreMenu"
               class="absolute right-0 bottom-full mb-2 w-32 bg-neutral-900/95 rounded-xl overflow-hidden shadow-2xl z-30"
               @click.stop>
            <button
              class="w-full flex items-center gap-2.5 px-3.5 py-3 text-red-400 text-sm active:bg-white/10"
              @click.stop="openDeleteConfirm"
            >
              <svg class="w-5 h-5" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round"
                  d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16"/>
              </svg>
              <span>删除视频</span>
            </button>
          </div>
        </div>

        <!-- Fullscreen -->
        <button class="flex flex-col items-center gap-1" @click="toggleFullscreen">
          <div class="bg-black/50 rounded-full p-2.5">
            <svg v-if="!isFullscreen" class="w-6 h-6 text-white" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round"
                d="M4 8V4m0 0h4M4 4l5 5m11-1V4m0 0h-4m4 0l-5 5M4 16v4m0 0h4m-4 0l5-5m11 5l-5-5m5 5v-4m0 4h-4"/>
            </svg>
            <svg v-else class="w-6 h-6 text-white" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round"
                d="M9 9V4.5M9 9H4.5M9 9L3.75 3.75M9 15v4.5M9 15H4.5M9 15l-5.25 5.25M15 9h4.5M15 9V4.5M15 9l5.25-5.25M15 15h4.5M15 15v4.5m0-4.5l5.25 5.25"/>
            </svg>
          </div>
          <span class="text-white text-xs drop-shadow">{{ isFullscreen ? '退出' : '全屏' }}</span>
        </button>
      </div>

      <!-- Quick Proportional Jump Pills -->
      <div v-if="showQuickSeekPills"
           data-no-swipe="1"
           class="pointer-events-auto absolute left-3 right-16 z-20 flex items-center gap-1.5"
           :class="showBottomNav ? 'bottom-24' : 'bottom-10'"
           @click.stop>
        <button
          v-for="step in [
            { label: '-10%', r: -0.10 },
            { label: '-5%',  r: -0.05 },
            { label: '+5%',  r: 0.05 },
            { label: '+10%', r: 0.10 },
            { label: '+25%', r: 0.25 },
          ]"
          :key="step.label"
          class="px-2.5 py-1 rounded-full bg-black/55 border border-white/15 active:bg-white/30 text-white text-xs font-medium tabular-nums"
          @click.stop="seekByRatio(step.r)"
        >
          {{ step.label }}
        </button>
      </div>

      <!-- Time indicator -->
      <div class="pointer-events-none absolute right-3 z-10"
           :class="showBottomNav ? 'bottom-[68px]' : 'bottom-3'">
        <span class="text-white/65 text-xs tabular-nums drop-shadow">
          {{ formatDuration(effectiveTime) }} · {{ Math.round(progressPercent) }}% / {{ formatDuration(duration) }}
        </span>
      </div>

      <!-- Enlarged Proportional Progress Scrub Bar -->
      <div
        data-no-swipe="1"
        class="pointer-events-auto absolute left-0 right-0 h-10 cursor-pointer z-20"
        :class="showBottomNav ? 'bottom-14' : 'bottom-0'"
        @click.stop="onProgressClick"
        @touchstart.stop="onProgressTouchStart"
        @touchmove.stop.prevent="onProgressTouchMove"
        @touchend.stop="onProgressTouchEnd"
        @touchcancel.stop="onProgressTouchEnd"
      >
        <div class="absolute bottom-0 left-0 right-0 transition-all"
             :class="scrubbing ? 'h-2 bg-white/30' : 'h-1 bg-white/20'">
          <div class="absolute inset-y-0 left-0 bg-white/30"
               :style="{ width: Math.min(bufferedPercent, 100) + '%' }"/>
          <div class="absolute inset-y-0 left-0 bg-white/90"
               :style="{ width: progressPercent + '%' }"/>
          <div class="absolute top-1/2 -translate-y-1/2 bg-white rounded-full shadow-lg"
               :class="scrubbing ? 'w-5 h-5' : 'w-3.5 h-3.5'"
               :style="{ left: `calc(${progressPercent}% - ${scrubbing ? 10 : 7}px)` }"/>
        </div>
      </div>

      <!-- Delete confirmation dialog -->
      <div v-if="showDeleteConfirm"
           data-no-swipe="1"
           class="pointer-events-auto absolute inset-0 z-40 flex items-center justify-center bg-black/75 px-8"
           @click.stop>
        <div class="w-full max-w-xs bg-neutral-900 rounded-2xl p-6 shadow-2xl">
          <div class="flex items-center gap-3 mb-4">
            <div class="bg-red-500/20 rounded-full p-3">
              <svg class="w-6 h-6 text-red-400" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round"
                  d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16"/>
              </svg>
            </div>
            <div>
              <h3 class="text-white font-semibold text-base">删除这个视频？</h3>
              <p class="text-white/40 text-xs mt-0.5">将从硬盘永久删除</p>
            </div>
          </div>
          <p class="text-white/60 text-xs leading-relaxed mb-5">
            文件名：<span class="text-white/90">{{ video.title }}</span><br>
            删除后无法恢复（非回收站）。
          </p>
          <p v-if="deleteError" class="text-red-400 text-xs mb-4">{{ deleteError }}</p>
          <div class="flex gap-3">
            <button
              class="flex-1 py-2.5 rounded-xl bg-white/10 text-white text-sm font-medium active:bg-white/20"
              :disabled="isDeleting"
              @click.stop="showDeleteConfirm = false"
            >取消</button>
            <button
              class="flex-1 py-2.5 rounded-xl bg-red-500 text-white text-sm font-semibold active:bg-red-600 disabled:opacity-50"
              :disabled="isDeleting"
              @click.stop="confirmDelete"
            >{{ isDeleting ? '删除中…' : '确认删除' }}</button>
          </div>
        </div>
      </div>
    </template>
  </div>
</template>
