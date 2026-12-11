<script setup lang="ts">
import { isThisMonthsReport, nextMonthStart, type HealthReport } from '~/composables/useAiReport'

// AI 健康分析：顯示最新一份報告；每月可產生一份月報（伺服器把關，這裡只是顯示狀態）。
const { fetchLatest, generate } = useAiReport()
const user = useSupabaseUser()
const { t, localeProperties } = useI18n()

const { data: latest, refresh } = await useAsyncData('ai-report', () => fetchLatest(), { watch: [user] })

const generating = ref(false)
const errorMsg = ref('')
const insufficient = ref<{ have: number; need: number } | null>(null)

// 目前顯示用的報告（讀快取的 detail_json，或剛產生的）
const report = computed<HealthReport | null>(() => (latest.value?.detail_json as unknown as HealthReport) ?? null)
const generatedAt = computed(() => latest.value?.generated_at ?? null)
const usedThisMonth = computed(() => isThisMonthsReport(latest.value ?? null))
const nextDate = computed(() => nextMonthStart().toLocaleDateString(localeProperties.value.language, { month: 'long', day: 'numeric' }))

function fmtDate(d: string) {
  // period_start/end 是當地日期 YYYY-MM-DD；補上中午避免被當成 UTC 午夜而跑到前一天
  return new Date(`${d}T12:00:00`).toLocaleDateString(localeProperties.value.language, { month: 'short', day: 'numeric' })
}

function fmtTime(iso: string) {
  return new Date(iso).toLocaleString(localeProperties.value.language, {
    month: 'long', day: 'numeric', hour: '2-digit', minute: '2-digit',
  })
}

async function onGenerate() {
  errorMsg.value = ''
  insufficient.value = null
  generating.value = true
  try {
    const res = await generate()
    if (res.status === 'insufficient') {
      insufficient.value = { have: res.daysWithData, need: res.needDays }
    } else {
      await refresh()
    }
  } catch (e: any) {
    errorMsg.value = e?.message ?? t('pages.analysis.generateFailed')
  } finally {
    generating.value = false
  }
}
</script>

<template>
  <main class="px-6 pb-10 pt-[max(2.25rem,calc(env(safe-area-inset-top)+1rem))]">
    <header class="flex items-start justify-between gap-3">
      <div>
        <p class="eyebrow text-clay">AI Insights</p>
        <h1 class="mt-2 font-serif text-3xl font-semibold text-ink">{{ $t('pages.analysis.title') }}</h1>
        <p v-if="latest" class="mt-2 text-sm text-muted">
          {{ $t('pages.analysis.period', { start: fmtDate(latest.period_start), end: fmtDate(latest.period_end) }) }}
          · {{ $t('pages.analysis.updatedAt', { time: fmtTime(generatedAt!) }) }}
        </p>
        <p v-if="usedThisMonth" class="mt-1 text-sm text-ai">{{ $t('pages.analysis.nextAvailable', { date: nextDate }) }}</p>
      </div>
      <button
        v-if="report && !usedThisMonth"
        class="mt-1 flex shrink-0 items-center gap-1.5 rounded-full bg-ai px-3.5 py-2 text-sm text-white shadow-card active:scale-95 disabled:opacity-50"
        :disabled="generating"
        @click="onGenerate"
      >
        <Icon name="lucide:sparkles" :class="generating ? 'animate-pulse' : ''" />
        {{ generating ? $t('pages.analysis.analyzing') : $t('pages.analysis.newMonth') }}
      </button>
    </header>

    <!-- 資料不足 -->
    <div v-if="insufficient" class="card mt-6 p-5 text-center">
      <Icon name="lucide:calendar-clock" class="text-4xl text-muted opacity-60" />
      <p class="mt-3 whitespace-pre-line text-sm text-muted">
        {{ $t('pages.analysis.insufficient', { need: insufficient.need, have: insufficient.have, left: insufficient.need - insufficient.have }) }}
      </p>
    </div>

    <!-- 尚無報告 -->
    <div v-else-if="!report" class="mt-6">
      <div class="card p-6 text-center">
        <Icon name="lucide:sparkles" class="text-4xl text-ai opacity-70" />
        <h2 class="mt-3 font-serif text-xl font-semibold text-ink">{{ $t('pages.analysis.emptyTitle') }}</h2>
        <p class="mt-2 whitespace-pre-line text-sm text-muted">{{ $t('pages.analysis.emptyBody') }}</p>
        <button
          class="btn mt-5 w-full bg-ai text-white shadow-float disabled:opacity-60"
          :disabled="generating"
          @click="onGenerate"
        >
          <Icon name="lucide:sparkles" :class="generating ? 'animate-pulse' : ''" />
          {{ generating ? $t('pages.analysis.claudeAnalyzing') : $t('pages.analysis.generate') }}
        </button>
      </div>
    </div>

    <!-- 報告內容 -->
    <div v-else class="mt-6 space-y-3.5">
      <!-- 就醫/異常警示 -->
      <div
        v-if="report.vet_recommended"
        class="flex items-start gap-2.5 rounded-2xl bg-alert-bg px-4 py-3.5 text-alert"
      >
        <Icon name="lucide:triangle-alert" class="mt-0.5 shrink-0" />
        <p class="text-sm font-medium">{{ $t('pages.analysis.vetWarning') }}</p>
      </div>

      <!-- 摘要 -->
      <section class="card p-5">
        <p class="eyebrow mb-2.5 text-clay">{{ $t('pages.analysis.summary') }}</p>
        <h2 v-if="report.headline" class="mb-2 font-serif text-xl font-semibold text-ink">{{ report.headline }}</h2>
        <p class="text-[15px] leading-relaxed text-ink">{{ report.summary }}</p>
      </section>

      <!-- 便便 / 活動 -->
      <section class="card p-5">
        <p class="eyebrow mb-2.5 text-muted">{{ $t('pages.analysis.poopTrend') }}</p>
        <p class="text-sm leading-relaxed text-ink/90">{{ report.poop_assessment }}</p>
      </section>
      <section class="card p-5">
        <p class="eyebrow mb-2.5 text-muted">{{ $t('pages.analysis.activity') }}</p>
        <p class="text-sm leading-relaxed text-ink/90">{{ report.activity_assessment }}</p>
      </section>
      <section v-if="report.weather_assessment" class="card p-5">
        <p class="eyebrow mb-2.5 flex items-center gap-1.5 text-muted">
          <Icon name="lucide:cloud-sun" /> {{ $t('pages.analysis.weather') }}
        </p>
        <p class="text-sm leading-relaxed text-ink/90">{{ report.weather_assessment }}</p>
      </section>

      <!-- 建議 -->
      <section v-if="report.suggestions?.length" class="card p-5">
        <p class="eyebrow mb-3 text-muted">{{ $t('pages.analysis.suggestions') }}</p>
        <ul class="space-y-2.5">
          <li v-for="(s, i) in report.suggestions" :key="i" class="flex items-start gap-2.5 text-sm text-ink/90">
            <Icon name="lucide:check" class="mt-0.5 shrink-0 text-walk" />
            <span class="leading-relaxed">{{ s }}</span>
          </li>
        </ul>
      </section>

      <p class="px-1 pt-1 text-center text-xs text-muted">
        {{ $t('pages.analysis.disclaimer') }}
      </p>
      <p class="px-1 text-center text-xs text-muted">{{ $t('pages.analysis.onePerMonth') }}</p>
    </div>

    <p v-if="errorMsg" class="mt-4 rounded-xl bg-alert-bg px-4 py-3 text-center text-sm text-alert">
      {{ errorMsg }}
    </p>
  </main>
</template>
