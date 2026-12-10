import Foundation

// 依手機的地區設定顯示單位。資料庫一律存公制（公尺、攝氏），只有顯示與輸入時換算。
//   美國：英里、華氏    英國：英里、攝氏    台灣 / 歐洲 / 其他：公里、攝氏
// 單位名稱（km / 公里 / mi / 英里）由系統依語言翻譯，不必放進 String Catalog。

/// 公尺 → 顯示字串。公制：未滿 1 公里顯示公尺，否則公里到小數兩位；英制：一律英里到小數兩位（同 Strava）
nonisolated func formatDistance(_ meters: Double) -> String {
    let parts = distanceParts(meters)
    return Measurement(value: parts.value, unit: parts.unit)
        .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                numberFormatStyle: .number.precision(.fractionLength(parts.fractionDigits))))
}

/// 數字和單位分開，給「大數字 + 小單位」的排版用（例如年度回顧的總距離）
nonisolated func formatDistanceSplit(_ meters: Double, fractionDigits: Int? = nil) -> (value: String, unit: String) {
    let parts = distanceParts(meters)
    let value = parts.value.formatted(.number.precision(.fractionLength(fractionDigits ?? parts.fractionDigits)))
    let formatter = MeasurementFormatter()
    formatter.unitStyle = .medium
    return (value, formatter.string(from: parts.unit))
}

/// 地區慣用英里嗎（美國、英國等）
nonisolated var usesMiles: Bool {
    UnitLength(forLocale: .current, usage: .road) == .miles
}

nonisolated private func distanceParts(_ meters: Double) -> (value: Double, unit: UnitLength, fractionDigits: Int) {
    let m = Measurement(value: meters, unit: UnitLength.meters)
    if usesMiles {
        return (m.converted(to: .miles).value, .miles, 2)
    }
    return meters >= 1000 ? (m.converted(to: .kilometers).value, .kilometers, 2) : (meters.rounded(), .meters, 0)
}

// MARK: - 溫度

/// 地區慣用的溫度單位（美國是華氏）
nonisolated var preferredTemperatureUnit: UnitTemperature {
    UnitTemperature(forLocale: .current, usage: .weather)
}

/// 攝氏 → 顯示字串，例如「18°C」「65°F」；narrow 只顯示「18°」（空間小的地方用）
nonisolated func formatTemperature(_ celsius: Double, narrow: Bool = false) -> String {
    Measurement(value: celsius, unit: UnitTemperature.celsius)
        .formatted(.measurement(width: narrow ? .narrow : .abbreviated, usage: .weather,
                                numberFormatStyle: .number.precision(.fractionLength(0))))
}

/// 溫度單位符號（°C / °F），給輸入框旁邊的標示用
nonisolated var temperatureUnitSymbol: String {
    preferredTemperatureUnit.symbol
}

/// 攝氏 → 地區單位的數值（輸入框預填用）
nonisolated func celsiusToPreferred(_ celsius: Double) -> Double {
    Measurement(value: celsius, unit: UnitTemperature.celsius).converted(to: preferredTemperatureUnit).value
}

/// 使用者輸入的地區單位數值 → 攝氏（存檔用）
nonisolated func preferredToCelsius(_ value: Double) -> Double {
    Measurement(value: value, unit: preferredTemperatureUnit).converted(to: .celsius).value
}
