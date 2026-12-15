import SwiftUI
import MapKit
import CoreLocation
import Combine

// MARK: - 标注与覆盖层类型

enum PlaceAnnotationKind: Equatable {
    case favorite
    case search
    case selected
    case parking
    case measure(Int)
}

final class PlaceAnnotation: NSObject, MKAnnotation {
    let place: PlaceItem
    let kind: PlaceAnnotationKind
    var coordinate: CLLocationCoordinate2D { place.coordinate }
    var title: String? { place.name }
    var subtitle: String? { place.address }
    init(place: PlaceItem, kind: PlaceAnnotationKind) {
        self.place = place
        self.kind = kind
    }
    var diffKey: String { "\(place.id)|\(kind)" }
}

/// 定位精度圈（自定义蓝点时替代系统精度圈）
final class UserAccuracyCircle: MKCircle {}

/// 自定义定位标注：蓝点 + 方向扇形。
/// 系统扇形只在跟随模式下可靠转动，平时可能不显示/不更新；
/// 这里用与指南针同一数据源（LocationManager.headingDegrees，trueHeading 优先）驱动，
/// 屏幕转角 = 设备朝向 - 地图相机朝向，北朝上时扇形指设备朝向，跟随朝向时扇形朝上。
final class UserLocationAnnotationView: MKAnnotationView {
    private let coneContainer = CALayer()
    private let coneGradient = CAGradientLayer()
    private let coneMask = CAShapeLayer()
    private var currentAngle: CGFloat = 0 // 累计转角，走最短路径动画
    private(set) var hasHeading = false

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 96, height: 96)
        centerOffset = .zero
        canShowCallout = false
        isUserInteractionEnabled = false // 不挡商家 POI 点选
        displayPriority = .required

        // 方向扇形：以中心为顶点、朝上张开约 56 度，主题色渐变半透明
        let center = CGPoint(x: 48, y: 48)
        let radius: CGFloat = 44
        let halfAngle = CGFloat(28 * Double.pi / 180)
        let path = UIBezierPath()
        path.move(to: center)
        path.addArc(withCenter: center, radius: radius,
                    startAngle: -CGFloat.pi / 2 - halfAngle,
                    endAngle: -CGFloat.pi / 2 + halfAngle, clockwise: true)
        path.close()
        coneMask.path = path.cgPath
        coneGradient.frame = bounds
        coneGradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        coneGradient.endPoint = CGPoint(x: 0.5, y: 0)
        coneGradient.mask = coneMask
        coneContainer.frame = bounds
        coneContainer.addSublayer(coneGradient)
        coneContainer.isHidden = true // 没朝向数据时只显示蓝点
        layer.addSublayer(coneContainer)

        // 蓝点：白边 + 轻阴影，和系统样式一致
        let dot = CALayer()
        dot.frame = CGRect(x: 39, y: 39, width: 18, height: 18)
        dot.cornerRadius = 9
        dot.backgroundColor = UIColor.systemBlue.cgColor
        dot.borderColor = UIColor.white.cgColor
        dot.borderWidth = 3
        dot.shadowColor = UIColor.black.cgColor
        dot.shadowOpacity = 0.25
        dot.shadowRadius = 3
        dot.shadowOffset = CGSize(width: 0, height: 1)
        layer.addSublayer(dot)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setConeColor(_ color: UIColor) {
        coneGradient.colors = [color.withAlphaComponent(0.42).cgColor,
                               color.withAlphaComponent(0.04).cgColor]
    }

    /// screenDegrees：扇形在屏幕上应指的方向（0=上/北，顺时针）
    func setScreenHeading(_ screenDegrees: Double?) {
        guard let screenDegrees else {
            hasHeading = false
            coneContainer.isHidden = true
            return
        }
        hasHeading = true
        coneContainer.isHidden = false
        let target = CGFloat(screenDegrees * Double.pi / 180)
        var delta = (target - currentAngle).truncatingRemainder(dividingBy: 2 * .pi)
        if delta > .pi { delta -= 2 * .pi }
        if delta < -.pi { delta += 2 * .pi }
        guard abs(delta) > 0.01 else { return } // 小于约 0.6 度不重绘，省 XS Max
        currentAngle += delta
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        coneContainer.transform = CATransform3DMakeRotation(currentAngle, 0, 0, 1)
        CATransaction.commit()
    }
}

