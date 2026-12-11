<script setup lang="ts">
// Email + 密碼 登入 / 註冊（不依賴信箱連結，避免 rate limit / otp 過期）
const supabase = useSupabaseClient()
const user = useSupabaseUser()
const router = useRouter()
const { t } = useI18n()

type Mode = 'signin' | 'signup'
const mode = ref<Mode>('signin')
const email = ref('')
const password = ref('')
const loading = ref(false)
const errorMsg = ref('')
const infoMsg = ref('')

// 已登入則導回首頁
watchEffect(() => {
  if (user.value) router.replace('/')
})

const title = computed(() => (mode.value === 'signin' ? t('pages.login.signIn') : t('pages.login.signUp')))

function toggleMode() {
  mode.value = mode.value === 'signin' ? 'signup' : 'signin'
  errorMsg.value = ''
  infoMsg.value = ''
}

async function submit() {
  errorMsg.value = ''
  infoMsg.value = ''
  if (password.value.length < 6) {
    errorMsg.value = t('pages.login.passwordTooShort')
    return
  }
  loading.value = true
  try {
    if (mode.value === 'signin') {
      const { error } = await supabase.auth.signInWithPassword({
        email: email.value.trim(),
        password: password.value,
      })
      if (error) throw error
      // 成功後 watchEffect 會自動導回首頁
    } else {
      const { data, error } = await supabase.auth.signUp({
        email: email.value.trim(),
        password: password.value,
      })
      if (error) throw error
      // 若專案開啟 Email 驗證，session 會是 null，需到信箱點驗證信
      if (!data.session) {
        infoMsg.value = t('pages.login.signUpCheckEmail')
        mode.value = 'signin'
      }
    }
  } catch (e: any) {
    errorMsg.value = translateError(e?.message ?? t('pages.login.genericError'))
  } finally {
    loading.value = false
  }
}

// 把 Supabase 常見錯誤訊息轉成中文
function translateError(msg: string): string {
  if (/invalid login credentials/i.test(msg)) return t('pages.login.invalidCredentials')
  if (/already registered|already exists/i.test(msg)) return t('pages.login.alreadyRegistered')
  if (/email.*not confirmed/i.test(msg)) return t('pages.login.emailNotConfirmed')
  if (/rate limit/i.test(msg)) return t('pages.login.rateLimited')
  return msg
}
</script>

<template>
  <main class="flex min-h-screen flex-col items-center justify-center px-6">
    <div class="mb-9 text-center">
      <Icon name="lucide:dog" class="text-6xl text-walk" />
      <h1 class="mt-4 font-serif text-3xl font-semibold text-ink">{{ $t('pages.login.title') }}</h1>
      <p class="mt-2 text-sm text-muted">{{ $t('pages.login.tagline') }}</p>
    </div>

    <form class="w-full max-w-sm space-y-3" @submit.prevent="submit">
      <input
        v-model="email"
        type="email"
        inputmode="email"
        autocomplete="email"
        :placeholder="$t('pages.login.emailPlaceholder')"
        class="w-full rounded-xl border border-ink/10 bg-surface px-4 py-3.5 text-base focus:border-walk focus:outline-none"
      >
      <input
        v-model="password"
        type="password"
        :autocomplete="mode === 'signin' ? 'current-password' : 'new-password'"
        :placeholder="$t('pages.login.passwordPlaceholder')"
        class="w-full rounded-xl border border-ink/10 bg-surface px-4 py-3.5 text-base focus:border-walk focus:outline-none"
      >

      <button
        type="submit"
        class="btn w-full bg-walk text-white"
        :disabled="loading || !email || !password"
      >
        {{ loading ? $t('pages.login.processing') : title }}
      </button>
    </form>

    <p v-if="errorMsg" class="mt-3 text-center text-sm text-alert">{{ errorMsg }}</p>
    <p v-if="infoMsg" class="mt-3 max-w-sm rounded-xl bg-walk-bg px-4 py-3 text-center text-sm text-walk">
      {{ infoMsg }}
    </p>

    <button
      type="button"
      class="mt-6 text-sm text-muted underline underline-offset-4"
      @click="toggleMode"
    >
      {{ mode === 'signin' ? $t('pages.login.toSignUp') : $t('pages.login.toSignIn') }}
    </button>

    <NuxtLink to="/privacy" class="mt-10 text-xs text-muted underline underline-offset-4">
      {{ $t('pages.login.privacy') }}
    </NuxtLink>
  </main>
</template>
