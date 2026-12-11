// AI 健康月報 — Supabase Edge Function（跑在 Deno，不是 Node）
//
// 原本是 Nuxt 的 server/api/ai-report.post.ts。搬過來的理由：
// 之後的原生 App 裡沒有 Nuxt 伺服器，但 Supabase 一直都在。
// 搬完之後整個後端只剩 Supabase 一個，前端不管是網頁還是 Swift 都打同一支。
//
// 流程：驗身分 → 檢查每月配額 → 撈近 30 天資料 → 彙整 → 問 Claude → 寫入快取
//
// 每位使用者每月一份（見 entitlement.ts）；資料不足時不分析、也不扣額度。
//
// ANTHROPIC_API_KEY 只存在於 Supabase secrets，永遠不會進到 client。

import Anthropic from 'npm:@anthropic-ai/sdk@0.125.0'
import { createClient } from 'npm:@supabase/supabase-js@2'
import { corsHeaders, fail, json } from '../_shared/cors.ts'
import { checkEntitlement } from './entitlement.ts'
import { analysisPeriod, safeTimeZone } from './period.ts'
import {
  buildPayload,
  countDaysWithData,
  type DogRow,
  type PoopRow,
  type WalkRow,
} from './aggregate.ts'

// 模型可用 secret 覆寫。預設 claude-sonnet-5：比原本的 sonnet-4-6 新且更便宜
// （$2/$10 vs $3/$15 每百萬 token）。想要更深入的分析就設成 claude-opus-5。
const MODEL = Deno.env.get('ANTHROPIC_MODEL') ?? 'claude-sonnet-5'

/** 分析近幾天的資料 */
const PERIOD_DAYS = 30
/** 區間內至少要有幾天有紀錄才分析：太少的話 AI 只能亂猜 */
const MIN_DAYS_WITH_DATA = 7

type Lang = 'en' | 'zh-Hant'
type Units = 'metric' | 'imperial'

// prompt 用英文寫（模型對英文指令最穩），輸出語言與單位由參數決定。
// 溫度門檻在資料裡是攝氏，英制使用者看到的建議要換成華氏。
function systemPrompt(lang: Lang, units: Units): string {
  const language = lang === 'en'
    ? 'English (friendly, plain, American English)'
    : 'Traditional Chinese as used in Taiwan (繁體中文，親切白話)'
  const unitRule = units === 'imperial'
    ? 'Data is in metric (Celsius, meters). When you mention temperature or distance, convert to °F and miles.'
    : 'Use °C and kilometers/meters when mentioning temperature or distance.'
  return [
    `You are a careful, gentle pet-health assistant helping a dog owner understand the last ${PERIOD_DAYS} days of walks and poops.`,
    'You are not a veterinarian and never diagnose; you only share observations and general care tips. Rules:',
    `- Write every field in ${language}. Be warm, concrete, and avoid piling up medical jargon.`,
    `- ${unitRule}`,
    "- If the dog's name is provided, use it; otherwise just say \"your dog\".",
    '- Only rely on the provided data. Never invent numbers or symptoms that are not there.',
    '- Gently point out abnormal poop consistency (soft / runny / hard) or color (yellow / black / bloody).',
    '- Black or bloody poop is a warning sign: recommend seeing a vet soon and set vet_recommended to true.',
    '- If walking activity is clearly low, gently encourage more, without scaring the owner.',
    '- Walks include an energy level (full of energy / normal / tired / sluggish). Factor it into the activity assessment:',
    '  · "sluggish" means low drive; if it shows up across several walks or days, gently flag a possible change in mood or health and suggest watching appetite and considering a vet visit;',
    '  · an occasional "tired" after a walk is normal; praise "full of energy";',
    '  · if there is no energy data, do not make it up; judge activity by walk count and duration.',
    '- Walks include the weather at the time (temperature, condition). Interpret it:',
    '  · hot (≥28°C / 82°F): mention heatstroke risk, avoiding midday, shorter walks, bringing water, and hot pavement on paws;',
    '  · cold (≤10°C / 50°F) or rain/snow: mention keeping warm, slipping, and drying off at home;',
    '  · if abnormal poops coincide with certain weather, you may gently note a possible link (without over-claiming causation).',
    '- With no weather data, weather_assessment should just say not enough weather data has been collected yet.',
    '- This is a monthly report: look for trends across the period (e.g. compare earlier weeks with recent ones — is poop quality improving, is walking time dropping, is energy changing?). Mention a trend only if the data clearly shows it.',
    '- Days without any record may simply be days the owner forgot to log; do not treat missing days as the dog not walking.',
    '- If everything looks healthy, be positive; do not force problems.',
    '- Keep it short and easy to scan on a phone. The app already shows the totals (walk count, distance, poop count, % normal), so do not list raw counts; mention a number or date only when it makes a point.',
    'Always reply only through the health_report tool.',
  ].join('\n')
}