final class RoutePolyline: MKPolyline {}
final class TrackPolyline: MKPolyline {}
final class MeasurePolyline: MKPolyline {}

// MARK: - 地图

struct MapViewRepresentable: UIViewRepresentable {
    @ObservedObject var store: AppStore
    var userLocation: CLLocation?
    /// 朝向数据源（与指南针文字同一份 headingDegrees），Coordinator 直接订阅驱动扇形
    var locationManager: LocationManager?
    var onLongPress: (CLLocationCoordinate2D) -> Void
    @Binding var region: MKCoordinateRegion
    var locateToken: Int = 0
    /// 搜索结果标注（上限在内部控制）
    var searchResults: [PlaceItem] = []
    /// 当前路线
    var route: MKRoute?
    var routeToken: Int = 0
    /// 要画的轨迹（记录中或查看已保存轨迹）
    var trackCoordinates: [CLLocationCoordinate2D] = []
    var trackToken: String = ""
    /// 导航中跟随用户
    var followUser: Bool = false
    /// 长按指南针开启的跟随朝向（地图随手机方向转）
    var headingFollow: Bool = false
    /// 停车点标注
    var parkingPlace: PlaceItem?
    /// 测距模式与点
    var measuring: Bool = false
    var measurePoints: [CLLocationCoordinate2D] = []
    var onMapTap: ((CLLocationCoordinate2D) -> Void)?
    /// 指南针点按回正（token 变化时地图朝北）
    var resetHeadingToken: Int = 0
    /// 地图相机朝向变化回调（指南针指针随之转）
    var onCameraHeadingChange: ((Double) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = false // 用自绘小指南针（右下定位钮上方常驻），不用系统自带的
        map.showsScale = false
        // 地图自带商家 POI 可点选（iOS 16 selectableMapFeatures），不设这个点商家没反应
        map.selectableMapFeatures = [.pointsOfInterest]
        map.pointOfInterestFilter = .includingAll
        let initial = userLocation?.coordinate ?? CLLocationCoordinate2D(latitude: 22.817, longitude: 108.366)
        map.setRegion(MKCoordinateRegion(center: initial, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: false)
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.55
        longPress.cancelsTouchesInView = false
        longPress.delegate = context.coordinator
        map.addGestureRecognizer(longPress)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        // 常开：测距模式加点，平时点空白关商家详情卡；cancelsTouchesInView=false 不吞拖动
        context.coordinator.tapGesture = tap
        map.addGestureRecognizer(tap)
        context.coordinator.mapView = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        coord.bindHeadingIfNeeded(to: locationManager)

        // 定位精度圈（自定义蓝点没有系统精度圈，自己画；变化不大不重建）
        if let loc = userLocation, loc.horizontalAccuracy > 0 {
            let radius = loc.horizontalAccuracy
            let old = coord.accuracyOverlay
            let moved = old.map {
                CLLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
                    .distance(from: loc)
            } ?? .infinity
            if old == nil || moved > max(10, radius * 0.5)
                || abs((old?.radius ?? 0) - radius) > radius * 0.2 {
                if let old { map.removeOverlay(old) }
                let circle = UserAccuracyCircle(center: loc.coordinate, radius: radius)
                coord.accuracyOverlay = circle
                map.addOverlay(circle, level: .aboveRoads)
            }
        } else if let old = coord.accuracyOverlay {
            map.removeOverlay(old)
            coord.accuracyOverlay = nil
        }

        // 地图风格 / 离线覆盖层
        let wantedType: MKMapType
        switch store.style {
        case .standard: wantedType = .standard
        case .satellite: wantedType = .satellite
        case .hybrid: wantedType = .hybrid
        }
        if map.mapType != wantedType { map.mapType = wantedType }
        if map.showsTraffic != store.showTraffic { map.showsTraffic = store.showTraffic }
        if store.offlineMode, coord.tileOverlay == nil {
            let overlay = CachedTileOverlay()
            coord.tileOverlay = overlay
            map.addOverlay(overlay, level: .aboveLabels)
        } else if !store.offlineMode, let overlay = coord.tileOverlay {
            map.removeOverlay(overlay)
            coord.tileOverlay = nil
        }

        // 标注：收藏 + 搜索结果 + 选中，上限 40 个防卡顿
        var wanted: [(PlaceItem, PlaceAnnotationKind)] = []
        var seen = Set<String>()
        if let sel = store.selectedPlace {
            wanted.append((sel, .selected)); seen.insert(sel.id)
        }
        if store.showAnnotations {
            // 收藏标注上限 20（XS Max 上标注越多滑动越掉帧）
            for place in store.favorites.prefix(20) where !seen.contains(place.id) {
                wanted.append((place, .favorite)); seen.insert(place.id)
            }
        }
        for place in searchResults.prefix(15) where !seen.contains(place.id) {
            wanted.append((place, .search)); seen.insert(place.id)
        }
        if let parking = parkingPlace, !seen.contains(parking.id) {
            wanted.append((parking, .parking)); seen.insert(parking.id)
        }
        for (index, coord) in measurePoints.enumerated() {
            let point = PlaceItem(id: "measure-\(index)-\(coord.latitude)-\(coord.longitude)", name: "测距点 \(index + 1)",
                                  address: "", coordinate: coord)
            wanted.append((point, .measure(index + 1)))
        }
        if wanted.count > 35 { wanted = Array(wanted.prefix(35)) }
        let wantedKeys = Set(wanted.map { "\($0.0.id)|\($0.1)" })
        // 标注集合没变就跳过扫描：定位/朝向回调很频繁，避免每次刷新都全量 diff 拖慢地图
        if coord.annotationKeys != wantedKeys {
            coord.annotationKeys = wantedKeys
            let existing = map.annotations.compactMap { $0 as? PlaceAnnotation }
            let existingKeys = Set(existing.map { $0.diffKey })
            for ann in existing where !wantedKeys.contains(ann.diffKey) { map.removeAnnotation(ann) }
            for (place, kind) in wanted where !existingKeys.contains("\(place.id)|\(kind)") {
                map.addAnnotation(PlaceAnnotation(place: place, kind: kind))
            }
        }

        // 路线覆盖层（靠 token 判断，避免每次刷新重画）
        if coord.routeToken != routeToken {
            coord.routeToken = routeToken
            if let old = coord.routeOverlay { map.removeOverlay(old); coord.routeOverlay = nil }
            if let route {
                var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid,
                                                      count: route.polyline.pointCount)
                route.polyline.getCoordinates(&coords,
                                              range: NSRange(location: 0, length: route.polyline.pointCount))
                let line = RoutePolyline(coordinates: coords, count: coords.count)
                coord.routeOverlay = line
                map.addOverlay(line, level: .aboveRoads)
                // 规划好就把整条路线框进画面（导航跟随时不抢镜头）
                if !followUser {
                    map.setVisibleMapRect(route.polyline.boundingMapRect,
                                          edgePadding: UIEdgeInsets(top: 90, left: 50, bottom: 260, right: 50),
                                          animated: true)
                }
            }
        }

        // 轨迹覆盖层
        let trackKey = "\(trackToken)|\(trackCoordinates.count)"
        if coord.trackKey != trackKey {
            coord.trackKey = trackKey
            if let old = coord.trackOverlay { map.removeOverlay(old); coord.trackOverlay = nil }
            if trackCoordinates.count >= 2 {
                // 长轨迹抽稀到约 600 点再画，形状基本不变、重建快很多
                var coords = trackCoordinates
                if coords.count > 600 {
                    let stride = Double(coords.count) / 600.0
                    coords = (0..<600).map { trackCoordinates[Int(Double($0) * stride)] }
                    coords.append(trackCoordinates[trackCoordinates.count - 1])
                }
                let line = TrackPolyline(coordinates: coords, count: coords.count)
                coord.trackOverlay = line
                map.addOverlay(line, level: .aboveRoads)
            }
        }

        // 主题色变化：刷新选中标注颜色 + 重画路线（收藏橙/搜索蓝/轨迹橙是功能色，不变）
        if coord.themeRaw != store.theme.rawValue {
            let firstTime = coord.themeRaw.isEmpty
            coord.themeRaw = store.theme.rawValue
            if !firstTime {
                for ann in map.annotations {
                    if let placeAnn = ann as? PlaceAnnotation, placeAnn.kind == .selected,
                       let view = map.view(for: ann) as? MKMarkerAnnotationView {
                        view.markerTintColor = store.theme.primaryUIColor
                    }
                }
                if let line = coord.routeOverlay {
                    map.removeOverlay(line)
                    map.addOverlay(line, level: .aboveRoads)
                }
                coord.userLocationView?.setConeColor(store.theme.primaryUIColor)
            }
        }

        // 测距线（key 只用点数+最后一点，避免每次刷新拼整串）
        let measureKey = measurePoints.last.map { "\(measurePoints.count)|\($0.latitude),\($0.longitude)" } ?? "0"
        if coord.measureKey != measureKey {
            coord.measureKey = measureKey
            if let old = coord.measureOverlay { map.removeOverlay(old); coord.measureOverlay = nil }
            if measurePoints.count >= 2 {
                let line = MeasurePolyline(coordinates: measurePoints, count: measurePoints.count)
                coord.measureOverlay = line
                map.addOverlay(line, level: .aboveRoads)
            }
        }

        // 指南针回正：地图朝北
        if coord.resetHeadingToken != resetHeadingToken {
            coord.resetHeadingToken = resetHeadingToken
            if resetHeadingToken > 0 {
                let camera = map.camera.copy() as! MKMapCamera
                camera.heading = 0
                map.setCamera(camera, animated: true)
            }
        }

        // 跟随朝向：导航中或长按指南针开启时，地图随手机方向转
        let wantTracking = followUser || headingFollow
        if coord.followUser != wantTracking {
            coord.followUser = wantTracking
            map.setUserTrackingMode(wantTracking ? .followWithHeading : .none, animated: true)
        }

        // 跳转
        if coord.lastFocusToken != store.focusToken, let place = store.focusPlace {
            coord.lastFocusToken = store.focusToken
            map.setRegion(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200), animated: true)
        }
        // 首次定位
        if !coord.didCenterOnUser, let loc = userLocation {
            coord.didCenterOnUser = true
            map.setRegion(MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: true)
        }
        if coord.locateToken != locateToken {
            coord.locateToken = locateToken
            if let loc = userLocation {
                map.setRegion(MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: 2500, longitudinalMeters: 2500), animated: true)
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: MapViewRepresentable
        weak var mapView: MKMapView?
        var lastFocusToken = 0
        var locateToken = 0
        var didCenterOnUser = false
        var routeToken = -1
        var routeOverlay: RoutePolyline?
        var trackKey = ""
        var trackOverlay: TrackPolyline?
        var tileOverlay: CachedTileOverlay?
        var followUser = false
        var themeRaw = ""
        var measureKey = ""
        var measureOverlay: MeasurePolyline?
        var tapGesture: UITapGestureRecognizer?
        var annotationKeys: Set<String>?
        var resetHeadingToken = 0
        weak var userLocationView: UserLocationAnnotationView?
        var accuracyOverlay: UserAccuracyCircle?
        private var headingCancellable: AnyCancellable?
        private var boundLocationManager: LocationManager?
        private var lastCameraHeading: Double = 0

        /// 订阅朝向（已在 Store 节流：headingFilter 5°、发布 ≥3°），直接转扇形不走 SwiftUI
        func bindHeadingIfNeeded(to manager: LocationManager?) {
            guard let manager, boundLocationManager !== manager else { return }
            boundLocationManager = manager
            headingCancellable = manager.$headingDegrees
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refreshCone() }
        }

