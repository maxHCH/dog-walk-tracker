import Foundation
import Network
import SwiftData
import Supabase

// 把本機待同步的記錄推到 Supabase（見 docs/adr/0002）。
//
// 方向是單向的：本機是真相，這裡只負責「推上去」，不回拉。
// 所以不需要衝突解決——手機是唯一的寫入端（網頁版已降級為檢視工具）。
//
// 觸發時機有四個，缺一個就會出現「東西卡在本機不上去」：
//   1. 每次本機寫入之後
//   2. 畫面出現時（App 冷啟動）
//   3. App 從背景回到前景
//   4. 網路從斷線恢復 ←— 這個最容易漏，但正是離線後最常見的情境：
//      App 一直開著沒動，Wi-Fi 回來了，前面三個都不會觸發
// 失敗就原地留著，syncedAt 保持 nil，下次再試。
@MainActor
@Observable
final class SyncService {
    private(set) var isSyncing = false
    private(set) var pendingCount = 0
    /// 最近一次同步失敗的原因。離線時會有值，但不該打擾使用者——記錄仍然安全地在本機。
    private(set) var lastErrorMessage: String?
    /// 目前是否有網路。變成 true 時畫面會據此觸發一次補推。
    private(set) var isOnline = true

    private let monitor = NWPathMonitor()
    private var isMonitoring = false
    /// 推送進行中又被要求同步時設為 true，這輪結束後會再推一次
    private var rerunRequested = false

    // MARK: - 對外

