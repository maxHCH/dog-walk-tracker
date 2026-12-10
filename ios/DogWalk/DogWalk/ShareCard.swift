import MapKit
import SwiftUI

// 散步分享卡：像 Strava 那樣把一次散步做成一張圖，丟到 IG、LINE 或存到相簿。
//
// 做法：先用 MKMapSnapshotter 拍一張地圖底圖、在上面畫路線，
// 再把整張卡片（SwiftUI 畫面）用 ImageRenderer 輸出成圖片。
// SwiftUI 的 Map 沒辦法直接被 ImageRenderer 輸出，所以地圖要另外拍。
// 離線拍不到地圖時，退回只畫路線線條，分享功能照樣能用。

/// 分享卡要顯示的內容。先從 Walk 抄出來，畫圖時就不必再碰資料庫物件
struct ShareCardData {
    var dogName: String
    var dateText: String
    var timeRange: String
    var duration: String
    var distance: String
    var poops: String
    var weather: String?
    var weatherSymbol: String?
    var route: [[Double]]

    init(walk: Walk) {
        let zhTW = Locale(identifier: "zh-TW")
        let hm = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(zhTW)
        dogName = walk.dogName.isEmpty ? WalkStore.fallbackDogName : walk.dogName
        dateText = walk.startedAt.formatted(.dateTime.month().day().weekday().locale(zhTW))
        timeRange = walk.endedAt.map { "\(walk.startedAt.formatted(hm)) – \($0.formatted(hm))" }
            ?? walk.startedAt.formatted(hm)
        duration = walk.durationSec.map(formatDuration) ?? "—"
        distance = walk.distanceM.map { formatDistance(Double($0)) } ?? "—"
        poops = String(localized: "\(walk.poops.count) times")
        if let w = walk.weather {
            weather = w.tempC.map { "\(w.status.label) \(Int($0.rounded()))°C" } ?? w.status.label
            weatherSymbol = w.status.symbol
        }
        route = decodeRoute(walk.routeData)
    }
}

enum ShareCardRenderer {
    /// 卡片以 point 為單位排版，輸出時乘 3 → 1080 × 1350 像素（IG 直式貼文比例 4:5）
    static let size = CGSize(width: 360, height: 450)
    static let mapSize = CGSize(width: 360, height: 270)
    private static let scale: CGFloat = 3

    static func render(_ data: ShareCardData) async -> UIImage? {
        let map = await mapImage(route: data.route)
        let renderer = ImageRenderer(content: ShareCard(data: data, map: map))
        renderer.scale = scale
        return renderer.uiImage
    }

    /// 拍地圖底圖並畫上路線。點太少、離線或拍攝失敗時回傳 nil
    private static func mapImage(route: [[Double]]) async -> UIImage? {
        guard route.count >= 2 else { return nil }
        let coords = route.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) }
        let lats = coords.map(\.latitude), lons = coords.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return nil }

        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            // 四周留白 50%；走很短時至少拍約 200 公尺見方，免得放大到只剩一條馬路
            span: MKCoordinateSpan(
                latitudeDelta: max((maxLat - minLat) * 1.5, 0.002),
                longitudeDelta: max((maxLon - minLon) * 1.5, 0.002)
            )
        )
        options.size = mapSize
        options.scale = scale
        // 淡色地圖，讓路線成為主角
        options.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
        options.pointOfInterestFilter = .excludingAll
        options.traitCollection = UITraitCollection(userInterfaceStyle: .light)

        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: mapSize, format: format).image { _ in
            snapshot.image.draw(at: .zero)

            let points = coords.map { snapshot.point(for: $0) }
            let path = UIBezierPath()
            path.move(to: points[0])
            points.dropFirst().forEach(path.addLine(to:))
            path.lineCapStyle = .round
            path.lineJoinStyle = .round

            // 先畫一層白邊再畫主線，路線在任何底圖上都跳得出來
            UIColor.white.setStroke()
            path.lineWidth = 7
            path.stroke()
            UIColor(Color.walk).setStroke()
            path.lineWidth = 4
            path.stroke()

            dot(at: points[0], color: UIColor(Color.walk))
            dot(at: points[points.count - 1], color: UIColor(Color.alertRed))
        }
    }

    /// 起點 / 終點圓點，帶白色外圈
    private static func dot(at point: CGPoint, color: UIColor) {
        UIColor.white.setFill()
        UIBezierPath(arcCenter: point, radius: 7, startAngle: 0, endAngle: .pi * 2, clockwise: true).fill()
        color.setFill()
        UIBezierPath(arcCenter: point, radius: 4.5, startAngle: 0, endAngle: .pi * 2, clockwise: true).fill()
    }
}

/// 卡片本體。只用在輸出圖片，不會直接出現在 App 畫面上
private struct ShareCard: View {
    let data: ShareCardData
    let map: UIImage?

    var body: some View {
        VStack(spacing: 0) {
            mapArea
                .frame(width: ShareCardRenderer.mapSize.width, height: ShareCardRenderer.mapSize.height)
                .clipped()

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "\(data.dogName)'s walk"))
                            .font(.system(size: 22, weight: .semibold, design: .serif))
                            .foregroundStyle(Color.ink)
                        Text("\(data.dateText) · \(data.timeRange)")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.muted)
                    }
                    Spacer(minLength: 8)
                    if let weather = data.weather {
                        Label(weather, systemImage: data.weatherSymbol ?? "cloud")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.muted)
                            .padding(.top, 6)
                    }
                }

                HStack(spacing: 0) {
                    stat(String(localized: "Time"), data.duration, color: .walk)
                    stat(String(localized: "Distance"), data.distance, color: .walk)
                    stat(String(localized: "Poop"), data.poops, color: .poop)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Label("DogWalk", systemImage: "pawprint.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.walk.opacity(0.8))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .frame(width: ShareCardRenderer.size.width, height: ShareCardRenderer.size.height)
        .background(Color.cream)
        .environment(\.locale, Locale(identifier: "zh-TW"))
    }

    @ViewBuilder
    private var mapArea: some View {
        if let map {
            Image(uiImage: map).resizable()
        } else if data.route.count >= 2 {
            RouteShape(route: data.route)
                .stroke(Color.walk, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .padding(36)
                .background(Color.walkBg)
        } else {
            Image(systemName: "dog")
                .font(.system(size: 72))
                .foregroundStyle(Color.walk)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.walkBg)
        }
    }

    private func stat(_ label: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Color.muted)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 預覽分享卡，按「分享」叫出系統分享選單（IG、LINE、儲存影像…）
struct ShareCardSheet: View {
    let walk: Walk
    /// 從詳情頁開是「分享散步」；剛結束散步時跳出來則是「散步完成！」
    var title = String(localized: "Share Walk")

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.cream.ignoresSafeArea()
                VStack(spacing: 24) {
                    preview
                        .padding(.horizontal, 32)
                    if let image {
                        let shared = Image(uiImage: image)
                        ShareLink(item: shared, preview: SharePreview(String(localized: "Walk"), image: shared)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(.body.weight(.semibold))
                                .frame(width: 220)
                                .padding(.vertical, 14)
                                .background(Color.walk)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                image = await ShareCardRenderer.render(ShareCardData(walk: walk))
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        let ratio = ShareCardRenderer.size.width / ShareCardRenderer.size.height
        if let image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(ratio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        } else {
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.surface)
                .aspectRatio(ratio, contentMode: .fit)
                .overlay(ProgressView("Creating…"))
        }
    }
}