        /// 扇形屏幕转角 = 设备朝向 - 地图相机朝向（与指南针同一 headingDegrees）
        func refreshCone() {
            guard let view = userLocationView else { return }
            if let heading = boundLocationManager?.headingDegrees {
                view.setScreenHeading(heading - lastCameraHeading)
            } else {
                view.setScreenHeading(nil)
            }
        }
        // 标注图标静态缓存，避免每次出标注都重新生成 SF Symbol 图片
        static let starImage = UIImage(systemName: "star.fill")
        static let pinImage = UIImage(systemName: "mappin")
        static let pinCircleImage = UIImage(systemName: "mappin.circle.fill")
        init(_ parent: MapViewRepresentable) { self.parent = parent }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let map = mapView else { return }
            let point = gesture.location(in: map)
            let coord = map.convert(point, toCoordinateFrom: map)
            haptic(.medium)
            parent.onLongPress(coord)
        }

        // 与地图自身的 pan/pinch 同时识别，绝不吞掉拖动
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let map = mapView else { return }
            let point = gesture.location(in: map)
            if parent.measuring {
                let coord = map.convert(point, toCoordinateFrom: map)
                haptic()
                parent.onMapTap?(coord)
                return
            }
            // 点空白处关闭商家详情卡；点在标注上不关（didSelect 负责打开）
            guard parent.store.selectedPlace != nil else { return }
            for ann in map.annotations where !(ann is MKUserLocation) {
                if let view = map.view(for: ann), view.frame.insetBy(dx: -12, dy: -12).contains(point) {
                    return
                }
            }
            DispatchQueue.main.async { self.parent.store.selectedPlace = nil }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation {
                // 自定义蓝点+方向扇形（系统扇形平时不保证转动），精度圈用 overlay 画
                let reuse = "userLocation"
                var view = mapView.dequeueReusableAnnotationView(withIdentifier: reuse)
                    as? UserLocationAnnotationView
                if view == nil {
                    view = UserLocationAnnotationView(annotation: annotation, reuseIdentifier: reuse)
                } else {
                    view?.annotation = annotation
                }
                view?.setConeColor(parent.store.theme.primaryUIColor)
                userLocationView = view
                lastCameraHeading = mapView.camera.heading
                refreshCone()
                return view
            }
            if annotation is MKMapFeatureAnnotation { return nil } // 地图自带商家，用系统标注样式
            guard let placeAnn = annotation as? PlaceAnnotation else { return nil }
            let reuse = "place"
            var view = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) as? MKMarkerAnnotationView
            if view == nil {
                view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: reuse)
                view?.canShowCallout = false
            } else {
                view?.annotation = annotation
            }
            switch placeAnn.kind {
            case .favorite:
                view?.markerTintColor = .systemOrange
                view?.glyphImage = Coordinator.starImage
            case .search:
                view?.markerTintColor = .systemBlue
                view?.glyphImage = Coordinator.pinImage
            case .selected:
                view?.markerTintColor = parent.store.theme.primaryUIColor
                view?.glyphImage = Coordinator.pinCircleImage
                view?.glyphText = nil
            case .parking:
                view?.markerTintColor = .systemBlue
                view?.glyphImage = nil
                view?.glyphText = "P"
            case .measure(let number):
                view?.markerTintColor = parent.store.theme.primaryUIColor
                view?.glyphImage = nil
                view?.glyphText = "\(number)"
            }
            if case .favorite = placeAnn.kind { view?.glyphText = nil }
            if case .search = placeAnn.kind { view?.glyphText = nil }
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation else { return }
            defer { mapView.deselectAnnotation(annotation, animated: false) }
            if parent.measuring { return }
            // 地图自带商家 POI：构造 PlaceItem 打开现有详情卡，地址反地理编码补
            if let feature = annotation as? MKMapFeatureAnnotation {
                haptic()
                let name = feature.title ?? "商家"
                let coord = feature.coordinate
                let place = PlaceItem(
                    id: "poi-\(String(format: "%.5f", coord.latitude))-\(String(format: "%.5f", coord.longitude))-\(name)",
                    name: name, address: "", coordinate: coord,
                    phone: nil, category: poiCategoryLabel(feature.pointOfInterestCategory))
                DispatchQueue.main.async { self.parent.store.selectedPlace = place }
                CLGeocoder().reverseGeocodeLocation(
                    CLLocation(latitude: coord.latitude, longitude: coord.longitude)) { placemarks, _ in
                    guard let pm = placemarks?.first else { return }
                    let addr = [pm.locality, pm.subLocality, pm.thoroughfare, pm.subThoroughfare]
                        .compactMap { $0 }.joined()
                    guard !addr.isEmpty else { return }
                    DispatchQueue.main.async {
                        if self.parent.store.selectedPlace?.id == place.id {
                            var updated = place
                            updated.address = addr
                            self.parent.store.selectedPlace = updated
                        }
                    }
                }
                return
            }
            guard let ann = annotation as? PlaceAnnotation else { return }
            if case .measure = ann.kind { return } // 测距点不打开详情
            haptic()
            DispatchQueue.main.async { self.parent.store.selectedPlace = ann.place }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let circle = overlay as? UserAccuracyCircle {
                let renderer = MKCircleRenderer(circle: circle)
                renderer.fillColor = UIColor.systemBlue.withAlphaComponent(0.07)
                renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.25)
                renderer.lineWidth = 1
                return renderer
            }
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            if let line = overlay as? RoutePolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = parent.store.theme.primaryUIColor.withAlphaComponent(0.95)
                renderer.lineWidth = 6
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            if let line = overlay as? MeasurePolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = parent.store.theme.primaryUIColor.withAlphaComponent(0.95)
                renderer.lineWidth = 4
                renderer.lineDashPattern = [2, 6]
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            if let line = overlay as? TrackPolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = UIColor.systemOrange.withAlphaComponent(0.95)
                renderer.lineWidth = 5
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            let heading = mapView.camera.heading
            let diff = abs(heading - lastCameraHeading)
            if min(diff, 360 - diff) >= 1 {
                lastCameraHeading = heading
                refreshCone()
            }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            let heading = mapView.camera.heading
            DispatchQueue.main.async { self.parent.onCameraHeadingChange?(heading) }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let heading = mapView.camera.heading
            DispatchQueue.main.async { self.parent.onCameraHeadingChange?(heading) }
            let newRegion = mapView.region
            DispatchQueue.main.async {
                // region 只用来定搜索中心：挪动超过画面 2% 才回写，
                // 避免每次滑完地图都触发整个界面重绘
                let old = self.parent.region
                if abs(old.center.latitude - newRegion.center.latitude) > newRegion.span.latitudeDelta * 0.02
                    || abs(old.center.longitude - newRegion.center.longitude) > newRegion.span.longitudeDelta * 0.02
                    || abs(old.span.latitudeDelta - newRegion.span.latitudeDelta) > newRegion.span.latitudeDelta * 0.05 {
                    self.parent.region = newRegion
                }
            }
        }
    }
}

