import ActivityKit
import SwiftUI
import WidgetKit

// 散步中的鎖定畫面卡片與動態島。
// 計時器用 Text(timerInterval:)，由系統每秒自己更新，不耗 App 的電；
// 距離和便便次數則是 App 送更新過來才會變（見 WalkLiveActivity.swift）。
struct WalkLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WalkActivityAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(Color.cream)
                .activitySystemActionForegroundColor(Color.walk)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.dogName, systemImage: "figure.walk")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.walkOnDark)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Label("\(context.state.poopCount) 次", systemImage: "pawprint.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.poopOnDark)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .firstTextBaseline) {
                        ElapsedTimer(startedAt: context.attributes.startedAt)
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Label(formatDistance(Double(context.state.distanceM)), systemImage: "location.fill")
                            .font(.headline)
                            .monospacedDigit()
                            .foregroundStyle(Color.walkOnDark)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: "figure.walk")
                    .foregroundStyle(Color.walkOnDark)
            } compactTrailing: {
                // 計時器文字預設會撐滿可用寬度，要給固定寬度才不會把動態島拉很長
                ElapsedTimer(startedAt: context.attributes.startedAt)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.walkOnDark)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
            } minimal: {
                Image(systemName: "figure.walk")
                    .foregroundStyle(Color.walkOnDark)
            }
            .keylineTint(Color.walkOnDark)
        }
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<WalkActivityAttributes>

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Label("帶\(context.attributes.dogName)散步中", systemImage: "figure.walk")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.walk)
                    .lineLimit(1)
                ElapsedTimer(startedAt: context.attributes.startedAt)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.ink)
            }
            VStack(alignment: .trailing, spacing: 8) {
                Label(formatDistance(Double(context.state.distanceM)), systemImage: "location.fill")
                    .foregroundStyle(Color.walk)
                Label("\(context.state.poopCount) 次", systemImage: "pawprint.fill")
                    .foregroundStyle(Color.poop)
            }
            .font(.headline)
            .monospacedDigit()
            .fixedSize()
        }
        .padding(16)
    }
}

/// 從開始時間往上數的計時器
private struct ElapsedTimer: View {
    let startedAt: Date

    var body: some View {
        Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
            .monospacedDigit()
    }
}

private extension Color {
    // 動態島底色是黑的，App 的深綠、深棕在上面看不清楚，改用亮一點的同色系
    static let walkOnDark = Color(hex: 0x5DCAA5)
    static let poopOnDark = Color(hex: 0xE8A84C)
}
