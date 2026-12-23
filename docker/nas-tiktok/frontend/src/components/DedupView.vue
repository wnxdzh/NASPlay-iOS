<script setup lang="ts">
import { ref, computed } from 'vue'
import {
  fetchDedupPreview, applyDedup, emptyDedupTrash,
  formatBytes,
  type DedupPreview, type DedupGroup,
} from '../api/videos'

const scanning = ref(false)
const applying = ref(false)
const emptying = ref(false)
const preview = ref<DedupPreview | null>(null)
const error = ref('')
const message = ref('')

// selected duplicate item ids (checked by default once preview loads)
const selected = ref<Set<number>>(new Set())

const confirmedGroups = computed(() =>
  (preview.value?.groups || []).filter(g => g.verified && g.remove.length > 0)
)

const selectedCount = computed(() => selected.value.size)

const selectedBytes = computed(() => {
  if (!preview.value) return 0
  let sum = 0
  for (const g of preview.value.groups) {
    for (const item of g.remove) {
      if (selected.value.has(item.id)) sum += item.size || 0
    }
  }
  return sum
})

async function scan() {
  scanning.value = true
  error.value = ''
  message.value = ''
  preview.value = null
  selected.value = new Set()
  try {
    const p = await fetchDedupPreview()
    preview.value = p
    const ids = new Set<number>()
    for (const g of p.groups) {
      if (!g.verified) continue
      for (const item of g.remove) ids.add(item.id)
    }
    selected.value = ids
  } catch (e) {
    error.value = '扫描失败，请检查后端服务是否运行'
  } finally {
    scanning.value = false
  }
}

function toggle(id: number) {
  const next = new Set(selected.value)
  if (next.has(id)) next.delete(id)
  else next.add(id)
  selected.value = next
}

function toggleGroup(group: DedupGroup) {
  if (!group.verified) return
  const allSelected = group.remove.every(i => selected.value.has(i.id))
  const next = new Set(selected.value)
  for (const i of group.remove) {
    if (allSelected) next.delete(i.id)
    else next.add(i.id)
  }
  selected.value = next
}

function groupSelected(group: DedupGroup): boolean {
  return group.remove.length > 0 && group.remove.every(i => selected.value.has(i.id))
}

const showConfirm = ref(false)

function askApply() {
  if (selectedCount.value === 0) return
  showConfirm.value = true
}

async function doApply() {
  showConfirm.value = false
  applying.value = true
  error.value = ''
  message.value = ''
  try {
    const result = await applyDedup([...selected.value])
    message.value = `已清理 ${result.removed} 个重复视频，释放 ${formatBytes(result.reclaimedBytes)}。文件已移入回收站，可恢复。`
    await scan()
  } catch (e) {
    error.value = '清理失败，请稍后重试'
  } finally {
    applying.value = false
  }
}

const showEmptyConfirm = ref(false)

async function doEmptyTrash() {
  showEmptyConfirm.value = false
  emptying.value = true
  error.value = ''
  try {
    const info = await emptyDedupTrash()
    message.value = `回收站已清空（删除 ${info.fileCount} 个文件）。`
    await scan()
  } catch (e) {
    error.value = '清空回收站失败'
  } finally {
    emptying.value = false
  }
}

function fmtDate(iso: string): string {
  if (!iso) return ''
  return iso.replace('T', ' ').slice(0, 16)
}
</script>

