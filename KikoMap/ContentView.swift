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
    /// 卡片底：实色半透明代替毛玻璃（XS Max 上 blur 是掉帧大户，实色几乎同观感）
    func glassCard(radius: CGFloat = 26) -> some View {
        self
            .background(Color(.systemBackground).opacity(0.94),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.white.opacity(0.55), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.10), radius: 8, x: 0, y: 4)
    }

    /// 大面板实底（搜索面板等）
    func solidPanel(radius: CGFloat = 30) -> some View {
        self
            .background(Color(.systemBackground).opacity(0.97),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 5)
    }
}

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var location = LocationManager()
    @StateObject private var search = SearchModel()
    @StateObject private var route = RouteModel()
    @StateObject private var recorder = TrackRecorder()
    @StateObject private var offlineManager = OfflineTileManager()
    @StateObject private var weather = WeatherService()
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
    @State private var showWeather = false
    @State private var showParking = false
    @State private var showFamily = false
    @State private var nearbyCategory: NearbyCategory?
    @State private var showNearbyList = false
    @State private var measuring = false
    @State private var measurePoints: [CLLocationCoordinate2D] = []
    @State private var resetHeadingToken = 0
    @State private var shareText: String?
    @State private var showShare = false
    @State private var displayTrack: TrackRecord?
    @State private var showTools = false // 功能按钮默认收起成顶部悬浮按钮
    @State private var showNearbyChips = false // 周边分类默认隐藏，功能菜单里点「周边」才出现
    @State private var showInfoDetail = false // 左下小胶囊展开详情
    @State private var mapHeading: Double = 0 // 地图相机朝向，指南针指针随之转
    @State private var followHeadingMode = false // 长按指南针切换：地图随手机方向转
    @FocusState private var searchFocused: Bool
    @Namespace private var navNamespace

    /// 导航中：界面清屏，只留顶部提示卡 + 地图路线 + 定位钮 + 结束按钮
    private var navigating: Bool { route.state == .navigating }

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
            // 导航中清屏、搜索时给结果腾地方：底部导航都滑下去隐藏
            if !navigating, !(tab == 0 && (showSearch || searchFocused)) {
                bottomNav
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let toast {
                Text(toast)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .padding(.bottom, 108)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: tab)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: navigating)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: showSearch)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: searchFocused)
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
        .onChange(of: route.state) { _ in
            updateBackgroundLocation()
            if navigating {
                showTools = false
                showNearbyChips = false
                showSearch = false
                showInfoDetail = false
            }
        }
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
        .sheet(isPresented: $showWeather) {
            WeatherSheet(weather: weather, city: location.city,
                         coordinate: location.location?.coordinate)
        }
        .sheet(isPresented: $showParking) {
            ParkingSheet(currentLocation: location.location,
                         onNavigate: { place in startRoute(to: place) },
                         onToast: showToast)
                .environmentObject(store)
        }
        .sheet(isPresented: $showFamily) {
            FamilyLocationSheet(currentLocation: location.location, currentCity: location.city,
                                onPick: { place in store.jump(to: place) },
                                onNavigate: { place in startRoute(to: place) },
                                onToast: showToast)
                .environmentObject(store)
        }
        .sheet(isPresented: $showShare) {
            if let shareText { ShareSheet(items: [shareText]) }
        }
        .task(id: weatherTaskKey) {
            if let loc = location.location {
                weather.refresh(coordinate: loc.coordinate)
            }
        }
    }

    private var weatherTaskKey: String {
        guard let loc = location.location else { return "no-location" }
        // 坐标约 1 公里粒度变化才触发，服务内部还有 3 公里/30 分钟缓存
        return "\(Int(loc.coordinate.latitude * 100))_\(Int(loc.coordinate.longitude * 100))"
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
                locationManager: location,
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
                followUser: route.state == .navigating,
                headingFollow: followHeadingMode,
                parkingPlace: store.parkingRecord?.place,
                measuring: measuring,
                measurePoints: measurePoints,
                onMapTap: { coord in
                    if measuring { measurePoints.append(coord) }
                },
                resetHeadingToken: resetHeadingToken,
                onCameraHeadingChange: { heading in
                    // 朝向变化 ≥2 度才刷新界面（指南针指针够顺，又不拖 XS Max）
                    let diff = abs(heading - mapHeading)
                    if min(diff, 360 - diff) > 2 { mapHeading = heading }
                }
            )
            .ignoresSafeArea()

            // 顶部只留搜索栏 + 图层按钮，城市名并入搜索栏（导航中整块隐藏）
            if !navigating {
            VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    haptic()
                    withAnimation { showSearch = true }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(KikoTheme.teal)
                        Text(location.city.map { "\($0) · 搜地点、店名" } ?? "搜地点、店名、地址")
                            .font(.system(size: 15))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        if store.offlineMode {
                            Text("离线")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.orange, in: Capsule())
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).frame(height: 44)
                    .glassCard(radius: 22)
                }
                .buttonStyle(PressStyle())
                styleMenu
            }
            .padding(.horizontal, 16)

            // 限行只在今天真的限行时才出现，平时不占地方
            if let status = restrictionStatus(settings: store.restriction, plate: store.licensePlate),
               status.isRestrictedToday {
                RestrictionCapsule(status: status)
                    .padding(.horizontal, 16)
                    .allowsHitTesting(false)
            }

            // 周边快捷分类：默认隐藏，功能菜单点「周边」才出现
            if showNearbyChips {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(NearbyCategory.all) { category in
                        Button {
                            searchNearby(category)
                        } label: {
                            HStack(spacing: 5) {
                                if search.searching, nearbyCategory?.id == category.id {
                                    ProgressView().scaleEffect(0.75)
                                } else {
                                    Image(systemName: category.icon)
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                Text(category.title)
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundColor(nearbyCategory?.id == category.id ? .white : KikoTheme.ink)
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(
                                nearbyCategory?.id == category.id
                                    ? AnyShapeStyle(KikoTheme.primaryGradient)
                                    : AnyShapeStyle(Color(.systemBackground).opacity(0.94)),
                                in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.08), radius: 5, x: 0, y: 2)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
            // 必须固定高度：不设的话横向 ScrollView 会在 VStack 里撑满全屏，
            // 透明盖住地图把拖动全吞掉（地图滑不动的根因）
            .frame(height: 38)
            .transition(.move(edge: .top).combined(with: .opacity))
            }
            }
            .padding(.top, 8)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: showNearbyChips)
            .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 导航中：顶部只留一条紧凑提示卡（下一步 + 剩余，点开看步骤）
            if navigating {
                NavigationTopCard(route: route, speedKmh: location.speedKmh)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 左下角一个小胶囊：速度 + 天气，点开才看海拔/指南针/天气详情
            if !showSearch, !route.isActive, store.selectedPlace == nil, !measuring, !showNearbyList {
                InfoCapsuleView(location: location, weather: weather,
                                showDetail: $showInfoDetail,
                                onWeatherDetail: { showWeather = true })
                    .equatable()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.leading, 12)
                    .padding(.bottom, 104)
            }

            // 右下角：常驻小指南针（点按回正北方，长按切换跟随朝向）+ 定位小圆钮
            // 导航清屏时也保留，方便看方向
            VStack(spacing: 10) {
                CompassButton(location: location,
                              mapHeading: mapHeading,
                              followMode: followHeadingMode || navigating,
                              onTap: {
                                  haptic()
                                  followHeadingMode = false
                                  resetHeadingToken += 1
                              },
                              onLongPress: {
                                  haptic(.medium)
                                  if navigating {
                                      showToast("导航中已在跟随朝向")
                                  } else {
                                      followHeadingMode.toggle()
                                      if followHeadingMode, !location.authorized { location.request() }
                                      showToast(followHeadingMode ? "已开启跟随朝向，地图随手机方向转" : "已关闭跟随朝向")
                                  }
                              })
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 12)
            .padding(.bottom, navigating ? 84 : 104)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: navigating)

            // 功能按钮收进顶部空白处的一个悬浮按钮，默认收起不挡地图（导航中隐藏）
            if !navigating {
                toolsCluster
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 64)
                    .padding(.trailing, 12)
                    .transition(.opacity)
            }

            // 轨迹记录中 / 查看轨迹提示条
            if !navigating, recorder.recording || displayTrack != nil {
                VStack {
                    Spacer().allowsHitTesting(false)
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
            if !showSearch, !search.results.isEmpty, !route.isActive, !showNearbyList, !measuring {
                VStack {
                    Spacer().allowsHitTesting(false)
                    Button {
                        haptic()
                        search.results = []
                        nearbyCategory = nil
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

            // 底部卡片：测距 > 路线 > 商家详情 > 周边列表
            if measuring, !navigating, !showSearch {
                VStack {
                    Spacer().allowsHitTesting(false)
                    MeasurePanel(points: measurePoints,
                                 onUndo: { if !measurePoints.isEmpty { measurePoints.removeLast() } },
                                 onClear: { measurePoints = [] },
                                 onExit: { toggleMeasuring() })
                        .padding(.horizontal, 16)
                        .padding(.bottom, 96)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if navigating, !showSearch {
                VStack {
                    Spacer().allowsHitTesting(false)
                    NavigationBottomBar(route: route, onEnd: { route.end() })
                        .padding(.horizontal, 12)
                        .padding(.bottom, 18)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if route.isActive, !showSearch {
                VStack {
                    Spacer().allowsHitTesting(false)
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
                    Spacer().allowsHitTesting(false)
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
            if showNearbyList, !showSearch, !route.isActive, store.selectedPlace == nil, !measuring {
                VStack {
                    Spacer().allowsHitTesting(false)
                    nearbyListPanel
                        .padding(.horizontal, 16)
                        .padding(.bottom, 96)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: store.selectedPlace?.id)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: showSearch)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: route.isActive)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: navigating)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: recorder.recording)
    }

    private var nearbyListPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: nearbyCategory?.icon ?? "mappin.circle.fill")
                    .foregroundColor(KikoTheme.teal)
                Text(nearbyCategory.map { "附近\($0.title)" } ?? "附近地点")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(KikoTheme.ink)
                if search.searching {
                    ProgressView().scaleEffect(0.8)
                }
                Spacer()
                Button {
                    haptic()
                    showNearbyList = false
                    search.results = []
                    nearbyCategory = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(PressStyle())
            }
            if search.searching {
                Text("正在找附近的\(nearbyCategory?.title ?? "地点")…")
                    .font(.system(size: 15)).foregroundColor(.secondary)
                    .padding(.vertical, 12)
            } else if let error = search.errorText {
                Text(error).font(.system(size: 15)).foregroundColor(.secondary)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(search.results) { place in
                            Button {
                                haptic()
                                store.jump(to: place)
                            } label: {
                                HStack(spacing: 11) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 24))
                                        .foregroundColor(KikoTheme.blue)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(place.name)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundColor(KikoTheme.ink).lineLimit(1)
                                        if !place.address.isEmpty {
                                            Text(place.address)
                                                .font(.system(size: 13)).foregroundColor(.secondary).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if let dist = distanceText(from: location.location, to: place) {
                                        Text(dist)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(KikoTheme.teal)
                                    }
                                }
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                            if place.id != search.results.last?.id {
                                Divider().padding(.leading, 35)
                            }
                        }
                    }
                }
                .frame(maxHeight: 250)
            }
        }
        .padding(16)
        .glassCard(radius: 28)
    }

    private func searchNearby(_ category: NearbyCategory) {
        haptic()
        withAnimation { showNearbyChips = false }
        guard !search.searching else { return }
        nearbyCategory = category
        showNearbyList = true
        store.selectedPlace = nil
        search.city = location.city
        // 以当前地图中心为圆心（刚定位时就是你附近，挪过地图就搜挪到的地方）
        search.searchNearby(category: category, center: region.center,
                            userLocation: location.location) {}
    }

    private func toggleMeasuring() {
        haptic(.medium)
        measuring.toggle()
        if measuring {
            store.selectedPlace = nil
            showNearbyList = false
            showToast("测距模式：点地图选点")
        } else {
            measurePoints = []
        }
    }

    private func shareCurrentLocation() {
        guard let loc = location.location else {
            showToast("还没定位到，先开定位")
            location.request()
            return
        }
        shareText = locationShareText(name: "我的位置",
                                      address: location.city.map { "\($0)附近" } ?? "",
                                      coordinate: loc.coordinate)
        showShare = true
    }

    // 顶部悬浮「功能」按钮：默认收起，点开向下展开一列小按钮，再点收起。
    // 容器只占按钮实际大小，不撑屏、不拦截地图手势。
    private var toolsCluster: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Button {
                haptic()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
                    showTools.toggle()
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    VStack(spacing: 0) {
                        Image(systemName: showTools ? "xmark" : "square.grid.2x2.fill")
                            .font(.system(size: 18, weight: .bold))
                        Text("功能").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .frame(width: 50, height: 50)
                    .background(KikoTheme.primaryGradient, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                    .shadow(color: KikoTheme.teal.opacity(0.40), radius: 7, x: 0, y: 3)
                    // 测距进行中：收起状态也给红点提示
                    if measuring {
                        Circle().fill(Color.red)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .offset(x: 1, y: -1)
                    }
                }
            }
            .buttonStyle(PressStyle())

            if showTools {
                VStack(alignment: .trailing, spacing: 6) {
                    toolButton(icon: "fork.knife", color: KikoTheme.teal,
                               label: showNearbyChips ? "收起周边" : "周边") {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            showNearbyChips.toggle()
                        }
                    }
                    toolButton(icon: "star.fill", color: .orange, label: "收藏") {
                        showFavorites = true
                    }
                    toolButton(icon: recorder.recording ? "stop.circle.fill" : "record.circle",
                               color: recorder.recording ? .red : KikoTheme.teal,
                               label: "轨迹") {
                        showTracks = true
                    }
                    toolButton(icon: "arrow.down.circle.fill", color: KikoTheme.blue, label: "离线") {
                        showOffline = true
                    }
                    toolButton(icon: "p.circle.fill",
                               color: store.parkingRecord == nil ? KikoTheme.teal : .blue,
                               label: "停车") {
                        showParking = true
                    }
                    toolButton(icon: "ruler", color: measuring ? .red : KikoTheme.teal,
                               label: measuring ? "退出测距" : "测距") {
                        toggleMeasuring()
                    }
                    toolButton(icon: "person.2.fill", color: KikoTheme.teal, label: "家人") {
                        showFamily = true
                    }
                    toolButton(icon: "square.and.arrow.up", color: KikoTheme.teal, label: "分享") {
                        shareCurrentLocation()
                    }
                }
                .transition(.scale(scale: 0.6, anchor: .topTrailing)
                    .combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.78), value: showTools)
    }

    private func toolButton(icon: String, color: Color, label: String,
                            action: @escaping () -> Void) -> some View {
        Button {
            haptic()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
                showTools = false
            }
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(label).font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(color)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .glassCard(radius: 19)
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
            ZStack(alignment: .topTrailing) {
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(KikoTheme.teal)
                    .frame(width: 44, height: 44)
                    .glassCard(radius: 22)
                if store.showTraffic {
                    Circle().fill(Color.orange)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: 2, y: -2)
                }
            }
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
        .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 5)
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
            .foregroundColor(tab == index ? Color.white : Color.white.opacity(0.65))
            .frame(width: 60, height: 54)
            .background {
                if tab == index {
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .fill(KikoTheme.primaryGradient)
                        .shadow(color: KikoTheme.mint.opacity(0.40), radius: 6, x: 0, y: 3)
                        .matchedGeometryEffect(id: "navHighlight", in: navNamespace)
                }
            }
        }
        .buttonStyle(PressStyle())
    }
}

