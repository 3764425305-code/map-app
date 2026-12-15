import SwiftUI
import CoreLocation

// MARK: - 天气（Open-Meteo 免费接口，无需 key）

struct WeatherSnapshot: Equatable {
    var temperature: Double
    var apparentTemperature: Double?
    var humidity: Int?
    var windSpeed: Double?
    var weatherCode: Int
    var isDay: Bool
    var todayMax: Double?
    var todayMin: Double?
    var hourly: [HourlyWeather]
    var daily: [DailyWeather]
    var fetchedAt: Date
}

struct HourlyWeather: Identifiable, Equatable {
    var id: String { time }
    var time: String          // 2026-12-16T14:00
    var temperature: Double
    var weatherCode: Int
    var precipitationProbability: Int?
    var hourLabel: String {
        let parts = time.split(separator: "T")
        guard parts.count == 2 else { return time }
        return String(parts[1].prefix(5))
    }
}

struct DailyWeather: Identifiable, Equatable {
    var id: String { date }
    var date: String          // 2026-12-16
    var weatherCode: Int
    var maxTemp: Double
    var minTemp: Double
    var dayLabel: String {
        guard let d = Self.parseFormatter.date(from: date) else { return date }
        if Calendar.current.isDateInToday(d) { return "今天" }
        if Calendar.current.isDateInTomorrow(d) { return "明天" }
        return Self.labelFormatter.string(from: d)
    }

    // 静态复用：DateFormatter 创建很贵，列表里每行都建会卡
    private static let parseFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter
    }()
    private static let labelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "E M/d"
        return formatter
    }()
}

/// WMO 天气代码 -> 中文 + SF Symbol
func weatherDescription(code: Int, isDay: Bool = true) -> (text: String, icon: String) {
    switch code {
    case 0: return ("晴", isDay ? "sun.max.fill" : "moon.stars.fill")
    case 1: return ("晴间多云", isDay ? "cloud.sun.fill" : "cloud.moon.fill")
    case 2: return ("多云", "cloud.fill")
    case 3: return ("阴", "cloud.fill")
    case 45, 48: return ("雾", "cloud.fog.fill")
    case 51, 53, 55: return ("毛毛雨", "cloud.drizzle.fill")
    case 56, 57: return ("冻毛毛雨", "cloud.sleet.fill")
    case 61, 63, 65: return ("雨", "cloud.rain.fill")
    case 66, 67: return ("冻雨", "cloud.sleet.fill")
    case 71, 73, 75, 77: return ("雪", "cloud.snow.fill")
    case 80, 81, 82: return ("阵雨", "cloud.heavyrain.fill")
    case 85, 86: return ("阵雪", "cloud.snow.fill")
    case 95: return ("雷阵雨", "cloud.bolt.rain.fill")
    case 96, 99: return ("雷阵雨伴冰雹", "cloud.bolt.rain.fill")
    default: return ("未知", "cloud.fill")
    }
}

final class WeatherService: ObservableObject {
    @Published var snapshot: WeatherSnapshot?
    @Published var loading = false
    @Published var errorText: String?
    private var lastCoordinate: CLLocationCoordinate2D?
    private var lastFetchAt: Date?
    private var task: URLSessionDataTask?

    /// 定位变化不大（3 公里内）且 30 分钟内取过就不重复请求，防卡顿/省流量
    func refresh(coordinate: CLLocationCoordinate2D, force: Bool = false) {
        if !force, let last = lastCoordinate, let at = lastFetchAt, snapshot != nil {
            let moved = CLLocation(latitude: last.latitude, longitude: last.longitude)
                .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
            if moved < 3000, Date().timeIntervalSince(at) < 1800 { return }
        }
        guard !loading || force else { return }
        task?.cancel()
        loading = true
        errorText = nil

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "7"),
        ]
        guard let url = components.url else { loading = false; return }

        task = URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                if let error {
                    if (error as NSError).code != NSURLErrorCancelled {
                        self.errorText = "天气获取失败"
                    }
                    return
                }
                guard let data,
                      let decoded = try? JSONDecoder().decode(OpenMeteoResponse.self, from: data) else {
                    self.errorText = "天气数据解析失败"
                    return
                }
                self.snapshot = decoded.toSnapshot()
                self.lastCoordinate = coordinate
                self.lastFetchAt = Date()
            }
        }
        task?.resume()
    }
}

