import Foundation
import Supabase
import SwiftData
import SwiftUI

// AI 健康月報。移植自 web/app/pages/analysis.vue + composables/useAiReport.ts。
//
// 分析在 Supabase Edge Function `ai-report`（Claude API key 只在伺服器）。
// 每位使用者每月一份，由伺服器把關；資料不足時不分析、不扣次數。
// 這裡顯示的「這個月已用過」只是讓按鈕狀態正確，真正的限制在伺服器。
//
// 報告不存本機：月報一個月才一份，每次打開分頁向雲端讀最新一筆就好。

/// Claude 回傳的報告內容（ai_reports.detail_json）
nonisolated struct HealthReport: Codable, Equatable {
    /// 一句話標題（例如「穩定健康的一個月」）。早期報告沒有
    var headline: String?
    var summary: String
    var poopAssessment: String
    var activityAssessment: String
    /// 早期報告沒有這個欄位
    var weatherAssessment: String?
    var suggestions: [String]
    var anomaly: Bool
    var vetRecommended: Bool
    /// "monthly" = 佔每月額度的月報；改版前的週報沒有
    var kind: String?

    enum CodingKeys: String, CodingKey {
        case headline, summary, suggestions, anomaly, kind
        case poopAssessment = "poop_assessment"
        case activityAssessment = "activity_assessment"
        case weatherAssessment = "weather_assessment"
        case vetRecommended = "vet_recommended"
    }
}

/// ai_reports 的一筆
nonisolated struct AIReportRow: Decodable, Equatable {
    var generatedAt: Date
    /// 當地日期 YYYY-MM-DD
    var periodStart: String
    var periodEnd: String
    var detail: HealthReport

    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case periodStart = "period_start"
        case periodEnd = "period_end"
        case detail = "detail_json"
    }

    /// 這個月（當地時間）產生的月報 → 這個月的額度已用掉
    var isThisMonthsReport: Bool {
        detail.kind == "monthly" && Calendar.current.isDate(generatedAt, equalTo: Date(), toGranularity: .month)
    }
}

@Observable
final class AIReportStore {
    enum Phase: Equatable {
        case idle, loading, generating
    }

    private(set) var latest: AIReportRow?
    private(set) var phase = Phase.idle
    /// 上次載入成功過（區分「還沒載入」與「真的沒有報告」）
    private(set) var loaded = false
    /// 資料不足：目前有幾天、需要幾天
    private(set) var insufficient: (have: Int, need: Int)?
    private(set) var errorMessage: String?

    /// 下個月 1 號：下次可以分析的日期
    static var nextMonthStart: Date {
        let cal = Calendar.current
        let start = cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
        return cal.date(byAdding: .month, value: 1, to: start)!
    }

    func load() async {
        if phase == .idle { phase = .loading }
        defer { if phase == .loading { phase = .idle } }
        do {
            let rows: [AIReportRow] = try await supabase
                .from("ai_reports")
                .select("generated_at,period_start,period_end,detail_json")
                .order("generated_at", ascending: false)
                .limit(1)
                .execute()
                .value
            latest = rows.first
            loaded = true
        } catch {
            // 離線：保留畫面上原本的內容
            if !loaded { errorMessage = String(localized: "Couldn’t load your report. Check your connection.") }
        }
    }

    func generate() async {
        errorMessage = nil
        insufficient = nil
        phase = .generating
        defer { phase = .idle }

        nonisolated struct Body: Encodable { let lang, units, tz: String }
        nonisolated struct Response: Decodable {
            let status: String
            let daysWithData: Int?
            let needDays: Int?
        }
        let body = Body(
            // 報告語言跟 App 介面語言一致
            lang: Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? "zh-Hant" : "en",
            units: usesMiles ? "imperial" : "metric",
            // 伺服器用使用者所在時區算「哪一天」與「這個月」
            tz: TimeZone.current.identifier
        )
        do {
            // Claude 分析一個月的資料要一點時間，逾時放寬
            let res: Response = try await supabase.functions.invoke(
                "ai-report",
                options: FunctionInvokeOptions(body: body, timeoutInterval: 120)
            )
            if res.status == "insufficient" {
                insufficient = (res.daysWithData ?? 0, res.needDays ?? 7)
            } else {
                await load()
            }
        } catch let FunctionsError.httpError(code, data) {
            // 伺服器的錯誤訊息已依語言翻好（例如「這個月已經用過了」）
            nonisolated struct ErrorBody: Decodable { let error: String }
            errorMessage = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
                ?? String(localized: "Couldn’t generate the report. Please try again later.")
            // 429 = 這個月已用過（可能是在網頁版產生的）：重新讀一次，顯示那份報告
            if code == 429 { await load() }
        } catch {
            errorMessage = String(localized: "Couldn’t generate the report. Please try again later.")
        }
    }
}

