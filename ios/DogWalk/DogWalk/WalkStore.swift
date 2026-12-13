import Foundation
import SwiftData

// 散步的寫入層。畫面只呼叫這裡，不需要知道同步的存在。
//
// 每個動作都是同一個節奏：先寫本機（立刻完成、離線也成立），
// 再丟一個背景工作去推 Supabase。推失敗就留著，下次再推。
@MainActor
@Observable
final class WalkStore {
    let sync = SyncService()
    let location = LocationService()
    let dog = DogProfile()
    let pull = PullService()
    let liveActivity = WalkLiveActivity()
    let reminder = WalkReminder()
    /// 使用者點了「回到家了嗎？」之類的提醒通知：散步分頁看到就打開結束畫面
    var endSheetRequested = false
    /// 給結束畫面顯示「偵測中…」，也避免重複發出請求
    private(set) var isFetchingWeather = false

    /// 沒設定狗狗資料時的預設名字（walk_sessions.dog_name 不可為空）
    nonisolated static var fallbackDogName: String { String(localized: "My dog") }

    init() {
        reminder.onOpenEndSheet = { [weak self] in self?.endSheetRequested = true }
    }

    /// 開始散步。回傳新建立的記錄，本機立刻就有完整資料。
    @discardableResult
    func startWalk(userID: UUID, in context: ModelContext) -> Walk {
        let walk = Walk(userID: userID, dogName: dog.name ?? Self.fallbackDogName)
        context.insert(walk)
        startTracking(walk, in: context)
        liveActivity.start(startedAt: walk.startedAt, dogName: walk.dogName, distanceM: 0, poopCount: 0)
        fetchWeatherIfNeeded(for: walk, in: context)
        save(context)
        push(userID: userID, in: context)
        return walk
    }

    /// 結束散步：補上結束時間、時長，以及結束畫面填的天氣、活力、備註。
    /// trim：使用者接受「其實早就回到家了」的修正時，結束時間與路線改用那時的。
    func endWalk(
        _ walk: Walk,
        note: String?,
        energy: EnergyLevel?,
        weather: Weather?,
        trim: EndTrim? = nil,
        photos: [PreparedPhoto] = [],
        in context: ModelContext
    ) {
        let endedAt = trim?.endedAt ?? Date()
        var gps = location.snapshot()
        if let trim {
            let route = Array(currentRoute(of: walk).prefix(trim.pointCount))
            gps = (Int(trim.distanceM.rounded()), try? JSONEncoder().encode(route))
        }
        location.stop()
        liveActivity.end()
        reminder.end()

        walk.endedAt = endedAt
        walk.durationSec = max(0, Int(endedAt.timeIntervalSince(walk.startedAt)))
        // 定位沒資料時（例如重開後沒授權）保留途中已存進本機的進度，不要蓋成 nil
        walk.distanceM = gps.distanceM ?? walk.distanceM
        walk.routeData = gps.routeData ?? walk.routeData
        walk.note = note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        walk.energy = energy
        walk.weather = weather
        attach(photos, to: .walk(walk), userID: walk.userID, in: context)
        // 內容變了就要重推一次。upsert 會更新同一個 id 的既有列。
        walk.syncedAt = nil
        save(context)
        push(userID: walk.userID, in: context)
    }

    /// 記錄一次便便。walk 為 nil 表示不在散步中單獨記錄。
    @discardableResult
    func logPoop(
        userID: UUID,
        consistency: Consistency,
        color: PoopColor,
        note: String? = nil,
        photos: [PreparedPhoto] = [],
        on walk: Walk?,
        in context: ModelContext
    ) -> Poop {
        let poop = Poop(
            userID: userID,
            consistency: consistency,
            color: color,
            note: note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            walk: walk
        )
        context.insert(poop)
        attach(photos, to: .poop(poop), userID: userID, in: context)
        save(context)
        if let walk, walk.isActive {
            liveActivity.update(distanceM: location.distanceM, poopCount: walk.poops.count)
        }
        push(userID: userID, in: context)
        return poop
    }

