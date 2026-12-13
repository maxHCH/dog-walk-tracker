import Foundation
import SwiftData

// 本機資料模型（SwiftData）。對應 supabase/migrations 的 walk_sessions / poop_logs。
//
// 設計重點（見 docs/adr/0002）：
// 1. id 由 App 產生，不等伺服器 → 離線也能立刻建立完整記錄，同步時直接 upsert
//    到 Supabase 的同一個 id。網頁版是 insert 後讀回伺服器產生的 id，所以沒訊號就卡住。
// 2. syncedAt == nil 即「待同步」，取代獨立的 outbox 表。查一個條件就是待推清單。
// 3. userID 每筆都存 → 這是本機版的 RLS。所有查詢都必須帶上它，
//    否則換帳號登入會看到別人的資料。
//
// 注意：#Index / #Unique 是 iOS 18 才有的 SwiftData 巨集，本專案目標 17.6，不能用。

// MARK: - 列舉（對應 web/app/utils 與 database.ts 的 union type）

nonisolated enum Consistency: String, Codable, CaseIterable {
    case normal, soft, loose, hard

    var label: String {
        switch self {
        case .normal: String(localized: "Normal", comment: "Poop consistency")
        case .soft: String(localized: "Soft")
        case .loose: String(localized: "Runny")
        case .hard: String(localized: "Hard")
        }
    }
    /// 非 normal 即視為需注意
    var isAbnormal: Bool { self != .normal }
}

nonisolated enum PoopColor: String, Codable, CaseIterable {
    case brown, yellow, black, red

    var label: String {
        switch self {
        case .brown: String(localized: "Brown")
        case .yellow: String(localized: "Yellow")
        case .black: String(localized: "Black")
        case .red: String(localized: "Bloody")
        }
    }
    var isAbnormal: Bool { self != .brown }
    /// 黑便／血便屬警訊
    var isCritical: Bool { self == .black || self == .red }
    /// 色票（對應 web/app/utils/poop.ts 的 swatch）
    var swatchHex: UInt32 {
        switch self {
        case .brown: 0x8A5A2B
        case .yellow: 0xD8A72E
        case .black: 0x2B2B2B
        case .red: 0xC0392B
        }
    }
}

nonisolated enum EnergyLevel: String, Codable, CaseIterable {
    case high, normal, tired, low

    var label: String {
        switch self {
        case .high: String(localized: "Full of energy")
        case .normal: String(localized: "Normal", comment: "Energy level")
        case .tired: String(localized: "Tired")
        case .low: String(localized: "Sluggish")
        }
    }
    /// low（不太動）視為需注意的健康訊號
    var isAbnormal: Bool { self == .low }

    /// SF Symbols，對應網頁版 energy.ts 的 lucide 圖示
    var symbol: String {
        switch self {
        case .high: "bolt.fill"
        case .normal: "dog"
        case .tired: "battery.25percent"
        case .low: "exclamationmark.triangle"
        }
    }
}

// MARK: - 散步

@Model
final class Walk {
    var id: UUID = UUID()
    /// 這筆屬於哪個帳號。本機版的 RLS，查詢一律要過濾。
    var userID: UUID = UUID()
    var dogName: String = ""
    var startedAt: Date = Date()
    /// nil 表示散步進行中
    var endedAt: Date?
    var durationSec: Int?
    var distanceM: Int?
    /// 路線點編碼成 JSON（[[lng, lat, 相對秒數]]），對應 Supabase 的 route_json。
    /// 一趟數百個座標點，做成關聯表既慢又沒必要。
    var routeData: Data?
    var note: String?
    var energy: EnergyLevel?
    /// 天氣編碼成 JSON，對應 Supabase 的 weather_json（形狀見 Weather.swift）。
    /// 跟 routeData 一樣存成 Data，避開 SwiftData 對自訂 Codable 型別的版本差異。
    /// 新增的可選欄位，SwiftData 會自動做輕量 migration，舊資料為 nil。
    var weatherData: Data?
    /// nil = 尚未推到 Supabase
    var syncedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Poop.walk)
    var poops: [Poop] = []

    @Relationship(deleteRule: .cascade, inverse: \Photo.walk)
    var photos: [Photo] = []

    var isActive: Bool { endedAt == nil }

    /// 讀寫 weatherData 的便利介面（計算屬性不會被 SwiftData 存成欄位）
    var weather: Weather? {
        get { weatherData.flatMap { try? JSONDecoder().decode(Weather.self, from: $0) } }
        set { weatherData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    init(userID: UUID, dogName: String, startedAt: Date = Date()) {
        self.id = UUID()
        self.userID = userID
        self.dogName = dogName
        self.startedAt = startedAt
    }
}

// MARK: - 便便

@Model
final class Poop {
    var id: UUID = UUID()
    var userID: UUID = UUID()
    var loggedAt: Date = Date()
    var consistency: Consistency = Consistency.normal
    var color: PoopColor = PoopColor.brown
    var note: String?
    var syncedAt: Date?

    /// 可為 nil：便便也能在散步之外單獨記錄（對應 poop_logs.session_id 可為 null）
    var walk: Walk?

    @Relationship(deleteRule: .cascade, inverse: \Photo.poop)
    var photos: [Photo] = []

    var isAbnormal: Bool { consistency.isAbnormal || color.isAbnormal }

    init(
        userID: UUID,
        consistency: Consistency,
        color: PoopColor,
        note: String? = nil,
        loggedAt: Date = Date(),
        walk: Walk? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.consistency = consistency
        self.color = color
        self.note = note
        self.loggedAt = loggedAt
        self.walk = walk
    }
}

// MARK: - 日記

/// 不依附散步的「今日狀況」：沒出門也能記（吐了、皮膚紅、看醫生…），可附照片。
/// 對應 Supabase 的 journal_entries。
@Model
final class JournalEntry {
    var id: UUID = UUID()
    var userID: UUID = UUID()
    var loggedAt: Date = Date()
    var note: String?
    var syncedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Photo.journal)
    var photos: [Photo] = []

    init(userID: UUID, note: String?, loggedAt: Date = Date()) {
        self.id = UUID()
        self.userID = userID
        self.note = note
        self.loggedAt = loggedAt
    }
}