// MARK: - 畫面

struct InsightsView: View {
    @State private var store = AIReportStore()
    /// 報告區間的數字直接從本機紀錄算：準確，也讓 AI 的文字不必再列一堆數字
    @Query private var walks: [Walk]
    @Query private var poops: [Poop]

    init(userID: UUID) {
        _walks = Query(filter: #Predicate<Walk> { $0.userID == userID && $0.endedAt != nil })
        _poops = Query(filter: #Predicate<Poop> { $0.userID == userID })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    content
                    if let message = store.errorMessage {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(Color.alertRed)
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .background(Color.alertBg)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Color.cream)
            .navigationTitle("AI Health Insights")
            .refreshable { await store.load() }
        }
        .task { await store.load() }
    }

    // MARK: 標頭：區間、下次可分析日期、本月分析按鈕

    @ViewBuilder
    private var header: some View {
        if let latest = store.latest {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "\(dayText(latest.periodStart)) – \(dayText(latest.periodEnd))")
                    .font(.subheadline)
                    .foregroundStyle(Color.muted)
                if latest.isThisMonthsReport {
                    Label {
                        Text("Next analysis on \(AIReportStore.nextMonthStart.formatted(.dateTime.month(.wide).day()))")
                    } icon: {
                        Image(systemName: "calendar")
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.ai)
                } else {
                    generateButton(String(localized: "Analyze this month"))
                        .padding(.top, 4)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.phase == .generating {
            card {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Claude is analyzing the past 30 days…")
                        .font(.subheadline)
                        .foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            }
        } else if let insufficient = store.insufficient {
            card {
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 34))
                        .foregroundStyle(Color.muted)
                    Text("Monthly analysis needs at least \(insufficient.need) days of records in the last 30 days — you have \(insufficient.have) so far. Keep logging and come back!")
                        .font(.subheadline)
                        .foregroundStyle(Color.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
            if let latest = store.latest { reportBody(latest.detail) }
        } else if let latest = store.latest {
            reportBody(latest.detail)
        } else if store.loaded {
            empty
        } else if store.phase == .loading {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        }
    }

    private var empty: some View {
        card {
            VStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 34))
                    .foregroundStyle(Color.ai)
                Text("Get this month’s health insights")
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                    .foregroundStyle(Color.ink)
                Text("Let Claude review the past 30 days of walks and poop trends, and give you a plain-language health summary with tips. You get one analysis per month.")
                    .font(.subheadline)
                    .foregroundStyle(Color.muted)
                    .multilineTextAlignment(.center)
                generateButton(String(localized: "Generate this month’s report"))
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 8)
    }

    private func generateButton(_ title: String) -> some View {
        Button {
            Task { await store.generate() }
        } label: {
            Label(title, systemImage: "sparkles")
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color.ai)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .disabled(store.phase == .generating)
    }

    // MARK: 報告內容

