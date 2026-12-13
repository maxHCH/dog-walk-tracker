import SwiftUI
import SwiftData

// 散步進行中畫面。移植自 web/app/pages/walk.vue。
// 流程：開始（自動抓天氣）→ 計時 / GPS / 便便記錄 → 結束畫面（天氣、活力、備註）→ 儲存。
struct WalkView: View {
    let userID: UUID

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(WalkStore.self) private var store

    // 進行中的散步。@Query 會在資料變動時自動重繪畫面——
    // 相當於網頁版的 useState('walk:active')，但是由資料庫直接驅動。
    // 查詢一律帶上 userID：這是本機版的 RLS。
    @Query private var activeWalks: [Walk]

    @State private var showPoopSheet = false
    @State private var showEndSheet = false
    /// 剛結束的散步：結束畫面收起後，接著跳出分享卡
    @State private var endedWalk: Walk?
    @State private var walkToShare: Walk?
    /// 打開結束畫面那一刻算出的「建議結束點」
    @State private var endTrim: EndTrim?

    init(userID: UUID) {
        self.userID = userID
        _activeWalks = Query(
            filter: #Predicate<Walk> { $0.endedAt == nil && $0.userID == userID },
            sort: \.startedAt,
            order: .reverse
        )
    }

    private var activeWalk: Walk? { activeWalks.first }

    var body: some View {
        ZStack {
            Color.cream.ignoresSafeArea()
            if let walk = activeWalk {
                walking(walk)
            } else {
                idle
            }
        }
        .safeAreaInset(edge: .top) { statusBar }
        .sheet(isPresented: $showPoopSheet) {
            PoopSheet { consistency, color, note, photos in
                guard let walk = activeWalk else { return }
                store.logPoop(
                    userID: userID,
                    consistency: consistency,
                    color: color,
                    note: note,
                    photos: photos,
                    on: walk,
                    in: context
                )
            }
        }
        // 不能在結束畫面還沒收完時就開下一個 sheet（iOS 會忽略），所以等 onDismiss 再開
        .sheet(isPresented: $showEndSheet, onDismiss: {
            walkToShare = endedWalk
            endedWalk = nil
        }) {
            if let walk = activeWalk {
                WalkEndSheet(
                    walk: walk,
                    distanceM: store.location.distanceM,
                    detectedWeather: walk.weather,
                    weatherLoading: store.isFetchingWeather,
                    trim: endTrim
                ) { note, energy, weather, trim, photos in
                    store.endWalk(walk, note: note, energy: energy, weather: weather, trim: trim, photos: photos, in: context)
                    endedWalk = walk
                }
            }
        }
        .sheet(item: $walkToShare) { walk in
            ShareCardSheet(walk: walk, title: String(localized: "Walk complete!"))
        }
        // 觸發點 2：畫面出現（含冷啟動）
        .task {
            store.sync.startNetworkMonitoring()
            store.resumeTrackingIfNeeded(activeWalk: activeWalk, in: context)
            // 從提醒通知冷啟動 App 時，請求比畫面早到
            if store.endSheetRequested { openEndSheet() }
            await syncNow()
        }
        .onChange(of: store.endSheetRequested) { _, requested in
            if requested { openEndSheet() }
        }
        // 狗名：先用快取，再背景更新。不跟同步綁在一起，各自失敗互不影響
        .task { await store.dog.load(userID: userID) }
        // 觸發點 3：從背景回到前景
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await syncNow() } }
        }
        // 觸發點 4：斷線後恢復連線
        .onChange(of: store.sync.isOnline) { _, online in
            if online { Task { await syncNow() } }
        }
    }

    // MARK: - 尚未開始

    private var idle: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(systemName: "dog")
                .font(.system(size: 64))
                .foregroundStyle(Color.walk)
            Text(store.dog.name.map { String(localized: "Ready to walk \($0)?") } ?? String(localized: "Ready to head out?"))
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .foregroundStyle(Color.ink)
                .padding(.top, 20)
            Text("Tap Start to begin timing and logging poops.")
                .font(.subheadline)
                .foregroundStyle(Color.muted)
                .padding(.top, 6)

            Button {
                store.startWalk(userID: userID, in: context)
            } label: {
                Label("Start walk", systemImage: "figure.walk")
                    .font(.title3.weight(.semibold))
                    .frame(width: 260)
                    .padding(.vertical, 18)
                    .background(Color.walk)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(.top, 36)
            Spacer()
        }
    }

    // MARK: - 散步中

    private func walking(_ walk: Walk) -> some View {
        VStack(spacing: 0) {
            Spacer()

            Text("Walking")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.walk)

            // TimelineView 每秒重算一次，畫面自己會更新。
            // 時間一律從 startedAt 推算，所以切到背景再回來依然準確。
            TimelineView(.periodic(from: walk.startedAt, by: 1)) { timeline in
                let elapsed = Int(timeline.date.timeIntervalSince(walk.startedAt))
                Text(formatDuration(elapsed))
                    .font(.system(size: elapsed >= 3600 ? 58 : 68, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.walk)
            }
            .padding(.top, 8)

            // 即時距離
            Label(formatDistance(store.location.distanceM), systemImage: "location.fill")
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color.walk)
                .padding(.top, 14)

            if let hint = store.location.hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .padding(.top, 4)
            }

            Button {
                showPoopSheet = true
            } label: {
                Label("Log poop", systemImage: "pawprint.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 280)
                    .padding(.vertical, 20)
                    .background(Color.poop)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
            }
            .padding(.top, 36)

            Text("\(walk.poops.count) poops logged this walk")
                .font(.subheadline)
                .foregroundStyle(Color.muted)
                .padding(.top, 12)

            Spacer()

            Button {
                openEndSheet()
            } label: {
                Text("End walk")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.alertRed)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }

    private func openEndSheet() {
        store.endSheetRequested = false
        guard let walk = activeWalk, !showEndSheet else { return }
        endTrim = store.endTrimSuggestion(for: walk)
        // 其他 sheet（例如記錄便便）開著時，先收掉再開結束畫面
        showPoopSheet = false
        showEndSheet = true
    }

    // MARK: - 狀態列（同步狀態；登出移到設定分頁）

    private func syncNow() async {
        await store.sync.pushPending(userID: userID, in: context)
    }

    private var statusBar: some View {
        HStack {
            if store.sync.pendingCount > 0 {
                // 也可以手動點一下重試，不必等自動觸發
                Button { Task { await syncNow() } } label: {
                    Label(
                        store.sync.isSyncing ? String(localized: "Syncing…") : String(localized: "\(store.sync.pendingCount) waiting to sync"),
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.clay)
                }
            } else {
                Label("Synced", systemImage: "checkmark.icloud")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}
