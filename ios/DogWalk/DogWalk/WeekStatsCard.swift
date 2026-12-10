import Charts
import SwiftUI

// 近 7 天統計卡。移植自 web/app/composables/useStats.ts + WeekTrendChart.vue + DistChart.vue。
// 網頁版是即時查 Supabase、用 CSS 手刻長條；這裡直接用本機資料算，圖表用 Apple 的 Swift Charts。
struct WeekStatsCard: View {
    let walks: [Walk]
    let poops: [Poop]

    private struct DayBar: Identifiable {
        let day: Date
        var walkCount = 0
        var durationSec = 0
        var id: Date { day }
        var minutes: Int { Int((Double(durationSec) / 60).rounded()) }
    }

    /// 近 7 天（含今天）的每日長條；沒資料的日子也要有空桶，圖表才連續
    private var bars: [DayBar] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var result = (0..<7).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { DayBar(day: $0) }
        }
        for walk in walks {
            let day = calendar.startOfDay(for: walk.startedAt)
            guard let i = result.firstIndex(where: { $0.day == day }) else { continue }
            result[i].walkCount += 1
            result[i].durationSec += walk.durationSec ?? 0
        }
        return result
    }

    private var since: Date {
        Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }
    private var weekPoops: [Poop] { poops.filter { $0.loggedAt >= since } }

    var body: some View {
        let bars = bars
        let weekPoops = weekPoops
        let totalWalks = bars.map(\.walkCount).reduce(0, +)
        let totalDuration = bars.map(\.durationSec).reduce(0, +)
        let abnormal = weekPoops.filter(\.isAbnormal).count

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Daily walk minutes, last 7 days")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.muted)
                Spacer()
                Text("Total \(formatDuration(totalDuration))")
                    .font(.caption).foregroundStyle(Color.muted)
            }

            trendChart(bars)

            HStack(spacing: 8) {
                statTile("\(totalWalks)", "Walks", fg: .walk, bg: .walkBg)
                statTile("\(weekPoops.count)", "Poops", fg: .poop, bg: .poopBg)
                statTile("\(abnormal)", "Unusual poops",
                         fg: abnormal > 0 ? .alertRed : .muted,
                         bg: abnormal > 0 ? .alertBg : Color.ink.opacity(0.05))
            }

            if !weekPoops.isEmpty {
                Divider()
                distribution("Consistency breakdown", items: Consistency.allCases.map { c in
                    (c.label, c.isAbnormal, nil, weekPoops.filter { $0.consistency == c }.count)
                })
                distribution("Color breakdown", items: PoopColor.allCases.map { c in
                    (c.label, c.isAbnormal, Color(hex: c.swatchHex), weekPoops.filter { $0.color == c }.count)
                })
            }
        }
        .padding(18)
        .background(Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - 趨勢長條圖

    private func trendChart(_ bars: [DayBar]) -> some View {
        Chart(bars) { bar in
            BarMark(
                x: .value("Date", bar.day, unit: .day),
                y: .value("Minutes", bar.minutes),
                width: .ratio(0.5)
            )
            .foregroundStyle(Color.walk)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
            .annotation(position: .top, spacing: 4) {
                if bar.durationSec > 0 {
                    Text("\(bar.minutes)")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.ink)
                }
            }
            .accessibilityLabel(bar.day.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "zh-TW"))))
            .accessibilityValue(String(localized: "\(bar.walkCount) walks, \(bar.minutes) min"))
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(Calendar.current.isDateInToday(date)
                             ? String(localized: "Today")
                             : date.formatted(.dateTime.weekday(.narrow).locale(Locale(identifier: "zh-TW"))))
                            .font(.caption2)
                            .foregroundStyle(Color.muted)
                    }
                }
            }
        }
        // 數值已直接標在長條上，y 軸只留淡淡的格線
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Color.ink.opacity(0.06))
            }
        }
        // 最少給 60 分鐘的刻度，避免只走 5 分鐘的那週長條頂滿整張圖（對照 web 的 maxSec 下限）
        .chartYScale(domain: 0...max(60, (bars.map(\.minutes).max() ?? 0) * 6 / 5))
        .frame(height: 120)
    }

    // MARK: - 分布

    private func distribution(
        _ title: LocalizedStringKey,
        items: [(label: String, abnormal: Bool, swatch: Color?, count: Int)]
    ) -> some View {
        let total = max(items.map(\.count).reduce(0, +), 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
            ForEach(items, id: \.label) { item in
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        if let swatch = item.swatch {
                            Circle().fill(swatch)
                                .overlay(Circle().stroke(.black.opacity(0.1), lineWidth: 1))
                                .frame(width: 9, height: 9)
                        }
                        Text(item.label)
                    }
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .frame(width: 58, alignment: .leading)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.ink.opacity(0.06))
                            if item.count > 0 {
                                Capsule()
                                    .fill(item.abnormal ? Color.alertRed : Color.walk)
                                    .frame(width: max(8, geo.size.width * CGFloat(item.count) / CGFloat(total)))
                            }
                        }
                    }
                    .frame(height: 10)

                    Text("\(item.count)")
                        .font(.caption).monospacedDigit()
                        .foregroundStyle(Color.ink)
                        .frame(width: 28, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func statTile(_ value: String, _ label: LocalizedStringKey, fg: Color, bg: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(fg)
            Text(label).font(.caption2).foregroundStyle(fg.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