private struct OpenMeteoResponse: Decodable {
    struct Current: Decodable {
        var temperature_2m: Double
        var relative_humidity_2m: Int?
        var apparent_temperature: Double?
        var is_day: Int?
        var weather_code: Int
        var wind_speed_10m: Double?
    }
    struct Hourly: Decodable {
        var time: [String]
        var temperature_2m: [Double]
        var weather_code: [Int]
        var precipitation_probability: [Int?]?
    }
    struct Daily: Decodable {
        var time: [String]
        var weather_code: [Int]
        var temperature_2m_max: [Double]
        var temperature_2m_min: [Double]
    }
    var current: Current
    var hourly: Hourly?
    var daily: Daily?

    func toSnapshot() -> WeatherSnapshot {
        var hourlyList: [HourlyWeather] = []
        if let hourly {
            let count = min(hourly.time.count, hourly.temperature_2m.count, hourly.weather_code.count)
            // 从当前小时开始取 24 条
            let nowFormatter = DateFormatter()
            nowFormatter.dateFormat = "yyyy-MM-dd'T'HH:00"
            let nowKey = nowFormatter.string(from: Date())
            var start = hourly.time.firstIndex { $0 >= nowKey } ?? 0
            if start >= count { start = max(0, count - 24) }
            for i in start..<min(count, start + 24) {
                hourlyList.append(HourlyWeather(
                    time: hourly.time[i],
                    temperature: hourly.temperature_2m[i],
                    weatherCode: hourly.weather_code[i],
                    precipitationProbability: (hourly.precipitation_probability?.indices.contains(i) == true)
                        ? hourly.precipitation_probability?[i] : nil))
            }
        }
        var dailyList: [DailyWeather] = []
        if let daily {
            let count = min(daily.time.count, daily.weather_code.count,
                            daily.temperature_2m_max.count, daily.temperature_2m_min.count)
            for i in 0..<count {
                dailyList.append(DailyWeather(date: daily.time[i],
                                              weatherCode: daily.weather_code[i],
                                              maxTemp: daily.temperature_2m_max[i],
                                              minTemp: daily.temperature_2m_min[i]))
            }
        }
        return WeatherSnapshot(
            temperature: current.temperature_2m,
            apparentTemperature: current.apparent_temperature,
            humidity: current.relative_humidity_2m,
            windSpeed: current.wind_speed_10m,
            weatherCode: current.weather_code,
            isDay: (current.is_day ?? 1) == 1,
            todayMax: dailyList.first?.maxTemp,
            todayMin: dailyList.first?.minTemp,
            hourly: hourlyList,
            daily: dailyList,
            fetchedAt: Date())
    }
}

// MARK: - 天气小卡（地图页）

struct WeatherBadge: View {
    @ObservedObject var weather: WeatherService
    var city: String?
    var onTap: () -> Void

