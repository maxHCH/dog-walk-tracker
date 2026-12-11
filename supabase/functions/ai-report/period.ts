// 時間區間計算（純函式）。
//
// Edge Function 跑在 UTC，但「今天」「這個月」要以使用者所在地為準：
// 台灣早上 7 點在 UTC 還是前一天，用 UTC 切日期會把散步算到錯的那天、
// 每月 1 號重置也會差 8 小時。所以 client 會傳 IANA 時區（例如 Asia/Taipei），
// 這裡的計算一律以那個時區為準。

/** 時區字串不合法時退回 UTC，不讓一個壞參數弄掛整支函式 */
export function safeTimeZone(tz: unknown): string {
  if (typeof tz !== 'string' || !tz) return 'UTC'
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: tz })
    return tz
  } catch {
    return 'UTC'
  }
}

/** 某個時間點在指定時區的日期 YYYY-MM-DD（en-CA 的日期格式剛好就是這個） */
export function localDate(at: string | Date, tz: string): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit',
  }).format(new Date(at))
}

/** 日期字串加減天數（純日期運算，不受時區影響） */
export function addDays(date: string, days: number): string {
  const [y, m, d] = date.split('-').map(Number)
  return new Date(Date.UTC(y, m - 1, d + days)).toISOString().slice(0, 10)
}

/** 指定時區在某個時間點比 UTC 快多少毫秒（台北 = +8 小時） */
function offsetMs(at: number, tz: string): number {
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat('en-US', {
      timeZone: tz, hourCycle: 'h23',
      year: 'numeric', month: 'numeric', day: 'numeric',
      hour: 'numeric', minute: 'numeric', second: 'numeric',
    }).formatToParts(new Date(at)).map((p) => [p.type, p.value]),
  )
  const asUTC = Date.UTC(+parts.year, +parts.month - 1, +parts.day, +parts.hour, +parts.minute, +parts.second)
  return asUTC - Math.floor(at / 1000) * 1000
}

/** 指定時區某天 00:00 對應的 UTC 時間（ISO 字串），拿來當資料庫查詢的起點 */
export function startOfDay(date: string, tz: string): string {
  const [y, m, d] = date.split('-').map(Number)
  const guess = Date.UTC(y, m - 1, d)
  // 算兩次：第一次的 offset 可能落在日光節約切換的另一側
  let t = guess - offsetMs(guess, tz)
  t = guess - offsetMs(t, tz)
  return new Date(t).toISOString()
}

/** 分析區間：含今天在內往前共 days 天 */
export function analysisPeriod(now: Date, tz: string, days: number) {
  const end = localDate(now, tz)
  const start = addDays(end, -(days - 1))
  return { start, end, sinceIso: startOfDay(start, tz) }
}

/** 這個月 1 號 00:00（UTC ISO）與下個月 1 號的日期，用來算每月配額 */
export function monthWindow(now: Date, tz: string) {
  const today = localDate(now, tz)
  const [y, m] = today.split('-').map(Number)
  const first = `${today.slice(0, 7)}-01`
  const next = new Date(Date.UTC(y, m, 1)).toISOString().slice(0, 10)
  return { monthStartIso: startOfDay(first, tz), nextMonth: next }
}
