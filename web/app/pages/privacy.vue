<script setup lang="ts">
// 隱私權政策（App Store 上架必備，App 內與 App Store Connect 都會連到這頁）。
// 不需登入即可瀏覽（見 nuxt.config.ts 的 redirectOptions.exclude）。
//
// 法律文字整段放在這裡、不拆進 i18n JSON：段落長、會一起改，放一起比較好對照兩種語言。
// 內容要跟實際資料流一致：改了收集的資料或接了新服務，這頁也要跟著改。

const CONTACT_EMAIL = 'contact@example.com' // TODO: 換成正式聯絡信箱
const EFFECTIVE_DATE = { en: 'December 13, 2026', 'zh-Hant': '2026 年 12 月 13 日' }

const { locale, setLocale } = useI18n()
const lang = computed(() => (locale.value === 'zh-Hant' ? 'zh-Hant' : 'en'))

type Section = { title: string; body?: string[]; items?: string[] }

const content: Record<'en' | 'zh-Hant', { title: string; updated: string; intro: string; sections: Section[] }> = {
  en: {
    title: 'Privacy Policy',
    updated: 'Effective',
    intro: 'Sniffari ("we") helps you log your dog’s walks and poop health. This policy explains what we collect, why, who we share it with, and how you can delete it. In short: we only collect what the app needs to work, we never sell your data, and there are no ads or trackers.',
    sections: [
      {
        title: 'What we collect',
        items: [
          'Account: your email address and password (the password is stored hashed by our authentication provider; we can’t see it).',
          'Dog profile: name, sex, and birth year, if you fill them in.',
          'Walks: start and end time, duration, distance, GPS route, weather at the start of the walk, energy level, and any notes you write.',
          'Poop logs: time, consistency, color, and optional notes.',
          'Daily notes and photos you add to a walk, a poop log, or a daily note. Photos are resized and re-saved before upload, which removes embedded metadata such as the location where the photo was taken. They are stored privately and only you can see them while signed in. Photos are not sent to the AI.',
          'AI monthly reports that you choose to generate.',
        ],
      },
      {
        title: 'Location',
        body: [
          'Location is used only while a walk is in progress — including in the background, so the route keeps recording when your phone is locked. It is used to draw the route, calculate distance, look up the weather, and remind you if you seem to have forgotten to end a walk (this reminder logic runs on your device).',
          'We do not track your location when you are not walking, and we never use it for advertising.',
        ],
      },
      {
        title: 'How we use your data',
        items: [
          'To show your walk history, statistics, and yearly recap.',
          'To sync your records between the iPhone app and the web app.',
          'To generate an AI monthly report when you ask for one.',
        ],
      },
      {
        title: 'Services we share data with',
        body: ['We use a small number of service providers to run Sniffari. Each receives only what it needs:'],
        items: [
          'Supabase — hosts our database and sign-in. Stores your account and all the records listed above.',
          'Vercel — hosts the web app.',
          'Anthropic (Claude) — only when you generate an AI monthly report. We send a summary of the past 30 days (walk times, durations, distances, weather, energy, poop logs and their notes), your dog’s name, sex, and birth year, and your time zone (so days are counted correctly). Your email and GPS routes are not sent. Under Anthropic’s commercial terms, this data is not used to train their models.',
          'Open-Meteo — when a walk starts, your current coordinates are sent to look up the weather. No account information is included.',
        ],
      },
      {
        title: 'What we don’t do',
        items: [
          'We don’t sell or rent your personal data.',
          'We don’t show ads, and we don’t use analytics or tracking SDKs.',
          'We don’t track you across other apps or websites.',
        ],
      },
      {
        title: 'Cookies and local storage',
        body: ['The web app uses only what it needs to work: a session to keep you signed in, and a cookie that remembers your language. The iPhone app keeps a copy of your records on the device so it works offline.'],
      },
      {
        title: 'Security',
        body: ['Data is sent over encrypted connections (HTTPS). Database access rules ensure each account can only read and write its own records.'],
      },
      {
        title: 'Keeping and deleting your data',
        body: [
          'We keep your data for as long as your account exists. You can delete individual walks at any time.',
          'To delete everything, go to Settings → Delete Account and All Data in the iPhone app. Your account, walks, poop logs, dog profile, and AI reports are permanently removed from our servers right away, and from the device.',
        ],
      },
      {
        title: 'Your rights',
        body: ['You can view and correct your data in the app, and delete it as described above. For any other request — such as a copy of your data — contact us at the address below.'],
      },
      {
        title: 'Children',
        body: ['Sniffari is not directed at children under 13, and we do not knowingly collect personal information from them.'],
      },
      {
        title: 'Changes to this policy',
        body: ['If we change this policy, we’ll update the date at the top of this page. For significant changes, we’ll let you know in the app.'],
      },
      {
        title: 'Contact',
        body: [`Questions about privacy? Email ${CONTACT_EMAIL}.`],
      },
    ],
  },
  'zh-Hant': {
    title: '隱私權政策',
    updated: '生效日期',
    intro: '嗅 Sniffari（以下稱「我們」）幫你記錄狗狗的散步與便便健康。這份政策說明我們收集哪些資料、用途、會分享給誰，以及你可以怎麼刪除。簡單說：只收集 App 運作需要的資料，絕不販售，也沒有廣告和追蹤。',
    sections: [
      {
        title: '我們收集的資料',
        items: [
          '帳號：電子郵件與密碼（密碼由登入服務以雜湊方式儲存，我們看不到）。',
          '狗狗資料：名字、性別、出生年，若你有填寫。',
          '散步：開始與結束時間、時長、距離、GPS 路線、出發時的天氣、精神狀態，以及你寫的備註。',
          '便便紀錄：時間、形狀、顏色與備註（選填）。',
          '你加在散步、便便或今日狀況上的日記與照片。照片上傳前會縮小並重新存檔，因此會移除拍攝地點等內嵌資訊。照片以私有方式儲存，只有登入後的你看得到，也不會送給 AI。',
          '你主動產生的 AI 月報。',
        ],
      },
      {
        title: '位置資訊',
        body: [
          '只在散步進行中使用位置，包含背景執行，讓手機鎖定時也能繼續記錄路線。用途是畫出路線、計算距離、查詢天氣，以及在你可能忘記結束散步時提醒你（這個判斷在你的手機上進行）。',
          '沒在散步時不會追蹤你的位置，也絕不用於廣告。',
        ],
      },
      {
        title: '資料用途',
        items: [
          '顯示散步歷史、統計與年度回顧。',
          '在 iPhone App 與網頁版之間同步紀錄。',
          '在你要求時產生 AI 月報。',
        ],
      },
      {
        title: '會分享資料的服務',
        body: ['我們使用少數服務商來營運 Sniffari，每一家只會拿到它需要的資料：'],
        items: [
          'Supabase：資料庫與登入服務，儲存你的帳號與上述所有紀錄。',
          'Vercel：網頁版主機。',
          'Anthropic（Claude）：只在你產生 AI 月報時使用。我們會送出近 30 天的摘要（散步時間、時長、距離、天氣、精神狀態、便便紀錄與備註）、狗狗的名字、性別、出生年，以及你的時區（用來正確計算日期）。不會送出你的電子郵件和 GPS 路線。依 Anthropic 商業條款，這些資料不會被用來訓練模型。',
          'Open-Meteo：開始散步時送出目前座標以查詢天氣，不含任何帳號資訊。',
        ],
      },
      {
        title: '我們不做的事',
        items: [
          '不販售或出租你的個人資料。',
          '沒有廣告，也沒有使用任何分析或追蹤 SDK。',
          '不會跨 App 或網站追蹤你。',
        ],
      },
      {
        title: 'Cookie 與本機儲存',
        body: ['網頁版只使用運作必要的項目：維持登入的工作階段，以及記住語言的 Cookie。iPhone App 會在手機上保留一份紀錄，讓你離線時也能使用。'],
      },
      {
        title: '資料安全',
        body: ['資料一律透過加密連線（HTTPS）傳輸。資料庫存取規則確保每個帳號只能讀寫自己的紀錄。'],
      },
      {
        title: '資料保存與刪除',
        body: [
          '帳號存在期間我們會保存你的資料。你可以隨時刪除單筆散步。',
          '要刪除全部資料，請到 iPhone App 的「設定 → 刪除帳號與所有資料」。你的帳號、散步、便便紀錄、狗狗資料與 AI 月報會立即從我們的伺服器及手機上永久刪除。',
        ],
      },
      {
        title: '你的權利',
        body: ['你可以在 App 中查看與修改資料，並依上述方式刪除。其他需求（例如索取資料副本）請透過下方信箱聯絡我們。'],
      },
      {
        title: '兒童',
        body: ['Sniffari 並非以 13 歲以下兒童為對象，我們不會在知情的情況下收集兒童的個人資料。'],
      },
      {
        title: '政策變更',
        body: ['政策若有修改，我們會更新本頁上方的日期；重大變更會在 App 內通知。'],
      },
      {
        title: '聯絡我們',
        body: [`對隱私有任何問題，請寫信至 ${CONTACT_EMAIL}。`],
      },
    ],
  },
}

