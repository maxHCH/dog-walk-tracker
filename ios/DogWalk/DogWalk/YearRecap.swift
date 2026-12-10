import Charts
import SwiftUI

// 年度散步回顧：像 Spotify Wrapped 一頁一頁滑，最後一頁可分享摘要圖卡。
// 全部用本機資料算（雲端舊資料由 PullService 補進本機），不需要後端。

// MARK: - 統計

struct YearRecapStats {
    struct Longest {
        var date: Date
        var durationSec: Int
        var distanceM: Int?
        var route: [[Double]]
    }

    /// 一天分成五個時段，對應「最愛的散步時間」
    enum DayPart: Int, CaseIterable {
        case dawn, morning, afternoon, evening, night

        var label: String {
            switch self {
            case .dawn: String(localized: "Early morning")
            case .morning: String(localized: "Morning")
            case .afternoon: String(localized: "Afternoon")
            case .evening: String(localized: "Evening")
            case .night: String(localized: "Night")
            }
        }
        var hours: String {
            switch self {
            case .dawn: String(localized: "5–9 AM")
            case .morning: String(localized: "9 AM–12 PM")
            case .afternoon: String(localized: "12–5 PM")
            case .evening: String(localized: "5–8 PM")
            case .night: String(localized: "8 PM–5 AM")
            }
        }
        init(hour: Int) {
            switch hour {
            case 5..<9: self = .dawn
            case 9..<12: self = .morning
            case 12..<17: self = .afternoon
            case 17..<20: self = .evening
            default: self = .night
            }
        }
    }

    let year: Int
    let dogName: String
    let walkCount: Int
    let totalSec: Int
    let totalM: Int
    let activeDays: Int
    let longestStreak: Int
    let longest: Longest?
    /// 1–12 月各幾次
    let monthly: [Int]
    let dayParts: [DayPart: Int]
    /// Calendar 的 weekday：1 = 週日
    let favoriteWeekday: Int?
    let poopCount: Int
    let normalPoopCount: Int
    let weatherCounts: [WeatherStatus: Int]
    let rainyWalks: Int

    init(year: Int, dogName: String, walks allWalks: [Walk], poops allPoops: [Poop]) {
        let calendar = Calendar.current
        let walks = allWalks.filter { $0.endedAt != nil && calendar.component(.year, from: $0.startedAt) == year }
        let poops = allPoops.filter { calendar.component(.year, from: $0.loggedAt) == year }

        self.year = year
        self.dogName = dogName
        walkCount = walks.count
        totalSec = walks.compactMap(\.durationSec).reduce(0, +)
        totalM = walks.compactMap(\.distanceM).reduce(0, +)

        let days = Set(walks.map { calendar.startOfDay(for: $0.startedAt) }).sorted()
        activeDays = days.count
        var best = days.isEmpty ? 0 : 1, run = 1
        for (prev, day) in zip(days, days.dropFirst()) {
            run = calendar.date(byAdding: .day, value: 1, to: prev) == day ? run + 1 : 1
            best = max(best, run)
        }
        longestStreak = best

        longest = walks.max { ($0.durationSec ?? 0) < ($1.durationSec ?? 0) }.map {
            Longest(date: $0.startedAt, durationSec: $0.durationSec ?? 0,
                    distanceM: $0.distanceM, route: decodeRoute($0.routeData))
        }

        var monthly = Array(repeating: 0, count: 12)
        var dayParts: [DayPart: Int] = [:]
        var weekdays: [Int: Int] = [:]
        var weather: [WeatherStatus: Int] = [:]
        for walk in walks {
            monthly[calendar.component(.month, from: walk.startedAt) - 1] += 1
            dayParts[DayPart(hour: calendar.component(.hour, from: walk.startedAt)), default: 0] += 1
            weekdays[calendar.component(.weekday, from: walk.startedAt), default: 0] += 1
            if let status = walk.weather?.status { weather[status, default: 0] += 1 }
        }
        self.monthly = monthly
        self.dayParts = dayParts
        favoriteWeekday = weekdays.max { $0.value < $1.value }?.key
        weatherCounts = weather
        rainyWalks = [.drizzle, .rain, .thunder].map { weather[$0] ?? 0 }.reduce(0, +)

        poopCount = poops.count
        normalPoopCount = poops.filter { !$0.isAbnormal }.count
    }

