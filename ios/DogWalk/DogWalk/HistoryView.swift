import SwiftUI
import SwiftData

// 歷史記錄。移植自 web/app/pages/history.vue：頂部近 7 天統計，下方依日期分組的列表。
// 刪除：長按卡片，或進詳情頁按垃圾桶。
//
// 跟網頁版最大的差別：資料來源是本機 SwiftData，不是即時查 Supabase。
// 所以離線也看得到；雲端的舊資料由 PullService 補進本機後，@Query 會自動重繪。
struct HistoryView: View {
    let userID: UUID

    @Environment(\.modelContext) private var context
    @Environment(WalkStore.self) private var store

    /// 已結束的散步（進行中的在散步分頁，不列入歷史）
    @Query private var walks: [Walk]
    @Query private var poops: [Poop]
    @Query private var journals: [JournalEntry]

    /// 導覽路徑。自己持有才能在詳情頁刪除時把它退回列表
    @State private var path: [Walk] = []
    /// 等待確認刪除的散步
    @State private var walkToDelete: Walk?
    @State private var showingRecap = false
    @State private var addingJournal = false
    @State private var openJournal: JournalEntry?

    /// 12 月看今年、1 月看去年；那一年有散步才顯示入口
    private var recapYear: Int? {
        guard let year = YearRecapStats.currentRecapYear() else { return nil }
        let hasWalks = walks.contains { Calendar.current.component(.year, from: $0.startedAt) == year }
        return hasWalks ? year : nil
    }

    init(userID: UUID) {
        self.userID = userID
        _walks = Query(
            filter: #Predicate<Walk> { $0.userID == userID && $0.endedAt != nil },
            sort: \.startedAt, order: .reverse
        )
        _poops = Query(
            filter: #Predicate<Poop> { $0.userID == userID },
            sort: \.loggedAt, order: .reverse
        )
        _journals = Query(
            filter: #Predicate<JournalEntry> { $0.userID == userID },
            sort: \.loggedAt, order: .reverse
        )
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Color.cream.ignoresSafeArea()
                if days.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { addingJournal = true } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .tint(Color.walk)
                    .accessibilityLabel("Add daily note")
                }
            }
            .sheet(isPresented: $addingJournal) {
                JournalSheet { note, photos, loggedAt in
                    store.addJournal(userID: userID, note: note, photos: photos, loggedAt: loggedAt, in: context)
                }
            }
            .sheet(item: $openJournal) { entry in
                JournalDetailView(entry: entry)
            }
            .navigationDestination(for: Walk.self) { walk in
                WalkDetailView(walk: walk) { delete(walk) }
            }
            .confirmationDialog(
                "Delete this walk and its poop logs?",
                isPresented: Binding(get: { walkToDelete != nil }, set: { if !$0 { walkToDelete = nil } }),
                titleVisibility: .visible,
                presenting: walkToDelete
            ) { walk in
                Button("Delete", role: .destructive) { delete(walk) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This can't be undone. The cloud copy will be deleted too.")
            }
        }
        .task { await store.pull.pullAll(userID: userID, in: context) }
        .fullScreenCover(isPresented: $showingRecap) {
            if let year = recapYear {
                YearRecapView(stats: YearRecapStats(
                    year: year,
                    dogName: store.dog.name ?? WalkStore.fallbackDogName,
                    walks: walks,
                    poops: poops
                ))
            }
        }
    }

    // MARK: - 分組

    private struct DayGroup: Identifiable {
        let day: Date
        var walks: [Walk] = []
        /// 不屬於任何已結束散步的便便（單獨記錄的）
        var strayPoops: [Poop] = []
        var journals: [JournalEntry] = []
        var id: Date { day }

        var allPoops: [Poop] { walks.flatMap(\.poops) + strayPoops }
        var abnormalCount: Int { allPoops.filter(\.isAbnormal).count }
    }

    /// 依「當地日期」分組，新→舊。對應 useHistory.ts 的 fetchHistory。
    private var days: [DayGroup] {
        let calendar = Calendar.current
        var groups: [Date: DayGroup] = [:]
        for walk in walks {
            let day = calendar.startOfDay(for: walk.startedAt)
            groups[day, default: DayGroup(day: day)].walks.append(walk)
        }
        // 進行中散步的便便顯示在散步分頁，這裡略過
        for poop in poops where poop.walk == nil {
            let day = calendar.startOfDay(for: poop.loggedAt)
            groups[day, default: DayGroup(day: day)].strayPoops.append(poop)
        }
        for entry in journals {
            let day = calendar.startOfDay(for: entry.loggedAt)
            groups[day, default: DayGroup(day: day)].journals.append(entry)
        }
        return groups.values.sorted { $0.day > $1.day }
    }

    // MARK: - 畫面

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if let error = store.pull.lastErrorMessage {
                    Label("Couldn't load cloud history. Showing walks saved on this phone.", systemImage: "icloud.slash")
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                        .help(error)
                }
                if let year = recapYear {
                    YearRecapBanner(year: year) { showingRecap = true }
                }
                WeekStatsCard(walks: walks, poops: poops)
                ForEach(days) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        dayHeader(group)
                        ForEach(group.journals) { entry in
                            Button { openJournal = entry } label: { JournalCard(entry: entry) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) { store.deleteJournal(entry, in: context) } label: {
                                        Label("Delete note", systemImage: "trash")
                                    }
                                }
                        }
                        ForEach(group.walks) { walk in
                            NavigationLink(value: walk) { WalkCard(walk: walk) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) { walkToDelete = walk } label: {
                                        Label("Delete walk", systemImage: "trash")
                                    }
                                }
                        }
                        ForEach(group.strayPoops) { poop in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    PoopPill(poop: poop)
                                    Spacer()
                                    Text(poop.loggedAt, format: .dateTime.hour().minute())
                                        .font(.caption).foregroundStyle(Color.muted)
                                }
                                if !poop.photos.isEmpty {
                                    SavedPhotoRow(
                                        photos: poop.photos,
                                        editable: true,
                                        onAdd: { store.addPhotos($0, to: .poop(poop), userID: poop.userID, in: context) },
                                        onDelete: { store.deletePhoto($0, in: context) }
                                    )
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }
            }
            .padding(20)
        }
        .refreshable { await store.pull.pullAll(userID: userID, in: context) }
    }

    private func delete(_ walk: Walk) {
        walkToDelete = nil
        if path.contains(walk) {
            // 從詳情頁刪：先退回列表，等退場動畫結束再刪，
            // 避免詳情頁還在畫面上時讀到已刪除的資料
            path.removeAll()
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                store.deleteWalk(walk, in: context)
            }
        } else {
            store.deleteWalk(walk, in: context)
        }
    }

    private func dayHeader(_ group: DayGroup) -> some View {
        HStack {
            Text(dayLabel(group.day))
                .font(.system(size: 18, weight: .semibold, design: .serif))
                .foregroundStyle(Color.ink)
            Spacer()
            HStack(spacing: 10) {
                Label("\(group.walks.count)", systemImage: "figure.walk")
                Label("\(group.allPoops.count)", systemImage: "pawprint.fill")
                if group.abnormalCount > 0 {
                    Label("\(group.abnormalCount)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.alertRed)
                }
            }
            .font(.caption)
            .foregroundStyle(Color.muted)
        }
    }

    private func dayLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return String(localized: "Today") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.month(.wide).day().weekday(.abbreviated))
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.pull.isPulling {
            ProgressView("Loading cloud history…").tint(Color.walk)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "calendar")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.muted.opacity(0.6))
                Text("No walks yet\nYour walks will show up here after your first one.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.muted)
                if store.pull.lastErrorMessage != nil {
                    Text("(Couldn't load cloud history. Pull to refresh or try again later.)")
                        .font(.caption).foregroundStyle(Color.muted)
                }
            }
        }
    }
}

