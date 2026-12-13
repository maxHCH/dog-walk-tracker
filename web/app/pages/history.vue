<script setup lang="ts">
import { formatDuration } from '~/utils/time'
import { formatDistance } from '~/utils/geo'
import type { RoutePoint } from '~/utils/geo'
import type { Weather } from '~/utils/weather'
import { statusMeta } from '~/utils/weather'
import { energyMeta } from '~/utils/energy'

// 歷史記錄：頂部近 7 天趨勢/分布，下方依日期分組的散步＋便便列表。
const { fetchHistory } = useHistory()
const { fetchStats } = useStats()
const { localeProperties } = useI18n()

const { data: stats, refresh: refreshStats } = await useAsyncData('stats7', () => fetchStats(7))
const { data: groups, refresh: refreshHistory, pending } = await useAsyncData('history', () => fetchHistory(30))

onActivated(() => { refreshStats(); refreshHistory() })


function timeLabel(iso: string): string {
  return new Date(iso).toLocaleTimeString(localeProperties.value.language, { hour: '2-digit', minute: '2-digit' })
}

const asWeather = (j: unknown): Weather => j as Weather

const hasAny = computed(() => (groups.value?.length ?? 0) > 0)
</script>

<template>
  <main class="px-6 pb-4 pt-[max(2.25rem,calc(env(safe-area-inset-top)+1rem))]">
    <p class="eyebrow text-clay">History</p>
    <h1 class="mt-2 font-serif text-3xl font-semibold text-ink">{{ $t('pages.history.title') }}</h1>

    <!-- 近 7 天統計 -->
    <section v-if="stats" class="card mt-5 p-5">
      <div class="flex items-baseline justify-between">
        <p class="eyebrow text-muted">{{ $t('pages.history.last7Days') }}</p>
        <span class="text-xs text-muted">{{ $t('pages.history.totalDuration', { duration: formatDuration(stats.totalDurationSec) }) }}</span>
      </div>
      <WeekTrendChart class="mt-3" :days="stats.days" />

      <div class="mt-4 grid grid-cols-3 gap-2 text-center">
        <div class="rounded-xl bg-walk-bg py-2">
          <div class="text-lg font-bold tabular-nums text-walk">{{ stats.totalWalks }}</div>
          <div class="text-[11px] text-walk/70">{{ $t('pages.history.walks') }}</div>
        </div>
        <div class="rounded-xl bg-poop-bg py-2">
          <div class="text-lg font-bold tabular-nums text-poop">{{ stats.totalPoops }}</div>
          <div class="text-[11px] text-poop/70">{{ $t('pages.history.poops') }}</div>
        </div>
        <div class="rounded-xl py-2" :class="stats.abnormalPoops ? 'bg-alert-bg' : 'bg-ink/5'">
          <div class="text-lg font-bold tabular-nums" :class="stats.abnormalPoops ? 'text-alert' : 'text-muted'">
            {{ stats.abnormalPoops }}
          </div>
          <div class="text-[11px]" :class="stats.abnormalPoops ? 'text-alert/70' : 'text-muted'">{{ $t('pages.history.abnormalPoops') }}</div>
        </div>
      </div>
    </section>

    <!-- 便便分布 -->
    <section v-if="stats && stats.totalPoops" class="mt-3 grid gap-3 sm:grid-cols-2">
      <div class="card p-4">
        <h2 class="mb-3 text-sm font-semibold text-muted">{{ $t('pages.history.consistencyDist') }}</h2>
        <DistChart :items="stats.consistency" />
      </div>
      <div class="card p-4">
        <h2 class="mb-3 text-sm font-semibold text-muted">{{ $t('pages.history.colorDist') }}</h2>
        <DistChart :items="stats.color" />
      </div>
    </section>

    <!-- 分組列表 -->
    <section class="mt-6 space-y-6 pb-4">
      <div v-for="g in groups" :key="g.date">
        <div class="mb-2.5 flex items-center justify-between">
          <h2 class="font-serif text-lg font-semibold text-ink">{{ g.label }}</h2>
          <span class="flex items-center gap-2.5 text-xs text-muted">
            <span class="inline-flex items-center gap-1"><Icon name="lucide:footprints" /> {{ g.walkCount }}</span>
            <span class="inline-flex items-center gap-1"><Icon name="app:poop" /> {{ g.poopCount }}</span>
            <span v-if="g.abnormalCount" class="inline-flex items-center gap-1 text-alert">
              <Icon name="lucide:triangle-alert" /> {{ g.abnormalCount }}
            </span>
          </span>
        </div>

        <ul class="space-y-2.5">
          <!-- 日記（今日狀況，App 上新增） -->
          <li v-for="j in g.journals" :key="j.id" class="card p-3.5">
            <span class="flex items-center gap-1.5 font-semibold text-ai">
              <Icon name="lucide:notebook-pen" /> {{ $t('pages.history.journal') }} · {{ timeLabel(j.logged_at) }}
            </span>
            <p v-if="j.note" class="mt-1.5 whitespace-pre-line text-sm text-ink">{{ j.note }}</p>
            <PhotoStrip class="mt-2.5" :photos="j.photos" />
          </li>

          <!-- 散步卡 -->
          <li
            v-for="w in g.walks"
            :key="w.id"
            class="card p-3.5"
          >
            <div class="flex gap-3">
              <RouteThumb
                v-if="w.route_json"
                :route="(w.route_json as RoutePoint[])"
                :width="84"
                :height="64"
                class="shrink-0"
              />
              <div class="min-w-0 flex-1">
                <div class="flex items-center justify-between">
                  <span class="flex items-center gap-1.5 font-semibold text-walk">
                    <Icon name="lucide:footprints" />
                    {{ timeLabel(w.started_at) }}<span v-if="w.ended_at"> – {{ timeLabel(w.ended_at) }}</span>
                  </span>
                </div>
                <div class="mt-1 flex flex-wrap gap-x-3 gap-y-0.5 text-xs text-muted">
                  <span class="inline-flex items-center gap-1"><Icon name="lucide:timer" /> {{ formatDuration(w.duration_sec ?? 0) }}</span>
                  <span v-if="w.distance_m" class="inline-flex items-center gap-1"><Icon name="lucide:map-pin" /> {{ formatDistance(w.distance_m) }}</span>
                  <span v-if="w.poops.length" class="inline-flex items-center gap-1"><Icon name="app:poop" /> {{ $t('pages.history.poopCount', { n: w.poops.length }, w.poops.length) }}</span>
                  <span v-if="w.weather_json" class="inline-flex items-center gap-1">
                    <Icon :name="statusMeta(asWeather(w.weather_json).status).icon" />
                    <template v-if="asWeather(w.weather_json).tempC != null">{{ formatTemperature(asWeather(w.weather_json).tempC!) }}</template>
                  </span>
                  <span
                    v-if="w.energy"
                    class="inline-flex items-center gap-1"
                    :class="energyMeta(w.energy).abnormal ? 'text-alert' : ''"
                  >
                    <Icon :name="energyMeta(w.energy).icon" /> {{ energyMeta(w.energy).label }}
                  </span>
                </div>
                <div v-if="w.poops.length" class="mt-2 flex flex-wrap gap-1.5">
                  <PoopPill v-for="p in w.poops" :key="p.id" :consistency="p.consistency" :color="p.color" />
                </div>
                <p v-if="w.note" class="mt-2 flex items-center gap-1.5 text-xs text-muted">
                  <Icon name="lucide:sticky-note" class="shrink-0" /> {{ w.note }}
                </p>
                <PhotoStrip class="mt-2.5" :photos="[...w.photos, ...w.poops.flatMap((p) => p.photos)]" :size="56" />
              </div>
            </div>
          </li>

          <!-- 無散步綁定的便便 -->
          <li
            v-for="p in g.strayPoops"
            :key="p.id"
            class="card px-3.5 py-2.5"
          >
            <div class="flex items-center justify-between">
              <PoopPill :consistency="p.consistency" :color="p.color" />
              <span class="text-xs text-muted">{{ timeLabel(p.logged_at) }}</span>
            </div>
            <PhotoStrip class="mt-2" :photos="p.photos" :size="56" />
          </li>
        </ul>
      </div>
    </section>

    <!-- 空狀態 -->
    <div v-if="!pending && !hasAny" class="mt-16 text-center text-muted">
      <Icon name="lucide:calendar-days" class="text-5xl opacity-60" />
      <p class="mt-3 whitespace-pre-line text-sm">{{ $t('pages.history.empty') }}</p>
    </div>
  </main>
</template>