// MARK: - 搜索模型

final class SearchModel: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var suggestions: [MKLocalSearchCompletion] = []
    @Published var results: [PlaceItem] = []
    @Published var searching = false
    @Published var errorText: String?
    private let completer = MKLocalSearchCompleter()
    private var debounceWork: DispatchWorkItem?
    private var activeSearch: MKLocalSearch?
    var region: MKCoordinateRegion?
    var city: String?

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.pointOfInterest, .address]
    }

    /// 输入防抖：停顿 0.35 秒才发联想请求，避免每个字都打接口
    func updateQuery(_ text: String) {
        errorText = nil
        debounceWork?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            suggestions = []
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let region = self.region { self.completer.region = region }
            self.completer.queryFragment = trimmed
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        var list = completer.results
        // 联想过滤跨城：知道当前城市时，优先只留同城（副标题含城市名），没有同城结果才全留
        if let city, !city.isEmpty {
            let cityShort = city.replacingOccurrences(of: "市", with: "")
            let sameCity = list.filter { $0.subtitle.contains(city) || $0.subtitle.contains(cityShort) || $0.title.contains(cityShort) }
            if !sameCity.isEmpty { list = sameCity }
        }
        suggestions = Array(list.prefix(8))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        suggestions = []
    }

    private func placeItem(from item: MKMapItem, fallbackName: String, fallbackAddress: String) -> PlaceItem {
        let addr = [item.placemark.locality, item.placemark.subLocality, item.placemark.thoroughfare, item.placemark.subThoroughfare]
            .compactMap { $0 }.joined()
        return PlaceItem(name: item.name ?? fallbackName,
                         address: addr.isEmpty ? (item.placemark.title ?? fallbackAddress) : addr,
                         coordinate: item.placemark.coordinate,
                         phone: item.phoneNumber,
                         category: poiCategoryLabel(item.pointOfInterestCategory))
    }

    private func finish(items: [MKMapItem]?, error: Error?, fallbackName: String,
                        fallbackAddress: String, userLocation: CLLocation?,
                        completion: @escaping () -> Void) {
        searching = false
        if let items, !items.isEmpty {
            var places = items.map { placeItem(from: $0, fallbackName: fallbackName, fallbackAddress: fallbackAddress) }
            if let city, !city.isEmpty {
                let cityShort = city.replacingOccurrences(of: "市", with: "")
                let same = places.filter { $0.address.contains(cityShort) }
                if !same.isEmpty { places = same }
            }
            if let user = userLocation {
                places.sort { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: user)
                    < CLLocation(latitude: $1.latitude, longitude: $1.longitude).distance(from: user) }
            }
            results = Array(places.prefix(15))
            if results.isEmpty { errorText = "附近没找到，换个词试试" }
        } else if let error {
            errorText = "搜索失败：\(error.localizedDescription)"
            results = []
        } else {
            errorText = "附近没找到「\(fallbackName)」，换个词试试"
            results = []
        }
        completion()
    }

    /// 周边分类搜索：以地图中心/定位为圆心小范围搜，按距离排序，上限 20
    func searchNearby(category: NearbyCategory, center: CLLocationCoordinate2D,
                      userLocation: CLLocation?, completion: @escaping () -> Void) {
        searching = true
        errorText = nil
        activeSearch?.cancel()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = category.keyword
        request.region = MKCoordinateRegion(center: center, latitudinalMeters: 8000, longitudinalMeters: 8000)
        request.resultTypes = [.pointOfInterest]
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: category.poiCategories)
        let search = MKLocalSearch(request: request)
        activeSearch = search
        let origin = userLocation ?? CLLocation(latitude: center.latitude, longitude: center.longitude)
        search.start { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self else { completion(); return }
                self.searching = false
                if let items = response?.mapItems, !items.isEmpty {
                    var places = items.map {
                        self.placeItem(from: $0, fallbackName: category.title, fallbackAddress: "")
                    }
                    places.sort {
                        CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: origin)
                            < CLLocation(latitude: $1.latitude, longitude: $1.longitude).distance(from: origin)
                    }
                    self.results = Array(places.prefix(15))
                } else if let error {
                    self.errorText = "附近没找到\(category.title)：\(error.localizedDescription)"
                    self.results = []
                } else {
                    self.errorText = "附近没找到\(category.title)，挪一下地图再试"
                    self.results = []
                }
                completion()
            }
        }
    }

    func search(keyword: String, center: CLLocationCoordinate2D, userLocation: CLLocation?, completion: @escaping () -> Void) {
        searching = true
        errorText = nil
        activeSearch?.cancel()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = keyword
        request.region = MKCoordinateRegion(center: center, latitudinalMeters: 30000, longitudinalMeters: 30000)
        request.resultTypes = [.pointOfInterest, .address]
        let search = MKLocalSearch(request: request)
        activeSearch = search
        search.start { [weak self] response, error in
            DispatchQueue.main.async {
                self?.finish(items: response?.mapItems, error: error, fallbackName: keyword,
                             fallbackAddress: "", userLocation: userLocation, completion: completion)
            }
        }
    }

    func search(completionItem: MKLocalSearchCompletion, userLocation: CLLocation?, completion: @escaping () -> Void) {
        searching = true
        errorText = nil
        activeSearch?.cancel()
        let request = MKLocalSearch.Request(completion: completionItem)
        if let region { request.region = region }
        let search = MKLocalSearch(request: request)
        activeSearch = search
        search.start { [weak self] response, error in
            DispatchQueue.main.async {
                self?.finish(items: response?.mapItems, error: error, fallbackName: completionItem.title,
                             fallbackAddress: completionItem.subtitle, userLocation: userLocation, completion: completion)
            }
        }
    }
}

