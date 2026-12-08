import SwiftUI

// 路線縮圖。移植自 web/app/components/RouteThumb.vue 的概念：
// 列表裡每張卡片都放一張真的地圖太重，所以只把座標投影成線條畫出來。
// 要看地圖底圖就點進詳情頁（WalkDetailView 用 MapKit）。

/// 解碼 Walk.routeData。格式 [[經度, 緯度, 秒數]]，與網頁版 route_json 相同。
func decodeRoute(_ data: Data?) -> [[Double]] {
    data.flatMap { try? JSONDecoder().decode([[Double]].self, from: $0) } ?? []
}

struct RouteThumb: View {
    let route: [[Double]]

    var body: some View {
        RouteShape(route: route)
            .stroke(Color.walk, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            .padding(8)
            .background(Color.walkBg)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// 把經緯度等比例縮放進畫框。
/// 經度要乘上 cos(緯度) 修正：越往高緯度，一度經度代表的實際距離越短，
/// 不修正的話路線會被橫向拉寬（台灣緯度約 25°，差異約 10%）。
private struct RouteShape: Shape {
    let route: [[Double]]

    func path(in rect: CGRect) -> Path {
        guard route.count >= 2 else { return Path() }
        let meanLat = route.map { $0[1] }.reduce(0, +) / Double(route.count)
        let kx = cos(meanLat * .pi / 180)
        let xs = route.map { $0[0] * kx }
        let ys = route.map { $0[1] }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            return Path()
        }
        // 至少給一點範圍，避免原地不動時除以零
        let spanX = max(maxX - minX, 1e-6)
        let spanY = max(maxY - minY, 1e-6)
        let scale = min(rect.width / spanX, rect.height / spanY)
        // 置中
        let offsetX = rect.minX + (rect.width - spanX * scale) / 2
        let offsetY = rect.minY + (rect.height - spanY * scale) / 2

        var path = Path()
        for (i, (x, y)) in zip(xs, ys).enumerated() {
            // 螢幕 y 軸向下，緯度向上，所以要翻轉
            let point = CGPoint(x: offsetX + (x - minX) * scale, y: offsetY + (maxY - y) * scale)
            i == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }
}
