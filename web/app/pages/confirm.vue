<script setup lang="ts">
// OAuth / Magic Link 回呼頁：@nuxtjs/supabase 會在此交換 session。
// 成功 → 導回首頁；失敗（連結過期/無效）→ 顯示錯誤而非卡在「登入中」。
const user = useSupabaseUser()
const router = useRouter()
const route = useRoute()
const { t } = useI18n()

const errorMsg = ref('')

// Supabase 可能把錯誤放在 query 或 URL hash（#error=...）
function readError(): string {
  const fromQuery = (route.query.error_description || route.query.error) as string | undefined
  if (fromQuery) return decodeURIComponent(String(fromQuery).replace(/\+/g, ' '))
  // onMounted 僅在 client 端執行，window 必定存在
  if (window.location.hash) {
    const h = new URLSearchParams(window.location.hash.slice(1))
    const d = h.get('error_description') || h.get('error')
    if (d) return decodeURIComponent(d.replace(/\+/g, ' '))
  }
  return ''
}

onMounted(() => {
  const err = readError()
  if (err) {
    errorMsg.value = err.includes('expired') || err.includes('invalid')
      ? t('pages.confirm.linkExpired')
      : err
    return
  }
  // 沒有錯誤但 3 秒內仍未建立 session → 提示重試，避免無限等待
  setTimeout(() => {
    if (!user.value && !errorMsg.value) {
      errorMsg.value = t('pages.confirm.timeout')
    }
  }, 3000)
})

watchEffect(() => {
  if (user.value) router.replace('/')
})
</script>

<template>
  <main class="flex min-h-screen flex-col items-center justify-center px-6 text-center">
    <template v-if="errorMsg">
      <div class="text-5xl">⏰</div>
      <p class="mt-4 max-w-xs text-sm text-gray-600">{{ errorMsg }}</p>
      <NuxtLink to="/login" class="btn mt-6 w-56 bg-walk text-white">
        {{ $t('pages.confirm.signInAgain') }}
      </NuxtLink>
    </template>
    <p v-else class="text-gray-500">{{ $t('pages.confirm.signingIn') }}</p>
  </main>
</template>
