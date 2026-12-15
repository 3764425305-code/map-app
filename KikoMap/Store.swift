import Foundation
import CoreLocation
import UIKit

struct PlaceItem: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var createdAt: Date
    var phone: String?
    var category: String?
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    init(id: String = UUID().uuidString, name: String, address: String, coordinate: CLLocationCoordinate2D,
         createdAt: Date = Date(), phone: String? = nil, category: String? = nil) {
        self.id = id; self.name = name; self.address = address
        self.latitude = coordinate.latitude; self.longitude = coordinate.longitude; self.createdAt = createdAt
        self.phone = phone; self.category = category
    }
}

/// 一条轨迹记录
struct TrackRecord: Codable, Identifiable, Equatable {
    struct Point: Codable, Equatable {
        var latitude: Double
        var longitude: Double
        var time: Date
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    }
    var id: String
    var name: String
    var date: Date
    var distance: Double   // 米
    var duration: Double   // 秒
    var points: [Point]
    var avgSpeedKmh: Double { duration > 0 ? distance / duration * 3.6 : 0 }
}

enum MapStyle: String, CaseIterable, Codable {
    case standard = "标准"
    case satellite = "卫星"
    case hybrid = "混合"

    /// 兼容旧版本存的风格名（清爽/极简/夜间）
    init(legacyRawValue raw: String) {
        switch raw {
        case "卫星": self = .satellite
        case "混合": self = .hybrid
        default: self = .standard
        }
    }
}

func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    UIImpactFeedbackGenerator(style: style).impactOccurred()
}

final class AppStore: ObservableObject {
    @Published var nickname: String { didSet { defaults.set(nickname, forKey: "nickname") } }
    @Published var avatarData: Data? { didSet { defaults.set(avatarData, forKey: "avatarData") } }
    @Published var favorites: [PlaceItem] { didSet { save(favorites, key: "favorites") } }
    @Published var searchHistory: [String] { didSet { defaults.set(searchHistory, forKey: "searchHistory") } }
    @Published var searchCount: Int { didSet { defaults.set(searchCount, forKey: "searchCount") } }
    @Published var style: MapStyle { didSet { defaults.set(style.rawValue, forKey: "mapStyle") } }
    @Published var showAnnotations: Bool { didSet { defaults.set(showAnnotations, forKey: "showAnnotations") } }
    @Published var saveHistory: Bool { didSet { defaults.set(saveHistory, forKey: "saveHistory") } }
    @Published var showTraffic: Bool { didSet { defaults.set(showTraffic, forKey: "showTraffic") } }
    @Published var devices: [CameraDevice] { didSet { save(devices, key: "devices") } }
    @Published var recents: [PlaceItem] { didSet { save(recents, key: "recents") } }
    @Published var tracks: [TrackRecord] { didSet { save(tracks, key: "tracks") } }
    @Published var offlineMode: Bool { didSet { defaults.set(offlineMode, forKey: "offlineMode") } }

    // 地图跳转（不持久化）
    @Published var focusPlace: PlaceItem?
    @Published var focusToken: Int = 0
    @Published var selectedPlace: PlaceItem?

    private let defaults = UserDefaults.standard
    let firstUseDate: Date

