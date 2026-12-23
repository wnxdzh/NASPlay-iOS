<script setup lang="ts">
import { ref, shallowRef, computed, watch, inject, nextTick, onMounted, onUnmounted, type Ref } from 'vue'
import VideoPlayer from './VideoPlayer.vue'
import { fetchVideos, fetchFavoriteVideos, fetchFavoriteIds, toggleFavorite, type Video } from '../api/videos'

const SLIDE_DURATION_MS = 260
const SLIDE_EASING = 'cubic-bezier(0.2, 0.9, 0.25, 1)'
const isIOS = typeof navigator !== 'undefined' && (
  /iPad|iPhone|iPod/.test(navigator.userAgent) ||
  (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)
)

const videos             = shallowRef<Video[]>([])
const currentIndex       = ref(0)
const loading            = ref(true)
const error              = ref('')
const favoriteIds        = ref<Set<number>>(new Set())
const isMuted            = ref(false)
const isDraggingVertical = ref(false)

const containerRef = ref<HTMLElement | null>(null)
const trackRef     = ref<HTMLElement | null>(null)

type SlidePlayerHandle = InstanceType<typeof VideoPlayer> & {
  beginHorizontalScrub: () => void
  updateHorizontalScrub: (dxPx: number, vw: number) => void
  endHorizontalScrub: () => void
  handleStageTap: (clientX: number, vw: number, isDouble: boolean) => void
}

const videoNodes = new Map<number, HTMLVideoElement>()
const slideRefs  = new Map<number, SlidePlayerHandle>()

function setSlideRef(videoId: number, el: unknown) {
  if (el) slideRefs.set(videoId, el as SlidePlayerHandle)
  else slideRefs.delete(videoId)
}

function registerVideoNode(videoId: number, el: HTMLVideoElement | null) {
  if (el) videoNodes.set(videoId, el)
  else videoNodes.delete(videoId)
}

function getActiveSlide(): SlidePlayerHandle | null {
  const cur = currentVideo.value
  return cur ? (slideRefs.get(cur.id) ?? null) : null
}

type FeedMode = 'all' | 'favorites'
const feedMode = inject<Ref<FeedMode>>('feedMode', ref<FeedMode>('all'))
const backToFavoritesList = inject<() => void>('backToFavoritesList', () => {})

const prevVideo    = computed(() => currentIndex.value > 0 ? (videos.value[currentIndex.value - 1] ?? null) : null)
const currentVideo = computed(() => videos.value[currentIndex.value] ?? null)
const nextVideo    = computed(() => currentIndex.value < videos.value.length - 1 ? (videos.value[currentIndex.value + 1] ?? null) : null)

// Connected 3-slide GPU-composited track (keyed by video.id so DOM & <video> never remount on step!)
const visibleSlides = computed(() => {
  const items: Array<{ video: Video; offset: -100 | 0 | 100; isActive: boolean }> = []
  if (prevVideo.value)    items.push({ video: prevVideo.value, offset: -100, isActive: false })
  if (currentVideo.value) items.push({ video: currentVideo.value, offset: 0, isActive: true })
  if (nextVideo.value)    items.push({ video: nextVideo.value, offset: 100, isActive: false })
  return items
})

// Imperative GPU transform helper on ONE single track element (zero re-renders during drag/glide!)
function applyTrackTransform(offsetY: number, animate: boolean) {
  const track = trackRef.value
  if (!track) return
  track.style.transition = animate ? `transform ${SLIDE_DURATION_MS}ms ${SLIDE_EASING}` : 'none'
  track.style.transform = `translate3d(0, ${offsetY}px, 0)`
}

// Atomically reset track offset to 0 in the exact same paint frame that currentIndex commits
watch(currentIndex, () => {
  applyTrackTransform(0, false)
}, { flush: 'post' })

let settleTimer: ReturnType<typeof setTimeout> | null = null
let pendingSwitchIndex: number | null = null
let rafDragId: number | null = null
let pendingDragY = 0
let wheelLockAt = 0

