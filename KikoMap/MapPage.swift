import SwiftUI
import MapKit
import CoreLocation

final class PlaceAnnotation: NSObject, MKAnnotation {
    let place: PlaceItem
    var coordinate: CLLocationCoordinate2D { place.coordinate }
    var title: String? { place.name }
    var subtitle: String? { place.address }
    init(place: PlaceItem) { self.place = place }
}

struct MapViewRepresentable: UIViewRepresentable {
    @ObservedObject var store: AppStore
    var userLocation: CLLocation?
    var onLongPress: (CLLocationCoordinate2D) -> Void
    @Binding var centerCoordinate: CLLocationCoordinate2D

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.showsScale = true
        let initial = userLocation?.coordinate ?? CLLocationCoordinate2D(latitude: 22.817, longitude: 108.366)
        map.setRegion(MKCoordinateRegion(center: initial, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: false)
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.55
        map.addGestureRecognizer(longPress)
        context.coordinator.mapView = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        // 风格
        switch store.style {
        case .fresh:
            map.mapType = .standard
            map.overrideUserInterfaceStyle = .light
            map.pointOfInterestFilter = .includingAll
        case .minimal:
            map.mapType = .mutedStandard
            map.overrideUserInterfaceStyle = .light
            map.pointOfInterestFilter = .excludingAll
        case .night:
            map.mapType = .standard
            map.overrideUserInterfaceStyle = .dark
            map.pointOfInterestFilter = .includingAll
        }
        map.showsTraffic = store.showTraffic

        // 标注
        var wanted: [PlaceItem] = store.showAnnotations ? store.favorites : []
        if let sel = store.selectedPlace, !wanted.contains(where: { $0.id == sel.id }) {
            wanted.append(sel)
        }
        let existing = map.annotations.compactMap { $0 as? PlaceAnnotation }
        let existingIDs = Set(existing.map { $0.place.id })
        let wantedIDs = Set(wanted.map { $0.id })
        for ann in existing where !wantedIDs.contains(ann.place.id) { map.removeAnnotation(ann) }
        for place in wanted where !existingIDs.contains(place.id) { map.addAnnotation(PlaceAnnotation(place: place)) }

        // 跳转
        if context.coordinator.lastFocusToken != store.focusToken, let place = store.focusPlace {
            context.coordinator.lastFocusToken = store.focusToken
            map.setRegion(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200), animated: true)
        }
        // 首次定位
        if !context.coordinator.didCenterOnUser, let loc = userLocation {
            context.coordinator.didCenterOnUser = true
            map.setRegion(MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: true)
        }
        if context.coordinator.locateToken != locateToken {
            context.coordinator.locateToken = locateToken
            if let loc = userLocation {
                map.setRegion(MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: 2500, longitudinalMeters: 2500), animated: true)
            }
        }
    }

    // 外部触发定位
    var locateToken: Int = 0

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: MapViewRepresentable
        weak var mapView: MKMapView?
        var lastFocusToken = 0
        var locateToken = 0
        var didCenterOnUser = false
        init(_ parent: MapViewRepresentable) { self.parent = parent }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let map = mapView else { return }
            let point = gesture.location(in: map)
            let coord = map.convert(point, toCoordinateFrom: map)
            haptic(.medium)
            parent.onLongPress(coord)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }
            guard let placeAnn = annotation as? PlaceAnnotation else { return nil }
            let reuse = "place"
            var view = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) as? MKMarkerAnnotationView
            if view == nil {
                view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: reuse)
                view?.canShowCallout = false
            } else {
                view?.annotation = annotation
            }
            let isFav = parent.store.isFavorite(placeAnn.place)
            view?.markerTintColor = isFav ? UIColor.systemOrange : UIColor.systemBlue
            view?.glyphImage = UIImage(systemName: isFav ? "star.fill" : "mappin")
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let ann = view.annotation as? PlaceAnnotation else { return }
            haptic()
            DispatchQueue.main.async { self.parent.store.selectedPlace = ann.place }
            mapView.deselectAnnotation(ann, animated: false)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            DispatchQueue.main.async { self.parent.centerCoordinate = mapView.centerCoordinate }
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
    var region: MKCoordinateRegion?
    var city: String?

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.pointOfInterest, .address]
    }

    func updateQuery(_ text: String) {
        errorText = nil
        if let region { completer.region = region }
        completer.queryFragment = text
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

    func search(keyword: String, center: CLLocationCoordinate2D, userLocation: CLLocation?, completion: @escaping () -> Void) {
        searching = true
        errorText = nil
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = keyword
        request.region = MKCoordinateRegion(center: center, latitudinalMeters: 30000, longitudinalMeters: 30000)
        request.resultTypes = [.pointOfInterest, .address]
        MKLocalSearch(request: request).start { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.searching = false
                if let error {
                    self.errorText = "搜索失败：\(error.localizedDescription)"
                    self.results = []
                } else if let items = response?.mapItems {
                    var places = items.map { item -> PlaceItem in
                        let addr = [item.placemark.locality, item.placemark.subLocality, item.placemark.thoroughfare, item.placemark.subThoroughfare]
                            .compactMap { $0 }.joined()
                        return PlaceItem(name: item.name ?? keyword,
                                         address: addr.isEmpty ? (item.placemark.title ?? "") : addr,
                                         coordinate: item.placemark.coordinate)
                    }
                    // 当前城市优先 + 按距离排序
                    if let city = self.city, !city.isEmpty {
                        let cityShort = city.replacingOccurrences(of: "市", with: "")
                        let same = places.filter { $0.address.contains(cityShort) }
                        if !same.isEmpty { places = same }
                    }
                    if let user = userLocation {
                        places.sort { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: user)
                            < CLLocation(latitude: $1.latitude, longitude: $1.longitude).distance(from: user) }
                    }
                    self.results = places
                    if places.isEmpty { self.errorText = "附近没找到「\(keyword)」，换个词试试" }
                }
                completion()
            }
        }
    }

    func search(completionItem: MKLocalSearchCompletion, userLocation: CLLocation?, completion: @escaping () -> Void) {
        searching = true
        errorText = nil
        let request = MKLocalSearch.Request(completion: completionItem)
        if let region { request.region = region }
        MKLocalSearch(request: request).start { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.searching = false
                if let items = response?.mapItems, !items.isEmpty {
                    var places = items.map { item -> PlaceItem in
                        let addr = [item.placemark.locality, item.placemark.subLocality, item.placemark.thoroughfare, item.placemark.subThoroughfare]
                            .compactMap { $0 }.joined()
                        return PlaceItem(name: item.name ?? completionItem.title,
                                         address: addr.isEmpty ? completionItem.subtitle : addr,
                                         coordinate: item.placemark.coordinate)
                    }
                    if let user = userLocation {
                        places.sort { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: user)
                            < CLLocation(latitude: $1.latitude, longitude: $1.longitude).distance(from: user) }
                    }
                    self.results = places
                } else {
                    self.errorText = "没找到这个地点"
                    self.results = []
                }
                completion()
            }
        }
    }
}

func distanceText(from user: CLLocation?, to place: PlaceItem) -> String? {
    guard let user else { return nil }
    let d = CLLocation(latitude: place.latitude, longitude: place.longitude).distance(from: user)
    if d < 1000 { return "\(Int(d)) 米" }
    return String(format: "%.1f 公里", d / 1000)
}