const page = computed(() => content[lang.value])

useHead({ title: () => `${page.value.title} · Sniffari` })
</script>

<template>
  <main class="px-5 pb-16 pt-8 text-ink">
    <div class="mb-6 flex items-center justify-between">
      <span class="font-semibold text-walk">🐾 Sniffari</span>
      <div class="flex gap-3 text-sm">
        <button :class="lang === 'en' ? 'font-semibold text-walk' : 'text-muted'" @click="setLocale('en')">English</button>
        <button :class="lang === 'zh-Hant' ? 'font-semibold text-walk' : 'text-muted'" @click="setLocale('zh-Hant')">繁體中文</button>
      </div>
    </div>

    <h1 class="font-serif text-3xl font-semibold">{{ page.title }}</h1>
    <p class="mt-1 text-sm text-muted">{{ page.updated }}: {{ EFFECTIVE_DATE[lang] }}</p>
    <p class="mt-5 leading-relaxed">{{ page.intro }}</p>

    <section v-for="s in page.sections" :key="s.title" class="mt-7">
      <h2 class="text-lg font-semibold">{{ s.title }}</h2>
      <p v-for="(b, i) in s.body ?? []" :key="i" class="mt-2 leading-relaxed">{{ b }}</p>
      <ul v-if="s.items" class="mt-2 list-disc space-y-1.5 pl-5 leading-relaxed">
        <li v-for="(it, i) in s.items" :key="i">{{ it }}</li>
      </ul>
    </section>
  </main>
</template>