function finalizePendingSwitch() {
  if (settleTimer) {
    clearTimeout(settleTimer)
    settleTimer = null
  }
  const targetIdx = pendingSwitchIndex
  pendingSwitchIndex = null
  if (targetIdx !== null && targetIdx !== currentIndex.value) {
    currentIndex.value = targetIdx
  } else {
    applyTrackTransform(0, false)
  }
}

function animateSwitchTo(targetIdx: number) {
  if (targetIdx < 0 || targetIdx >= videos.value.length) {
    applyTrackTransform(0, true)
    return
  }
  if (targetIdx === currentIndex.value) {
    applyTrackTransform(0, true)
    return
  }

  if (pendingSwitchIndex !== null) {
    finalizePendingSwitch()
  }

  // Immediately pause outgoing video and pre-start incoming video DURING the glide
  // so the incoming video is already smoothly playing when it lands!
  const outgoingVid = currentVideo.value ? videoNodes.get(currentVideo.value.id) : null
  if (outgoingVid) outgoingVid.pause()

  const targetVideo = videos.value[targetIdx]
  const incomingVid = targetVideo ? videoNodes.get(targetVideo.id) : null
  if (incomingVid && !isIOS) {
    incomingVid.muted = isMuted.value
    if (incomingVid.currentTime < 0.1) incomingVid.currentTime = 0
    incomingVid.play().catch(() => {
      incomingVid.muted = true
      isMuted.value = true
      incomingVid.play().catch(() => {})
    })
  }

  const stageHeight = containerRef.value?.clientHeight || window.innerHeight
  const destinationY = targetIdx > currentIndex.value ? -stageHeight : stageHeight

  pendingSwitchIndex = targetIdx
  applyTrackTransform(destinationY, true)

  if (settleTimer) clearTimeout(settleTimer)
  settleTimer = setTimeout(finalizePendingSwitch, SLIDE_DURATION_MS + 25)
}

function onTrackTransitionEnd(e: TransitionEvent) {
  if (e.target !== e.currentTarget || e.propertyName !== 'transform') return
  if (pendingSwitchIndex !== null) finalizePendingSwitch()
}

// ── Zero-re-render 60/120fps Pointer Gesture Handlers (ported from ReelDeck) ──
const DOUBLE_TAP_MS = 250
const DOUBLE_TAP_PX = 60
let lastTap: { time: number; x: number } | null = null
let singleTapTimer: ReturnType<typeof setTimeout> | null = null

const gesture = {
  pointerId: null as number | null,
  startX: 0,
  startY: 0,
  lastY: 0,
  lastMoveAt: 0,
  velocityY: 0,
  stageHeight: 800,
  mode: 'none' as 'none' | 'seek' | 'switch',
  moved: false,
}

function cancelSingleTap() {
  if (singleTapTimer) {
    clearTimeout(singleTapTimer)
    singleTapTimer = null
  }
}

function onPointerDown(e: PointerEvent) {
  const target = e.target as HTMLElement | null
  if (target?.closest('[data-no-swipe], button, input')) return
  if (videos.value.length === 0) return

  if (pendingSwitchIndex !== null) {
    finalizePendingSwitch()
  }

  ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
  const now = performance.now()
  gesture.pointerId = e.pointerId
  gesture.startX = e.clientX
  gesture.startY = e.clientY
  gesture.lastY = e.clientY
  gesture.lastMoveAt = now
  gesture.velocityY = 0
  gesture.stageHeight = containerRef.value?.clientHeight || window.innerHeight
  gesture.mode = 'none'
  gesture.moved = false
}

