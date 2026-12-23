<script setup lang="ts">
import { ref, watch, provide, computed, onMounted, onUnmounted } from 'vue'
import VideoFeed from './components/VideoFeed.vue'
import FavoritesView from './components/FavoritesView.vue'
import ScanSettings from './components/ScanSettings.vue'
import ProfileView from './components/ProfileView.vue'

type Tab = 'feed' | 'favorites' | 'profile' | 'settings'
const activeTab = ref<Tab>('feed')

// Detect Android TV WebView shell (adds AndroidTV JS bridge)
const isTv = ref(typeof window !== 'undefined' && !!(window as any).AndroidTV)

// Fullscreen state — shared with VideoPlayer via provide/inject
const isFullscreen = ref(false)
provide('isFullscreen', isFullscreen)
provide('setFullscreen', (v: boolean) => { isFullscreen.value = v })

// Fix 5: pause video when leaving feed tab
const isAppPaused = computed(() => activeTab.value !== 'feed')
provide('isAppPaused', isAppPaused)

// Fix 3: allow FavoritesView to jump to a video in the feed
const requestVideoId = ref<number | null>(null)
provide('requestVideoId', requestVideoId)
provide('requestPlayVideo', (id: number) => {
  requestVideoId.value = id
  activeTab.value = 'feed'
})

// Reload favorites/profile list whenever the tab becomes active
const favoritesRef = ref<InstanceType<typeof FavoritesView> | null>(null)
const profileRef   = ref<InstanceType<typeof ProfileView>   | null>(null)
watch(activeTab, tab => {
  if (tab === 'favorites') favoritesRef.value?.reload()
  if (tab === 'profile')   profileRef.value?.reload()
})

// ── Web-only: hide bottom nav until the video center is tapped ───────────
// The TV shell uses the remote (menu / number keys), so its nav stays visible.
const navVisible = ref(false)
let navHideTimer: ReturnType<typeof setTimeout> | null = null
function clearNavTimer() {
  if (navHideTimer) { clearTimeout(navHideTimer); navHideTimer = null }
}
function revealNav() {
  if (isTv.value) return
  if (navVisible.value) {
    // Tap again to hide immediately
    navVisible.value = false
    clearNavTimer()
    return
  }
  navVisible.value = true
  clearNavTimer()
  navHideTimer = setTimeout(() => { navVisible.value = false; navHideTimer = null }, 5000)
}
provide('revealNav', revealNav)

// Effective visibility: TV keeps old behaviour; web hides nav on the feed tab
const showBottomNav = computed(() =>
  !isFullscreen.value && (isTv.value || activeTab.value !== 'feed' || navVisible.value)
)
provide('showBottomNav', showBottomNav)

// Reset reveal state whenever the user leaves/enters the feed via the nav
watch(activeTab, tab => {
  if (tab === 'feed') { navVisible.value = false; clearNavTimer() }
})

// ── Android TV remote control ─────────────────────────────────────────────
// WebView forwards DPAD/OK/BACK keys as keyboard events. We expose a command
// bus that active components subscribe to.
type TvAction = 'next' | 'prev' | 'forward' | 'backward' | 'playpause' | 'back' | 'menu' | 'ok'
const tvCommand = ref<{ action: TvAction; seq: number }>({ action: 'ok', seq: 0 })
provide('tvCommand', tvCommand)

// Whether a modal/dialog is open (so BACK closes dialog instead of navigating)
const tvModalOpen = ref(false)
provide('tvModalOpen', tvModalOpen)

const navFocused = ref(false)          // focus on bottom nav bar
provide('navFocused', navFocused)
const navOrder: Tab[] = ['feed', 'favorites', 'profile', 'settings']
const navIndex = ref(0)
provide('navIndex', navIndex)

function sendTv(action: TvAction) {
  tvCommand.value = { action, seq: tvCommand.value.seq + 1 }
}

let lastBackPress = 0

const showHint = ref(isTv.value)
let hintTimer: ReturnType<typeof setTimeout> | null = null
function dismissHint() {
  if (showHint.value) { showHint.value = false; if (hintTimer) clearTimeout(hintTimer) }
}

// Jump straight to a tab (used by number keys from the remote)
function gotoTab(tab: Tab) {
  activeTab.value = tab
  navFocused.value = false
  showTvToast('已切换到' + ({ feed: '发现', favorites: '收藏', profile: '我的', settings: '设置' } as Record<string, string>)[tab])
}

// A toast shown briefly when a remote action fires (helps TV users see feedback)
const tvToast = ref('')
let tvToastTimer: ReturnType<typeof setTimeout> | null = null
function showTvToast(msg: string) {
  tvToast.value = msg
  if (tvToastTimer) clearTimeout(tvToastTimer)
  tvToastTimer = setTimeout(() => { tvToast.value = '' }, 1200)
}
provide('showTvToast', showTvToast)