    init() {
        nickname = defaults.string(forKey: "nickname") ?? "聒噪"
        avatarData = defaults.data(forKey: "avatarData")
        if let data = defaults.data(forKey: "favorites"),
           let decoded = try? JSONDecoder().decode([PlaceItem].self, from: data) {
            favorites = decoded
        } else { favorites = [] }
        searchHistory = defaults.stringArray(forKey: "searchHistory") ?? []
        searchCount = defaults.integer(forKey: "searchCount")
        style = MapStyle(legacyRawValue: defaults.string(forKey: "mapStyle") ?? "")
        showAnnotations = defaults.object(forKey: "showAnnotations") as? Bool ?? true
        saveHistory = defaults.object(forKey: "saveHistory") as? Bool ?? true
        showTraffic = defaults.object(forKey: "showTraffic") as? Bool ?? false
        if let data = defaults.data(forKey: "devices"),
           let decoded = try? JSONDecoder().decode([CameraDevice].self, from: data) {
            devices = decoded
        } else { devices = [] }
        if let data = defaults.data(forKey: "recents"),
           let decoded = try? JSONDecoder().decode([PlaceItem].self, from: data) {
            recents = decoded
        } else { recents = [] }
        if let data = defaults.data(forKey: "tracks"),
           let decoded = try? JSONDecoder().decode([TrackRecord].self, from: data) {
            tracks = decoded
        } else { tracks = [] }
        offlineMode = defaults.object(forKey: "offlineMode") as? Bool ?? false
        if let saved = defaults.object(forKey: "firstUseDate") as? Date {
            firstUseDate = saved
        } else {
            firstUseDate = Date()
            defaults.set(firstUseDate, forKey: "firstUseDate")
        }
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    var useDays: Int {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: firstUseDate), to: cal.startOfDay(for: Date())).day ?? 0
        return max(1, days + 1)
    }

    func isFavorite(_ place: PlaceItem) -> Bool {
        favorites.contains { $0.id == place.id || (abs($0.latitude - place.latitude) < 0.00001 && abs($0.longitude - place.longitude) < 0.00001) }
    }

    @discardableResult
    func toggleFavorite(_ place: PlaceItem) -> Bool {
        if let idx = favorites.firstIndex(where: { $0.id == place.id || (abs($0.latitude - place.latitude) < 0.00001 && abs($0.longitude - place.longitude) < 0.00001) }) {
            favorites.remove(at: idx)
            return false
        }
        favorites.insert(place, at: 0)
        return true
    }

    func removeFavorite(_ place: PlaceItem) {
        favorites.removeAll { $0.id == place.id }
        if selectedPlace?.id == place.id { selectedPlace = nil }
    }

    func recordSearch(_ keyword: String) {
        searchCount += 1
        guard saveHistory else { return }
        let k = keyword.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty else { return }
        searchHistory.removeAll { $0 == k }
        searchHistory.insert(k, at: 0)
        if searchHistory.count > 20 { searchHistory = Array(searchHistory.prefix(20)) }
    }

    func clearHistory() { searchHistory = [] }

    func addDevice(name: String, streamURL: String, remark: String) {
        devices.insert(CameraDevice(name: name, streamURL: streamURL, remark: remark), at: 0)
    }

    func updateDevice(id: String, name: String, streamURL: String, remark: String) {
        guard let idx = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[idx].name = name
        devices[idx].streamURL = streamURL
        devices[idx].remark = remark
    }

    func removeDevice(_ device: CameraDevice) {
        devices.removeAll { $0.id == device.id }
    }

    func jump(to place: PlaceItem) {
        selectedPlace = place
        focusPlace = place
        focusToken += 1
    }

    // MARK: 最近去过
    func recordRecent(_ place: PlaceItem) {
        var item = place
        item.createdAt = Date()
        recents.removeAll {
            $0.id == place.id
                || (abs($0.latitude - place.latitude) < 0.0001 && abs($0.longitude - place.longitude) < 0.0001)
        }
        recents.insert(item, at: 0)
        if recents.count > 30 { recents = Array(recents.prefix(30)) }
    }

    func clearRecents() { recents = [] }

    func removeRecent(_ place: PlaceItem) {
        recents.removeAll { $0.id == place.id }
    }

    // MARK: 轨迹
    func addTrack(_ track: TrackRecord) {
        tracks.insert(track, at: 0)
        if tracks.count > 100 { tracks = Array(tracks.prefix(100)) }
    }

    func removeTrack(_ track: TrackRecord) {
        tracks.removeAll { $0.id == track.id }
    }
}

final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var location: CLLocation?
    @Published var city: String?
    @Published var authorized: Bool = false
    /// 当前速度 km/h（定位给负值时为 0）
    @Published var speedKmh: Double = 0
    /// 每次定位更新的回调（导航推进、轨迹记录用）
    var onLocationUpdate: ((CLLocation) -> Void)?
    private let manager = CLLocationManager()
    private var geocodedFor: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // 节流：移动 5 米才回调一次，避免地图页频繁刷新卡顿
        manager.distanceFilter = 5
        manager.activityType = .automotiveNavigation
    }

    /// 导航/轨迹记录时开后台定位，结束后关掉省电
    func setBackgroundUpdates(_ on: Bool) {
        manager.allowsBackgroundLocationUpdates = on
        manager.pausesLocationUpdatesAutomatically = !on
        if on { manager.startUpdatingLocation() }
    }

    func request() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            authorized = true
            manager.startUpdatingLocation()
        default:
            authorized = false
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            authorized = true
            manager.startUpdatingLocation()
        } else if manager.authorizationStatus != .notDetermined {
            authorized = false
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        location = loc
        let kmh = loc.speed >= 0 ? loc.speed * 3.6 : 0
        if abs(kmh - speedKmh) >= 0.5 || (kmh == 0 && speedKmh != 0) {
            speedKmh = kmh
        }
        onLocationUpdate?(loc)
        if geocodedFor == nil || geocodedFor!.distance(from: loc) > 5000 {
            geocodedFor = loc
            CLGeocoder().reverseGeocodeLocation(loc) { [weak self] placemarks, _ in
                if let p = placemarks?.first {
                    DispatchQueue.main.async { self?.city = p.locality ?? p.subAdministrativeArea ?? p.administrativeArea }
                }
            }
        }
    }
}