    @ViewBuilder
    private func reportBody(_ r: HealthReport) -> some View {
        hero(r)
        if let latest = store.latest { statsRow(latest) }
        section(String(localized: "Poop trends"), r.poopAssessment, icon: "leaf.fill", tint: .poop, bg: .poopBg)
        section(String(localized: "Walk activity"), r.activityAssessment, icon: "figure.walk", tint: .walk, bg: .walkBg)
        if let weather = r.weatherAssessment, !weather.isEmpty {
            section(String(localized: "Weather & health"), weather, icon: "cloud.sun.fill", tint: .clay, bg: .poopBg)
        }
        if !r.suggestions.isEmpty {
            card {
                VStack(alignment: .leading, spacing: 12) {
                    sectionTitle(String(localized: "Care tips"), icon: "heart.fill", tint: .ai, bg: .aiBg)
                    ForEach(Array(r.suggestions.enumerated()), id: \.offset) { index, tip in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(verbatim: "\(index + 1)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.ai)
                                .frame(width: 20, height: 20)
                                .background(Color.aiBg, in: Circle())
                            Text(tip)
                                .font(.subheadline)
                                .foregroundStyle(Color.ink)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        VStack(spacing: 4) {
            Text("These are AI observations, not a veterinary diagnosis. If you’re concerned, please consult a vet.")
            Text("One analysis per month. Days without enough data don’t count.")
        }
        .font(.caption)
        .foregroundStyle(Color.muted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    /// 重點卡：狀態標籤 + 一句話標題 + 簡短摘要
    private func hero(_ r: HealthReport) -> some View {
        let status: (text: String, icon: String, fg: Color, bg: Color) =
            r.vetRecommended ? (String(localized: "See a vet"), "cross.case.fill", .alertRed, .alertBg)
            : r.anomaly ? (String(localized: "Worth watching"), "eye.fill", .poop, .poopBg)
            : (String(localized: "Looking good"), "checkmark.seal.fill", .walk, .walkBg)
        return card {
            VStack(alignment: .leading, spacing: 10) {
                Label(status.text, systemImage: status.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(status.fg)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(status.bg, in: Capsule())
                if let headline = r.headline, !headline.isEmpty {
                    Text(headline)
                        .font(.system(size: 22, weight: .semibold, design: .serif))
                        .foregroundStyle(Color.ink)
                }
                Text(r.summary)
                    .font(.callout)
                    .foregroundStyle(Color.ink.opacity(0.85))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if r.vetRecommended {
                    Text("We spotted some warning signs. Consider taking your dog to the vet soon.")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.alertRed)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 報告區間內的數字：散步、距離、便便、正常比例
    @ViewBuilder
    private func statsRow(_ report: AIReportRow) -> some View {
        if let range = dateRange(report) {
            let periodWalks = walks.filter { range.contains($0.startedAt) }
            let periodPoops = poops.filter { range.contains($0.loggedAt) }
            if !periodWalks.isEmpty || !periodPoops.isEmpty {
                let meters = periodWalks.compactMap(\.distanceM).reduce(0, +)
                let normal = periodPoops.filter { !$0.isAbnormal }.count
                HStack(spacing: 8) {
                    statTile("\(periodWalks.count)", String(localized: "Walks"), fg: .walk, bg: .walkBg)
                    statTile(distanceShort(meters), String(localized: "Distance"), fg: .walk, bg: .walkBg)
                    statTile("\(periodPoops.count)", String(localized: "Poops"), fg: .poop, bg: .poopBg)
                    statTile(periodPoops.isEmpty ? "—" : "\(Int((Double(normal) / Double(periodPoops.count) * 100).rounded()))%",
                             String(localized: "Normal"), fg: .poop, bg: .poopBg)
                }
            }
        }
    }

    /// 格子很窄：距離只留一位小數
    private func distanceShort(_ meters: Int) -> String {
        let parts = formatDistanceSplit(Double(meters), fractionDigits: 1)
        return "\(parts.value) \(parts.unit)"
    }

    private func statTile(_ value: String, _ label: String, fg: Color, bg: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(fg)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Color.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func section(_ title: String, _ text: String, icon: String, tint: Color, bg: Color) -> some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle(title, icon: icon, tint: tint, bg: bg)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Color.ink.opacity(0.85))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sectionTitle(_ title: String, icon: String, tint: Color, bg: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(bg, in: Circle())
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(16)
            .background(Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    /// 報告區間（當地日期，含最後一天）
    private func dateRange(_ report: AIReportRow) -> Range<Date>? {
        guard let start = localDay(report.periodStart), let end = localDay(report.periodEnd),
              let endNext = Calendar.current.date(byAdding: .day, value: 1, to: end) else { return nil }
        return start..<endNext
    }

    private func localDay(_ ymd: String) -> Date? {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// "2026-12-11" → 「12月11日」/ "Dec 11"
    private func dayText(_ ymd: String) -> String {
        guard let date = localDay(ymd) else { return ymd }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