    var topMonth: (month: Int, count: Int)? {
        guard let max = monthly.max(), max > 0, let i = monthly.firstIndex(of: max) else { return nil }
        return (i + 1, max)
    }
    var favoriteDayPart: DayPart? {
        dayParts.max { $0.value < $1.value }?.key
    }
    var topWeather: WeatherStatus? {
        weatherCounts.max { $0.value < $1.value }?.key
    }
    var normalPoopPercent: Int {
        poopCount == 0 ? 0 : Int((Double(normalPoopCount) / Double(poopCount) * 100).rounded())
    }
    var totalKm: Double { Double(totalM) / 1000 }

    /// 「X 小時 Y 分」
    var totalTimeText: String {
        let h = totalSec / 3600, m = (totalSec % 3600) / 60
        return h > 0 ? String(localized: "\(h) hr \(m) min") : String(localized: "\(m) min")
    }

    /// 把距離換算成有感的比喻
    var distanceFunFact: String? {
        guard totalM > 0 else { return nil }
        let km = totalKm
        if km >= 42.195 {
            let marathons = (km / 42.195).formatted(.number.precision(.fractionLength(1)))
            return String(localized: "Like running \(marathons) full marathons")
        }
        // 中文介面比台北 101（高 508 公尺），其他語言比艾菲爾鐵塔（高 330 公尺）
        if Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true {
            let times = Int(max(1, km / 0.508).rounded())
            return String(localized: "Like climbing Taipei 101 \(times) times")
        }
        let times = Int(max(1, km / 0.330).rounded())
        return String(localized: "Like climbing the Eiffel Tower \(times) times")
    }

    static func weekdayLabel(_ weekday: Int) -> String {
        // 依目前語系取星期名稱（weekdaySymbols[0] = 週日）
        Calendar.current.weekdaySymbols[(weekday - 1) % 7]
    }

    /// 現在該顯示哪一年的回顧：12 月看今年，1 月看去年，其他月份不顯示入口
    static func currentRecapYear(now: Date = Date()) -> Int? {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: now)
        switch calendar.component(.month, from: now) {
        case 12: return year
        case 1: return year - 1
        default: return nil
        }
    }
}

// MARK: - 歷史分頁頂端的入口

struct YearRecapBanner: View {
    let year: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "sparkles")
                    .font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(String(year)) Walk Recap")
                        .font(.system(size: 18, weight: .semibold, design: .serif))
                    Text("Look back on the paths you walked together this year")
                        .font(.caption)
                        .opacity(0.85)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(18)
            .background(Color.walk)
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 回顧畫面

struct YearRecapView: View {
    let stats: YearRecapStats

    @Environment(\.dismiss) private var dismiss
    @State private var shareImage: UIImage?

