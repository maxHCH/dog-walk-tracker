// 配額把關：每位使用者每個月（當地時間，每月 1 號重置）可以產一份月報。
//
// 為什麼一定要做在這裡、不能只做在前端：
// 每呼叫一次 Claude 都是真的花錢。前端擋只是體驗，
// 有人自己組一個 request 打過來就能白嫖。伺服器端這一關才是真的鎖。
//
// 只算「月報」：detail_json.kind = 'monthly'。改版前的舊週報沒有 kind，不佔這個月的額度。
// 資料不足時不會寫入報告，所以也不會扣額度。
//
// 訂閱（階段 6，預設關閉）：接上 StoreKit 後
//   1. 跑 supabase/migrations/007_subscriptions.sql 建表
//   2. supabase secrets set AI_PAYWALL_ENABLED=true
// 訂閱用戶改走每 7 天 SUBSCRIBER_REPORTS_PER_WEEK 份的配額。

import type { SupabaseClient } from 'npm:@supabase/supabase-js@2'
import { monthWindow } from './period.ts'

/** 每月免費份數 */
const FREE_REPORTS_PER_MONTH = 1
/** 訂閱用戶每 7 天可以產幾份（防止有人狂按「重新產生」把毛利吃光） */
const SUBSCRIBER_REPORTS_PER_WEEK = 4

const PAYWALL_ENABLED = Deno.env.get('AI_PAYWALL_ENABLED') === 'true'

export type Gate =
  | { allowed: true }
  | { allowed: false; status: number; code: string; message: string; nextAvailable?: string }

/** 數某個時間點之後，這位使用者產過幾份報告（monthlyOnly：只算月報） */
async function countReportsSince(
  supabase: SupabaseClient,
  sinceIso: string,
  monthlyOnly: boolean,
): Promise<number> {
  let q = supabase.from('ai_reports').select('id', { count: 'exact', head: true })
    .gte('generated_at', sinceIso)
  if (monthlyOnly) q = q.eq('detail_json->>kind', 'monthly')
  const { count, error } = await q
  if (error) throw new Error(`Failed to count reports: ${error.message}`)
  return count ?? 0
}

/**
 * 檢查這位使用者現在可不可以產新報告。
 * supabase 必須是「帶著使用者 JWT」的 client，RLS 會自動只算到他自己的資料。
 */
export async function checkEntitlement(
  supabase: SupabaseClient,
  lang: 'en' | 'zh-Hant',
  tz: string,
): Promise<Gate> {
  const tr = (en: string, zh: string) => (lang === 'en' ? en : zh)

  if (PAYWALL_ENABLED) {
    const { data: sub, error } = await supabase
      .from('subscriptions')
      .select('expires_at')
      .gt('expires_at', new Date().toISOString())
      .maybeSingle()
    if (error) throw new Error(`Failed to read subscription: ${error.message}`)

    if (sub) {
      const weekAgo = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString()
      const usedThisWeek = await countReportsSince(supabase, weekAgo, false)
      if (usedThisWeek >= SUBSCRIBER_REPORTS_PER_WEEK) {
        return {
          allowed: false,
          status: 429,
          code: 'weekly_limit',
          message: tr(
            `You've generated ${usedThisWeek} reports this week, which is the limit. Check back next week!`,
            `本週已產生 ${usedThisWeek} 份報告，達到上限。下週再來看看吧！`,
          ),
        }
      }
      return { allowed: true }
    }
  }

  const { monthStartIso, nextMonth } = monthWindow(new Date(), tz)
  const used = await countReportsSince(supabase, monthStartIso, true)
  if (used >= FREE_REPORTS_PER_MONTH) {
    return {
      allowed: false,
      status: 429,
      code: 'monthly_limit',
      nextAvailable: nextMonth,
      message: tr(
        `You've already used this month's analysis. The next one is available on ${nextMonth}.`,
        `這個月的分析已經用過了，下次可分析日期：${nextMonth}。`,
      ),
    }
  }
  return { allowed: true }
}
