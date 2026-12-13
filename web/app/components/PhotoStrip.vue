<script setup lang="ts">
import type { PhotoView } from '~/composables/useHistory'

// 紀錄附的照片縮圖列。點了開新分頁看原圖（signed URL，1 小時有效）。
// 網頁版只能看；新增照片請用 App。
defineProps<{ photos: PhotoView[]; size?: number }>()
</script>

<template>
  <div v-if="photos.length" class="flex flex-wrap gap-2">
    <a
      v-for="p in photos"
      :key="p.id"
      :href="p.url"
      target="_blank"
      rel="noopener"
      class="block overflow-hidden rounded-xl bg-ink/5"
      :style="{ width: `${size ?? 64}px`, height: `${size ?? 64}px` }"
    >
      <img :src="p.url" alt="" loading="lazy" class="h-full w-full object-cover">
    </a>
  </div>
</template>
