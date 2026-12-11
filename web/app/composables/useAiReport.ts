import type { AiReport, Database } from '~/types/database'
import { unitSystem } from '~/utils/units'

// AI 健康月報 client 端：讀最新一份快取 + 觸發產生。每月一份，由伺服器把關（見 ai-report/entitlement.ts）。
// 實際分析在 Supabase Edge Function `ai-report`（API key 只存在 Supabase secrets）。

export interface HealthReport {
  /** 一句話標題；早期報告沒有 */
  headline?: string
  summary: string
  poop_assessment: string
  activity_assessment: string
  /** 結合散步天氣的觀察（Phase 3.1）；舊報告可能沒有此欄位 */
  weather_assessment?: string
  suggestions: string[]
  anomaly: boolean
  vet_recommended: boolean
  /** 'monthly' = 月報（佔每月額度）；舊週報沒有此欄位 */
  kind?: 'monthly'
}

export type GenerateResult =
  | { status: 'ok'; generatedAt: string; report: HealthReport }
  | { status: 'insufficient'; daysWithData: number; recordCount: number; needDays: number }

/** 這份報告是不是這個月（當地時間）產生的月報：是的話這個月的額度已用掉 */
export function isThisMonthsReport(report: { generated_at: string; detail_json: unknown } | null, now = new Date()): boolean {
  if (!report || (report.detail_json as HealthReport | null)?.kind !== 'monthly') return false
  const at = new Date(report.generated_at)
  return at.getFullYear() === now.getFullYear() && at.getMonth() === now.getMonth()
}

/** 下個月 1 號（當地時間） */
export function nextMonthStart(now = new Date()): Date {
  return new Date(now.getFullYear(), now.getMonth() + 1, 1)
}

/**
 * 取出 Edge Function 的錯誤訊息。
 * functions.invoke() 在非 2xx 時不會 throw，而是回傳 FunctionsHttpError，
 * 真正的訊息在 error.context（原始 Response）的 body 裡，要自己讀出來。
 */
async function readFunctionError(error: unknown, fallback: string): Promise<string> {
  const res = (error as { context?: Response })?.context
  if (res && typeof res.json === 'function') {
    try {
      const body = await res.json()
      if (body?.error) return String(body.error)
    } catch { /* body 不是 JSON，往下用通用訊息 */ }
  }
  return (error as { message?: string })?.message || fallback
}

export function useAiReport() {
  const supabase = useSupabaseClient<Database>()
  const user = useSupabaseUser()
  // 在 setup 時取得：generate() 內 await 之後不保證還拿得到 Nuxt context
  const { $i18n } = useNuxtApp()

  /** 讀最新一份報告快取 */
  async function fetchLatest(): Promise<AiReport | null> {
    if (!user.value) return null
    const { data, error } = await supabase
      .from('ai_reports')
      .select('*')
      .order('generated_at', { ascending: false })
      .limit(1)
      .maybeSingle()
    if (error) {
      console.warn('[useAiReport] 載入失敗：', error.message)
      return null
    }
    return data
  }

  /** 觸發 Edge Function 產生新報告 */
  async function generate(): Promise<GenerateResult> {
    // 報告語言跟介面語言一致；距離單位依使用者地區（英里 / 公里）
    const { data, error } = await supabase.functions.invoke<GenerateResult>('ai-report', {
      method: 'POST',
      // tz：伺服器用使用者所在時區算「哪一天」與「這個月」
      body: { lang: $i18n.locale.value, units: unitSystem(), tz: Intl.DateTimeFormat().resolvedOptions().timeZone },
    })
    if (error) throw new Error(await readFunctionError(error, $i18n.t('errors.generateFailed')))
    if (!data) throw new Error($i18n.t('errors.generateFailed'))
    return data
  }

  return { fetchLatest, generate }
}
