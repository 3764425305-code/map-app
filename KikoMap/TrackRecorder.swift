import Foundation
import CoreLocation

/// 轨迹记录：开始/停止、距离、时长、平均速度，停止后存进 AppStore
final class TrackRecorder: ObservableObject {
    @Published var recording = false
    @Published var distance: Double = 0          // 米
    @Published var elapsed: TimeInterval = 0     // 秒
    @Published var pointCount: Int = 0

    private var points: [TrackRecord.Point] = []
    /// 坐标缓存：界面每次重绘都读 coordinates，不能每次把全部点重新 map 一遍
    private var cachedCoordinates: [CLLocationCoordinate2D] = []
    private var lastLocation: CLLocation?
    private var startDate: Date?
    private var timer: Timer?

    var coordinates: [CLLocationCoordinate2D] { cachedCoordinates }

    var avgSpeedKmh: Double {
        elapsed > 0 ? distance / elapsed * 3.6 : 0
    }

    var distanceText: String {
        distance < 1000 ? "\(Int(distance)) 米" : String(format: "%.2f 公里", distance / 1000)
    }

    var elapsedText: String {
        let s = Int(elapsed)
        if s < 3600 { return String(format: "%d:%02d", s / 60, s % 60) }
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    func start() {
        guard !recording else { return }
        recording = true
        points = []
        cachedCoordinates = []
        lastLocation = nil
        distance = 0
        elapsed = 0
        pointCount = 0
        startDate = Date()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let start = self.startDate else { return }
            self.elapsed = Date().timeIntervalSince(start)
        }
    }

    /// 定位更新时调用；过滤漂移点，避免轨迹乱跳
    func onLocation(_ loc: CLLocation) {
        guard recording else { return }
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 50 else { return }
        if let last = lastLocation {
            let step = loc.distance(from: last)
            guard step >= 5 else { return }          // 太近不记，省电防抖
            guard step < 500 else {                  // 跳点直接丢弃
                lastLocation = loc
                return
            }
            distance += step
        }
        lastLocation = loc
        points.append(TrackRecord.Point(latitude: loc.coordinate.latitude,
                                        longitude: loc.coordinate.longitude,
                                        time: loc.timestamp))
        cachedCoordinates.append(loc.coordinate)
        pointCount = points.count
    }

    private static let nameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm 轨迹"
        return formatter
    }()

    /// 停止并返回要保存的轨迹（点太少返回 nil）
    func stop() -> TrackRecord? {
        guard recording else { return nil }
        recording = false
        timer?.invalidate()
        timer = nil
        guard points.count >= 2, let start = startDate else {
            points = []
            cachedCoordinates = []
            return nil
        }
        let record = TrackRecord(id: UUID().uuidString,
                                 name: Self.nameFormatter.string(from: start),
                                 date: start,
                                 distance: distance,
                                 duration: elapsed,
                                 points: points)
        points = []
        cachedCoordinates = []
        pointCount = 0
        return record
    }
}
