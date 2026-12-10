import CoreLocation
import UserNotifications

// 忘記結束散步的對策，三層：
//   1. 到家提醒：走離起點 150 公尺以上、又回到起點 40 公尺內並停留 5 分鐘 → 通知
//   2. 停留提醒：10 分鐘內移動不到 30 公尺 → 通知（不是從家出發、或到家後手機放著忘了按）
//   3. 事後補救：結束時若發現早就回到起點 / 停下來很久，提議把結束時間改回那時（EndTrim）
//
// 1、2 用「預約本機通知」實作，而不是 App 自己計時：
// 人靜止時 iOS 會暫停送定位、App 可能被凍結，自己計時不可靠；
// 預約的通知由系統負責，時間到就會跳。期間有移動就取消或往後延。
@MainActor
final class WalkReminder: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let homeID = "walk.reminder.home"
    nonisolated static let idleID = "walk.reminder.idle"

    /// 離起點多遠才算「出門了」
    nonisolated static let awayM: CLLocationDistance = 150
    /// 離起點多近算「回到家」
    nonisolated static let homeM: CLLocationDistance = 40
    /// 回到家後又離開多遠，才取消到家提醒（比 homeM 大一些，避免 GPS 飄動來回觸發）
    nonisolated static let leaveAgainM: CLLocationDistance = 60
    /// 回到家停留多久才提醒。留 5 分鐘給擦腳、清潔狗狗，避免一進門就催
    private static let homeDelay: TimeInterval = 300
    /// 移動超過這個距離才算「還在走」
    nonisolated static let idleMoveM: CLLocationDistance = 30
    /// 多久沒移動就提醒
    nonisolated static let idleDelay: TimeInterval = 600

    /// 使用者點了提醒通知：要打開結束畫面
    var onOpenEndSheet: (() -> Void)?

    private let center = UNUserNotificationCenter.current()
    private var dogName = ""
    private var start: CLLocation?
    private var wentAway = false
    // 每種提醒每趟只發一次：記下預約的時間，時間過了代表已經跳過，之後就不再預約
    private var homeFireDate: Date?
    private var homeDone = false
    private var idleAnchor: CLLocation?
    private var idleFireDate: Date?
    private var idleDone = false

    override init() {
        super.init()
        // 必須在 App 啟動時就設好，App 沒開著時點通知才收得到
        center.delegate = self
    }

    /// 開始（或 App 重開後接續）一趟散步。route 是已記錄的路線，全新散步為空。
    func begin(dogName: String, route: [[Double]]) {
        reset()
        self.dogName = dogName
        // 第一次會跳權限詢問；之後系統直接回傳結果，不會再問
        Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }

        guard let first = route.first, let last = route.last else { return }
        let start = location(first)
        self.start = start
        wentAway = route.contains { location($0).distance(from: start) >= Self.awayM }
        idleAnchor = location(last)
        scheduleIdle()
        track(last)
    }

    /// 每收到一個新的路線點就呼叫
    func track(_ point: [Double]) {
        let here = location(point)
        guard let start else {
            // 第一個點就是起點，同時開始計算停留
            start = here
            idleAnchor = here
            scheduleIdle()
            return
        }

        let fromStart = here.distance(from: start)
        if fromStart >= Self.awayM { wentAway = true }

        if wentAway && !homeDone {
            if fromStart <= Self.homeM, homeFireDate == nil {
                homeFireDate = schedule(
                    id: Self.homeID,
                    title: String(localized: "Back home?"),
                    body: String(localized: "Remember to end your walk with \(dogName) so it's logged accurately."),
                    after: Self.homeDelay
                )
            } else if fromStart >= Self.leaveAgainM, let fire = homeFireDate {
                if fire <= Date() {
                    homeDone = true
                } else {
                    // 只是經過家門口，還沒要回家
                    center.removePendingNotificationRequests(withIdentifiers: [Self.homeID])
                    homeFireDate = nil
                }
            }
        }

        if !idleDone, let anchor = idleAnchor, here.distance(from: anchor) >= Self.idleMoveM {
            if let fire = idleFireDate, fire <= Date() {
                idleDone = true
            } else {
                // 還在走：以目前位置為新的基準，提醒時間往後延
                idleAnchor = here
                scheduleIdle()
            }
        }
    }

    /// 散步結束：收掉還沒跳的提醒，也清掉通知中心裡已經跳出、但沒點的提醒
    func end() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.homeID, Self.idleID])
        center.removeDeliveredNotifications(withIdentifiers: [Self.homeID, Self.idleID])
        reset()
    }

    // MARK: - 內部

    private func reset() {
        start = nil
        wentAway = false
        homeFireDate = nil
        homeDone = false
        idleAnchor = nil
        idleFireDate = nil
        idleDone = false
    }

    private func scheduleIdle() {
        guard !idleDone else { return }
        idleFireDate = schedule(
            id: Self.idleID,
            title: String(localized: "Been stopped for a while"),
            body: String(localized: "Done walking \(dogName)? Tap here to end the walk."),
            after: Self.idleDelay
        )
    }

    /// 預約通知。同一個 id 再預約一次會取代舊的，所以「往後延」就是重新預約
    private func schedule(id: String, title: String, body: String, after seconds: TimeInterval) -> Date {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        return Date().addingTimeInterval(seconds)
    }

    private func location(_ point: [Double]) -> CLLocation {
        CLLocation(latitude: point[1], longitude: point[0])
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// App 開著時也顯示橫幅（預設前景不顯示）
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        guard id == Self.homeID || id == Self.idleID else { return }
        await MainActor.run { onOpenEndSheet?() }
    }
}