// 用 forced tool use 拿結構化輸出：規定模型只能透過這個工具回答，
// 回來的 input 就保證是符合 schema 的物件，不用自己 parse 自由文字。
const REPORT_TOOL: Anthropic.Tool = {
  name: 'health_report',
  description: `Produce a health observation report for the dog's last ${PERIOD_DAYS} days`,
  input_schema: {
    type: 'object',
    properties: {
      headline: { type: 'string', description: 'A short, warm title for the month, at most 6 words (e.g. "A steady, healthy month")' },
      summary: { type: 'string', description: 'Overall summary in 1–2 short sentences (about 35 words max), including the most notable trend if any' },
      poop_assessment: { type: 'string', description: 'Poop trends and consistency/color observations, 1–2 short sentences (about 30 words max)' },
      activity_assessment: { type: 'string', description: 'Walking activity and energy-level observations, 1–2 short sentences (about 30 words max)' },
      weather_assessment: { type: 'string', description: 'Weather observations and tips, 1–2 short sentences (about 30 words max); if no weather data, say it has not been collected yet' },
      suggestions: {
        type: 'array',
        items: { type: 'string' },
        description: '1–3 concrete, actionable care tips, each under 15 words',
      },
      anomaly: { type: 'boolean', description: 'Whether there is anything abnormal worth attention' },
      vet_recommended: { type: 'boolean', description: 'Whether a vet visit is recommended (true for warning signs like black or bloody poop)' },
    },
    required: [
      'headline', 'summary', 'poop_assessment', 'activity_assessment',
      'weather_assessment', 'suggestions', 'anomaly', 'vet_recommended',
    ],
  },
}