// MARK: - 散步卡片

private struct WalkCard: View {
    let walk: Walk

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            let route = decodeRoute(walk.routeData)
            if route.count >= 2 {
                RouteThumb(route: route).frame(width: 84, height: 64)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "figure.walk")
                    Text(timeRange)
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.walk)

                WalkMetaRow(walk: walk)

                if !walk.poops.isEmpty {
                    FlowPills(poops: walk.poops.sorted { $0.loggedAt < $1.loggedAt })
                }
                if let note = walk.note {
                    Label(note, systemImage: "note.text")
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.muted.opacity(0.5))
                .padding(.top, 4)
        }
        .padding(14)
        .background(Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }

    private var timeRange: String {
        let start = walk.startedAt.formatted(.dateTime.hour().minute())
        guard let end = walk.endedAt else { return start }
        return "\(start) – \(end.formatted(.dateTime.hour().minute()))"
    }
}

/// 時長、距離、便便數、天氣、活力一列。卡片與詳情頁共用。
struct WalkMetaRow: View {
    let walk: Walk

    private var photoCount: Int {
        walk.photos.count + walk.poops.reduce(0) { $0 + $1.photos.count }
    }

    var body: some View {
        // ViewThatFits：一行放不下時改成兩行，不會被截斷
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .font(.caption)
        .foregroundStyle(Color.muted)
    }

    @ViewBuilder
    private var items: some View {
        Label(formatDuration(walk.durationSec ?? 0), systemImage: "timer")
        if let distance = walk.distanceM, distance > 0 {
            Label(formatDistance(Double(distance)), systemImage: "location.fill")
        }
        if !walk.poops.isEmpty {
            Label("\(walk.poops.count) poops", systemImage: "pawprint.fill")
        }
        if let weather = walk.weather {
            Label(weather.tempC.map { formatTemperature($0, narrow: true) } ?? weather.status.label,
                  systemImage: weather.status.symbol)
        }
        if let energy = walk.energy {
            Label(energy.label, systemImage: energy.symbol)
                .foregroundStyle(energy.isAbnormal ? Color.alertRed : Color.muted)
        }
        if photoCount > 0 {
            Label("\(photoCount)", systemImage: "photo")
        }
    }
}

// MARK: - 便便標籤

/// 對應 web/app/components/PoopPill.vue：色點 + 形狀 · 顏色，異常用警示色。
struct PoopPill: View {
    let poop: Poop

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(Color(hex: poop.color.swatchHex))
                .overlay(Circle().stroke(.black.opacity(0.1), lineWidth: 1))
                .frame(width: 10, height: 10)
            Text("\(poop.consistency.label) · \(poop.color.label)")
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(poop.isAbnormal ? Color.alertBg : Color.poopBg)
        .foregroundStyle(poop.isAbnormal ? Color.alertRed : Color.poop)
        .clipShape(Capsule())
    }
}

/// 便便標籤橫排，放不下就換行
struct FlowPills: View {
    let poops: [Poop]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(poops) { PoopPill(poop: $0) }
        }
    }
}

/// 簡單的自動換行排版（SwiftUI 沒有內建 flex-wrap）。
/// Layout 協定是 iOS 16 起的自訂排版方式：先量每個子元件的大小，再決定擺放位置。
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, maxWidth: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, maxWidth: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + needed > maxWidth, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += isFirst ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