// MARK: - 格式化小工具

func distanceText(from user: CLLocation?, to place: PlaceItem) -> String? {
    guard let user else { return nil }
    let d = CLLocation(latitude: place.latitude, longitude: place.longitude).distance(from: user)
    return formatDistance(d)
}

func formatDistance(_ meters: Double) -> String {
    if meters < 1000 { return "\(Int(meters)) 米" }
    return String(format: "%.1f 公里", meters / 1000)
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let mins = Int((seconds / 60).rounded())
    if mins < 1 { return "不到 1 分钟" }
    if mins < 60 { return "\(mins) 分钟" }
    return "\(mins / 60) 小时 \(mins % 60) 分钟"
}

/// 商家类别转中文
func poiCategoryLabel(_ category: MKPointOfInterestCategory?) -> String? {
    guard let category else { return nil }
    switch category {
    case .restaurant: return "餐厅"
    case .cafe: return "咖啡"
    case .bakery: return "面包店"
    case .store: return "商店"
    case .foodMarket: return "超市/市场"
    case .hotel: return "酒店"
    case .hospital: return "医院"
    case .pharmacy: return "药店"
    case .gasStation: return "加油站"
    case .parking: return "停车场"
    case .school: return "学校"
    case .university: return "大学"
    case .park: return "公园"
    case .museum: return "博物馆"
    case .movieTheater: return "电影院"
    case .theater: return "剧院"
    case .library: return "图书馆"
    case .bank: return "银行"
    case .atm: return "ATM"
    case .postOffice: return "邮局"
    case .police: return "派出所"
    case .fireStation: return "消防站"
    case .airport: return "机场"
    case .publicTransport: return "公交/地铁站"
    case .fitnessCenter: return "健身房"
    case .nightlife: return "夜生活"
    case .brewery: return "酒吧"
    case .winery: return "酒庄"
    case .beach: return "海滩"
    case .campground: return "露营地"
    case .marina: return "码头"
    case .stadium: return "体育场"
    case .zoo: return "动物园"
    case .aquarium: return "水族馆"
    case .amusementPark: return "游乐园"
    case .restroom: return "洗手间"
    case .evCharger: return "充电站"
    default: return nil
    }
}