/// 第 3 層：結束時發現其實早就結束了，提議把結束時間改回那時。
nonisolated struct EndTrim: Equatable {
    enum Reason { case home, idle }

    var reason: Reason
    var endedAt: Date
    /// 保留路線的前幾個點
    var pointCount: Int
    var distanceM: Double

    /// 至少晚了這麼久才按結束，才值得提議修正
    static let minGap: TimeInterval = 600

    /// route 格式 [經度, 緯度, 開始後秒數]
    static func suggest(route: [[Double]], startedAt: Date, now: Date = Date()) -> EndTrim? {
        guard route.count >= 2 else { return nil }
        let points = route.map { CLLocation(latitude: $0[1], longitude: $0[0]) }
        let start = points[0]

        var index: Int?
        var reason = Reason.home

        // 到家：從尾巴往回找「一直待在起點附近」的那一段，取這段裡第一次進到 40 公尺內的點。
        // 而且這段之前必須真的出過門（否則只是在家附近晃）。
        var tailStart = points.count
        while tailStart > 0, points[tailStart - 1].distance(from: start) <= WalkReminder.leaveAgainM {
            tailStart -= 1
        }
        if tailStart < points.count,
           points[..<tailStart].contains(where: { $0.distance(from: start) >= WalkReminder.awayM }),
           let back = points[tailStart...].firstIndex(where: { $0.distance(from: start) <= WalkReminder.homeM }) {
            index = back
        }

        // 停留：從尾巴往回找都在最後位置 30 公尺內的那一段，取這段的第一個點
        if index == nil, let last = points.last {
            var still = points.count - 1
            while still > 0, points[still - 1].distance(from: last) <= WalkReminder.idleMoveM {
                still -= 1
            }
            index = still
            reason = .idle
        }

        // 停在第一個點代表整趟幾乎沒移動，改成 0 秒沒有意義
        guard let index, index > 0 else { return nil }
        let endedAt = startedAt.addingTimeInterval(route[index][2])
        guard now.timeIntervalSince(endedAt) >= minGap else { return nil }

        let distance = zip(points[..<index], points[1...index])
            .map { $0.distance(from: $1) }
            .reduce(0, +)
        return EndTrim(reason: reason, endedAt: endedAt, pointCount: index + 1, distanceM: distance)
    }
}