<template>
  <div class="mt-8 pt-6 border-t border-white/10">
    <!-- Header -->
    <div class="flex items-center gap-2 mb-1">
      <svg class="w-5 h-5 text-white/60" fill="none" stroke="currentColor" stroke-width="1.8" viewBox="0 0 24 24">
        <path stroke-linecap="round" stroke-linejoin="round"
          d="M8 16H6a2 2 0 01-2-2V6a2 2 0 012-2h8a2 2 0 012 2v2m-6 12h8a2 2 0 002-2v-8a2 2 0 00-2-2h-8a2 2 0 00-2 2v8a2 2 0 002 2z"/>
      </svg>
      <h2 class="text-base font-semibold">重复视频清理</h2>
    </div>
    <p class="text-xs text-white/35 mb-4 leading-relaxed">
      自动找出内容相同的视频，每组保留最早添加的一个，其余可一键移入回收站。<br/>
      检测结合文件大小、时长与内容抽样校验，误判不会自动删除。
    </p>

    <!-- Scan button -->
    <button
      class="w-full py-3 rounded-xl font-medium text-sm transition-all flex items-center justify-center gap-2"
      :class="scanning ? 'bg-white/10 text-white/40 cursor-not-allowed' : 'bg-white/10 hover:bg-white/15 text-white active:scale-[0.99]'"
      :disabled="scanning"
      @click="scan"
    >
      <svg class="w-4 h-4" :class="{ 'animate-spin': scanning }" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
        <path stroke-linecap="round" stroke-linejoin="round"
          d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"/>
      </svg>
      {{ scanning ? '扫描中…' : '扫描重复项' }}
    </button>

    <!-- result / error -->
    <div v-if="message" class="mt-4 px-4 py-3 bg-green-500/10 border border-green-500/20 rounded-xl text-sm text-green-400">
      {{ message }}
    </div>
    <div v-if="error" class="mt-4 px-4 py-3 bg-red-500/10 border border-red-500/20 rounded-xl text-sm text-red-400">
      {{ error }}
    </div>

    <!-- SMB warning -->
    <div v-if="preview?.smbMode" class="mt-4 px-4 py-3 bg-amber-500/10 border border-amber-500/20 rounded-xl text-xs text-amber-400">
      SMB 模式无法进行内容抽样校验，为保证安全已跳过自动清理。
    </div>

    <!-- Preview results -->
    <template v-if="preview">
      <!-- Summary -->
      <div class="mt-4 grid grid-cols-3 gap-2">
        <div class="bg-white/5 rounded-xl px-3 py-3 text-center">
          <div class="text-lg font-semibold">{{ preview.removableCount }}</div>
          <div class="text-[10px] text-white/40">可清理</div>
        </div>
        <div class="bg-white/5 rounded-xl px-3 py-3 text-center">
          <div class="text-lg font-semibold">{{ preview.groupCount }}</div>
          <div class="text-[10px] text-white/40">重复组</div>
        </div>
        <div class="bg-white/5 rounded-xl px-3 py-3 text-center">
          <div class="text-lg font-semibold text-emerald-400">{{ formatBytes(preview.reclaimableBytes) }}</div>
          <div class="text-[10px] text-white/40">可释放</div>
        </div>
      </div>

      <div v-if="preview.removableCount === 0" class="mt-4 text-center text-sm text-white/40 py-6">
        🎉 没有发现重复视频
      </div>

      <!-- Groups -->
      <div v-else class="mt-4 space-y-3">
        <div
          v-for="group in preview.groups"
          :key="group.key"
          class="bg-white/[0.04] border border-white/10 rounded-xl overflow-hidden"
        >
          <!-- group header -->
          <button
            class="w-full flex items-center justify-between px-3 py-2.5 text-left"
            :class="group.verified ? 'cursor-pointer hover:bg-white/[0.03]' : 'cursor-default'"
            @click="toggleGroup(group)"
          >
            <div class="min-w-0">
              <div class="text-xs text-white/70 truncate">{{ group.label }}</div>
              <div class="text-[10px] text-white/30 mt-0.5">{{ group.remove.length }} 个重复副本</div>
            </div>
            <div class="flex items-center gap-2 ml-2 flex-shrink-0">
              <span v-if="!group.verified" class="text-[10px] px-1.5 py-0.5 rounded bg-amber-500/15 text-amber-400">未校验</span>
              <div
                v-else
                class="w-5 h-5 rounded border flex items-center justify-center transition-colors"
                :class="groupSelected(group) ? 'bg-white border-white' : 'border-white/30'"
              >
                <svg v-if="groupSelected(group)" class="w-3.5 h-3.5 text-black" fill="none" stroke="currentColor" stroke-width="3" viewBox="0 0 24 24">
                  <path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7"/>
                </svg>
              </div>
            </div>
          </button>

          <!-- items -->
          <div class="border-t border-white/[0.06]">
            <!-- kept -->
            <div class="flex items-center gap-2 px-3 py-2 bg-emerald-500/[0.06]">
              <span class="text-[10px] px-1.5 py-0.5 rounded bg-emerald-500/20 text-emerald-400 flex-shrink-0 w-11 text-center">保留</span>
              <div class="min-w-0 flex-1">
                <div class="text-xs text-white/80 truncate">{{ group.keep.fileName }}</div>
                <div class="text-[10px] text-white/30">{{ fmtDate(group.keep.createdAt) }} 添加</div>
              </div>
              <svg class="w-4 h-4 text-emerald-400/60 flex-shrink-0" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7"/>
              </svg>
            </div>
            <!-- removable -->
            <button
              v-for="item in group.remove"
              :key="item.id"
              class="w-full flex items-center gap-2 px-3 py-2 text-left hover:bg-white/[0.03] transition-colors"
              :class="group.verified ? 'cursor-pointer' : 'cursor-default opacity-60'"
              @click="group.verified && toggle(item.id)"
            >
              <div
                class="w-5 h-5 rounded border flex items-center justify-center flex-shrink-0 transition-colors"
                :class="!group.verified ? 'border-white/20' : selected.has(item.id) ? 'bg-white border-white' : 'border-white/30'"
              >
                <svg v-if="group.verified && selected.has(item.id)" class="w-3.5 h-3.5 text-black" fill="none" stroke="currentColor" stroke-width="3" viewBox="0 0 24 24">
                  <path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7"/>
                </svg>
              </div>
              <div class="min-w-0 flex-1">
                <div class="text-xs text-white/70 truncate">{{ item.fileName }}</div>
                <div class="text-[10px] text-white/30">
                  {{ fmtDate(item.createdAt) }} 添加
                  <span v-if="item.favorited" class="text-rose-400">· 已收藏（将转移到保留项）</span>
                  <span v-if="item.fileMissing" class="text-amber-400">· 文件缺失</span>
                </div>
              </div>
              <span class="text-[10px] text-white/30 flex-shrink-0">{{ formatBytes(item.size) }}</span>
            </button>
          </div>
        </div>
      </div>

      <!-- Apply bar -->
      <div v-if="preview.removableCount > 0" class="sticky bottom-0 mt-4 pt-3 pb-1 bg-black/90 backdrop-blur">
        <button
          class="w-full py-3.5 rounded-xl font-semibold text-sm transition-all flex items-center justify-center gap-2"
          :class="selectedCount === 0 || applying
            ? 'bg-white/10 text-white/40 cursor-not-allowed'
            : 'bg-rose-500 text-white hover:bg-rose-400 active:scale-[0.99]'"
          :disabled="selectedCount === 0 || applying"
          @click="askApply"
        >
          {{ applying ? '清理中…' : `清理选中的 ${selectedCount} 项 · 释放 ${formatBytes(selectedBytes)}` }}
        </button>
        <p class="text-center text-[10px] text-white/25 mt-2">
          文件先移入回收站，确认无误后可永久删除
        </p>
      </div>

      <!-- Trash -->
      <div class="mt-6 bg-white/[0.03] border border-white/10 rounded-xl px-4 py-3">
        <div class="flex items-center justify-between">
          <div>
            <div class="text-xs text-white/60 font-medium">回收站</div>
            <div class="text-[10px] text-white/30 mt-0.5">
              {{ preview.trashFileCount }} 个文件 · {{ formatBytes(preview.trashBytes) }}
            </div>
          </div>
          <button
            v-if="preview.trashFileCount > 0"
            class="text-[11px] px-3 py-1.5 rounded-lg bg-white/10 text-white/70 hover:bg-white/15 transition-colors"
            :disabled="emptying"
            @click="showEmptyConfirm = true"
          >
            {{ emptying ? '清空中…' : '永久删除' }}
          </button>
        </div>
        <div class="text-[9px] text-white/20 mt-2 font-mono break-all">{{ preview.trashPath }}</div>
      </div>
    </template>

    <!-- Confirm: apply -->
    <div v-if="showConfirm" class="fixed inset-0 z-[100] bg-black/80 flex items-center justify-center px-6" @click.self="showConfirm = false">
      <div class="bg-neutral-900 border border-white/15 rounded-2xl p-5 w-full max-w-sm">
        <h3 class="text-base font-semibold mb-2">确认清理重复视频？</h3>
        <p class="text-xs text-white/50 leading-relaxed mb-1">
          将移除 <span class="text-white font-medium">{{ selectedCount }}</span> 个重复副本，预计释放
          <span class="text-emerald-400 font-medium">{{ formatBytes(selectedBytes) }}</span>。
        </p>
        <p class="text-xs text-white/40 leading-relaxed mb-4">
          每组保留最早添加的版本；收藏和观看进度会自动转移到保留项。文件先移入回收站，可恢复。
        </p>
        <div class="flex gap-3">
          <button class="flex-1 py-2.5 rounded-xl bg-white/10 text-white/70 text-sm hover:bg-white/15" @click="showConfirm = false">取消</button>
          <button class="flex-1 py-2.5 rounded-xl bg-rose-500 text-white text-sm font-medium hover:bg-rose-400" @click="doApply">确认清理</button>
        </div>
      </div>
    </div>

    <!-- Confirm: empty trash -->
    <div v-if="showEmptyConfirm" class="fixed inset-0 z-[100] bg-black/80 flex items-center justify-center px-6" @click.self="showEmptyConfirm = false">
      <div class="bg-neutral-900 border border-white/15 rounded-2xl p-5 w-full max-w-sm">
        <h3 class="text-base font-semibold mb-2">永久删除回收站？</h3>
        <p class="text-xs text-white/50 leading-relaxed mb-1">
          将永久删除 <span class="text-white font-medium">{{ preview?.trashFileCount }}</span> 个文件（{{ formatBytes(preview?.trashBytes || 0) }}），释放磁盘空间。
        </p>
        <p class="text-xs text-rose-400 leading-relaxed mb-4">此操作不可恢复，请确认这些重复视频确实不再需要。</p>
        <div class="flex gap-3">
          <button class="flex-1 py-2.5 rounded-xl bg-white/10 text-white/70 text-sm hover:bg-white/15" @click="showEmptyConfirm = false">取消</button>
          <button class="flex-1 py-2.5 rounded-xl bg-rose-600 text-white text-sm font-medium hover:bg-rose-500" @click="doEmptyTrash">永久删除</button>
        </div>
      </div>
    </div>
  </div>
</template>