    var body: some View {
        TabView {
            cover
            countPage
            if stats.totalM > 0 { distancePage }
            if let longest = stats.longest, longest.durationSec > 0 { longestPage(longest) }
            if stats.walkCount >= 2 { monthPage }
            if stats.favoriteDayPart != nil { timePage }
            if stats.poopCount > 0 { poopPage }
            if let weather = stats.topWeather { weatherPage(weather) }
            summaryPage
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(Color.ink)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.8), in: Circle())
            }
            .padding(.trailing, 20)
            .padding(.top, 8)
            .accessibilityLabel("Close")
        }
        .task {
            let renderer = ImageRenderer(content: YearRecapShareCard(stats: stats))
            renderer.scale = 3
            shareImage = renderer.uiImage
        }
    }

    // MARK: 各頁

    private var cover: some View {
        RecapPage(background: .walk) {
            Text(String(stats.year))
                .font(.system(size: 96, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text("\(stats.dogName)'s Year in Walks")
                .font(.system(size: 28, weight: .semibold, design: .serif))
                .foregroundStyle(.white)
                .padding(.top, 4)
            Image(systemName: "dog")
                .font(.system(size: 72))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.top, 48)
            Label("Swipe left to start", systemImage: "hand.draw")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 48)
        }
    }

    private var countPage: some View {
        RecapPage(background: .cream) {
            caption("Out together this year", dark: false)
            bigNumber("\(stats.walkCount)",
                      unit: stats.walkCount == 1 ? String(localized: "walk") : String(localized: "walks"),
                      color: .walk)
            detail(String(localized: "Walked on \(stats.activeDays) days, \(stats.totalTimeText) in total"), dark: false)
            if stats.longestStreak >= 2 {
                Label("Longest streak: \(stats.longestStreak) days in a row", systemImage: "flame.fill")
                    .font(.headline)
                    .foregroundStyle(Color.poop)
                    .padding(.top, 28)
            }
        }
    }

    private var distancePage: some View {
        RecapPage(background: .walk) {
            caption("Distance walked together", dark: true)
            let distance = formatDistanceSplit(Double(stats.totalM), fractionDigits: stats.totalKm >= 100 ? 0 : 1)
            bigNumber(distance.value, unit: distance.unit, color: .white)
            if let fact = stats.distanceFunFact {
                detail(fact, dark: true)
            }
        }
    }

    private func longestPage(_ longest: YearRecapStats.Longest) -> some View {
        RecapPage(background: .cream) {
            caption("Longest walk", dark: false)
            Text(longest.date.formatted(.dateTime.month().day().weekday()))
                .font(.system(size: 28, weight: .semibold, design: .serif))
                .foregroundStyle(Color.ink)
                .padding(.top, 8)
            if longest.route.count >= 2 {
                RouteThumb(route: longest.route)
                    .frame(width: 220, height: 220)
                    .padding(.top, 24)
            }
            HStack(spacing: 32) {
                miniStat("Time", formatDuration(longest.durationSec))
                if let m = longest.distanceM { miniStat("Distance", formatDistance(Double(m))) }
            }
            .padding(.top, 24)
        }
    }

    private var monthPage: some View {
        RecapPage(background: .cream) {
            caption("Walks per month", dark: false)
            Chart(Array(stats.monthly.enumerated()), id: \.offset) { item in
                BarMark(
                    x: .value("Month", "\(item.offset + 1)"),
                    y: .value("Count", item.element),
                    width: .ratio(0.6)
                )
                .foregroundStyle(Color.walk)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                .annotation(position: .top) {
                    // 只標最多的那個月，其他靠長條高度比較就好
                    if item.offset + 1 == stats.topMonth?.month {
                        Text("\(item.element)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.ink)
                    }
                }
            }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel().foregroundStyle(Color.muted)
                }
            }
            .frame(height: 220)
            .padding(.top, 24)
            if let top = stats.topMonth {
                detail(String(localized: "Busiest month: \(Calendar.current.monthSymbols[top.month - 1]), with \(top.count) walks"), dark: false)
            }
        }
    }

    private var timePage: some View {
        let maxCount = stats.dayParts.values.max() ?? 1
        return RecapPage(background: .walk) {
            caption("\(stats.dogName)'s favorite time to walk", dark: true)
            if let part = stats.favoriteDayPart {
                Text(part.label)
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(.white)
                    .padding(.top, 8)
            }
            VStack(spacing: 10) {
                ForEach(YearRecapStats.DayPart.allCases, id: \.self) { part in
                    let count = stats.dayParts[part] ?? 0
                    HStack(spacing: 10) {
                        Text(part.label)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: 84, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.18))
                                Capsule().fill(.white)
                                    .frame(width: geo.size.width * CGFloat(count) / CGFloat(max(maxCount, 1)))
                            }
                        }
                        .frame(height: 8)
                        Text("\(count)")
                            .monospacedDigit()
                            .frame(width: 32, alignment: .trailing)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.white)
                }
            }
            .padding(.top, 32)
            if let weekday = stats.favoriteWeekday {
                detail(String(localized: "Favorite day to walk: \(YearRecapStats.weekdayLabel(weekday))"), dark: true)
            }
        }
    }

    private var poopPage: some View {
        RecapPage(background: .poopBg) {
            caption("Poops this year", dark: false)
            bigNumber("\(stats.poopCount)",
                      unit: stats.poopCount == 1 ? String(localized: "poop") : String(localized: "poops"),
                      color: .poop)
            Text("Healthy poops: \(stats.normalPoopPercent)%")
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.walk)
                .padding(.top, 20)
            detail(
                stats.normalPoopPercent >= 90
                    ? String(localized: "Happy tummy, keep it up!")
                    : String(localized: "A few off days. Keep an eye on their diet."),
                dark: false
            )
        }
    }

    private func weatherPage(_ weather: WeatherStatus) -> some View {
        RecapPage(background: .cream) {
            caption("Most common weather", dark: false)
            Image(systemName: weather.symbol)
                .font(.system(size: 88))
                .foregroundStyle(Color.walk)
                .padding(.top, 20)
            Text(weather.label)
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(Color.ink)
                .padding(.top, 12)
            if stats.rainyWalks > 0 {
                detail(String(localized: "Braved the rain together \(stats.rainyWalks) times"), dark: false)
            }
        }
    }

    private var summaryPage: some View {
        RecapPage(background: .walk) {
            if let shareImage {
                let image = Image(uiImage: shareImage)
                image
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
                    .padding(.horizontal, 12)
                ShareLink(item: image, preview: SharePreview(String(localized: "\(String(stats.year)) Walk Recap"), image: image)) {
                    Label("Share Recap", systemImage: "square.and.arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(width: 220)
                        .padding(.vertical, 14)
                        .background(.white)
                        .foregroundStyle(Color.walk)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .padding(.top, 24)
            } else {
                ProgressView().tint(.white)
            }
        }
    }

    // MARK: 共用元件

    private func caption(_ text: LocalizedStringKey, dark: Bool) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .foregroundStyle(dark ? .white.opacity(0.85) : Color.muted)
    }

    private func bigNumber(_ value: String, unit: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value)
                .font(.system(size: 96, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text(unit)
                .font(.title.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.top, 8)
    }

    private func detail(_ text: String, dark: Bool) -> some View {
        Text(text)
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(dark ? .white : Color.ink)
            .padding(.top, 20)
    }

    private func miniStat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Color.muted)
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.walk)
        }
    }
}