function onPointerMove(e: PointerEvent) {
  if (gesture.pointerId !== e.pointerId) return
  const dx = e.clientX - gesture.startX
  const dy = e.clientY - gesture.startY
  const dist = Math.hypot(dx, dy)

  if (gesture.mode === 'none' && dist > 10) {
    gesture.moved = true
    cancelSingleTap()
    if (Math.abs(dx) >= Math.abs(dy)) {
      gesture.mode = 'seek'
      getActiveSlide()?.beginHorizontalScrub()
    } else {
      gesture.mode = 'switch'
      isDraggingVertical.value = true
    }
  }

  if (gesture.mode === 'seek') {
    const vw = containerRef.value?.clientWidth || window.innerWidth
    getActiveSlide()?.updateHorizontalScrub(dx, vw)
  } else if (gesture.mode === 'switch') {
    const now = performance.now()
    const dt = Math.max(1, now - gesture.lastMoveAt)
    const instantVy = (e.clientY - gesture.lastY) / dt
    gesture.velocityY = gesture.velocityY * 0.35 + instantVy * 0.65
    gesture.lastY = e.clientY
    gesture.lastMoveAt = now

    let offset = dy
    if (dy < 0 && !nextVideo.value) {
      offset = Math.max(-110, dy * 0.25)
    } else if (dy > 0 && !prevVideo.value) {
      offset = Math.min(110, dy * 0.25)
    } else {
      offset = Math.max(-gesture.stageHeight, Math.min(gesture.stageHeight, dy))
    }

    pendingDragY = offset
    if (rafDragId === null) {
      rafDragId = window.requestAnimationFrame(() => {
        rafDragId = null
        applyTrackTransform(pendingDragY, false)
      })
    }
  }
}

function onPointerUp(e: PointerEvent) {
  if (gesture.pointerId !== e.pointerId) return
  const el = e.currentTarget as HTMLElement
  if (el.hasPointerCapture(e.pointerId)) {
    el.releasePointerCapture(e.pointerId)
  }

  if (rafDragId !== null) {
    window.cancelAnimationFrame(rafDragId)
    rafDragId = null
  }

  const dy = e.clientY - gesture.startY
  const distanceThreshold = Math.min(115, gesture.stageHeight * 0.16)
  const isFlickToNext = gesture.velocityY < -0.3 && dy < -20
  const isFlickToPrev = gesture.velocityY > 0.3 && dy > 20

  if (gesture.mode === 'seek') {
    getActiveSlide()?.endHorizontalScrub()
  } else if (gesture.mode === 'switch') {
    isDraggingVertical.value = false
    if (dy < -distanceThreshold || isFlickToNext) {
      animateSwitchTo(currentIndex.value + 1)
    } else if (dy > distanceThreshold || isFlickToPrev) {
      animateSwitchTo(currentIndex.value - 1)
    } else {
      applyTrackTransform(0, true)
    }
  } else if (!gesture.moved && Math.hypot(e.clientX - gesture.startX, e.clientY - gesture.startY) <= 8) {
    const now = Date.now()
    const vw = containerRef.value?.clientWidth || window.innerWidth
    if (lastTap && now - lastTap.time < DOUBLE_TAP_MS && Math.abs(e.clientX - lastTap.x) < DOUBLE_TAP_PX) {
      lastTap = null
      cancelSingleTap()
      getActiveSlide()?.handleStageTap(e.clientX, vw, true)
    } else {
      lastTap = { time: now, x: e.clientX }
      cancelSingleTap()
      const tapX = e.clientX
      singleTapTimer = setTimeout(() => {
        singleTapTimer = null
        getActiveSlide()?.handleStageTap(tapX, vw, false)
      }, DOUBLE_TAP_MS)
    }
  }

  gesture.pointerId = null
  gesture.mode = 'none'
}

function onPointerCancel(e: PointerEvent) {
  if (gesture.pointerId !== e.pointerId) return
  const el = e.currentTarget as HTMLElement
  if (el.hasPointerCapture(e.pointerId)) {
    el.releasePointerCapture(e.pointerId)
  }
  if (rafDragId !== null) {
    window.cancelAnimationFrame(rafDragId)
    rafDragId = null
  }
  isDraggingVertical.value = false
  if (gesture.mode === 'seek') getActiveSlide()?.endHorizontalScrub()
  if (pendingSwitchIndex === null) applyTrackTransform(0, true)
  gesture.pointerId = null
  gesture.mode = 'none'
}

