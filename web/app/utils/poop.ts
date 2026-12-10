import type { Consistency, PoopColor } from '~/types/database'

// 便便形狀／顏色的顯示設定（標籤 + 是否異常；顏色另附色票 swatch）
// label 為 getter，每次讀取時依目前語言翻譯（i18n 鍵 labels.consistency.* / labels.color.*）。
// 集中管理，元件與 AI prompt 共用，避免散落各處。

export interface OptionMeta<T extends string> {
  value: T
  readonly label: string
  /** 是否視為需要注意的異常狀態 */
  abnormal: boolean
  /** 顏色選項的色票（形狀選項為 undefined） */
  swatch?: string
}

function option<T extends string>(group: string, value: T, abnormal: boolean, swatch?: string): OptionMeta<T> {
  return {
    value,
    abnormal,
    ...(swatch ? { swatch } : {}),
    get label() { return useNuxtApp().$i18n.t(`labels.${group}.${value}`) },
  }
}

export const CONSISTENCY_OPTIONS: OptionMeta<Consistency>[] = [
  option('consistency', 'normal', false),
  option('consistency', 'soft', true),
  option('consistency', 'loose', true),
  option('consistency', 'hard', true),
]

export const COLOR_OPTIONS: OptionMeta<PoopColor>[] = [
  option('color', 'brown', false, '#8A5A2B'),
  option('color', 'yellow', true, '#D8A72E'),
  option('color', 'black', true, '#2B2B2B'),
  option('color', 'red', true, '#C0392B'),
]

export function consistencyMeta(v: Consistency): OptionMeta<Consistency> {
  return CONSISTENCY_OPTIONS.find((o) => o.value === v) ?? CONSISTENCY_OPTIONS[0]!
}

export function colorMeta(v: PoopColor): OptionMeta<PoopColor> {
  return COLOR_OPTIONS.find((o) => o.value === v) ?? COLOR_OPTIONS[0]!
}

/** 黑色或帶血 → 計劃書 §5.4 直接建議就醫 */
export function isCriticalColor(v: PoopColor): boolean {
  return v === 'black' || v === 'red'
}