function onKeyDown(e: KeyboardEvent) {
  dismissHint()
  const k = e.key
  let handled = true
  switch (k) {
    case 'ArrowDown':
      if (navFocused.value) { navIndex.value = Math.min(navOrder.length - 1, navIndex.value + 1) }
      else sendTv('next')
      break
    case 'ArrowUp':
      if (navFocused.value) { navIndex.value = Math.max(0, navIndex.value - 1) }
      else sendTv('prev')
      break
    case 'ArrowRight':
      if (navFocused.value) { navIndex.value = Math.min(navOrder.length - 1, navIndex.value + 1) }
      else sendTv('forward')
      break
    case 'ArrowLeft':
      if (navFocused.value) { navIndex.value = Math.max(0, navIndex.value - 1) }
      else sendTv('backward')
      break
    case 'Enter':
    case ' ':
      if (navFocused.value) {
        activeTab.value = navOrder[navIndex.value]
        navFocused.value = false
      } else {
        sendTv('ok')
      }
      break
    case 'Escape':
    case 'Backspace':
      if (tvModalOpen.value) {
        sendTv('back')
      } else if (navFocused.value) {
        navFocused.value = false
      } else {
        // Double-press BACK to exit (avoids accidental exit on TV remote)
        const now = Date.now()
        if (now - lastBackPress < 1800) {
          window.AndroidTV?.exitApp?.()
        } else {
          lastBackPress = now
          const msg = '再按一次返回键退出'
          window.AndroidTV?.showToast?.(msg)
          showTvToast(msg)
        }
      }
      break
    case 'm':
    case 'M':
    case 'ContextMenu':
      navFocused.value = !navFocused.value
      navIndex.value = navOrder.indexOf(activeTab.value)
      showTvToast(navFocused.value ? '导航：左右选择，确认进入' : '')
      break
    case '1': gotoTab('feed'); break
    case '2': gotoTab('favorites'); break
    case '3': gotoTab('profile'); break
    case '4': gotoTab('settings'); break
    case 'f':
    case 'F':
      // F = favorites quick key from any tab
      gotoTab('favorites')
      break
    default: handled = false
  }
  if (handled) e.preventDefault()
}

// Native shell can also call these directly (for hardware BACK / MENU keys)
;(window as any).onTvKey = (name: string) => {
  const map: Record<string, string> = {
    back: 'Escape', menu: 'm', up: 'ArrowUp', down: 'ArrowDown',
    left: 'ArrowLeft', right: 'ArrowRight', ok: 'Enter',
    fav: 'f', favorites: 'f',
    num1: '1', num2: '2', num3: '3', num4: '4',
  }
  onKeyDown({ key: map[name] ?? name, preventDefault() {} } as KeyboardEvent)
}

onMounted(() => {
  window.addEventListener('keydown', onKeyDown)
  if (showHint.value) hintTimer = setTimeout(() => { showHint.value = false }, 8000)
})
onUnmounted(() => {
  window.removeEventListener('keydown', onKeyDown)
  if (tvToastTimer) clearTimeout(tvToastTimer)
  if (hintTimer) clearTimeout(hintTimer)
  clearNavTimer()
})
</script>

