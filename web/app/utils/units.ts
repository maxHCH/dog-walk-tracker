// 單位與地區格式：距離（公里 / 英里）、溫度（°C / °F）、日期數字格式用的語系標籤。
// 規則比照 iOS 版：
// - 語言（en / zh-Hant）決定文字；地區決定單位。
// - 地區取自瀏覽器語言標籤（navigator.language 補齊後的 region）；
//   SSR 時改看 Accept-Language 首選語言，盡量與 client 一致、避免 hydration 不符；都拿不到 → 公制。
// - 資料庫一律存公尺、攝氏，只在顯示與輸入時換算。

export type UnitSystem = 'metric' | 'imperial'

/** 用英里的地區（美、英、賴比瑞亞、緬甸） */
const MILES_REGIONS = ['US', 'GB', 'LR', 'MM']
/** 用華氏的地區 */
const FAHRENHEIT_REGIONS = ['US', 'LR', 'MM']

const METERS_PER_MILE = 1609.344

function regionOf(tag: string | null | undefined): string | null {
  if (!tag) return null
  try {
    return new Intl.Locale(tag).maximize().region ?? null
  } catch {
    return null
  }
}

let clientRegion: string | null | undefined

/** 使用者所在地區（ISO 3166 兩碼，如 'US'）；未知時為 null */
export function userRegion(): string | null {
  if (import.meta.client) {
    if (clientRegion === undefined) clientRegion = regionOf(navigator.language)
    return clientRegion
  }
  try {
    const header = useRequestHeaders(['accept-language'])['accept-language']
    const first = header?.split(',')[0]?.split(';')[0]?.trim()
    return regionOf(first)
  } catch {
    return null
  }
}

/** 目前介面語言對應的 BCP 47 標籤（en-US / zh-TW），給 Intl 日期與數字格式用 */
export function localeTag(): string {
  try {
    return useNuxtApp().$i18n.localeProperties.value.language || 'en-US'
  } catch {
    return 'en-US'
  }
}

/** 距離是否用英里 */
export function usesMiles(): boolean {
  const r = userRegion()
  return r != null && MILES_REGIONS.includes(r)
}

/** 溫度是否用華氏 */
export function usesFahrenheit(): boolean {
  const r = userRegion()
  return r != null && FAHRENHEIT_REGIONS.includes(r)
}

/** 距離單位制（給 AI 週報等後端用） */
export function unitSystem(): UnitSystem {
  return usesMiles() ? 'imperial' : 'metric'
}

function formatUnit(value: number, unit: string, fractionDigits: number): string {
  return new Intl.NumberFormat(localeTag(), {
    style: 'unit',
    unit,
    unitDisplay: 'short',
    minimumFractionDigits: fractionDigits,
    maximumFractionDigits: fractionDigits,
  }).format(value)
}

/**
 * 公尺 → 易讀距離字串。
 * 公制：< 1000 m 顯示公尺整數，否則公里兩位小數；英制：一律英里兩位小數（同 Strava）。
 */
export function formatMeters(m: number | null | undefined): string {
  const meters = !m || m < 1 ? 0 : m
  if (usesMiles()) return formatUnit(meters / METERS_PER_MILE, 'mile', 2)
  if (meters < 1000) return formatUnit(Math.round(meters), 'meter', 0)
  return formatUnit(meters / 1000, 'kilometer', 2)
}

/** 攝氏 → 偏好單位的溫度字串（四捨五入到整數），如「28°C」「82°F」 */
export function formatTemperature(celsius: number | null | undefined): string {
  if (celsius == null) return '—'
  const f = usesFahrenheit()
  return formatUnit(Math.round(f ? celsius * 9 / 5 + 32 : celsius), f ? 'fahrenheit' : 'celsius', 0)
}

/** 攝氏 → 偏好單位的數值（給輸入框顯示；四捨五入到整數） */
export function celsiusToPreferred(celsius: number | null | undefined): number | null {
  if (celsius == null) return null
  return Math.round(usesFahrenheit() ? celsius * 9 / 5 + 32 : celsius)
}

/** 偏好單位的數值 → 攝氏（使用者輸入後存回 DB；保留一位小數） */
export function preferredToCelsius(value: number | null | undefined): number | null {
  if (value == null || Number.isNaN(value)) return null
  const c = usesFahrenheit() ? (value - 32) * 5 / 9 : value
  return Math.round(c * 10) / 10
}

/** 偏好溫度單位符號：「°F」或「°C」 */
export function temperatureUnitSymbol(): string {
  return usesFahrenheit() ? '°F' : '°C'
}
