import Foundation
import SwiftData
import Supabase

// 把 Supabase 上既有的記錄下載進本機（M2：歷史畫面需要看到換手機前、網頁版時期的資料）。
//
// ADR 0002 的原則不變：本機是真相，SyncService 負責往上推。這裡只「補本機沒有的」：
//   - 本機已有的 id 一律不碰：那是手機寫的，本機版本最新（可能還有未推的修改）
//   - 進行中的散步（ended_at 為 null）不下載：否則網頁版那邊開著的散步會變成手機上的進行中散步
//   - 本機刪了、刪除還沒推上去的散步（PendingDeletion）不下載，否則會「刪了又冒出來」
//   - 伺服器上被刪掉的記錄（例如在網頁版刪的），本機不跟著刪：手機是唯一寫入端，
//     刪除也該從手機做；鏡像刪除還得防範下載不完整時誤刪本機資料，風險大於好處
// 所以這是「只新增」的單向合併，不會覆蓋或刪掉任何本機資料。
@MainActor
@Observable
final class PullService {
    private(set) var isPulling = false
    /// 最近一次下載失敗的原因（離線時會有值）。歷史畫面用它提示「雲端記錄暫時載入失敗」
    private(set) var lastErrorMessage: String?

    /// PostgREST 單次最多回 1000 列，超過要分頁，否則會靜靜地少資料
    private static let pageSize = 500