/// 單頁外框：滿版底色、內容置中
private struct RecapPage<Content: View>: View {
    let background: Color
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            VStack(spacing: 0) {
                content
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 40)
        }
    }
}

// MARK: - 分享用摘要圖卡（1080 × 1350）

private struct YearRecapShareCard: View {
    let stats: YearRecapStats

    private var totalDistanceText: String {
        let d = formatDistanceSplit(Double(stats.totalM), fractionDigits: 1)
        return "\(d.value) \(d.unit)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(stats.year))
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(Color.walk)
            Text("\(stats.dogName)'s Year in Walks")
                .font(.system(size: 22, weight: .semibold, design: .serif))
                .foregroundStyle(Color.ink)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                tile("Walks", String(localized: "\(stats.walkCount) walks"), fg: .walk, bg: .walkBg)
                tile("Total distance", totalDistanceText, fg: .walk, bg: .walkBg)
                tile("Total time", stats.totalTimeText, fg: .walk, bg: .walkBg)
                tile("Longest streak", String(localized: "\(stats.longestStreak) days"), fg: .poop, bg: .poopBg)
                tile("Favorite time", stats.favoriteDayPart?.label ?? "—", fg: .poop, bg: .poopBg)
                tile("Poops", String(localized: "\(stats.poopCount) poops"), fg: .poop, bg: .poopBg)
            }
            .padding(.top, 24)

            Spacer(minLength: 0)

            HStack {
                if let fact = stats.distanceFunFact {
                    Text(fact)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.muted)
                }
                Spacer()
                // 品牌名不翻譯：用 verbatim 避免被當成要查翻譯的字串（"Sniffari" 這個 key 在登入頁會翻成「嗅 Sniffari」）
                Label { Text(verbatim: "Sniffari") } icon: { Image(systemName: "pawprint.fill") }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.walk.opacity(0.8))
            }
        }
        .padding(24)
        .frame(width: ShareCardRenderer.size.width, height: ShareCardRenderer.size.height, alignment: .topLeading)
        .background(Color.cream)
    }

    private func tile(_ label: LocalizedStringKey, _ value: String, fg: Color, bg: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Color.muted)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(fg)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
