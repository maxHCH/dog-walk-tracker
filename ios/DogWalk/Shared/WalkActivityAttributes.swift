import ActivityKit
import Foundation

// 鎖定畫面 / 動態島的「散步中」卡片（Live Activity）的資料格式。
// 這個資料夾同時編進 App 與 Widget 兩個 target：App 負責開始、更新、結束，
// Widget 只負責把收到的資料畫出來（Widget 沒辦法直接讀 App 的資料庫）。
nonisolated struct WalkActivityAttributes: ActivityAttributes {
    /// 會隨散步變動的部分，每次更新整包送出
    nonisolated struct ContentState: Codable, Hashable {
        var distanceM: Int
        var poopCount: Int
    }

    /// 開始時間固定不變。計時器由系統根據它自己跑，App 不必每秒更新
    var startedAt: Date
    var dogName: String
}

/// 公尺 → 顯示字串。移植自 web/app/utils/geo.ts 的 formatDistance。
nonisolated func formatDistance(_ meters: Double) -> String {
    meters >= 1000
        ? String(localized: "\((meters / 1000).formatted(.number.precision(.fractionLength(2)))) km")
        : String(localized: "\(Int(meters.rounded())) m")
}
