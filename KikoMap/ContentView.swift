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
    func glassCard(radius: CGFloat = 26) -> some View {
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.white.opacity(0.55), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.12), radius: 22, x: 0, y: 10)
    }
}

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var location = LocationManager()
    @StateObject private var search = SearchModel()
    @State private var tab: Int = 0 // 0 地图 1 设备 2 视频 3 我的
    @State private var showSearch = false
    @State private var keyword = ""
    @State private var center = CLLocationCoordinate2D(latitude: 22.817, longitude: 108.366)
    @State private var locateToken = 0
    @State private var toast: String?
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
                })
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
        .onAppear { location.request() }
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if toast == text { toast = nil }
        }
    }

    // MARK: 地图页
    private var mapPage: some View {
        ZStack(alignment: .top) {
            MapViewRepresentable(store: store, userLocation: location.location, onLongPress: { coord in
                reverseGeocode(coord)
            }, centerCoordinate: $center, locateToken: locateToken)
            .ignoresSafeArea()

            // 顶部城市胶囊
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill").font(.system(size: 13, weight: .bold))
                    Text(location.city ?? (location.authorized ? "定位中…" : "未定位"))
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.primary)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .glassCard(radius: 20)
                Spacer()
                Button {
                    haptic()
                    if location.authorized { locateToken += 1 } else { location.request() }
                } label: {
                    Image(systemName: "location.circle.fill")
                        .font(.system(size: 21))
                        .foregroundColor(Color(red: 0.04, green: 0.52, blue: 1))
                        .frame(width: 44, height: 44)
                        .glassCard(radius: 22)
                }
                .buttonStyle(PressStyle())
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if showSearch { searchPanel }

            if let place = store.selectedPlace, !showSearch {
                VStack {
                    Spacer()
                    placeCard(place)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 96)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: store.selectedPlace?.id)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: showSearch)
    }

    private func placeCard(_ place: PlaceItem) -> some View {
        let fav = store.isFavorite(place)
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(red: 0.1, green: 0.65, blue: 1), Color(red: 0.05, green: 0.4, blue: 0.95)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 52, height: 52)
                Image(systemName: "mappin").font(.system(size: 23, weight: .semibold)).foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(place.name).font(.system(size: 18, weight: .bold)).lineLimit(1)
                Text(place.address.isEmpty ? "暂无地址" : place.address)
                    .font(.system(size: 14)).foregroundColor(.secondary).lineLimit(1)
                if let d = distanceText(from: location.location, to: place) {
                    Text("距你 \(d)").font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(red: 0.04, green: 0.52, blue: 1))
                }
            }
            Spacer()
            Button {
                let added = store.toggleFavorite(place)
                haptic(added ? .medium : .light)
                showToast(added ? "已收藏 ☆" : "已取消收藏")
            } label: {
                Image(systemName: fav ? "star.fill" : "star")
                    .font(.system(size: 24))
                    .foregroundColor(fav ? .orange : .secondary)
                    .frame(width: 48, height: 48)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(PressStyle())
            Button {
                haptic()
                withAnimation { store.selectedPlace = nil }
            } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(PressStyle())
        }
        .padding(16)
        .glassCard(radius: 28)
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
                            search.region = MKCoordinateRegion(center: center, latitudinalMeters: 30000, longitudinalMeters: 30000)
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
                    withAnimation { showSearch = false }
                }
                .font(.system(size: 17, weight: .semibold))
                .buttonStyle(PressStyle())
            }
            .padding(16)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if search.searching {
                        HStack { ProgressView(); Text("搜索中…").foregroundColor(.secondary) }
                            .padding(.horizontal, 20).padding(.vertical, 14)
                    } else if !search.results.isEmpty {
                        ForEach(search.results) { place in
                            Button { pick(place) } label: { resultRow(name: place.name, sub: place.address, dist: distanceText(from: location.location, to: place)) }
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
        .glassCard(radius: 30)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
        .onAppear { searchFocused = true }
    }

    private func resultRow(name: String, sub: String, dist: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 26))
                .foregroundColor(Color(red: 0.04, green: 0.52, blue: 1))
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
        search.search(keyword: k, center: center, userLocation: location.location) {}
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
                showToast("点 ☆ 收藏这里")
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
                    .background(LinearGradient(colors: [Color(red: 0.05, green: 0.78, blue: 0.62), Color(red: 0.02, green: 0.55, blue: 0.75)],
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
