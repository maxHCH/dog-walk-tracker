import CoreLocation
import Foundation

// 散步天氣。移植自 web/app/utils/weather.ts 與 composables/useWeather.ts。
// 資料來源 Open-Meteo（current weather），免 API key。
// 存進 walk_sessions.weather_json，JSON 形狀必須與網頁版一致，AI 週報才讀得懂：
//   { "code": 2, "status": "partly", "tempC": 28.3, "humidity": 65 }

nonisolated enum WeatherStatus: String, Codable, CaseIterable {
    case clear, partly, cloudy, fog, drizzle, rain, snow, thunder

    var label: String {
        switch self {
        case .clear: String(localized: "Clear")
        case .partly: String(localized: "Partly cloudy")
        case .cloudy: String(localized: "Overcast")
        case .fog: String(localized: "Fog")
        case .drizzle: String(localized: "Drizzle")
        case .rain: String(localized: "Rain")
        case .snow: String(localized: "Snow")
        case .thunder: String(localized: "Thunderstorm")
        }
    }

    /// SF Symbols，對應網頁版的 lucide 圖示
    var symbol: String {
        switch self {
        case .clear: "sun.max"
        case .partly: "cloud.sun"
        case .cloudy: "cloud"
        case .fog: "cloud.fog"
        case .drizzle: "cloud.drizzle"
        case .rain: "cloud.rain"
        case .snow: "snowflake"
        case .thunder: "cloud.bolt"
        }
    }

    /// 手動選某狀態時，回填一個代表性 WMO 碼
    var representativeCode: Int {
        switch self {
        case .clear: 0
        case .partly: 2
        case .cloudy: 3
        case .fog: 45
        case .drizzle: 51
        case .rain: 61
        case .snow: 71
        case .thunder: 95
        }
    }

    /// WMO weather code → 我們的狀態分類
    init(wmoCode code: Int) {
        switch code {
        case 0: self = .clear
        case 1, 2: self = .partly
        case 3: self = .cloudy
        case 45, 48: self = .fog
        case 51...57: self = .drizzle
        case 61...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...: self = .thunder
        default: self = .cloudy
        }
    }
}

nonisolated struct Weather: Codable, Equatable {
    var code: Int
    var status: WeatherStatus
    var tempC: Double?
    var humidity: Double?
}

enum WeatherService {
    private struct Response: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double?
            let relative_humidity_2m: Double?
            let weather_code: Int?
        }
        let current: Current?
    }

    /// 依座標抓當下天氣。任何失敗（離線、逾時、格式不符）都回 nil：天氣只是附加資訊，不擋散步。
    static func fetchCurrent(at coordinate: CLLocationCoordinate2D) async -> Weather? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,weather_code"),
        ]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let current = try JSONDecoder().decode(Response.self, from: data).current,
                  let code = current.weather_code else { return nil }
            return Weather(
                code: code,
                status: WeatherStatus(wmoCode: code),
                tempC: current.temperature_2m,
                humidity: current.relative_humidity_2m
            )
        } catch {
            return nil
        }
    }
}