<template>
  <div class="w-full h-full flex flex-col bg-black overflow-hidden">
    <!-- Main content -->
    <div class="flex-1 relative overflow-hidden">
      <VideoFeed    v-show="activeTab === 'feed'"      class="absolute inset-0" />
      <FavoritesView ref="favoritesRef" v-show="activeTab === 'favorites'" class="absolute inset-0" />
      <ProfileView   ref="profileRef"   v-show="activeTab === 'profile'"   class="absolute inset-0" />
      <ScanSettings  v-show="activeTab === 'settings'" class="absolute inset-0" />

      <!-- TV remote toast -->
      <Transition name="tv-toast">
        <div v-if="tvToast"
             class="absolute top-6 left-1/2 -translate-x-1/2 z-[100] bg-black/80 text-white text-sm px-5 py-2.5 rounded-full backdrop-blur-md pointer-events-none">
          {{ tvToast }}
        </div>
      </Transition>

      <!-- First-run remote hint (TV only) -->
      <Transition name="tv-toast">
        <div v-if="isTv && showHint"
             class="absolute bottom-4 left-1/2 -translate-x-1/2 z-[90] bg-black/75 text-white/90 text-xs px-5 py-3 rounded-xl backdrop-blur-md pointer-events-none text-center leading-relaxed whitespace-nowrap">
          上/下 切视频 · 左/右 快退/快进(可长按) · OK 播放/暂停<br>
          按 <span class="text-amber-300">菜单键</span> 或 <span class="text-amber-300">数字键 2</span> 进入收藏
        </div>
      </Transition>
    </div>

    <!-- Bottom navigation — hidden in fullscreen; on web also hidden on the feed
         until the video center is tapped (TV keeps it visible for the remote) -->
    <Transition name="nav-fade">
    <nav v-show="showBottomNav" class="flex-shrink-0 flex items-center bg-black/90 border-t border-white/10 pb-safe"
         :class="navFocused ? 'ring-2 ring-inset ring-white/40' : ''">

      <!-- 发现 -->
      <button
        class="flex-1 flex flex-col items-center py-2 gap-0.5 transition-colors rounded-lg"
        :class="[activeTab === 'feed' ? 'text-white' : 'text-white/40', navFocused && navIndex === 0 ? 'bg-white/15 ring-1 ring-white/50' : '']"
        @click="activeTab = 'feed'"
      >
        <svg class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round"
            d="M3 9l9-7 9 7v11a2 2 0 01-2 2H5a2 2 0 01-2-2z"/>
          <path stroke-linecap="round" stroke-linejoin="round" d="M9 22V12h6v10"/>
        </svg>
        <span class="text-xs">发现</span>
      </button>

      <!-- 收藏 -->
      <button
        class="flex-1 flex flex-col items-center py-2 gap-0.5 transition-colors rounded-lg"
        :class="[activeTab === 'favorites' ? 'text-white' : 'text-white/40', navFocused && navIndex === 1 ? 'bg-white/15 ring-1 ring-white/50' : '']"
        @click="activeTab = 'favorites'"
      >
        <svg
          class="w-6 h-6 transition-colors"
          :fill="activeTab === 'favorites' ? 'currentColor' : 'none'"
          stroke="currentColor"
          stroke-width="2"
          viewBox="0 0 24 24"
        >
          <path stroke-linecap="round" stroke-linejoin="round"
            d="M4.318 6.318a4.5 4.5 0 000 6.364L12 20.364l7.682-7.682a4.5 4.5 0
               00-6.364-6.364L12 7.636l-1.318-1.318a4.5 4.5 0 00-6.364 0z"/>
        </svg>
        <span class="text-xs">收藏</span>
      </button>

      <!-- 个人中心 -->
      <button
        class="flex-1 flex flex-col items-center py-2 gap-0.5 transition-colors rounded-lg"
        :class="[activeTab === 'profile' ? 'text-white' : 'text-white/40', navFocused && navIndex === 2 ? 'bg-white/15 ring-1 ring-white/50' : '']"
        @click="activeTab = 'profile'"
      >
        <svg
          class="w-6 h-6"
          :fill="activeTab === 'profile' ? 'currentColor' : 'none'"
          stroke="currentColor"
          stroke-width="2"
          viewBox="0 0 24 24"
        >
          <path stroke-linecap="round" stroke-linejoin="round"
            d="M16 7a4 4 0 11-8 0 4 4 0 018 0zM12 14a7 7 0 00-7 7h14a7 7 0 00-7-7z"/>
        </svg>
        <span class="text-xs">我的</span>
      </button>

      <!-- 设置 -->
      <button
        class="flex-1 flex flex-col items-center py-2 gap-0.5 transition-colors rounded-lg"
        :class="[activeTab === 'settings' ? 'text-white' : 'text-white/40', navFocused && navIndex === 3 ? 'bg-white/15 ring-1 ring-white/50' : '']"
        @click="activeTab = 'settings'"
      >
        <svg class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round"
            d="M10.325 4.317c.426-1.756 2.924-1.756 3.35 0a1.724 1.724 0 002.573
               1.066c1.543-.94 3.31.826 2.37 2.37a1.724 1.724 0 001.065 2.572c1.756.426
               1.756 2.924 0 3.35a1.724 1.724 0 00-1.066 2.573c.94 1.543-.826 3.31-2.37
               2.37a1.724 1.724 0 00-2.572 1.065c-.426 1.756-2.924 1.756-3.35 0a1.724
               1.724 0 00-2.573-1.066c-1.543.94-3.31-.826-2.37-2.37a1.724 1.724 0
               00-1.065-2.572c-1.756-.426-1.756-2.924 0-3.35a1.724 1.724 0
               001.066-2.573c-.94-1.543.826-3.31 2.37-2.37.996.608 2.296.07
               2.572-1.065z"/>
          <path stroke-linecap="round" stroke-linejoin="round"
            d="M15 12a3 3 0 11-6 0 3 3 0 016 0z"/>
        </svg>
        <span class="text-xs">设置</span>
      </button>

    </nav>
    </Transition>
  </div>
</template>

<style scoped>
.tv-toast-enter-active, .tv-toast-leave-active { transition: opacity 0.2s, transform 0.2s; }
.tv-toast-enter-from, .tv-toast-leave-to { opacity: 0; transform: translate(-50%, -8px); }

.nav-fade-enter-active, .nav-fade-leave-active { transition: opacity 0.22s ease, transform 0.22s ease; }
.nav-fade-enter-from, .nav-fade-leave-to { opacity: 0; transform: translateY(8px); }
</style>