    func pullAll(userID: UUID, in context: ModelContext) async {
        guard !isPulling else { return }
        isPulling = true
        defer { isPulling = false }

        do {
            let remoteWalks: [RemoteWalk] = try await fetchAll("walk_sessions", orderBy: "started_at", userID: userID)
            let remotePoops: [RemotePoop] = try await fetchAll("poop_logs", orderBy: "logged_at", userID: userID)
            let remoteJournals: [RemoteJournal] = try await fetchAll("journal_entries", orderBy: "logged_at", userID: userID)
            let remotePhotos: [RemotePhoto] = try await fetchAll("photos", orderBy: "taken_at", userID: userID)
            try merge(remoteWalks, remotePoops, userID: userID, in: context)
            try mergeJournals(remoteJournals, photos: remotePhotos, userID: userID, in: context)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - 內部

    private func fetchAll<T: Decodable & Sendable>(
        _ table: String, orderBy column: String, userID: UUID
    ) async throws -> [T] {
        var all: [T] = []
        var from = 0
        while true {
            let page: [T] = try await supabase
                .from(table)
                .select()
                .eq("user_id", value: userID.uuidString)
                .order(column)
                .range(from: from, to: from + Self.pageSize - 1)
                .execute()
                .value
            all += page
            if page.count < Self.pageSize { return all }
            from += Self.pageSize
        }
    }

    private func merge(
        _ remoteWalks: [RemoteWalk], _ remotePoops: [RemotePoop],
        userID: UUID, in context: ModelContext
    ) throws {
        let localWalks = try context.fetch(FetchDescriptor<Walk>(predicate: #Predicate { $0.userID == userID }))
        let localPoopIDs = Set(
            try context.fetch(FetchDescriptor<Poop>(predicate: #Predicate { $0.userID == userID })).map(\.id)
        )
        // 已在本機刪除、但刪除還沒推上去的散步：不能又下載回來
        let deletedWalkIDs = Set(
            try context.fetch(FetchDescriptor<PendingDeletion>(predicate: #Predicate { $0.userID == userID }))
                .map(\.walkID)
        )
        var walksByID = Dictionary(localWalks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let now = Date()
        for remote in remoteWalks
        where walksByID[remote.id] == nil && remote.endedAt != nil && !deletedWalkIDs.contains(remote.id) {
            let walk = remote.makeWalk(userID: userID)
            // 來自伺服器，本來就在上面了：標成已同步，不然會被當成待推再傳一次
            walk.syncedAt = now
            context.insert(walk)
            walksByID[walk.id] = walk
        }
        for remote in remotePoops where !localPoopIDs.contains(remote.id) {
            if let session = remote.sessionID, deletedWalkIDs.contains(session) { continue }
            let poop = remote.makePoop(userID: userID, walk: remote.sessionID.flatMap { walksByID[$0] })
            poop.syncedAt = now
            context.insert(poop)
        }
        if context.hasChanges { try context.save() }
    }

    /// 日記與照片：同樣只補本機沒有的。照片只建資料，檔案等第一次顯示時才下載（PhotoThumb）。
    /// 一定要在 merge 之後跑，照片才找得到剛下載的散步和便便。
    private func mergeJournals(
        _ remoteJournals: [RemoteJournal], photos remotePhotos: [RemotePhoto],
        userID: UUID, in context: ModelContext
    ) throws {
        let removals = try context.fetch(FetchDescriptor<PendingRemoval>(predicate: #Predicate { $0.userID == userID }))
        let removedIDs = Set(removals.map(\.recordID))
        let deletedWalkIDs = Set(
            try context.fetch(FetchDescriptor<PendingDeletion>(predicate: #Predicate { $0.userID == userID }))
                .map(\.walkID)
        )

        let localJournals = try context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.userID == userID }))
        var journalsByID = Dictionary(localJournals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Date()
        for remote in remoteJournals where journalsByID[remote.id] == nil && !removedIDs.contains(remote.id) {
            let entry = JournalEntry(userID: userID, note: remote.note, loggedAt: remote.loggedAt)
            entry.id = remote.id
            entry.syncedAt = now
            context.insert(entry)
            journalsByID[entry.id] = entry
        }

        let localPhotoIDs = Set(
            try context.fetch(FetchDescriptor<Photo>(predicate: #Predicate { $0.userID == userID })).map(\.id)
        )
        let walksByID = Dictionary(
            try context.fetch(FetchDescriptor<Walk>(predicate: #Predicate { $0.userID == userID })).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let poopsByID = Dictionary(
            try context.fetch(FetchDescriptor<Poop>(predicate: #Predicate { $0.userID == userID })).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for remote in remotePhotos where !localPhotoIDs.contains(remote.id) && !removedIDs.contains(remote.id) {
            if let walkID = remote.walkID, deletedWalkIDs.contains(walkID) { continue }
            // 掛的紀錄本機沒有（例如進行中的散步沒下載）就先略過，下次再補
            let walk = remote.walkID.flatMap { walksByID[$0] }
            let poop = remote.poopID.flatMap { poopsByID[$0] }
            let journal = remote.journalID.flatMap { journalsByID[$0] }
            guard walk != nil || poop != nil || journal != nil else { continue }

            let photo = Photo(remoteID: remote.id, userID: userID, takenAt: remote.takenAt,
                              width: remote.width ?? 0, height: remote.height ?? 0)
            photo.syncedAt = now
            context.insert(photo)
            photo.walk = walk
            photo.poop = poop
            photo.journal = journal
        }
        if context.hasChanges { try context.save() }
    }
}

// MARK: - 伺服器的列格式（只讀）
//
// 寬鬆解碼：枚舉值或 JSON 欄位對不上時退回 nil / 預設值，而不是讓整批下載失敗。
// 舊資料是網頁版各時期寫的，格式不一定都完全符合現在的定義。

nonisolated private struct RemoteWalk: Decodable, Sendable {
    let id: UUID
    let dogName: String
    let startedAt: Date
    let endedAt: Date?
    let durationSec: Int?
    let distanceM: Int?
    let route: [[Double]]?
    let note: String?
    let energy: EnergyLevel?
    let weather: Weather?

    enum CodingKeys: String, CodingKey {
        case id
        case dogName = "dog_name"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case durationSec = "duration_sec"
        case distanceM = "distance_m"
        case route = "route_json"
        case note, energy
        case weather = "weather_json"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        dogName = (try? c.decode(String.self, forKey: .dogName)) ?? WalkStore.fallbackDogName
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        durationSec = try? c.decodeIfPresent(Int.self, forKey: .durationSec)
        distanceM = try? c.decodeIfPresent(Int.self, forKey: .distanceM)
        route = try? c.decodeIfPresent([[Double]].self, forKey: .route)
        note = try? c.decodeIfPresent(String.self, forKey: .note)
        energy = try? c.decodeIfPresent(EnergyLevel.self, forKey: .energy)
        weather = try? c.decodeIfPresent(Weather.self, forKey: .weather)
    }

    func makeWalk(userID: UUID) -> Walk {
        let walk = Walk(userID: userID, dogName: dogName, startedAt: startedAt)
        walk.id = id
        walk.endedAt = endedAt
        walk.durationSec = durationSec
        walk.distanceM = distanceM
        walk.routeData = route.flatMap { try? JSONEncoder().encode($0) }
        walk.note = note
        walk.energy = energy
        walk.weather = weather
        return walk
    }
}

nonisolated private struct RemotePoop: Decodable, Sendable {
    let id: UUID
    let sessionID: UUID?
    let loggedAt: Date
    let consistency: Consistency
    let color: PoopColor
    let note: String?

    enum CodingKeys: String, CodingKey {
        case id
        case sessionID = "session_id"
        case loggedAt = "logged_at"
        case consistency, color, note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        sessionID = try? c.decodeIfPresent(UUID.self, forKey: .sessionID)
        loggedAt = try c.decode(Date.self, forKey: .loggedAt)
        consistency = (try? c.decode(Consistency.self, forKey: .consistency)) ?? .normal
        color = (try? c.decode(PoopColor.self, forKey: .color)) ?? .brown
        note = try? c.decodeIfPresent(String.self, forKey: .note)
    }

    func makePoop(userID: UUID, walk: Walk?) -> Poop {
        let poop = Poop(userID: userID, consistency: consistency, color: color, note: note,
                        loggedAt: loggedAt, walk: walk)
        poop.id = id
        return poop
    }
}

nonisolated private struct RemoteJournal: Decodable, Sendable {
    let id: UUID
    let loggedAt: Date
    let note: String?

    enum CodingKeys: String, CodingKey {
        case id
        case loggedAt = "logged_at"
        case note
    }
}

nonisolated private struct RemotePhoto: Decodable, Sendable {
    let id: UUID
    let walkID: UUID?
    let poopID: UUID?
    let journalID: UUID?
    let takenAt: Date
    let width: Int?
    let height: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case walkID = "walk_id"
        case poopID = "poop_id"
        case journalID = "journal_id"
        case takenAt = "taken_at"
        case width, height
    }
}
