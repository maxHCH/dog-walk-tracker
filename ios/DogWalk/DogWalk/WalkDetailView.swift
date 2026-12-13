import MapKit
import SwiftData
import SwiftUI

// 單次散步詳情：地圖路線 + 摘要 + 便便 + 備註。網頁版沒有這一頁（只有列表縮圖），
// iOS 用原生 MapKit 補上：iOS 17 起 SwiftUI 的 Map 可以直接放 MapPolyline / Marker，
// 不必再包 UIKit 的 MKMapView。
struct WalkDetailView: View {
    let walk: Walk
    /// 使用者在確認框按下「刪除」後呼叫；實際刪除由列表頁負責（它掌握導覽路徑）
    let onDelete: () -> Void

    // 確認框必須掛在這一頁：iOS 26 起確認框會以泡泡形式指向觸發的按鈕，
    // 掛在列表頁的話，列表被詳情頁蓋住時就不會顯示，要退回去才看得到
    @State private var confirmingDelete = false
    @State private var sharing = false
    @Environment(\.modelContext) private var context
    @Environment(WalkStore.self) private var store

    private var route: [[Double]] { decodeRoute(walk.routeData) }
    private var coordinates: [CLLocationCoordinate2D] {
        route.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) }
    }

    var body: some View {
        // 已刪除的 model 不能再讀屬性。正常流程會先退回列表才刪，這裡是保險
        if walk.isDeleted || walk.modelContext == nil {
            Color.cream.ignoresSafeArea()
        } else {
            content
        }
    }

    private var content: some View {
        ZStack {
            Color.cream.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if coordinates.count >= 2 {
                        map
                    }
                    summary
                    section("Photos", systemImage: "photo.on.rectangle") {
                        SavedPhotoRow(
                            photos: walk.photos,
                            editable: true,
                            onAdd: { store.addPhotos($0, to: .walk(walk), userID: walk.userID, in: context) },
                            onDelete: { store.deletePhoto($0, in: context) }
                        )
                    }
                    if !walk.poops.isEmpty {
                        section("Poops", systemImage: "pawprint.fill") {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(walk.poops.sorted { $0.loggedAt < $1.loggedAt }) { poop in
                                    HStack {
                                        PoopPill(poop: poop)
                                        Spacer()
                                        Text(poop.loggedAt, format: .dateTime.hour().minute())
                                            .font(.caption).foregroundStyle(Color.muted)
                                    }
                                    if let note = poop.note {
                                        Text(note).font(.caption).foregroundStyle(Color.muted)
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
                            }
                        }
                    }
                    if let note = walk.note {
                        section("Notes", systemImage: "note.text") {
                            Text(note).font(.subheadline).foregroundStyle(Color.ink)
                        }
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $sharing) {
            ShareCardSheet(walk: walk)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    sharing = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .tint(Color.walk)
                .accessibilityLabel("Share walk")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                }
                .tint(Color.alertRed)
                .accessibilityLabel("Delete walk")
                .confirmationDialog(
                    "Delete this walk and its poop logs?",
                    isPresented: $confirmingDelete,
                    titleVisibility: .visible
                ) {
                    Button("Delete", role: .destructive, action: onDelete)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This can't be undone. The cloud copy will be deleted too.")
                }
            }
        }
    }

    private var title: String {
        walk.startedAt.formatted(.dateTime.month().day().hour().minute())
    }

    // MARK: - 地圖

    private var map: some View {
        // 不指定鏡頭位置時，Map 會自動縮放到剛好包住所有內容（路線與標記）
        Map(interactionModes: [.pan, .zoom]) {
            MapPolyline(coordinates: coordinates)
                .stroke(Color.walk, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            if let start = coordinates.first {
                Marker("Start", systemImage: "figure.walk", coordinate: start).tint(Color.walk)
            }
            if let end = coordinates.last {
                Marker("Finish", systemImage: "flag.checkered", coordinate: end).tint(Color.clay)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .frame(height: 280)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - 摘要

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                tile("Duration", formatDuration(walk.durationSec ?? 0), fg: .walk, bg: .walkBg)
                tile("Distance", walk.distanceM.map { formatDistance(Double($0)) } ?? "—", fg: .walk, bg: .walkBg)
                tile("Poops", String(localized: "\(walk.poops.count) times"), fg: .poop, bg: .poopBg)
            }
            HStack(spacing: 8) {
                if let weather = walk.weather {
                    badge(weatherText(weather), systemImage: weather.status.symbol, alert: false)
                }
                if let energy = walk.energy {
                    badge(energy.label, systemImage: energy.symbol, alert: energy.isAbnormal)
                }
            }
        }
    }

    private func weatherText(_ weather: Weather) -> String {
        var text = weather.status.label
        if let temp = weather.tempC { text += " " + formatTemperature(temp) }
        if let humidity = weather.humidity { text += " · " + String(localized: "Humidity \(Int(humidity.rounded()))%") }
        return text
    }

    // MARK: - 元件

    private func tile(_ title: LocalizedStringKey, _ value: String, fg: Color, bg: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(fg.opacity(0.7))
            Text(value).font(.body.weight(.bold)).monospacedDigit().foregroundStyle(fg)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func badge(_ text: String, systemImage: String, alert: Bool) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(alert ? Color.alertBg : Color.walkBg)
            .foregroundStyle(alert ? Color.alertRed : Color.walk)
            .clipShape(Capsule())
    }

    private func section<Content: View>(
        _ title: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.muted)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
}