// ── TV remote & Desktop wheel ─────────────────────────────────────────────
interface TvCommand { action: string; seq: number }
const tvCommand = inject<Ref<TvCommand>>('tvCommand', ref({ action: 'ok', seq: 0 }))
watch(() => tvCommand.value.seq, () => {
  if (videos.value.length === 0) return
  const action = tvCommand.value.action
  if (action === 'next' && currentIndex.value < videos.value.length - 1) {
    animateSwitchTo(currentIndex.value + 1)
  } else if (action === 'prev' && currentIndex.value > 0) {
    animateSwitchTo(currentIndex.value - 1)
  }
})

function onWheel(e: WheelEvent) {
  if (Math.abs(e.deltaY) < 24) return
  e.preventDefault()
  const now = Date.now()
  if (now - wheelLockAt < 340) return
  if (e.deltaY > 24) {
    wheelLockAt = now
    animateSwitchTo(currentIndex.value + 1)
  } else if (e.deltaY < -24) {
    wheelLockAt = now
    animateSwitchTo(currentIndex.value - 1)
  }
}

// ── Jump to a specific video requested by FavoritesView ───────────────────
const requestVideoId = inject<Ref<number | null>>('requestVideoId', ref(null))
const pendingJumpId  = ref<number | null>(null)
const loadedMode     = ref<FeedMode | null>(null)

function applyPendingJump() {
  const id = pendingJumpId.value
  if (id === null || loadedMode.value !== feedMode.value) return
  const idx = videos.value.findIndex(v => v.id === id)
  pendingJumpId.value = null
  if (idx !== -1) {
    pendingSwitchIndex = null
    if (settleTimer) { clearTimeout(settleTimer); settleTimer = null }
    currentIndex.value = idx
  }
}

watch(requestVideoId, (id) => {
  if (id === null) return
  pendingJumpId.value = id
  requestVideoId.value = null
  if (!loading.value) applyPendingJump()
})

function shuffle<T>(arr: T[]): T[] {
  const a = [...arr]
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1))
    ;[a[i], a[j]] = [a[j], a[i]]
  }
  return a
}

async function loadVideos() {
  try {
    loading.value = true
    error.value   = ''
    const favMode = feedMode.value === 'favorites'
    const [vids, ids] = await Promise.all([
      favMode ? fetchFavoriteVideos() : fetchVideos(),
      fetchFavoriteIds(),
    ])
    videos.value       = favMode ? vids : shuffle(vids)
    favoriteIds.value  = new Set(ids)
    loadedMode.value   = favMode ? 'favorites' : 'all'
    currentIndex.value = 0
  } catch {
    error.value = '加载失败，请检查后端服务是否运行'
  } finally {
    loading.value = false
    nextTick(() => {
      if (pendingJumpId.value !== null) applyPendingJump()
      else applyTrackTransform(0, false)
    })
  }
}

watch(feedMode, () => {
  currentIndex.value = 0
  loadVideos()
})

async function onToggleFavorite(videoId: number) {
  const nowFavorited = await toggleFavorite(videoId)
  if (nowFavorited) {
    favoriteIds.value.add(videoId)
  } else {
    favoriteIds.value.delete(videoId)
    if (feedMode.value === 'favorites') removeFromFeed(videoId)
  }
  favoriteIds.value = new Set(favoriteIds.value)
}

function removeFromFeed(videoId: number) {
  const list = [...videos.value]
  const idx = list.findIndex(v => v.id === videoId)
  if (idx === -1) return
  list.splice(idx, 1)
  videos.value = list
  favoriteIds.value.delete(videoId)
  favoriteIds.value = new Set(favoriteIds.value)
  if (list.length === 0) {
    currentIndex.value = 0
  } else if (idx < currentIndex.value) {
    currentIndex.value -= 1
  } else if (currentIndex.value >= list.length) {
    currentIndex.value = list.length - 1
  }
}

function onDelete(videoId: number) {
  removeFromFeed(videoId)
}

onUnmounted(() => {
  if (settleTimer) clearTimeout(settleTimer)
  if (rafDragId !== null) window.cancelAnimationFrame(rafDragId)
  cancelSingleTap()
})

