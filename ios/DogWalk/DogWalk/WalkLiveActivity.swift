import ActivityKit
import Foundation

// 管理鎖定畫面 / 動態島的散步卡片：開始、更新、結束。
//
// 更新頻率有節流：距離每 10 秒最多送一次（GPS 每幾公尺就進一個點，每點都送太耗電，
// 系統也會限制過於頻繁的更新）；便便次數一變就立刻送。
// 計時器不需要更新，系統根據 startedAt 自己跑。
@MainActor
final class WalkLiveActivity {
    private typealias State = WalkActivityAttributes.ContentState

    private var activity: Activity<WalkActivityAttributes>?
    private var lastSent: State?
    private var lastSentAt = Date.distantPast
    /// 被節流擋下的最新狀態，時間到了再補送，避免停下來後卡片一直停在舊距離
    private var pending: State?
    private var flushTask: Task<Void, Never>?

    private static let minInterval: TimeInterval = 10

    /// 開始散步時建立卡片；App 被滑掉後重開時則接回系統上還留著的那張。
    /// 不屬於這趟散步的殘留卡片一律收掉。
    func start(startedAt: Date, dogName: String, distanceM: Double, poopCount: Int) {
        let state = State(distanceM: Int(distanceM), poopCount: poopCount)

        for existing in Activity<WalkActivityAttributes>.activities {
            let sameWalk = abs(existing.attributes.startedAt.timeIntervalSince(startedAt)) < 1
            if sameWalk && existing.activityState == .active && activity == nil {
                activity = existing
            } else if existing.id != activity?.id {
                Task { await existing.end(nil, dismissalPolicy: .immediate) }
            }
        }

        if activity != nil {
            // 接回來的卡片內容可能停在 App 被滑掉那一刻，馬上補一次最新狀態
            send(state)
            return
        }

        // 使用者可以在 設定 → DogWalk 關掉「即時動態」，關了就不顯示，散步照常記錄
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            activity = try Activity.request(
                attributes: WalkActivityAttributes(startedAt: startedAt, dogName: dogName),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            lastSent = state
            lastSentAt = Date()
        } catch {
            // 建立失敗（例如同時顯示的即時動態太多）不影響散步本身
            print("Live Activity 建立失敗：\(error)")
        }
    }

    /// 散步中狀態變了就呼叫，節流由這裡處理
    func update(distanceM: Double, poopCount: Int) {
        guard activity != nil else { return }
        let state = State(distanceM: Int(distanceM), poopCount: poopCount)
        guard state != lastSent else { return }

        let poopChanged = state.poopCount != lastSent?.poopCount
        let wait = Self.minInterval - Date().timeIntervalSince(lastSentAt)
        if poopChanged || wait <= 0 {
            send(state)
        } else {
            pending = state
            guard flushTask == nil else { return }
            flushTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard let self, !Task.isCancelled else { return }
                self.flushTask = nil
                if let pending = self.pending { self.send(pending) }
            }
        }
    }

    /// 散步結束：卡片直接收掉（使用者正看著 App 的結束畫面，不需要再留一張摘要）
    func end() {
        flushTask?.cancel()
        flushTask = nil
        pending = nil
        lastSent = nil
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// 沒有進行中的散步時，把系統上殘留的卡片全部收掉（例如在別台裝置結束、或資料被清除）
    func endAll() {
        end()
        for existing in Activity<WalkActivityAttributes>.activities {
            Task { await existing.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func send(_ state: State) {
        guard let activity else { return }
        flushTask?.cancel()
        flushTask = nil
        pending = nil
        lastSent = state
        lastSentAt = Date()
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }
}
