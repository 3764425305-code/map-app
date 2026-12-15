import Foundation
import MapKit
import CoreLocation

/// 离线瓦片缓存目录：Documents/OfflineTiles/{z}/{x}/{y}.png
enum TileCache {
    static var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("OfflineTiles", isDirectory: true)
    }

    static func fileURL(z: Int, x: Int, y: Int) -> URL {
        root.appendingPathComponent("\(z)/\(x)/\(y).png")
    }

    static func tileURL(z: Int, x: Int, y: Int) -> URL {
        URL(string: "https://tile.openstreetmap.org/\(z)/\(x)/\(y).png")!
    }

    static func request(z: Int, x: Int, y: Int) -> URLRequest {
        var req = URLRequest(url: tileURL(z: z, x: x, y: y))
        req.setValue("KikoMap/1.3 (iOS; personal offline cache)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        return req
    }

    static func save(_ data: Data, z: Int, x: Int, y: Int) {
        let url = fileURL(z: z, x: x, y: y)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    static func cachedData(z: Int, x: Int, y: Int) -> Data? {
        try? Data(contentsOf: fileURL(z: z, x: x, y: y))
    }

    // MARK: 经纬度 <-> 瓦片编号
    static func tileX(longitude: Double, zoom: Int) -> Int {
        let n = pow(2.0, Double(zoom))
        let x = Int(floor((longitude + 180.0) / 360.0 * n))
        return min(max(x, 0), Int(n) - 1)
    }

    static func tileY(latitude: Double, zoom: Int) -> Int {
        let clamped = min(max(latitude, -85.0511), 85.0511)
        let rad = clamped * .pi / 180.0
        let n = pow(2.0, Double(zoom))
        let y = Int(floor((1.0 - log(tan(rad) + 1.0 / cos(rad)) / .pi) / 2.0 * n))
        return min(max(y, 0), Int(n) - 1)
    }

    struct Tile: Hashable {
        let z: Int
        let x: Int
        let y: Int
    }

    /// 区域内 12–16 级瓦片清单，总数封顶防爆；返回 (清单, 实际下到的最高级别)
    static func tiles(in region: MKCoordinateRegion, maxCount: Int = 1500) -> ([Tile], Int) {
        let minLat = region.center.latitude - region.span.latitudeDelta / 2
        let maxLat = region.center.latitude + region.span.latitudeDelta / 2
        let minLon = region.center.longitude - region.span.longitudeDelta / 2
        let maxLon = region.center.longitude + region.span.longitudeDelta / 2
        var result: [Tile] = []
        var reachedZoom = 11
        for z in 12...16 {
            let x1 = tileX(longitude: minLon, zoom: z)
            let x2 = tileX(longitude: maxLon, zoom: z)
            let y1 = tileY(latitude: maxLat, zoom: z)   // 北边 y 更小
            let y2 = tileY(latitude: minLat, zoom: z)
            let count = (x2 - x1 + 1) * (y2 - y1 + 1)
            if result.count + count > maxCount {
                if result.isEmpty {
                    // 区域太大：只下 12 级的一部分也要封顶
                    var added = 0
                    outer: for x in x1...x2 {
                        for y in y1...y2 {
                            result.append(Tile(z: z, x: x, y: y))
                            added += 1
                            if added >= maxCount { break outer }
                        }
                    }
                    reachedZoom = z
                }
                break
            }
            for x in x1...x2 {
                for y in y1...y2 {
                    result.append(Tile(z: z, x: x, y: y))
                }
            }
            reachedZoom = z
        }
        return (result, reachedZoom)
    }
}

/// 优先读本地缓存的瓦片覆盖层；没缓存且有网时顺手下载并存入缓存
final class CachedTileOverlay: MKTileOverlay {
    override init(urlTemplate: String?) {
        super.init(urlTemplate: urlTemplate)
        canReplaceMapContent = true
        minimumZ = 3
        maximumZ = 18
        tileSize = CGSize(width: 256, height: 256)
    }

    convenience init() {
        self.init(urlTemplate: nil)
    }

    override func loadTile(at path: MKTileOverlayPath,
                           result: @escaping (Data?, Error?) -> Void) {
        if let data = TileCache.cachedData(z: path.z, x: path.x, y: path.y) {
            result(data, nil)
            return
        }
        let task = URLSession.shared.dataTask(with: TileCache.request(z: path.z, x: path.x, y: path.y)) { data, response, error in
            if let data, let http = response as? HTTPURLResponse, http.statusCode == 200 {
                TileCache.save(data, z: path.z, x: path.x, y: path.y)
                result(data, nil)
            } else {
                result(nil, error ?? NSError(domain: "KikoMap.Tile", code: -1))
            }
        }
        task.resume()
    }
}

/// 离线地图下载管理
final class OfflineTileManager: ObservableObject {
    @Published var downloading = false
    @Published var progress: Double = 0
    @Published var statusText: String?
    @Published var cacheBytes: Int64 = 0

    private var downloadTask: Task<Void, Never>?

    var cacheSizeText: String {
        if cacheBytes <= 0 { return "暂无缓存" }
        let mb = Double(cacheBytes) / 1024 / 1024
        if mb < 1 { return String(format: "已缓存 %.0f KB", Double(cacheBytes) / 1024) }
        return String(format: "已缓存 %.1f MB", mb)
    }

    init() { refreshCacheSize() }

    func refreshCacheSize() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var total: Int64 = 0
            if let enumerator = FileManager.default.enumerator(
                at: TileCache.root, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let url as URL in enumerator {
                    if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        total += Int64(size)
                    }
                }
            }
            DispatchQueue.main.async { self?.cacheBytes = total }
        }
    }

    func downloadCurrentRegion(_ region: MKCoordinateRegion) {
        guard !downloading else { return }
        let (tiles, reachedZoom) = TileCache.tiles(in: region)
        guard !tiles.isEmpty else {
            statusText = "当前区域没有可下载的地图"
            return
        }
        downloading = true
        progress = 0
        statusText = "准备下载 \(tiles.count) 张地图瓦片…"

        downloadTask = Task { [weak self] in
            var done = 0
            var failed = 0
            let batchSize = 6
            var index = 0
            while index < tiles.count {
                if Task.isCancelled { break }
                let batch = Array(tiles[index..<min(index + batchSize, tiles.count)])
                index += batch.count
                await withTaskGroup(of: Bool.self) { group in
                    for tile in batch {
                        group.addTask {
                            if TileCache.cachedData(z: tile.z, x: tile.x, y: tile.y) != nil {
                                return true
                            }
                            do {
                                let (data, response) = try await URLSession.shared.data(
                                    for: TileCache.request(z: tile.z, x: tile.x, y: tile.y))
                                guard let http = response as? HTTPURLResponse,
                                      http.statusCode == 200 else { return false }
                                TileCache.save(data, z: tile.z, x: tile.x, y: tile.y)
                                return true
                            } catch {
                                return false
                            }
                        }
                    }
                    for await ok in group {
                        done += 1
                        if !ok { failed += 1 }
                    }
                }
                let currentDone = done
                await MainActor.run { [weak self] in
                    self?.progress = Double(currentDone) / Double(tiles.count)
                    self?.statusText = "下载中 \(currentDone)/\(tiles.count)"
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.downloading = false
                if Task.isCancelled {
                    self.statusText = "已取消下载，已下的部分可以离线看"
                } else if failed > 0 {
                    self.statusText = "下载完成（\(failed) 张失败），已下到 \(reachedZoom) 级，打开离线模式就能看"
                } else {
                    self.statusText = "下载完成，已下到 \(reachedZoom) 级，打开离线模式就能看"
                }
                self.refreshCacheSize()
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: TileCache.root)
        cacheBytes = 0
        statusText = "离线缓存已清除"
    }
}
