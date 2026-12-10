// 散步活力狀態：型別與顯示用工具（結束畫面手動選）。
// 便便有 normal/abnormal 的概念，活力同理：low（不太動）標記為需注意，
// 供 UI 以警示色呈現、並餵給 AI 週報做健康解讀。

export type EnergyLevel =
  | 'high' // 活力充沛
  | 'normal' // 正常
  | 'tired' // 累了（散步後正常的疲累）
  | 'low' // 不太動（懶洋洋、提不起勁，需注意）

interface EnergyMeta {
  value: EnergyLevel
  readonly label: string
  icon: string
  /** 是否視為需要注意的狀態（low） */
  abnormal: boolean
}

// 依活力高→低排列，供結束畫面的選擇列使用
export const ENERGY_LEVELS: EnergyLevel[] = ['high', 'normal', 'tired', 'low']

// label 為 getter：每次讀取時依目前語言翻譯
function energy(value: EnergyLevel, icon: string, abnormal: boolean): EnergyMeta {
  return { value, icon, abnormal, get label() { return useNuxtApp().$i18n.t(`labels.energy.${value}`) } }
}

const ENERGY_META: Record<EnergyLevel, EnergyMeta> = {
  high: energy('high', 'lucide:zap', false),
  normal: energy('normal', 'lucide:dog', false),
  tired: energy('tired', 'lucide:battery-low', false),
  low: energy('low', 'lucide:battery-warning', true),
}

export function energyMeta(level: EnergyLevel): EnergyMeta {
  return ENERGY_META[level]
}