    /// 開始監看連線狀態。重複呼叫安全（畫面每次出現都會呼叫）。
    func startNetworkMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.isOnline = online
            }
        }
        monitor.start(queue: DispatchQueue(label: "dogwalk.network.monitor"))
    }

    /// 推送所有待同步記錄。任何失敗都不會丟資料，只是留待下次。
    func pushPending(userID: UUID, in context: ModelContext) async {
        // 正在推的時候又有新寫入（例如上傳途中按了結束散步）：不能直接略過，
        // 否則要等下一個觸發點才會補推。記下來，讓進行中的那輪推完後再跑一輪。
        guard !isSyncing else {
            rerunRequested = true
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            refreshPendingCount(userID: userID, in: context)
        }

        repeat {
            rerunRequested = false
            do {
                // 刪除先推：已刪的散步本機已經不在，不會跟下面的 upsert 互相干擾
                try await pushDeletions(userID: userID, in: context)
                try await pushRemovals(userID: userID, in: context)
                // 順序不能反：poop_logs.session_id 有 FK 指向 walk_sessions，
                // 便便先推會因為找不到對應的散步而失敗。照片同理，要等它掛的紀錄都上去了。
                try await pushWalks(userID: userID, in: context)
                try await pushPoops(userID: userID, in: context)
                try await pushJournals(userID: userID, in: context)
                try await pushPhotos(userID: userID, in: context)
                lastErrorMessage = nil
            } catch {
                // 失敗（多半是離線）就不再重跑，交給網路恢復等觸發點
                lastErrorMessage = error.localizedDescription
                return
            }
        } while rerunRequested
    }

    /// 更新待同步筆數（給 UI 顯示「尚未同步」用）
    func refreshPendingCount(userID: UUID, in context: ModelContext) {
        let walks = (try? context.fetchCount(
            FetchDescriptor<Walk>(predicate: #Predicate { $0.syncedAt == nil && $0.userID == userID })
        )) ?? 0
        let poops = (try? context.fetchCount(
            FetchDescriptor<Poop>(predicate: #Predicate { $0.syncedAt == nil && $0.userID == userID })
        )) ?? 0
        let deletions = (try? context.fetchCount(
            FetchDescriptor<PendingDeletion>(predicate: #Predicate { $0.userID == userID })
        )) ?? 0
        let journals = (try? context.fetchCount(
            FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.syncedAt == nil && $0.userID == userID })
        )) ?? 0
        let photos = (try? context.fetchCount(
            FetchDescriptor<Photo>(predicate: #Predicate { $0.syncedAt == nil && $0.userID == userID })
        )) ?? 0
        let removals = (try? context.fetchCount(
            FetchDescriptor<PendingRemoval>(predicate: #Predicate { $0.userID == userID })
        )) ?? 0
        pendingCount = walks + poops + deletions + journals + photos + removals
    }

    // MARK: - 實作

    private func pushDeletions(userID: UUID, in context: ModelContext) async throws {
        let pending = try context.fetch(
            FetchDescriptor<PendingDeletion>(predicate: #Predicate { $0.userID == userID })
        )
        guard !pending.isEmpty else { return }

        // 伺服器上本來就沒有（例如離線建立、還沒推過就刪了）也沒關係，delete 不會報錯
        try await supabase
            .from("walk_sessions")
            .delete(returning: .minimal)
            .in("id", values: pending.map(\.walkID.uuidString))
            .execute()

        for deletion in pending { context.delete(deletion) }
        try context.save()
    }

    /// 日記與單張照片的刪除。照片要刪 Storage 檔案和資料列；日記只刪資料列（照片列由 FK cascade 清掉）。
    private func pushRemovals(userID: UUID, in context: ModelContext) async throws {
        let pending = try context.fetch(
            FetchDescriptor<PendingRemoval>(predicate: #Predicate { $0.userID == userID })
        )
        guard !pending.isEmpty else { return }

        let photoIDs = pending.filter { $0.kind == "photo" }.map(\.recordID)
        let journalIDs = pending.filter { $0.kind == "journal" }.map(\.recordID)
        if !photoIDs.isEmpty {
            // 檔案不存在（還沒上傳過就刪了）不會報錯
            try await supabase.storage.from("photos")
                .remove(paths: photoIDs.map { Photo.storagePath(userID: userID, id: $0) })
            try await supabase.from("photos").delete(returning: .minimal)
                .in("id", values: photoIDs.map(\.uuidString)).execute()
        }
        if !journalIDs.isEmpty {
            try await supabase.from("journal_entries").delete(returning: .minimal)
                .in("id", values: journalIDs.map(\.uuidString)).execute()
        }

        for removal in pending { context.delete(removal) }
        try context.save()
    }

    private func pushJournals(userID: UUID, in context: ModelContext) async throws {
        let pending = try context.fetch(
            FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.syncedAt == nil && $0.userID == userID })
        )
        guard !pending.isEmpty else { return }

        let rows = pending.map(JournalRow.init)
        try await supabase
            .from("journal_entries")
            .upsert(rows, onConflict: "id", returning: .minimal)
            .execute()

        let now = Date()
        for (entry, sent) in zip(pending, rows) where !entry.isDeleted && entry.modelContext != nil && JournalRow(entry) == sent {
            entry.syncedAt = now
        }
        try context.save()
    }

    /// 照片一張一張傳：先傳檔案，再寫資料列。檔案用 upsert，中途斷線重傳也不會撞名。
    private func pushPhotos(userID: UUID, in context: ModelContext) async throws {
        let pending = try context.fetch(
            FetchDescriptor<Photo>(
                predicate: #Predicate { $0.syncedAt == nil && $0.userID == userID },
                sortBy: [SortDescriptor(\.takenAt)]
            )
        )
        for photo in pending {
            // 上傳途中可能被刪掉；它的刪除會在下一輪推上去
            guard !photo.isDeleted, photo.modelContext != nil,
                  let data = photo.imageData, let row = PhotoRow(photo) else { continue }
            try await supabase.storage.from("photos").upload(
                photo.storagePath,
                data: data,
                options: FileOptions(contentType: "image/jpeg", upsert: true)
            )
            try await supabase.from("photos")
                .upsert(row, onConflict: "id", returning: .minimal)
                .execute()
            guard !photo.isDeleted, photo.modelContext != nil else { continue }
            photo.syncedAt = Date()
            try context.save()
        }
    }

    private func pushWalks(userID: UUID, in context: ModelContext) async throws {
        let pending = try context.fetch(
            FetchDescriptor<Walk>(
                predicate: #Predicate { $0.syncedAt == nil && $0.userID == userID },
                sortBy: [SortDescriptor(\.startedAt)]
            )
        )
        guard !pending.isEmpty else { return }

        let rows = pending.map(WalkRow.init)
        // upsert：id 已由本機決定，所以同一趟散步推第二次（例如結束時補上時長）
        // 會更新既有的列，而不是新增一筆。這是 client 產 id 換來的好處。
        try await supabase
            .from("walk_sessions")
            .upsert(rows, onConflict: "id", returning: .minimal)
            .execute()

        // 上傳要等網路，這段期間使用者可能剛好按了「結束散步」改掉這筆。
        // 若直接全部標成已同步，「已結束」這個新狀態就永遠不會被推上去。
        // 所以只標記內容和送出時一模一樣的；被改過的維持待同步，下次再推。
        let now = Date()
        // 也跳過上傳途中被刪掉的（讀已刪除的 model 會出錯）；它的刪除會在下一輪推上去
        for (walk, sent) in zip(pending, rows) where !walk.isDeleted && walk.modelContext != nil && WalkRow(walk) == sent {
            walk.syncedAt = now
        }
        try context.save()
    }

    private func pushPoops(userID: UUID, in context: ModelContext) async throws {
        let pending = try context.fetch(
            FetchDescriptor<Poop>(
                predicate: #Predicate { $0.syncedAt == nil && $0.userID == userID },
                sortBy: [SortDescriptor(\.loggedAt)]
            )
        )
        guard !pending.isEmpty else { return }

        let rows = pending.map(PoopRow.init)
        try await supabase
            .from("poop_logs")
            .upsert(rows, onConflict: "id", returning: .minimal)
            .execute()

        // 同 pushWalks：上傳途中被改過的不標記，留待下次
        let now = Date()
        for (poop, sent) in zip(pending, rows) where !poop.isDeleted && poop.modelContext != nil && PoopRow(poop) == sent {
            poop.syncedAt = now
        }
        try context.save()
    }
}

// MARK: - 送上 Supabase 的列格式
//
// 這些 struct 是「本機模型」與「資料庫欄位」之間的轉接層。
// 分開定義的好處：Swift 這側用駝峰命名、資料庫那側維持 snake_case，
// 而且日後 schema 改欄位時，要動的只有這裡。

/// Equatable：上傳完成後拿來比對「送出的內容」與「目前本機的內容」是否一致
private struct WalkRow: Encodable, Equatable {
    let id: UUID
    let userID: UUID
    let dogName: String
    let startedAt: Date
    let endedAt: Date?
    let durationSec: Int?
    let distanceM: Int?
    let routeJSON: [[Double]]?
    let note: String?
    let energy: String?
    let weather: Weather?

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case dogName = "dog_name"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case durationSec = "duration_sec"
        case distanceM = "distance_m"
        case routeJSON = "route_json"
        case note
        case energy
        case weather = "weather_json"
    }

    init(_ walk: Walk) {
        id = walk.id
        userID = walk.userID
        dogName = walk.dogName
        startedAt = walk.startedAt
        endedAt = walk.endedAt
        durationSec = walk.durationSec
        distanceM = walk.distanceM
        routeJSON = walk.routeData.flatMap { try? JSONDecoder().decode([[Double]].self, from: $0) }
        note = walk.note
        energy = walk.energy?.rawValue
        weather = walk.weather
    }
}

private struct PoopRow: Encodable, Equatable {
    let id: UUID
    let sessionID: UUID?
    let userID: UUID
    let loggedAt: Date
    let consistency: String
    let color: String
    let note: String?

    enum CodingKeys: String, CodingKey {
        case id
        case sessionID = "session_id"
        case userID = "user_id"
        case loggedAt = "logged_at"
        case consistency
        case color
        case note
    }

    init(_ poop: Poop) {
        id = poop.id
        sessionID = poop.walk?.id
        userID = poop.userID
        loggedAt = poop.loggedAt
        consistency = poop.consistency.rawValue
        color = poop.color.rawValue
        note = poop.note
    }
}

private struct JournalRow: Encodable, Equatable {
    let id: UUID
    let userID: UUID
    let loggedAt: Date
    let note: String?

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case loggedAt = "logged_at"
        case note
    }

    init(_ entry: JournalEntry) {
        id = entry.id
        userID = entry.userID
        loggedAt = entry.loggedAt
        note = entry.note
    }
}

private struct PhotoRow: Encodable {
    let id: UUID
    let userID: UUID
    let walkID: UUID?
    let poopID: UUID?
    let journalID: UUID?
    let storagePath: String
    let takenAt: Date
    let width: Int
    let height: Int

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case walkID = "walk_id"
        case poopID = "poop_id"
        case journalID = "journal_id"
        case storagePath = "storage_path"
        case takenAt = "taken_at"
        case width, height
    }

    /// 沒掛在任何紀錄上（理論上不會發生）就回 nil，資料庫的 photos_one_parent 也不會收
    init?(_ photo: Photo) {
        guard photo.walk != nil || photo.poop != nil || photo.journal != nil else { return nil }
        id = photo.id
        userID = photo.userID
        walkID = photo.walk?.id
        poopID = photo.poop?.id
        journalID = photo.journal?.id
        storagePath = photo.storagePath
        takenAt = photo.takenAt
        width = photo.width
        height = photo.height
    }
}