Deno.serve(async (req: Request) => {
  // 瀏覽器的 preflight。原生 App 不會走到這裡。
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (req.method !== 'POST') return fail('POST only', 405)

  // 語言與單位由 client 傳入。舊版網頁不傳 body，維持原本的繁中、公制。
  const body = await req.json().catch(() => ({})) as { lang?: string; units?: string; tz?: string }
  const lang: Lang = body.lang === 'en' ? 'en' : 'zh-Hant'
  const units: Units = body.units === 'imperial' ? 'imperial' : 'metric'
  // 使用者所在時區：決定「哪一天」與「這個月」。舊版 client 不傳就用 UTC
  const tz = safeTimeZone(body.tz)
  const tr = (en: string, zh: string) => (lang === 'en' ? en : zh)

  // ---- 1. 驗身分 ----
  // 把呼叫端的 Authorization 原封轉給 supabase client：
  // 之後所有查詢都會以「這位使用者」的身分執行，RLS 自動生效，
  // 不需要也不應該在這裡用 service role key。
  const authHeader = req.headers.get('Authorization')
  if (!authHeader) return fail(tr('Not signed in', '尚未登入'), 401)

  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_ANON_KEY')!,
    { global: { headers: { Authorization: authHeader } } },
  )

  const { data: { user }, error: userErr } = await supabase.auth.getUser()
  if (userErr || !user) return fail(tr('Not signed in', '尚未登入'), 401)

  const apiKey = Deno.env.get('ANTHROPIC_API_KEY')
  if (!apiKey) return fail(tr('Server is missing ANTHROPIC_API_KEY', '伺服器未設定 ANTHROPIC_API_KEY'), 500)

  try {
    // ---- 2. 每月配額 ----
    const gate = await checkEntitlement(supabase, lang, tz)
    if (!gate.allowed) {
      return json({ error: gate.message, code: gate.code, nextAvailable: gate.nextAvailable }, gate.status)
    }

    // ---- 3. 撈近 30 天資料 ----
    const { start: periodStart, end: periodEnd, sinceIso } = analysisPeriod(new Date(), tz, PERIOD_DAYS)

    const [walksRes, poopsRes, dogRes] = await Promise.all([
      supabase.from('walk_sessions')
        .select('started_at,duration_sec,distance_m,weather_json,energy')
        .gte('started_at', sinceIso).not('ended_at', 'is', null),
      supabase.from('poop_logs')
        .select('logged_at,consistency,color,note').gte('logged_at', sinceIso),
      supabase.from('dogs')
        .select('name,gender,birth_year').eq('user_id', user.id).maybeSingle(),
    ])
    if (walksRes.error) return fail(walksRes.error.message, 500)
    if (poopsRes.error) return fail(poopsRes.error.message, 500)

    const walks = (walksRes.data ?? []) as WalkRow[]
    const poops = (poopsRes.data ?? []) as PoopRow[]
    const dog = (dogRes.data ?? null) as DogRow | null

    // 資料不足 → 不亂分析、不浪費一次 API 呼叫，也不扣這個月的額度
    const daysWithData = countDaysWithData(walks, poops, tz)
    const recordCount = walks.length + poops.length
    if (daysWithData < MIN_DAYS_WITH_DATA) {
      return json({ status: 'insufficient', daysWithData, recordCount, needDays: MIN_DAYS_WITH_DATA })
    }

    // ---- 4. 問 Claude ----
    const payload = buildPayload({ walks, poops, dog, periodStart, periodEnd, days: PERIOD_DAYS, tz })
    const anthropic = new Anthropic({ apiKey })

    let report: Record<string, unknown>
    try {
      const msg = await anthropic.messages.create({
        model: MODEL,
        // 給足空間：forced tool use 若在中途被 max_tokens 截斷，
        // 回來的 JSON 會壞掉整份報告就失敗了。實際只按用量計費。
        max_tokens: 4000,
        system: systemPrompt(lang, units),
        tools: [REPORT_TOOL],
        tool_choice: { type: 'tool', name: 'health_report' },
        messages: [{
          role: 'user',
          content: `Here is the last ${PERIOD_DAYS} days of data (JSON):\n${JSON.stringify(payload)}`,
        }],
      })
      const block = msg.content.find((b) => b.type === 'tool_use')
      if (!block || block.type !== 'tool_use') throw new Error('Model returned no structured result')
      // kind：配額只算月報（舊週報沒有這個欄位）。lang：client 可判斷報告是不是目前介面的語言
      report = { ...(block.input as Record<string, unknown>), kind: 'monthly', lang }
    } catch (e) {
      const detail = e instanceof Error ? e.message : 'unknown error'
      return fail(tr(`AI report failed: ${detail}`, `AI 產生失敗：${detail}`), 502)
    }

    // ---- 5. 寫入快取（保留歷史；前端讀最新一筆）----
    const anomalyFlag = !!(report.anomaly || report.vet_recommended)
    const { error: insertErr } = await supabase.from('ai_reports').insert({
      user_id: user.id,
      period_start: periodStart,
      period_end: periodEnd,
      summary: String(report.summary ?? ''),
      anomaly_flag: anomalyFlag,
      detail_json: report,
    })
    if (insertErr) return fail(insertErr.message, 500)

    return json({ status: 'ok', generatedAt: new Date().toISOString(), report })
  } catch (e) {
    const detail = e instanceof Error ? e.message : 'unknown error'
    return fail(detail, 500)
  }
})
