import SwiftUI
import MapKit
import CoreLocation

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.32, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

extension View {
    /// 玻璃拟态卡片：只用在小卡片上，大面积面板用实底防卡顿
    func glassCard(radius: CGFloat = 26) -> some View {
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.white.opacity(0.55), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.12), radius: 22, x: 0, y: 10)
    }

    /// 大面板实底（搜索面板等），避免大面积毛玻璃拖慢地图
    func solidPanel(radius: CGFloat = 30) -> some View {
        self
            .background(Color(.systemBackground).opacity(0.97),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.16), radius: 24, x: 0, y: 12)
    }
}

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var location = LocationManager()
    @StateObject private var search = SearchModel()
    @StateObject private var route = RouteModel()
    @StateObject private var recorder = TrackRecorder()
    @StateObject private var offlineManager = OfflineTileManager()
    @State private var tab: Int = 0 // 0 地图 1 设备 2 视频 3 我的
    @State private var showSearch = false
    @State private var keyword = ""
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 22.817, longitude: 108.366),
        latitudinalMeters: 6000, longitudinalMeters: 6000)
    @State private var locateToken = 0
    @State private var toast: String?
    @State private var showFavorites = false
    @State private var showTracks = false
    @State private var showOffline = false
    @State private var displayTrack: TrackRecord?
    @FocusState private var searchFocused: Bool
    @Namespace private var navNamespace

    var body: some View {
        ZStack(alignment: .bottom) {
            if tab == 0 {
                mapPage
            } else if tab == 1 {
                DevicesView(location: location)
            } else if tab == 2 {
                VideosView()
            } else {
                ProfileView(onJump: { place in
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { tab = 0 }
                    store.jump(to: place)
                }, onNavigate: { place in
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { tab = 0 }
                    startRoute(to: place)
                }, recorder: recorder, onToggleRecording: toggleRecording,
                   onViewTrack: viewTrack)
            }
            bottomNav
            if let toast {
                Text(toast)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .padding(.bottom, 108)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: tab)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: toast)
        .onAppear {
            location.request()
            location.onLocationUpdate = { [route, recorder] loc in
                route.onLocation(loc)
                recorder.onLocation(loc)
            }
            route.onStart = { [store] place in store.recordRecent(place) }
            route.onArrive = { [store] place in store.recordRecent(place) }
        }
        .onChange(of: store.selectedPlace?.id) { _ in
            if let place = store.selectedPlace {
                store.recordRecent(place)
            }
        }
        .onChange(of: route.state) { _ in updateBackgroundLocation() }
        .onChange(of: recorder.recording) { _ in updateBackgroundLocation() }
        .sheet(isPresented: $showFavorites) {
            FavoritesRecentsSheet(onPick: { place in
                tab = 0
                store.jump(to: place)
            }, onNavigate: { place in
                tab = 0
                startRoute(to: place)
            })
            .environmentObject(store)
        }
        .sheet(isPresented: $showTracks) {
            TracksSheet(recorder: recorder, onToggleRecording: toggleRecording,
                        onViewTrack: viewTrack)
                .environmentObject(store)
        }
        .sheet(isPresented: $showOffline) {
            OfflineSheet(manager: offlineManager, currentRegion: region)
                .environmentObject(store)
        }
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if toast == text { toast = nil }
        }
    }

    private func updateBackgroundLocation() {
        location.setBackgroundUpdates(route.state == .navigating || recorder.recording)
    }

    private func startRoute(to place: PlaceItem) {
        store.selectedPlace = nil
        displayTrack = nil
        route.plan(to: place, from: location.location)
    }

    private func toggleRecording() {
        if recorder.recording {
            if let record = recorder.stop() {
                store.addTrack(record)
                showToast("轨迹已保存：\(formatDistance(record.distance))")
            } else {
                showToast("轨迹太短，没有保存")
            }
        } else {
            displayTrack = nil
            recorder.start()
            location.request()
            showToast("开始记录轨迹")
        }
    }

    private func viewTrack(_ track: TrackRecord) {
        tab = 0
        displayTrack = track
        if let first = track.points.first {
            store.focusPlace = PlaceItem(name: track.name, address: "", coordinate: first.coordinate)
            store.focusToken += 1
        }
    }

    // MARK: 地图页
    private var mapPage: some View {
        ZStack(alignment: .top) {
            MapViewRepresentable(
                store: store,
                userLocation: location.location,
                onLongPress: { coord in reverseGeocode(coord) },
                region: $region,
                locateToken: locateToken,
                searchResults: search.results,
                route: route.route,
                routeToken: route.routeToken,
                trackCoordinates: recorder.recording
                    ? recorder.coordinates
                    : (displayTrack?.points.map { $0.coordinate } ?? []),
                trackToken: recorder.recording ? "recording" : (displayTrack?.id ?? ""),
                followUser: route.state == .navigating
            )
            .ignoresSafeArea()

            // 顶部：城市胶囊 + 图层菜单 + 定位
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill").font(.system(size: 13, weight: .bold))
                    Text(location.city ?? (location.authorized ? "定位中…" : "未定位"))
                        .font(.system(size: 15, weight: .semibold))
                    if store.offlineMode {
                        Text("离线")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.orange, in: Capsule())
                    }
                }
                .foregroundColor(.primary)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .glassCard(radius: 20)
                Spacer()
                styleMenu
                Button {
                    haptic()
                    if location.authorized { locateToken += 1 } else { location.request() }
                } label: {
                    Image(systemName: "location.circle.fill")
                        .font(.system(size: 21))
                        .foregroundColor(KikoTheme.blue)
                        .frame(width: 44, height: 44)
                        .glassCard(radius: 22)
                }
                .buttonStyle(PressStyle())
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            // 左侧测速 + 右侧功能按钮
            VStack {
                HStack(alignment: .top) {
                    SpeedBadge(speedKmh: location.speedKmh)
                    Spacer()
                    VStack(spacing: 10) {
                        sideButton(icon: "star.fill", color: .orange, label: "收藏") {
                            showFavorites = true
                        }
                        sideButton(icon: recorder.recording ? "stop.circle.fill" : "record.circle",
                                   color: recorder.recording ? .red : KikoTheme.teal,
                                   label: "轨迹") {
                            showTracks = true
                        }
                        sideButton(icon: "arrow.down.circle.fill", color: KikoTheme.blue, label: "离线") {
                            showOffline = true
                        }
                    }
                }
                .padding(.horizontal, 16)
                Spacer()
            }
            .padding(.top, 66)
            .padding(.bottom, 104)

            // 轨迹记录中 / 查看轨迹提示条
            if recorder.recording || displayTrack != nil {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Circle().fill(recorder.recording ? Color.red : Color.orange)
                            .frame(width: 9, height: 9)
                        Text(recorder.recording
                             ? "记录中 \(recorder.distanceText) · \(recorder.elapsedText)"
                             : "正在看轨迹：\(displayTrack?.name ?? "")")
                            .font(.system(size: 14, weight: .semibold))
                        if !recorder.recording {
                            Button {
                                haptic()
                                displayTrack = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .glassCard(radius: 20)
                    .padding(.bottom, (route.isActive || store.selectedPlace != nil) ? 250 : 104)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if showSearch { searchPanel }

            // 清除搜索标注
            if !showSearch, !search.results.isEmpty, !route.isActive {
                VStack {
                    Spacer()
                    Button {
                        haptic()
                        search.results = []
                    } label: {
                        Text("清除搜索标注（\(search.results.count)）")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(KikoTheme.ink)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .glassCard(radius: 20)
                    }
                    .buttonStyle(PressStyle())
                    .padding(.bottom, store.selectedPlace != nil ? 250 : 104)
                }
            }

            // 底部卡片：路线面板优先，其次商家详情
            if route.isActive, !showSearch {
                VStack {
                    Spacer()
                    RoutePanel(route: route,
                               onTransportChange: { mode in
                                   route.changeTransport(mode, from: location.location)
                               },
                               onStart: {
                                   route.start()
                                   locateToken += 1
                               },
                               onEnd: { route.end() })
                        .padding(.horizontal, 16)
                        .padding(.bottom, 96)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let place = store.selectedPlace, !showSearch {
                VStack {
                    Spacer()
                    PlaceDetailCard(
                        place: place,
                        distance: distanceText(from: location.location, to: place),
                        isFavorite: store.isFavorite(place),
                        onToggleFavorite: {
                            let added = store.toggleFavorite(place)
                            showToast(added ? "已收藏 ☆" : "已取消收藏")
                        },
                        onNavigate: { startRoute(to: place) },
                        onClose: { withAnimation { store.selectedPlace = nil } })
                        .padding(.horizontal, 16)
                        .padding(.bottom, 96)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: store.selectedPlace?.id)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: showSearch)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: route.isActive)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: recorder.recording)
    }

    private func sideButton(icon: String, color: Color, label: String,
                            action: @escaping () -> Void) -> some View {
        Button {
            haptic()
            action()
        } label: {
            VStack(spacing: 1) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                Text(label).font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(color)
            .frame(width: 50, height: 50)
            .glassCard(radius: 18)
        }
        .buttonStyle(PressStyle())
    }

    private var styleMenu: some View {
        Menu {
            ForEach(MapStyle.allCases, id: \.rawValue) { style in
                Button {
                    haptic()
                    store.style = style
                } label: {
                    if store.style == style {
                        Label(style.rawValue, systemImage: "checkmark")
                    } else {
                        Text(style.rawValue)
                    }
                }
            }
            Divider()
            Toggle(isOn: $store.offlineMode) {
                Label("离线模式", systemImage: "arrow.down.circle")
            }
            Toggle(isOn: $store.showTraffic) {
                Label("实时路况", systemImage: "car")
            }
        } label: {
            Image(systemName: "square.3.layers.3d")
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(KikoTheme.teal)
                .frame(width: 44, height: 44)
                .glassCard(radius: 22)
        }
    }

    // MARK: 搜索面板
    private var searchPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                    TextField("搜地点、店名、地址", text: $keyword)
                        .font(.system(size: 17))
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .onSubmit { submitSearch(keyword) }
                        .onChange(of: keyword) { newValue in
                            search.results = []
                            search.city = location.city
                            search.region = MKCoordinateRegion(center: region.center, latitudinalMeters: 30000, longitudinalMeters: 30000)
                            search.updateQuery(newValue)
                        }
                    if !keyword.isEmpty {
                        Button { keyword = ""; search.suggestions = []; search.results = [] } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 14).frame(height: 50)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                Button("取消") {
                    haptic()
                    searchFocused = false
                    keyword = ""
                    search.suggestions = []
                    search.results = []
                    withAnimation { showSearch = false }
                }
                .font(.system(size: 17, weight: .semibold))
                .buttonStyle(PressStyle())
            }
            .padding(16)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if search.searching {
                        HStack { ProgressView(); Text("搜索中…").foregroundColor(.secondary) }
                            .padding(.horizontal, 20).padding(.vertical, 14)
                    } else if !search.results.isEmpty {
                        ForEach(search.results) { place in
                            Button { pick(place) } label: {
                                resultRow(name: place.name,
                                          sub: [place.category, place.address].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                                          dist: distanceText(from: location.location, to: place))
                            }
                            .buttonStyle(PressStyle())
                        }
                    } else if keyword.isEmpty {
                        if store.saveHistory && !store.searchHistory.isEmpty {
                            HStack {
                                Text("搜索记录").font(.system(size: 15, weight: .bold)).foregroundColor(.secondary)
                                Spacer()
                                Button("清除") { haptic(); store.clearHistory() }
                                    .font(.system(size: 14)).foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 4)
                            ForEach(store.searchHistory, id: \.self) { item in
                                Button { keyword = item; submitSearch(item) } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "clock").foregroundColor(.secondary)
                                        Text(item).foregroundColor(.primary).font(.system(size: 16))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 20).padding(.vertical, 11)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PressStyle())
                            }
                        } else {
                            Text("输入地点名字开始搜索，长按地图也能收藏这里")
                                .font(.system(size: 15)).foregroundColor(.secondary)
                                .padding(.horizontal, 20).padding(.vertical, 16)
                        }
                    } else if let err = search.errorText {
                        Text(err).font(.system(size: 15)).foregroundColor(.secondary)
                            .padding(.horizontal, 20).padding(.vertical, 16)
                    } else {
                        ForEach(search.suggestions, id: \.self) { item in
                            Button {
                                keyword = item.title
                                store.recordSearch(item.title)
                                search.city = location.city
                                search.search(completionItem: item, userLocation: location.location) {}
                            } label: { resultRow(name: item.title, sub: item.subtitle, dist: nil) }
                                .buttonStyle(PressStyle())
                        }
                    }
                }
                .padding(.bottom, 16)
            }
            .frame(maxHeight: 420)
        }
        .solidPanel(radius: 30)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
        .onAppear { searchFocused = true }
    }

    private func resultRow(name: String, sub: String, dist: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 26))
                .foregroundColor(KikoTheme.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 16, weight: .semibold)).foregroundColor(.primary).lineLimit(1)
                if !sub.isEmpty {
                    Text(sub).font(.system(size: 13)).foregroundColor(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if let dist {
                Text(dist).font(.system(size: 13, weight: .semibold)).foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func submitSearch(_ text: String) {
        let k = text.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty else { return }
        haptic()
        store.recordSearch(k)
        search.city = location.city
        search.search(keyword: k, center: region.center, userLocation: location.location) {}
    }

    private func pick(_ place: PlaceItem) {
        haptic()
        searchFocused = false
        withAnimation { showSearch = false }
        store.jump(to: place)
    }

    private func reverseGeocode(_ coord: CLLocationCoordinate2D) {
        let loc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        CLGeocoder().reverseGeocodeLocation(loc) { placemarks, _ in
            DispatchQueue.main.async {
                let p = placemarks?.first
                let name = p?.name ?? p?.thoroughfare ?? "收藏的地点"
                let addr = [p?.locality, p?.subLocality, p?.thoroughfare, p?.subThoroughfare].compactMap { $0 }.joined()
                let place = PlaceItem(name: name, address: addr, coordinate: coord)
                store.selectedPlace = place
                showToast("点收藏把这里存下来")
            }
        }
    }

    // MARK: 底部胶囊导航
    private var bottomNav: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                navItem(icon: "map", label: "地图", index: 0)
                navItem(icon: "web.camera", label: "设备", index: 1)
                navItem(icon: "play.rectangle", label: "视频", index: 2)
                navItem(icon: "person", label: "我的", index: 3)
            }
            .padding(6)
            .background(Color(red: 0.07, green: 0.13, blue: 0.16).opacity(0.92),
                        in: RoundedRectangle(cornerRadius: 34, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.28), radius: 24, x: 0, y: 12)

            Button {
                haptic(.medium)
                withAnimation { tab = 0; showSearch = true }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 62, height: 62)
                    .background(LinearGradient(colors: [KikoTheme.mint, KikoTheme.teal],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
                    .shadow(color: Color(red: 0.02, green: 0.6, blue: 0.65).opacity(0.45), radius: 18, x: 0, y: 9)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.bottom, 14)
    }

    private func navItem(icon: String, label: String, index: Int) -> some View {
        Button {
            haptic()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { tab = index }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: tab == index ? icon + ".fill" : icon)
                    .font(.system(size: 21, weight: .semibold))
                Text(label).font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(tab == index ? Color(red: 0.05, green: 0.16, blue: 0.18) : Color.white.opacity(0.65))
            .frame(width: 60, height: 54)
            .background {
                if tab == index {
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.62, green: 0.98, blue: 0.85), Color(red: 0.45, green: 0.9, blue: 0.95)],
                                             startPoint: .leading, endPoint: .trailing))
                        .shadow(color: Color(red: 0.2, green: 0.9, blue: 0.75).opacity(0.4), radius: 10, x: 0, y: 4)
                        .matchedGeometryEffect(id: "navHighlight", in: navNamespace)
                }
            }
        }
        .buttonStyle(PressStyle())
    }
}