/// 左下小胶囊：平时只有速度+天气温度，点开展开海拔/指南针/天气。
/// 独立小视图 + Equatable：定位/朝向高频回调只刷新它自己，不拖整个地图页重绘。
struct InfoCapsuleView: View, Equatable {
    @ObservedObject var location: LocationManager
    @ObservedObject var weather: WeatherService
    @Binding var showDetail: Bool
    var onWeatherDetail: () -> Void

    static func == (lhs: InfoCapsuleView, rhs: InfoCapsuleView) -> Bool {
        lhs.showDetail == rhs.showDetail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showDetail {
                VStack(alignment: .leading, spacing: 7) {
                    if let altitude = location.altitude {
                        infoRow(icon: "mountain.2.fill", text: "海拔 \(Int(altitude.rounded())) 米")
                    }
                    infoRow(icon: "safari.fill",
                            text: location.headingDegrees.map {
                                "\(headingDirectionText($0)) \(Int($0.rounded()))°"
                            } ?? "指南针暂无数据")
                    if let snap = weather.snapshot {
                        let info = weatherDescription(code: snap.weatherCode, isDay: snap.isDay)
                        let range = (snap.todayMin != nil && snap.todayMax != nil)
                            ? " \(Int(snap.todayMin!.rounded()))°~\(Int(snap.todayMax!.rounded()))°" : ""
                        infoRow(icon: info.icon, text: "\(info.text)\(range)")
                    }
                    Button {
                        haptic()
                        showDetail = false
                        onWeatherDetail()
                    } label: {
                        Text("天气详情")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(KikoTheme.primaryGradient, in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
                .padding(12)
                .glassCard(radius: 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Button {
                haptic()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    showDetail.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text("\(Int(location.speedKmh.rounded()))")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundColor(KikoTheme.ink)
                    Text("km/h").font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    if let snap = weather.snapshot {
                        Divider().frame(height: 16)
                        Image(systemName: weatherDescription(code: snap.weatherCode, isDay: snap.isDay).icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.orange)
                        Text("\(Int(snap.temperature.rounded()))°")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundColor(KikoTheme.ink)
                    }
                }
                .padding(.horizontal, 13).frame(height: 40)
                .glassCard(radius: 20)
            }
            .buttonStyle(PressStyle())
        }
    }

    private func infoRow(icon: String, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(KikoTheme.teal)
                .frame(width: 18)
            Text(text).font(.system(size: 14, weight: .semibold))
                .foregroundColor(KikoTheme.ink)
        }
    }
}

/// 常驻小指南针：红白指针指北（随地图朝向转），下方小字显示当前方向。
/// 独立小视图观察定位朝向（已节流），不拖整个地图页重绘。
/// 点按回正北方，长按切换跟随朝向（由父视图处理）。
struct CompassButton: View {
    @ObservedObject var location: LocationManager
    var mapHeading: Double
    var followMode: Bool
    var onTap: () -> Void
    var onLongPress: () -> Void
    @State private var pressed = false
    @State private var longPressFiredAt: Date?

    var body: some View {
        VStack(spacing: 1) {
            ZStack {
                Circle()
                    .stroke(followMode ? KikoTheme.teal.opacity(0.55) : Color.primary.opacity(0.12),
                            lineWidth: followMode ? 2 : 1)
                    .frame(width: 34, height: 34)
                // 红端指北：地图转了多少，指针反着转多少，始终指向真正的北
                VStack(spacing: 0) {
                    Image(systemName: "arrowtriangle.up.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.red)
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary.opacity(0.7))
                }
                .rotationEffect(.degrees(-mapHeading))
                .animation(.easeOut(duration: 0.2), value: mapHeading)
                Text("北")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.red)
                    .offset(y: -21)
                    .rotationEffect(.degrees(-mapHeading))
                    .animation(.easeOut(duration: 0.2), value: mapHeading)
            }
            .frame(height: 38)
            Text(location.headingDegrees.map {
                    "\(headingDirectionText($0)) \(Int($0.rounded()))°"
                 } ?? "指南针")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(followMode ? KikoTheme.teal : .secondary)
                .lineLimit(1)
        }
        .frame(width: 52)
        .padding(.vertical, 5)
        .glassCard(radius: 18)
        .scaleEffect(pressed ? 0.95 : 1)
        .opacity(pressed ? 0.85 : 1)
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: pressed)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        // 点按回正、长按切换跟随：长按触发后吞掉随后的点按，避免两个都执行
        .onLongPressGesture(minimumDuration: 0.5, pressing: { pressing in
            pressed = pressing
        }, perform: {
            longPressFiredAt = Date()
            onLongPress()
        })
        .onTapGesture {
            if let fired = longPressFiredAt, Date().timeIntervalSince(fired) < 0.6 { return }
            onTap()
        }
        .accessibilityLabel("指南针，点按回正北方，长按切换跟随朝向")
    }
}
