import SwiftUI
import MapKit
import CoreLocation

/// 主题色入口：mint/teal/blue/primaryGradient 跟随「我的」页选的主题颜色。
/// 计算属性每次读取当前主题；AppStore.theme 是 @Published，
/// 观察 store 的页面（地图/我的/设备等）切换时整页刷新，子视图随之更新。
enum KikoTheme {
    static var mint: Color { ThemeColor.current.primary }
    static var teal: Color { ThemeColor.current.secondary }
    static let ink = Color(red: 0.07, green: 0.16, blue: 0.18)
    static var blue: Color { ThemeColor.current.secondary }
    static var primaryGradient: LinearGradient { ThemeColor.current.gradient }
}

/// 主按钮：主题渐变
struct PrimaryButton: View {
    var title: String
    var icon: String? = nil
    var action: () -> Void
    var body: some View {
        Button {
            haptic(.medium)
            action()
        } label: {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 16, weight: .bold)) }
                Text(title).font(.system(size: 16, weight: .bold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(KikoTheme.primaryGradient,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: KikoTheme.mint.opacity(0.35), radius: 7, x: 0, y: 3)
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - 测速小仪表

struct SpeedBadge: View {
    var speedKmh: Double
    var altitude: Double? = nil
    var body: some View {
        VStack(spacing: 0) {
            Text("\(Int(speedKmh.rounded()))")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundColor(KikoTheme.ink)
            Text("km/h")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
            if let altitude {
                Text("海拔 \(Int(altitude.rounded())) 米")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(KikoTheme.teal)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 7)
        .frame(minWidth: 76)
        .glassCard(radius: 20)
    }
}

// MARK: - 商家详情卡

struct PlaceDetailCard: View {
    var place: PlaceItem
    var distance: String?
    var isFavorite: Bool
    var onToggleFavorite: () -> Void
    var onNavigate: () -> Void
    var onClose: () -> Void
    @State private var showShare = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 13) {
                ZStack {
                    Circle().fill(LinearGradient(
                        colors: [Color(red: 0.1, green: 0.65, blue: 1), Color(red: 0.05, green: 0.4, blue: 0.95)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 50, height: 50)
                    Image(systemName: "mappin").font(.system(size: 22, weight: .semibold)).foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.name).font(.system(size: 18, weight: .bold)).lineLimit(2)
                    HStack(spacing: 6) {
                        if let category = place.category {
                            Text(category)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(KikoTheme.teal)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(KikoTheme.mint.opacity(0.16), in: Capsule())
                        }
                        if let distance {
                            Text("距你 \(distance)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(KikoTheme.blue)
                        }
                    }
                    Text(place.address.isEmpty ? "暂无地址" : place.address)
                        .font(.system(size: 14)).foregroundColor(.secondary).lineLimit(2)
                }
                Spacer()
                Button {
                    haptic()
                    onClose()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(PressStyle())
            }

            HStack(spacing: 10) {
                PrimaryButton(title: "导航", icon: "location.north.fill", action: onNavigate)
                Button {
                    haptic(isFavorite ? .light : .medium)
                    onToggleFavorite()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                        Text(isFavorite ? "已收藏" : "收藏")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(isFavorite ? .orange : KikoTheme.ink)
                    .frame(width: 104, height: 50)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(PressStyle())
                Button {
                    haptic()
                    showShare = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(KikoTheme.teal)
                        .frame(width: 50, height: 50)
                        .background(KikoTheme.mint.opacity(0.16),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(PressStyle())
                if let phone = place.phone, !phone.isEmpty {
                    Button {
                        haptic()
                        call(phone)
                    } label: {
                        Image(systemName: "phone.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(KikoTheme.teal)
                            .frame(width: 50, height: 50)
                            .background(KikoTheme.mint.opacity(0.16),
                                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            if let phone = place.phone, !phone.isEmpty {
                Text("电话 \(phone)").font(.system(size: 13)).foregroundColor(.secondary)
            }
        }
        .padding(16)
        .glassCard(radius: 28)
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [locationShareText(name: place.name, address: place.address,
                                                 coordinate: place.coordinate)])
        }
    }

    private func call(_ phone: String) {
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        if let url = URL(string: "tel://\(digits)") {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - 路线面板

struct RoutePanel: View {
    @ObservedObject var route: RouteModel
    var onTransportChange: (TransportMode) -> Void
    var onStart: () -> Void
    var onEnd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 标题行
            HStack(spacing: 10) {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(KikoTheme.primaryGradient, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.destination?.name ?? "")
                        .font(.system(size: 17, weight: .bold)).lineLimit(1)
                    if route.state == .navigating {
                        Text("剩余 \(formatDistance(route.remainingDistance))")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(KikoTheme.blue)
                    } else if !route.summaryText.isEmpty {
                        Text(route.summaryText)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(KikoTheme.blue)
                    }
                }
                Spacer()
                Button {
                    haptic()
                    onEnd()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(PressStyle())
            }

            if route.state == .navigating {
                Text(route.currentInstruction)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(KikoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } else if route.state == .arrived {
                Text("已到达目的地 🎉")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(KikoTheme.teal)
            } else {
                // 出行方式
                HStack(spacing: 8) {
                    ForEach(TransportMode.allCases) { mode in
                        Button {
                            haptic()
                            onTransportChange(mode)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: mode.icon).font(.system(size: 14, weight: .semibold))
                                Text(mode.rawValue).font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundColor(route.transport == mode ? .white : KikoTheme.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(
                                route.transport == mode
                                    ? AnyShapeStyle(KikoTheme.primaryGradient)
                                    : AnyShapeStyle(Color.primary.opacity(0.06)),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(PressStyle())
                    }
                }

                if route.state == .planning {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在算路线…").foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                } else if let error = route.errorText {
                    Text(error)
                        .font(.system(size: 15))
                        .foregroundColor(.secondary)
                        .padding(.vertical, 4)
                } else if !route.steps.isEmpty {
                    stepsList
                }
            }

            // 底部按钮
            if route.state == .preview, route.route != nil {
                PrimaryButton(title: "开始导航", icon: "play.fill", action: onStart)
            } else if route.state == .navigating {
                Button {
                    haptic(.medium)
                    onEnd()
                } label: {
                    Text("结束导航")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color(red: 0.88, green: 0.19, blue: 0.19),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(PressStyle())
            } else if route.state == .arrived {
                PrimaryButton(title: "完成", icon: "checkmark", action: onEnd)
            }
        }
        .padding(16)
        .glassCard(radius: 28)
    }

    private var stepsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(route.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 2) {
                            Image(systemName: index == route.steps.count - 1 ? "flag.fill" : "arrow.turn.up.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(KikoTheme.teal)
                                .frame(width: 26, height: 26)
                                .background(KikoTheme.mint.opacity(0.16), in: Circle())
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.instructions.isEmpty ? "继续前行" : step.instructions)
                                .font(.system(size: 15))
                                .foregroundColor(KikoTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if step.distance > 0 {
                                Text(formatDistance(step.distance))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 7)
                    if index < route.steps.count - 1 {
                        Divider().padding(.leading, 36)
                    }
                }
                if let notices = route.route?.advisoryNotices, !notices.isEmpty {
                    ForEach(notices, id: \.self) { notice in
                        Text(notice)
                            .font(.system(size: 13))
                            .foregroundColor(.orange)
                            .padding(.top, 8)
                    }
                }
            }
        }
        .frame(maxHeight: 190)
    }
}


// MARK: - 导航中紧凑界面（清屏：只留顶部提示卡 + 底部结束条）

/// 剩余时间估算：按剩余距离占全程比例折算
private func remainingTimeText(route: RouteModel) -> String {
    guard let r = route.route, r.distance > 0 else { return "" }
    let ratio = min(max(route.remainingDistance / r.distance, 0), 1)
    let mins = Int((r.expectedTravelTime * ratio / 60).rounded())
    if mins < 1 { return "即将到达" }
    return mins < 60 ? "约 \(mins) 分钟" : "约 \(mins / 60) 小时 \(mins % 60) 分钟"
}

/// 导航中顶部提示卡：下一步方向 + 剩余公里/时间 + 速度小字，默认紧凑一条，点开看步骤
struct NavigationTopCard: View {
    @ObservedObject var route: RouteModel
    var speedKmh: Double
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                haptic()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.turn.up.right")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 46, height: 46)
                        .background(KikoTheme.primaryGradient,
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(route.currentInstruction)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(KikoTheme.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("剩余 \(formatDistance(route.remainingDistance)) · \(remainingTimeText(route: route)) · \(Int(speedKmh.rounded())) km/h")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(KikoTheme.teal)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())

            if expanded {
                Divider().padding(.horizontal, 12)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(route.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: index == route.steps.count - 1 ? "flag.fill" : "arrow.turn.up.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(index == route.currentStepIndex ? .white : KikoTheme.teal)
                                    .frame(width: 26, height: 26)
                                    .background(index == route.currentStepIndex
                                                ? AnyShapeStyle(KikoTheme.primaryGradient)
                                                : AnyShapeStyle(KikoTheme.mint.opacity(0.16)),
                                                in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.instructions.isEmpty ? "继续前行" : step.instructions)
                                        .font(.system(size: 15,
                                                      weight: index == route.currentStepIndex ? .bold : .regular))
                                        .foregroundColor(index < route.currentStepIndex
                                                         ? .secondary : KikoTheme.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if step.distance > 0 {
                                        Text(formatDistance(step.distance))
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.vertical, 7)
                            if index < route.steps.count - 1 {
                                Divider().padding(.leading, 36)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 230)
                .transition(.opacity)
            }
        }
        .glassCard(radius: 24)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: expanded)
    }
}

/// 导航中底部紧凑条：目的地 + 剩余，右边一个小「结束导航」按钮（不再占半屏大红条）
struct NavigationBottomBar: View {
    @ObservedObject var route: RouteModel
    var onEnd: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(route.destination?.name ?? "")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(KikoTheme.ink)
                    .lineLimit(1)
                Text("剩余 \(formatDistance(route.remainingDistance)) · \(remainingTimeText(route: route))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                haptic(.medium)
                onEnd()
            } label: {
                Text("结束导航")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 42)
                    .background(Color(red: 0.88, green: 0.19, blue: 0.19),
                                in: Capsule())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard(radius: 24)
    }
}

// MARK: - 收藏 / 最近去过

struct FavoritesRecentsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0   // 0 收藏 1 最近
    @State private var sharePlace: PlaceItem?
    var onPick: (PlaceItem) -> Void
    var onNavigate: (PlaceItem) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Picker("", selection: $tab) {
                    Text("我的收藏").tag(0)
                    Text("最近去过").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
                .padding(.top, 14)

                ScrollView {
                    LazyVStack(spacing: 12) {
                        if tab == 0 {
                            if store.favorites.isEmpty {
                                emptyView(icon: "star.slash", text: "还没有收藏",
                                          sub: "搜索商家后点收藏，或长按地图收藏这里")
                            }
                            ForEach(store.favorites) { place in
                                row(place, icon: "star.fill", color: .orange, time: nil) {
                                    store.removeFavorite(place)
                                }
                            }
                        } else {
                            if store.recents.isEmpty {
                                emptyView(icon: "clock.arrow.circlepath", text: "还没有去过的地方",
                                          sub: "导航过或点开过的商家会出现在这里")
                            } else {
                                HStack {
                                    Text("共 \(store.recents.count) 条").font(.system(size: 13)).foregroundColor(.secondary)
                                    Spacer()
                                    Button("清空") {
                                        haptic(.medium)
                                        store.clearRecents()
                                    }
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.red.opacity(0.85))
                                }
                            }
                            ForEach(store.recents) { place in
                                row(place, icon: "clock.fill", color: .purple, time: place.createdAt) {
                                    store.removeRecent(place)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
                }
            }
            .background(LinearGradient(
                colors: [Color(red: 0.93, green: 0.98, blue: 0.96), Color(red: 0.95, green: 0.97, blue: 0.99)],
                startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle(tab == 0 ? "我的收藏" : "最近去过")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func emptyView(icon: String, text: String, sub: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 30)).foregroundColor(.secondary.opacity(0.6))
            Text(text).font(.system(size: 16, weight: .semibold))
            Text(sub).font(.system(size: 14)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .glassCard(radius: 26)
    }

    private func row(_ place: PlaceItem, icon: String, color: Color, time: Date?,
                     onDelete: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button {
                haptic()
                dismiss()
                onPick(place)
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(LinearGradient(colors: [color, color.opacity(0.75)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 46, height: 46)
                        Image(systemName: icon).foregroundColor(.white).font(.system(size: 19))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).font(.system(size: 16, weight: .semibold))
                            .foregroundColor(KikoTheme.ink).lineLimit(1)
                        if !place.address.isEmpty {
                            Text(place.address).font(.system(size: 13))
                                .foregroundColor(.secondary).lineLimit(1)
                        }
                        if let time {
                            Text(relativeTimeText(time)).font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())

            Button {
                haptic(.medium)
                dismiss()
                onNavigate(place)
            } label: {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 42, height: 42)
                    .background(KikoTheme.primaryGradient, in: Circle())
            }
            .buttonStyle(PressStyle())

            Button {
                haptic()
                sharePlace = place
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .foregroundColor(KikoTheme.teal)
                    .frame(width: 34, height: 44)
            }
            .buttonStyle(PressStyle())
            Button {
                haptic()
                onDelete()
            } label: {
                Image(systemName: "trash").foregroundColor(.red.opacity(0.8))
                    .frame(width: 34, height: 44)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .glassCard(radius: 24)
        .sheet(item: $sharePlace) { place in
            ShareSheet(items: [locationShareText(name: place.name, address: place.address,
                                                 coordinate: place.coordinate)])
        }
    }
}

private let relativeTimeFormatters: [String: DateFormatter] = {
    var dict: [String: DateFormatter] = [:]
    for format in ["今天 HH:mm", "昨天 HH:mm", "M月d日 HH:mm"] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = format
        dict[format] = formatter
    }
    return dict
}()

func relativeTimeText(_ date: Date) -> String {
    let format: String
    if Calendar.current.isDateInToday(date) {
        format = "今天 HH:mm"
    } else if Calendar.current.isDateInYesterday(date) {
        format = "昨天 HH:mm"
    } else {
        format = "M月d日 HH:mm"
    }
    return relativeTimeFormatters[format]?.string(from: date) ?? ""
}

// MARK: - 轨迹

struct TracksSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var recorder: TrackRecorder
    var onToggleRecording: () -> Void
    var onViewTrack: (TrackRecord) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    // 记录控制卡
                    VStack(spacing: 14) {
                        if recorder.recording {
                            HStack(spacing: 0) {
                                stat(value: recorder.distanceText, label: "距离")
                                stat(value: recorder.elapsedText, label: "时长")
                                stat(value: String(format: "%.1f", recorder.avgSpeedKmh), label: "平均 km/h")
                            }
                            Button {
                                haptic(.medium)
                                onToggleRecording()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "stop.fill")
                                    Text("停止并保存").font(.system(size: 16, weight: .bold))
                                }
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity).frame(height: 50)
                                .background(Color(red: 0.88, green: 0.19, blue: 0.19),
                                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(PressStyle())
                        } else {
                            Text("走路、骑行、开车都能记，轨迹会画在地图上")
                                .font(.system(size: 14)).foregroundColor(.secondary)
                            PrimaryButton(title: "开始记录轨迹", icon: "record.circle", action: onToggleRecording)
                        }
                    }
                    .padding(18)
                    .glassCard(radius: 26)

                    if store.tracks.isEmpty {
                        Text("还没有保存的轨迹")
                            .font(.system(size: 15)).foregroundColor(.secondary)
                            .padding(.vertical, 20)
                    }
                    ForEach(store.tracks) { track in
                        HStack(spacing: 12) {
                            Button {
                                haptic()
                                dismiss()
                                onViewTrack(track)
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .fill(LinearGradient(colors: [.orange, .red.opacity(0.8)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 46, height: 46)
                                        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                                            .foregroundColor(.white).font(.system(size: 19))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.name).font(.system(size: 16, weight: .semibold))
                                            .foregroundColor(KikoTheme.ink).lineLimit(1)
                                        Text("\(formatDistance(track.distance)) · \(formatDuration(track.duration)) · 平均 \(String(format: "%.1f", track.avgSpeedKmh)) km/h")
                                            .font(.system(size: 13)).foregroundColor(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                            Button {
                                haptic()
                                store.removeTrack(track)
                            } label: {
                                Image(systemName: "trash").foregroundColor(.red.opacity(0.8))
                                    .frame(width: 34, height: 44)
                            }
                            .buttonStyle(PressStyle())
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .glassCard(radius: 24)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .background(LinearGradient(
                colors: [Color(red: 0.93, green: 0.98, blue: 0.96), Color(red: 0.95, green: 0.97, blue: 0.99)],
                startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle("轨迹记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func stat(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 21, weight: .bold)).foregroundColor(KikoTheme.ink)
            Text(label).font(.system(size: 12)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 离线地图

struct OfflineSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var manager: OfflineTileManager
    var currentRegion: MKCoordinateRegion
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 24)).foregroundColor(KikoTheme.teal)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("离线模式").font(.system(size: 17, weight: .bold))
                                    .foregroundColor(KikoTheme.ink)
                                Text("开启后地图用已下载的缓存，没网也能看")
                                    .font(.system(size: 13)).foregroundColor(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $store.offlineMode)
                                .labelsHidden()
                                .tint(KikoTheme.mint)
                                .onChange(of: store.offlineMode) { _ in haptic() }
                        }
                    }
                    .padding(18)
                    .glassCard(radius: 26)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("下载当前区域").font(.system(size: 17, weight: .bold))
                            .foregroundColor(KikoTheme.ink)
                        Text("先把地图挪到你要去的地方、缩放好，再点下载。会下载当前画面范围 12–16 级地图，区域太大时自动只下低级别。")
                            .font(.system(size: 14)).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if manager.downloading {
                            ProgressView(value: manager.progress)
                                .tint(KikoTheme.mint)
                            Button {
                                haptic()
                                manager.cancelDownload()
                            } label: {
                                Text("取消下载")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.red.opacity(0.85))
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(Color.primary.opacity(0.06),
                                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(PressStyle())
                        } else {
                            PrimaryButton(title: "下载当前区域离线地图", icon: "arrow.down.to.line") {
                                manager.downloadCurrentRegion(currentRegion)
                            }
                        }
                        if let status = manager.statusText {
                            Text(status).font(.system(size: 14)).foregroundColor(.secondary)
                        }
                    }
                    .padding(18)
                    .glassCard(radius: 26)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(manager.cacheSizeText)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(KikoTheme.ink)
                            Text("地图数据 © OpenStreetMap contributors")
                                .font(.system(size: 12)).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button {
                            haptic()
                            showClearConfirm = true
                        } label: {
                            Text("清除缓存")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.red.opacity(0.85))
                                .padding(.horizontal, 14).frame(height: 40)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(PressStyle())
                    }
                    .padding(18)
                    .glassCard(radius: 26)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .background(LinearGradient(
                colors: [Color(red: 0.93, green: 0.98, blue: 0.96), Color(red: 0.95, green: 0.97, blue: 0.99)],
                startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle("离线地图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("清除离线缓存？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("确认清除", role: .destructive) {
                    manager.clearCache()
                    haptic(.medium)
                }
            } message: {
                Text("已下载的离线地图会被删掉，需要时重新下载")
            }
            .onAppear { manager.refreshCacheSize() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