    /// 刪除一趟散步（連同它的便便）。本機立刻消失，伺服器那邊等同步時刪。
    func deleteWalk(_ walk: Walk, in context: ModelContext) {
        guard !walk.isActive else { return }
        context.insert(PendingDeletion(walkID: walk.id, userID: walk.userID))
        // 資料列由伺服器 FK cascade 清掉，但 Storage 的檔案要另外刪
        for photo in walk.photos + walk.poops.flatMap(\.photos) {
            context.insert(PendingRemoval(kind: "photo", recordID: photo.id, userID: photo.userID))
        }
        // Walk.poops 設了 deleteRule: .cascade，便便會一起刪掉
        context.delete(walk)
        save(context)
        push(userID: walk.userID, in: context)
    }

    /// 刪除帳號後清掉這個帳號在手機上的所有資料（散步、便便、待推的刪除、狗名快取）。
    func wipeLocalData(userID: UUID, in context: ModelContext) {
        location.stop()
        liveActivity.endAll()
        reminder.end()
        do {
            try context.delete(model: Walk.self, where: #Predicate { $0.userID == userID })
            try context.delete(model: Poop.self, where: #Predicate { $0.userID == userID })
            try context.delete(model: PendingDeletion.self, where: #Predicate { $0.userID == userID })
            try context.delete(model: JournalEntry.self, where: #Predicate { $0.userID == userID })
            try context.delete(model: Photo.self, where: #Predicate { $0.userID == userID })
            try context.delete(model: PendingRemoval.self, where: #Predicate { $0.userID == userID })
        } catch {
            assertionFailure("清除本機資料失敗：\(error)")
        }
        save(context)
        dog.clearCache(userID: userID)
    }

    // MARK: - 日記與照片

    /// 新增一則日記（今日狀況）。文字和照片至少要有一個。
    @discardableResult
    func addJournal(
        userID: UUID,
        note: String?,
        photos: [PreparedPhoto],
        loggedAt: Date = Date(),
        in context: ModelContext
    ) -> JournalEntry {
        let entry = JournalEntry(
            userID: userID,
            note: note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            loggedAt: loggedAt
        )
        context.insert(entry)
        attach(photos, to: .journal(entry), userID: userID, in: context)
        save(context)
        push(userID: userID, in: context)
        return entry
    }

    /// 修改日記文字
    func updateJournal(_ entry: JournalEntry, note: String?, in context: ModelContext) {
        entry.note = note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        entry.syncedAt = nil
        save(context)
        push(userID: entry.userID, in: context)
    }

    /// 刪除日記（連同照片）
    func deleteJournal(_ entry: JournalEntry, in context: ModelContext) {
        context.insert(PendingRemoval(kind: "journal", recordID: entry.id, userID: entry.userID))
        for photo in entry.photos {
            context.insert(PendingRemoval(kind: "photo", recordID: photo.id, userID: photo.userID))
        }
        context.delete(entry)
        save(context)
        push(userID: entry.userID, in: context)
    }

    /// 在既有紀錄上加照片（散步詳情、日記詳情）
    func addPhotos(_ photos: [PreparedPhoto], to parent: PhotoParent, userID: UUID, in context: ModelContext) {
        attach(photos, to: parent, userID: userID, in: context)
        save(context)
        push(userID: userID, in: context)
    }

    /// 刪除一張照片
    func deletePhoto(_ photo: Photo, in context: ModelContext) {
        let userID = photo.userID
        context.insert(PendingRemoval(kind: "photo", recordID: photo.id, userID: userID))
        context.delete(photo)
        save(context)
        push(userID: userID, in: context)
    }

    enum PhotoParent {
        case walk(Walk), poop(Poop), journal(JournalEntry)
    }

    /// 把壓縮好的照片建成 Photo 掛到紀錄上（不存檔、不推送，由呼叫端統一做）
    private func attach(_ photos: [PreparedPhoto], to parent: PhotoParent, userID: UUID, in context: ModelContext) {
        let existing: Int
        switch parent {
        case .walk(let walk): existing = walk.photos.count
        case .poop(let poop): existing = poop.photos.count
        case .journal(let entry): existing = entry.photos.count
        }
        // 同一批的拍攝時間各差 1 毫秒，排序才穩定（照選取順序）
        let base = Date()
        for (index, prepared) in photos.prefix(max(0, maxPhotosPerRecord - existing)).enumerated() {
            let photo = Photo(userID: userID, image: prepared, takenAt: base.addingTimeInterval(Double(index) / 1000))
            context.insert(photo)
            switch parent {
            case .walk(let walk): photo.walk = walk
            case .poop(let poop): photo.poop = poop
            case .journal(let entry): photo.journal = entry
            }
        }
    }

    /// App 被滑掉後重開，但散步還在進行中時呼叫：讀回本機已存的路線與距離，接著記錄。
    /// App 沒在跑的那段時間收不到定位，只能用直線補上（見 LocationService.start）。
    func resumeTrackingIfNeeded(activeWalk: Walk?, in context: ModelContext) {
        guard let walk = activeWalk else {
            // 沒有進行中的散步，鎖定畫面卻還有卡片（例如上次結束時 App 剛好被關掉）就收掉
            liveActivity.endAll()
            return
        }
        // 開始時離線沒抓到天氣的話，重開時再試一次
        fetchWeatherIfNeeded(for: walk, in: context)
        guard location.status == .idle else { return }
        startTracking(walk, in: context)
        liveActivity.start(
            startedAt: walk.startedAt,
            dogName: walk.dogName,
            distanceM: location.distanceM,
            poopCount: walk.poops.count
        )
    }

    // MARK: - 內部

    private func startTracking(_ walk: Walk, in context: ModelContext) {
        let savedRoute = walk.routeData
            .flatMap { try? JSONDecoder().decode([[Double]].self, from: $0) } ?? []
        location.onRouteChange = { [weak self] in
            guard let self else { return }
            self.persistProgress(of: walk, in: context)
            self.liveActivity.update(distanceM: self.location.distanceM, poopCount: walk.poops.count)
            if let last = self.location.route.last { self.reminder.track(last) }
        }
        location.start(
            since: walk.startedAt,
            distanceM: Double(walk.distanceM ?? 0),
            route: savedRoute
        )
        reminder.begin(dogName: walk.dogName, route: savedRoute)
    }

    /// 結束畫面用：如果其實早就回到家 / 停下來很久，回傳建議的結束點
    func endTrimSuggestion(for walk: Walk) -> EndTrim? {
        EndTrim.suggest(route: currentRoute(of: walk), startedAt: walk.startedAt)
    }

    /// 目前的路線：追蹤中用記憶體裡最新的，否則（例如沒授權定位）用本機已存的
    private func currentRoute(of walk: Walk) -> [[Double]] {
        location.route.isEmpty ? decodeRoute(walk.routeData) : location.route
    }

    /// 背景抓這趟散步的天氣，抓到就寫進本機。對應網頁版 walk.vue 的 onStart。
    /// 剛開始散步時 GPS 可能還沒定位到，所以最多等 30 秒拿座標；
    /// 未授權定位、離線、逾時都靜默放棄——天氣是附加資訊，結束畫面也能手動選。
    private func fetchWeatherIfNeeded(for walk: Walk, in context: ModelContext) {
        guard walk.weather == nil, !isFetchingWeather else { return }
        isFetchingWeather = true
        Task {
            defer { isFetchingWeather = false }
            var coordinate = location.currentCoordinate
            for _ in 0..<30 where coordinate == nil {
                try? await Task.sleep(for: .seconds(1))
                coordinate = location.currentCoordinate
            }
            guard let coordinate,
                  let weather = await WeatherService.fetchCurrent(at: coordinate),
                  // 等待期間散步可能已結束、或使用者已在結束畫面手動選了天氣
                  walk.isActive, walk.weather == nil else { return }
            walk.weather = weather
            save(context)
        }
    }

    /// 散步途中把目前路線寫進本機。
    /// 刻意不動 syncedAt：進行中的半成品不必推上 Supabase，結束時 endWalk 會統一重推。
    /// 走路大約每幾秒才進一個點（移動 ≥5m 才算），每次存一下的成本可以忽略。
    private func persistProgress(of walk: Walk, in context: ModelContext) {
        let gps = location.snapshot()
        guard let routeData = gps.routeData else { return }
        walk.distanceM = gps.distanceM
        walk.routeData = routeData
        save(context)
    }

    private func save(_ context: ModelContext) {
        do {
            try context.save()
        } catch {
            // 本機儲存失敗屬於嚴重狀況（磁碟滿了之類），但不該讓 App 當掉。
            assertionFailure("本機儲存失敗：\(error)")
        }
    }

    private func push(userID: UUID, in context: ModelContext) {
        Task { await sync.pushPending(userID: userID, in: context) }
    }
}

extension String {
    /// 空字串視同沒填，對應資料庫的 null
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