// MARK: - 照片

/// 一張照片，掛在散步、便便或日記其中之一（對應 Supabase 的 photos 與 Storage 的 photos bucket）。
///
/// imageData 用 externalStorage：SwiftData 會把大檔另存成檔案，資料庫裡只留參照。
/// 從雲端下載回來的照片一開始 imageData 是 nil，第一次顯示時才下載（PhotoThumb）。
/// syncedAt == nil = 檔案和資料列都還沒上傳。
@Model
final class Photo {
    var id: UUID = UUID()
    var userID: UUID = UUID()
    var takenAt: Date = Date()
    var width: Int = 0
    var height: Int = 0
    @Attribute(.externalStorage) var imageData: Data?
    var syncedAt: Date?

    var walk: Walk?
    var poop: Poop?
    var journal: JournalEntry?

    /// Storage 路徑。RLS 用第一層資料夾比對 auth.uid()::text（小寫），所以一定要小寫。
    var storagePath: String { Self.storagePath(userID: userID, id: id) }

    nonisolated static func storagePath(userID: UUID, id: UUID) -> String {
        "\(userID.uuidString.lowercased())/\(id.uuidString.lowercased()).jpg"
    }

    init(userID: UUID, image: PreparedPhoto, takenAt: Date = Date()) {
        self.id = UUID()
        self.userID = userID
        self.imageData = image.data
        self.width = image.width
        self.height = image.height
        self.takenAt = takenAt
    }

    /// 從雲端同步下來的照片：只有資料，檔案等顯示時才下載
    init(remoteID: UUID, userID: UUID, takenAt: Date, width: Int, height: Int) {
        self.id = remoteID
        self.userID = userID
        self.takenAt = takenAt
        self.width = width
        self.height = height
    }
}

/// 每筆紀錄最多幾張照片
let maxPhotosPerRecord = 3

// MARK: - 待同步的刪除

/// 刪除散步的 outbox。本機的 Walk 一刪就沒了，「要去伺服器刪哪一筆」得另外記下來，
/// 等有網路時由 SyncService 推上去（伺服器端便便由 FK ON DELETE CASCADE 一起清掉）。
/// 推成功後這筆就移除。PullService 也會參考它，避免把還沒刪掉的雲端記錄又下載回來。
@Model
final class PendingDeletion {
    var walkID: UUID = UUID()
    var userID: UUID = UUID()
    var createdAt: Date = Date()

    init(walkID: UUID, userID: UUID) {
        self.walkID = walkID
        self.userID = userID
    }
}

/// 散步以外的刪除 outbox（日記、單張照片）。跟 PendingDeletion 一樣，推成功就移除。
/// kind = "journal"：刪 journal_entries 那一列（照片列由 FK cascade 清掉）
/// kind = "photo"：刪 Storage 檔案與 photos 那一列
@Model
final class PendingRemoval {
    var kind: String = "photo"
    var recordID: UUID = UUID()
    var userID: UUID = UUID()
    var createdAt: Date = Date()

    init(kind: String, recordID: UUID, userID: UUID) {
        self.kind = kind
        self.recordID = recordID
        self.userID = userID
    }
}