    var body: some View {
        Button {
            haptic()
            onTap()
        } label: {
            Group {
                if let snap = weather.snapshot {
                    let info = weatherDescription(code: snap.weatherCode, isDay: snap.isDay)
                    VStack(spacing: 1) {
                        HStack(spacing: 4) {
                            Image(systemName: info.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.orange)
                            Text("\(Int(snap.temperature.rounded()))°")
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .foregroundColor(KikoTheme.ink)
                        }
                        Text("\(info.text)\(city.map { " · \($0)" } ?? "")")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        if let hi = snap.todayMax, let lo = snap.todayMin {
                            Text("\(Int(lo.rounded()))° ~ \(Int(hi.rounded()))°")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                } else {
                    VStack(spacing: 3) {
                        if weather.loading {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Image(systemName: "cloud.sun.fill")
                                .font(.system(size: 17))
                                .foregroundColor(.orange)
                        }
                        Text(weather.loading ? "天气…" : "天气")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                }
            }
            .frame(minWidth: 76)
            .glassCard(radius: 20)
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - 天气详情

struct WeatherSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var weather: WeatherService
    var city: String?
    var coordinate: CLLocationCoordinate2D?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if let snap = weather.snapshot {
                        let info = weatherDescription(code: snap.weatherCode, isDay: snap.isDay)
                        VStack(spacing: 8) {
                            Text(city ?? "当前位置")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(.secondary)
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: info.icon)
                                    .font(.system(size: 52))
                                    .foregroundColor(.orange)
                                Text("\(Int(snap.temperature.rounded()))°")
                                    .font(.system(size: 64, weight: .bold, design: .rounded))
                                    .foregroundColor(KikoTheme.ink)
                            }
                            Text(info.text)
                                .font(.system(size: 17, weight: .semibold))
                            HStack(spacing: 16) {
                                if let hi = snap.todayMax, let lo = snap.todayMin {
                                    Label("\(Int(lo.rounded()))° ~ \(Int(hi.rounded()))°", systemImage: "thermometer.medium")
                                }
                                if let feels = snap.apparentTemperature {
                                    Label("体感 \(Int(feels.rounded()))°", systemImage: "person.fill")
                                }
                                if let humidity = snap.humidity {
                                    Label("湿度 \(humidity)%", systemImage: "humidity.fill")
                                }
                                if let wind = snap.windSpeed {
                                    Label("风 \(Int(wind.rounded())) km/h", systemImage: "wind")
                                }
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 22)
                        .glassCard(radius: 28)

                        if !snap.hourly.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("逐小时").font(.system(size: 17, weight: .bold))
                                    .foregroundColor(KikoTheme.ink)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 10) {
                                        ForEach(snap.hourly) { hour in
                                            let hInfo = weatherDescription(code: hour.weatherCode)
                                            VStack(spacing: 6) {
                                                Text(hour.hourLabel)
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .foregroundColor(.secondary)
                                                Image(systemName: hInfo.icon)
                                                    .font(.system(size: 19))
                                                    .foregroundColor(.orange)
                                                Text("\(Int(hour.temperature.rounded()))°")
                                                    .font(.system(size: 16, weight: .bold))
                                                if let pop = hour.precipitationProbability, pop > 0 {
                                                    Text("雨 \(pop)%")
                                                        .font(.system(size: 11))
                                                        .foregroundColor(KikoTheme.blue)
                                                }
                                            }
                                            .frame(width: 58)
                                            .padding(.vertical, 10)
                                            .background(Color.primary.opacity(0.05),
                                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        }
                                    }
                                }
                            }
                            .padding(18)
                            .glassCard(radius: 26)
                        }

                        if !snap.daily.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("未来 7 天").font(.system(size: 17, weight: .bold))
                                    .foregroundColor(KikoTheme.ink)
                                    .padding(.bottom, 4)
                                ForEach(snap.daily) { day in
                                    let dInfo = weatherDescription(code: day.weatherCode)
                                    HStack(spacing: 12) {
                                        Text(day.dayLabel)
                                            .font(.system(size: 15, weight: .semibold))
                                            .frame(width: 86, alignment: .leading)
                                        Image(systemName: dInfo.icon)
                                            .font(.system(size: 18))
                                            .foregroundColor(.orange)
                                            .frame(width: 30)
                                        Text(dInfo.text)
                                            .font(.system(size: 14))
                                            .foregroundColor(.secondary)
                                        Spacer()
                                        Text("\(Int(day.minTemp.rounded()))° ~ \(Int(day.maxTemp.rounded()))°")
                                            .font(.system(size: 15, weight: .semibold))
                                    }
                                    .padding(.vertical, 7)
                                    if day.id != snap.daily.last?.id {
                                        Divider()
                                    }
                                }
                            }
                            .padding(18)
                            .glassCard(radius: 26)
                        }

                        Text("数据来源 Open-Meteo · \(relativeTimeText(snap.fetchedAt))更新")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    } else if weather.loading {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在获取天气…").foregroundColor(.secondary)
                        }
                        .padding(.vertical, 50)
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "cloud.slash")
                                .font(.system(size: 34)).foregroundColor(.secondary.opacity(0.6))
                            Text(weather.errorText ?? "还没有天气数据，先定位一下")
                                .foregroundColor(.secondary)
                            if let coordinate {
                                PrimaryButton(title: "重新获取", icon: "arrow.clockwise") {
                                    weather.refresh(coordinate: coordinate, force: true)
                                }
                            }
                        }
                        .padding(.vertical, 40)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .background(LinearGradient(
                colors: [Color(red: 0.93, green: 0.98, blue: 0.96), Color(red: 0.95, green: 0.97, blue: 0.99)],
                startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle("天气")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        haptic()
                        if let coordinate { weather.refresh(coordinate: coordinate, force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(coordinate == nil || weather.loading)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