onMounted(() => {
  loadVideos()
})
</script>

<template>
  <div class="w-full h-full bg-black relative overflow-hidden">

    <!-- Loading -->
    <div v-if="loading" class="w-full h-full flex flex-col items-center justify-center gap-4">
      <div class="w-10 h-10 border-2 border-white/20 border-t-white rounded-full animate-spin"/>
      <p class="text-white/40 text-sm">加载视频库…</p>
    </div>

    <!-- Error -->
    <div v-else-if="error" class="w-full h-full flex flex-col items-center justify-center gap-4 px-8">
      <p class="text-white/40 text-sm text-center">{{ error }}</p>
      <button
        class="px-5 py-2 bg-white/10 rounded-full text-sm text-white active:bg-white/20"
        @click="loadVideos"
      >重试</button>
    </div>

    <!-- Empty -->
    <div v-else-if="videos.length === 0"
      class="w-full h-full flex flex-col items-center justify-center gap-3 px-8">
      <p class="text-white/40 text-sm">{{ feedMode === 'favorites' ? '还没有收藏的视频' : '视频库为空' }}</p>
      <p class="text-white/25 text-xs text-center">
        {{ feedMode === 'favorites' ? '在发现页点击右侧心形按钮收藏视频' : '在「设置」页配置视频目录后点「保存并扫描」' }}
      </p>
      <button v-if="feedMode === 'favorites'"
        class="mt-2 px-5 py-2 bg-white/10 rounded-full text-sm text-white"
        @click="backToFavoritesList"
      >返回收藏列表</button>
    </div>

    <!-- ReelDeck Connected 3-Slide GPU-Composited Vertical Reel Track -->
    <div
      v-else
      ref="containerRef"
      class="relative w-full h-full flex flex-col overflow-hidden bg-black select-none touch-none"
      @wheel="onWheel"
      @pointerdown="onPointerDown"
      @pointermove="onPointerMove"
      @pointerup="onPointerUp"
      @pointercancel="onPointerCancel"
    >
      <div
        ref="trackRef"
        class="relative flex-1 overflow-visible will-change-transform [backface-visibility:hidden]"
        @transitionend="onTrackTransitionEnd"
      >
        <VideoPlayer
          v-for="slide in visibleSlides"
          :key="slide.video.id"
          :ref="(el) => setSlideRef(slide.video.id, el)"
          :video="slide.video"
          :slot-offset-percent="slide.offset"
          :is-active="slide.isActive"
          :is-muted="isMuted"
          :is-dragging-vertical="isDraggingVertical"
          :is-favorited="favoriteIds.has(slide.video.id)"
          @register-video="registerVideoNode"
          @toggle-mute="isMuted = !isMuted"
          @force-muted="isMuted = true"
          @toggle-favorite="onToggleFavorite"
          @delete="onDelete"
        />
      </div>
    </div>

    <!-- Favorites mode header -->
    <div v-if="!loading && !error && videos.length > 0 && feedMode === 'favorites'"
      data-no-swipe="1"
      class="absolute top-3 left-3 z-50 flex items-center gap-2">
      <button
        class="flex items-center gap-1.5 bg-black/55 rounded-full pl-2.5 pr-3.5 py-1.5 text-white text-xs active:scale-95 transition-transform"
        @click="backToFavoritesList"
      >
        <svg class="w-4 h-4" fill="none" stroke="currentColor" stroke-width="2.5" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" d="M15 19l-7-7 7-7"/>
        </svg>
        收藏列表
      </button>
      <span class="bg-rose-500/85 rounded-full px-2.5 py-1 text-white text-[11px]">收藏</span>
    </div>

    <!-- Counter -->
    <div v-if="videos.length > 0"
      class="absolute top-4 right-4 z-50 pointer-events-none">
      <span class="text-white/40 text-xs tabular-nums drop-shadow">
        {{ currentIndex + 1 }} / {{ videos.length }}
      </span>
    </div>

  </div>
</template>
