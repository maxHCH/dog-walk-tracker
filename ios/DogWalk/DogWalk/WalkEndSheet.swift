import SwiftUI

// 結束散步前的確認畫面。移植自 web/app/components/WalkEndSheet.vue：
// 本次摘要 + 天氣（自動偵測，可手動改）+ 活力（手動選，可不選）+ 備註（可選）。
struct WalkEndSheet: View {
    let walk: Walk
    let distanceM: Double
    /// 開始散步時自動偵測到的天氣；偵測較慢時，畫面開著也會更新進來
    let detectedWeather: Weather?
    let weatherLoading: Bool
    /// 偵測到「其實早就回到家 / 停下來了」時的建議結束點，沒有就是 nil
    let trim: EndTrim?
    let onConfirm: (_ note: String?, _ energy: EnergyLevel?, _ weather: Weather?, _ trim: EndTrim?, _ photos: [PreparedPhoto]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var status: WeatherStatus?
    @State private var tempText = ""
    @State private var energy: EnergyLevel?
    @State private var note = ""
    @State private var photos: [PreparedPhoto] = []
    /// 讓 onAppear 只帶入一次偵測值，之後以使用者的選擇為準
    @State private var didPrefill = false
    /// 是否採用建議的結束時間。預設採用：晚了 10 分鐘以上才按結束，多半就是忘了
    @State private var useTrim = true

    var body: some View {
        NavigationStack {
            ZStack {
                Color.cream.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if let trim { trimNotice(trim) }
                        summary
                        weatherSection
                        energySection
                        noteSection
                        DraftPhotoRow(photos: $photos)
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .safeAreaInset(edge: .bottom) { buttons }
            .navigationTitle("End This Walk")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear(perform: prefill)
        // 偵測結果在畫面開著時才回來：使用者還沒手動選的話就帶入
        .onChange(of: detectedWeather) { _, weather in
            guard status == nil, let weather else { return }
            apply(weather)
        }
    }

    // MARK: - 區塊

    private var appliedTrim: EndTrim? { useTrim ? trim : nil }

    private func trimNotice(_ trim: EndTrim) -> some View {
        let hm = trim.endedAt.formatted(.dateTime.hour().minute())
        let extra = formatDuration(Int(Date().timeIntervalSince(trim.endedAt)))
        let message: Text = trim.reason == .home
            ? Text("Looks like you got back to your starting point around \(hm), and the walk kept recording for another \(extra).")
            : Text("Looks like you stopped moving around \(hm), and the walk kept recording for another \(extra).")
        return VStack(alignment: .leading, spacing: 10) {
            Label("Forgot to end your walk?", systemImage: "clock.badge.exclamationmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.clay)
            message
                .font(.subheadline)
                .foregroundStyle(Color.ink)
            Toggle("Use \(hm) as the end time", isOn: $useTrim)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.ink)
                .tint(Color.walk)
        }
        .padding(14)
        .background(Color.poopBg)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var summary: some View {
        HStack(spacing: 8) {
            if let trim = appliedTrim {
                tile("Duration", formatDuration(Int(trim.endedAt.timeIntervalSince(walk.startedAt))),
                     fg: .walk, bg: .walkBg)
            } else {
                TimelineView(.periodic(from: walk.startedAt, by: 1)) { timeline in
                    tile("Duration", formatDuration(Int(timeline.date.timeIntervalSince(walk.startedAt))),
                         fg: .walk, bg: .walkBg)
                }
            }
            tile("Distance", formatDistance(appliedTrim?.distanceM ?? distanceM), fg: .walk, bg: .walkBg)
            tile("Poops", String(localized: "\(walk.poops.count) times"), fg: .poop, bg: .poopBg)
        }
    }

    private var weatherSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                sectionTitle("Weather", systemImage: "cloud.sun")
                if weatherLoading && status == nil {
                    Text("Detecting…").font(.caption).foregroundStyle(Color.muted)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(WeatherStatus.allCases, id: \.self) { s in
                    chip(s.label, systemImage: s.symbol, selected: status == s) { status = s }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "thermometer.medium").foregroundStyle(Color.walk.opacity(0.7))
                TextField("Temperature", text: $tempText)
                    .keyboardType(.numbersAndPunctuation)
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(width: 100)
                    .background(Color.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(temperatureUnitSymbol).font(.subheadline).foregroundStyle(Color.muted)
            }
        }
    }

    private var energySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Energy Level", systemImage: "waveform.path.ecg")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(EnergyLevel.allCases, id: \.self) { level in
                    // 再點一次可取消（活力是選填）
                    chip(level.label, systemImage: level.symbol, selected: energy == level,
                         alert: level.isAbnormal) {
                        energy = energy == level ? nil : level
                    }
                }
            }
        }
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Notes (optional)", systemImage: "square.and.pencil")
            TextField("Notes about this walk", text: $note, axis: .vertical)
                .lineLimit(2...4)
                .foregroundStyle(Color.ink)
                .padding(14)
                .background(Color.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Text("Keep Walking")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.ink.opacity(0.06))
                    .foregroundStyle(Color.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            Button {
                onConfirm(note.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, energy, buildWeather(), appliedTrim, photos)
                dismiss()
            } label: {
                Text("End Walk")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.alertRed)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Color.cream)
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

    private func sectionTitle(_ text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.muted)
    }

    /// 選項按鈕。alert = 需注意的選項（例如「不太動」），用警示色。
    private func chip(
        _ label: String,
        systemImage: String,
        selected: Bool,
        alert: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let accent: Color = alert ? .alertRed : .walk
        let soft: Color = alert ? .alertBg : .walkBg
        return Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.body)
                Text(label).font(.caption.weight(.medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(selected ? accent : soft)
            .foregroundStyle(selected ? .white : accent)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - 邏輯

    private func prefill() {
        guard !didPrefill else { return }
        didPrefill = true
        if let detectedWeather { apply(detectedWeather) }
    }

    private func apply(_ weather: Weather) {
        status = weather.status
        tempText = weather.tempC.map(Self.tempInput) ?? ""
    }

    /// 對應 WalkEndSheet.vue 的 buildWeather：
    /// 狀態沒改 = 沿用偵測到的 WMO 碼與濕度；改了 = 用該狀態的代表碼、濕度清空。
    /// 溫度：沒改就保留偵測到的小數，改了以使用者輸入為準。
    private func buildWeather() -> Weather? {
        guard let status else { return nil }
        // 輸入框用地區單位（美國是 °F），存檔一律換回攝氏
        let typed = Double(tempText.trimmingCharacters(in: .whitespaces)).map(preferredToCelsius)
        guard let detected = detectedWeather, detected.status == status else {
            return Weather(code: status.representativeCode, status: status, tempC: typed, humidity: nil)
        }
        let untouched = tempText == detected.tempC.map(Self.tempInput) ?? ""
        return Weather(
            code: detected.code,
            status: status,
            tempC: untouched ? detected.tempC : typed,
            humidity: detected.humidity
        )
    }

    /// 攝氏 → 輸入框顯示的整數（地區單位）
    private static func tempInput(_ celsius: Double) -> String {
        String(Int(celsiusToPreferred(celsius).rounded()))
    }
}
