import SwiftUI
import PhotosUI

// 原创设计：深海墨绿 + 薄荷光晕，渐变头图、风格色卡、独立收藏卡
struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    var onJump: (PlaceItem) -> Void
    var onNavigate: (PlaceItem) -> Void
    @ObservedObject var recorder: TrackRecorder
    var onToggleRecording: () -> Void
    var onViewTrack: (TrackRecord) -> Void
    @State private var showTracks = false
    @State private var showEditName = false
    @State private var nameDraft = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var deleteTarget: PlaceItem?
    @State private var showChangelog = false
    @State private var showClearHistory = false
    @StateObject private var voicePreview = VoicePreviewPlayer()
    @State private var voiceOptions: [VoiceOption] = VoiceCatalog.options()
    @State private var showVoiceOptions = false
    @State private var sharePlace: PlaceItem?

    private let ink = Color(red: 0.07, green: 0.13, blue: 0.16)
    private var mint: Color { store.theme.primary }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                heroCard
                themeSection
                carSection
                voiceSection
                styleSection
                favoritesSection
                recentsSection
                tracksSection
                preferenceSection
                aboutSection
                Spacer(minLength: 110)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
        }
        .background(
            ZStack {
                Color(red: 0.97, green: 0.98, blue: 0.98)
                LinearGradient(colors: [store.theme.primary.opacity(0.16), store.theme.secondary.opacity(0.10)],
                               startPoint: .top, endPoint: .bottom)
            }.ignoresSafeArea()
        )
        .alert("修改昵称", isPresented: $showEditName) {
            TextField("昵称", text: $nameDraft)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = nameDraft.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { store.nickname = name; haptic() }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    let resized = resize(image, maxSide: 512)
                    if let jpeg = resized.jpegData(compressionQuality: 0.85) {
                        await MainActor.run { store.avatarData = jpeg; haptic() }
                    }
                }
            }
        }
        .alert("删除这个收藏？", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("确认删除", role: .destructive) {
                if let target = deleteTarget { store.removeFavorite(target); haptic(.medium) }
                deleteTarget = nil
            }
        } message: {
            Text(deleteTarget.map { "「\($0.name)」删掉后不能恢复" } ?? "")
        }
        .alert("清除搜索记录？", isPresented: $showClearHistory) {
            Button("取消", role: .cancel) {}
            Button("确认清除", role: .destructive) { store.clearHistory(); haptic(.medium) }
        } message: {
            Text("共 \(store.searchHistory.count) 条，清除后不能恢复")
        }
        .sheet(isPresented: $showChangelog) { ChangelogView() }
        .sheet(isPresented: $showTracks) {
            TracksSheet(recorder: recorder, onToggleRecording: onToggleRecording,
                        onViewTrack: onViewTrack)
                .environmentObject(store)
        }
        .sheet(item: $sharePlace) { place in
            ShareSheet(items: [locationShareText(name: place.name, address: place.address,
                                                 coordinate: place.coordinate)])
        }
    }

    private func resize(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        return UIGraphicsImageRenderer(size: newSize).image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    // 渐变头图：头像昵称 + 编辑入口 + 数据条
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: [store.theme.secondary, store.theme.primary],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color.white.opacity(0.14)).frame(width: 190, height: 190)
                .offset(x: 70, y: -90)
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.5).frame(width: 260, height: 260)
                .offset(x: 110, y: -120)
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    Button { haptic(); showPhotoPicker = true } label: { avatarView }
                        .buttonStyle(PressStyle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(store.nickname).font(.system(size: 28, weight: .bold)).foregroundColor(.white)
                        Text("数据只存在这台设备").font(.system(size: 14)).foregroundColor(.white.opacity(0.75))
                    }
                    Spacer()
                    Button {
                        haptic(); nameDraft = store.nickname; showEditName = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                            .frame(width: 42, height: 42)
                            .background(Color.white.opacity(0.2), in: Circle())
                    }
                    .buttonStyle(PressStyle())
                }
                HStack(spacing: 0) {
                    heroStat(value: "\(store.favorites.count)", label: "收藏地点")
                    dividerLine
                    heroStat(value: "\(store.searchCount)", label: "搜索次数")
                    dividerLine
                    heroStat(value: "\(store.useDays)", label: "陪伴天数")
                }
                .padding(.vertical, 14)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .padding(22)
        }
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .shadow(color: store.theme.primary.opacity(0.30), radius: 10, x: 0, y: 5)
    }

    private var dividerLine: some View {
        Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1, height: 34)
    }

    private func heroStat(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 25, weight: .bold)).foregroundColor(.white)
            Text(label).font(.system(size: 13)).foregroundColor(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
    }

    private var avatarView: some View {
        Group {
            if let data = store.avatarData, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [store.theme.primary, store.theme.secondary],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(String(store.nickname.prefix(1)))
                        .font(.system(size: 34, weight: .bold)).foregroundColor(.white)
                }
            }
        }
        .frame(width: 78, height: 78)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2.5))
        .shadow(color: Color.black.opacity(0.2), radius: 12, x: 0, y: 6)
    }

    private func sectionTitle(_ text: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundColor(mint)
            Text(text).font(.system(size: 19, weight: .bold)).foregroundColor(ink)
        }
    }


    // 主题颜色：10 套色卡，两行排布，选中打勾
    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("主题颜色", icon: "paintbrush.fill")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5),
                      spacing: 16) {
                ForEach(ThemeColor.allCases) { theme in
                    themeSwatch(theme)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 18)
            .glassCard(radius: 26)
        }
    }

    private func themeSwatch(_ theme: ThemeColor) -> some View {
        let selected = store.theme == theme
        return Button {
            haptic()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { store.theme = theme }
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [theme.primary, theme.secondary],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 52, height: 52)
                        .shadow(color: theme.primary.opacity(0.45), radius: 10, x: 0, y: 5)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .overlay(Circle().stroke(selected ? theme.primary : Color.black.opacity(0.06),
                                         lineWidth: selected ? 3 : 1)
                    .frame(width: 60, height: 60))
                Text(theme.rawValue)
                    .font(.system(size: 13, weight: selected ? .bold : .medium))
                    .foregroundColor(selected ? ink : .secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }



    // 车主工具：车牌、违章查询入口、限行提醒
    private var carSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("车主工具", icon: "car.fill")
            VStack(spacing: 0) {
                if let status = restrictionStatus(settings: store.restriction, plate: store.licensePlate) {
                    HStack(spacing: 12) {
                        rowIcon(status.isRestrictedToday ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                                status.isRestrictedToday ? .red : .green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(status.headline)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(status.isRestrictedToday ? .red : ink)
                            Text(status.detail)
                                .font(.system(size: 12)).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    Divider().padding(.leading, 66)
                }

                HStack(spacing: 13) {
                    rowIcon("creditcard.fill", .blue)
                    Text("车牌号").font(.system(size: 16)).foregroundColor(ink)
                    Spacer()
                    TextField("如 桂A12345", text: $store.licensePlate)
                        .font(.system(size: 16, weight: .semibold))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .frame(width: 140)
                        .onChange(of: store.licensePlate) { value in
                            let upper = value.uppercased()
                            if upper != value { store.licensePlate = upper }
                        }
                }
                .padding(.horizontal, 15).padding(.vertical, 11)

                Divider().padding(.leading, 66)
                Button {
                    haptic(.medium)
                    openTraffic12123()
                } label: {
                    HStack(spacing: 13) {
                        rowIcon("magnifyingglass", .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("违章查询").font(.system(size: 16)).foregroundColor(ink)
                            Text("没有公开接口，点开交管12123查询")
                                .font(.system(size: 12)).foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.secondary.opacity(0.6))
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())

                Divider().padding(.leading, 66)
                toggleRow(icon: "calendar", color: .red,
                          title: "限行提醒", isOn: restrictionBinding(\.enabled))

                if store.restriction.enabled {
                    Divider().padding(.leading, 66)
                    HStack(spacing: 13) {
                        rowIcon("building.2.fill", .teal)
                        Text("所在城市").font(.system(size: 16)).foregroundColor(ink)
                        Spacer()
                        TextField("如 北京", text: restrictionBinding(\.city))
                            .font(.system(size: 16))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 120)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 11)

                    Divider().padding(.leading, 66)
                    HStack(spacing: 13) {
                        rowIcon("number.circle.fill", .purple)
                        Text("车牌尾号").font(.system(size: 16)).foregroundColor(ink)
                        Spacer()
                        Picker("车牌尾号", selection: restrictionBinding(\.plateTail)) {
                            Text("按车牌").tag(-1)
                            ForEach(0...9, id: \.self) { digit in
                                Text("\(digit)").tag(digit)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(mint)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 8)

                    Divider().padding(.leading, 66)
                    HStack(spacing: 13) {
                        rowIcon("arrow.triangle.2.circlepath", .indigo)
                        Text("限行规则").font(.system(size: 16)).foregroundColor(ink)
                        Spacer()
                        Picker("限行规则", selection: restrictionBinding(\.ruleType)) {
                            ForEach(RestrictionRuleType.allCases) { rule in
                                Text(rule.rawValue).tag(rule)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(mint)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 8)

                    if store.restriction.ruleType == .custom {
                        Divider().padding(.leading, 66)
                        customRestrictionEditor
                    }
                }
            }
            .glassCard(radius: 26)
            Text("限行判断按你选的规则算，各地轮换周期和节假日安排不同，以当地交管公告为准。")
                .font(.system(size: 13)).foregroundColor(.secondary)
        }
    }

    private func restrictionBinding<T>(_ keyPath: WritableKeyPath<RestrictionSettings, T>) -> Binding<T> {
        Binding(
            get: { store.restriction[keyPath: keyPath] },
            set: { newValue in
                var settings = store.restriction
                settings[keyPath: keyPath] = newValue
                store.restriction = settings
            })
    }

    private var customRestrictionEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("自定义：点选每个工作日限行的尾号")
                .font(.system(size: 14, weight: .semibold)).foregroundColor(ink)
            ForEach(Array([(2, "周一"), (3, "周二"), (4, "周三"), (5, "周四"), (6, "周五")].enumerated()), id: \.offset) { _, pair in
                let weekday = pair.0
                let label = pair.1
                HStack(spacing: 8) {
                    Text(label)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 42, alignment: .leading)
                    ForEach(0...9, id: \.self) { digit in
                        let selected = (store.restriction.customWeekdayTails[String(weekday)] ?? []).contains(digit)
                        Button {
                            haptic()
                            toggleCustomTail(weekday: weekday, digit: digit)
                        } label: {
                            Text("\(digit)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(selected ? .white : ink)
                                .frame(width: 26, height: 26)
                                .background(selected ? AnyShapeStyle(KikoTheme.primaryGradient)
                                                     : AnyShapeStyle(Color.primary.opacity(0.07)),
                                            in: Circle())
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
    }

    private func toggleCustomTail(weekday: Int, digit: Int) {
        var settings = store.restriction
        var tails = settings.customWeekdayTails[String(weekday)] ?? []
        if tails.contains(digit) {
            tails.removeAll { $0 == digit }
        } else {
            tails.append(digit)
            tails.sort()
        }
        settings.customWeekdayTails[String(weekday)] = tails
        store.restriction = settings
    }

    // 导航语音：默认收起一行，点开展开语音列表 + 语速，可试听
    private var currentVoiceName: String {
        voiceOptions.first { $0.id == store.voiceIdentifier }?.name ?? "系统默认"
    }

    private var currentVoiceLanguage: String {
        voiceOptions.first { $0.id == store.voiceIdentifier }?.languageLabel ?? "普通话"
    }

    private var voiceSection: some View {
        VStack(spacing: 0) {
            Button {
                haptic()
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                    showVoiceOptions.toggle()
                }
            } label: {
                HStack(spacing: 13) {
                    rowIcon("speaker.wave.2.fill", mint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("导航语音：\(currentVoiceName)")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(ink).lineLimit(1)
                        Text("\(currentVoiceLanguage) · 语速\(store.speechRate.rawValue)")
                            .font(.system(size: 13)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.secondary)
                        .rotationEffect(.degrees(showVoiceOptions ? 90 : 0))
                }
                .padding(.horizontal, 15).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())

            if showVoiceOptions {
                Divider().padding(.leading, 66)
                HStack(spacing: 13) {
                    rowIcon("gauge.with.needle.fill", mint)
                    Text("语速").font(.system(size: 16)).foregroundColor(ink)
                    Spacer()
                    Picker("语速", selection: $store.speechRate) {
                        ForEach(SpeechRate.allCases) { rate in
                            Text(rate.rawValue).tag(rate)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 168)
                    .onChange(of: store.speechRate) { _ in haptic() }
                }
                .padding(.horizontal, 15).padding(.vertical, 11)

                Divider().padding(.leading, 66)
                voiceRow(option: nil)
                ForEach(voiceOptions) { option in
                    Divider().padding(.leading, 66)
                    voiceRow(option: option)
                }

                Text("点一行选中并试听；没选过默认普通话。语音是系统自带的，不用下载。")
                    .font(.system(size: 13)).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 15).padding(.top, 10).padding(.bottom, 14)
            }
        }
        .glassCard(radius: 26)
    }

    private func voiceRow(option: VoiceOption?) -> some View {
        let selected = store.voiceIdentifier == (option?.id ?? "")
        return HStack(spacing: 13) {
            Button {
                haptic()
                store.voiceIdentifier = option?.id ?? ""
                voicePreview.preview(option, rate: store.speechRate)
            } label: {
                HStack(spacing: 13) {
                    ZStack {
                        Circle()
                            .fill(selected ? AnyShapeStyle(KikoTheme.primaryGradient)
                                           : AnyShapeStyle(Color.black.opacity(0.06)))
                            .frame(width: 38, height: 38)
                        Image(systemName: selected ? "checkmark" : "waveform")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(selected ? .white : .secondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(option?.name ?? "系统默认")
                                .font(.system(size: 16, weight: selected ? .bold : .regular))
                                .foregroundColor(ink).lineLimit(1)
                            if let quality = option?.qualityLabel {
                                Text(quality)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(mint)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(mint.opacity(0.14), in: Capsule())
                            }
                        }
                        Text(option?.languageLabel ?? "普通话")
                            .font(.system(size: 13)).foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            Button {
                haptic()
                voicePreview.preview(option, rate: store.speechRate)
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(mint)
                    .frame(width: 42, height: 44)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 15).padding(.vertical, 9)
    }

    // 风格色卡：三张迷你地图预览
    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("地图风格", icon: "paintpalette.fill")
            HStack(spacing: 12) {
                ForEach(MapStyle.allCases, id: \.rawValue) { style in
                    Button {
                        haptic()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { store.style = style }
                    } label: { styleSwatch(style) }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    private func styleSwatch(_ style: MapStyle) -> some View {
        let selected = store.style == style
        let colors: [Color]
        switch style {
        case .standard: colors = [Color(red: 0.75, green: 0.93, blue: 0.8), Color(red: 0.6, green: 0.85, blue: 0.95)]
        case .satellite: colors = [Color(red: 0.16, green: 0.35, blue: 0.2), Color(red: 0.35, green: 0.45, blue: 0.3)]
        case .hybrid: colors = [Color(red: 0.25, green: 0.42, blue: 0.38), Color(red: 0.45, green: 0.6, blue: 0.55)]
        }
        return VStack(spacing: 9) {
            ZStack {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                // 道路线条
                Path { path in
                    path.move(to: CGPoint(x: -10, y: 58))
                    path.addCurve(to: CGPoint(x: 120, y: 18), control1: CGPoint(x: 35, y: 30), control2: CGPoint(x: 70, y: 66))
                }
                .stroke(style != .standard ? Color.white.opacity(0.55) : Color.white.opacity(0.9), lineWidth: 7)
                Path { path in
                    path.move(to: CGPoint(x: 18, y: 84))
                    path.addLine(to: CGPoint(x: 58, y: -6))
                }
                .stroke(style != .standard ? Color.yellow.opacity(0.7) : Color.orange.opacity(0.75), lineWidth: 5)
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 22))
                    .foregroundColor(style != .standard ? .yellow : .red)
                    .offset(x: 14, y: -6)
                if selected {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 22)).foregroundColor(mint)
                                .background(Circle().fill(Color.white).frame(width: 18, height: 18))
                        }
                        Spacer()
                    }
                    .padding(7)
                }
            }
            .frame(height: 82)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(selected ? mint : Color.black.opacity(0.06), lineWidth: selected ? 2.5 : 1))
            Text(style.rawValue)
                .font(.system(size: 16, weight: selected ? .bold : .medium))
                .foregroundColor(selected ? ink : .secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("我的收藏", icon: "star.fill")
            if store.favorites.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "mappin.slash").font(.system(size: 30)).foregroundColor(.secondary.opacity(0.6))
                    Text("还没有收藏").font(.system(size: 16, weight: .semibold))
                    Text("搜索地点后点 ☆，或长按地图收藏这里")
                        .font(.system(size: 14)).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .glassCard(radius: 26)
            } else {
                VStack(spacing: 12) {
                    ForEach(store.favorites) { place in
                        HStack(spacing: 13) {
                            Button { haptic(); onJump(place) } label: {
                                HStack(spacing: 13) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .fill(LinearGradient(colors: [Color.orange, Color.red.opacity(0.85)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 48, height: 48)
                                        Image(systemName: "star.fill").foregroundColor(.white).font(.system(size: 20))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(place.name).font(.system(size: 17, weight: .semibold)).foregroundColor(ink).lineLimit(1)
                                        if !place.address.isEmpty {
                                            Text(place.address).font(.system(size: 13)).foregroundColor(.secondary).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .bold)).foregroundColor(.secondary.opacity(0.7))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                            Button { haptic(); sharePlace = place } label: {
                                Image(systemName: "square.and.arrow.up").foregroundColor(mint)
                                    .frame(width: 36, height: 44)
                            }
                            .buttonStyle(PressStyle())
                            Button { haptic(); deleteTarget = place } label: {
                                Image(systemName: "trash").foregroundColor(.red.opacity(0.8))
                                    .frame(width: 36, height: 44)
                            }
                            .buttonStyle(PressStyle())
                        }
                        .padding(.horizontal, 15).padding(.vertical, 13)
                        .glassCard(radius: 24)
                    }
                }
            }
        }
    }

    private var recentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("最近去过", icon: "clock.fill")
                Spacer()
                if !store.recents.isEmpty {
                    Button("清空") {
                        haptic(.medium)
                        store.clearRecents()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.red.opacity(0.85))
                }
            }
            if store.recents.isEmpty {
                Text("导航过或点开过的商家会出现在这里")
                    .font(.system(size: 14)).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .glassCard(radius: 24)
            } else {
                VStack(spacing: 12) {
                    ForEach(Array(store.recents.prefix(5))) { place in
                        HStack(spacing: 13) {
                            Button { haptic(); onJump(place) } label: {
                                HStack(spacing: 13) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .fill(LinearGradient(colors: [Color.purple, Color.purple.opacity(0.7)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 48, height: 48)
                                        Image(systemName: "clock.fill").foregroundColor(.white).font(.system(size: 20))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(place.name).font(.system(size: 17, weight: .semibold)).foregroundColor(ink).lineLimit(1)
                                        Text(relativeTimeText(place.createdAt))
                                            .font(.system(size: 13)).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                            Button { haptic(.medium); onNavigate(place) } label: {
                                Image(systemName: "location.north.fill")
                                    .font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                                    .frame(width: 42, height: 42)
                                    .background(KikoTheme.primaryGradient, in: Circle())
                            }
                            .buttonStyle(PressStyle())
                        }
                        .padding(.horizontal, 15).padding(.vertical, 13)
                        .glassCard(radius: 24)
                    }
                }
            }
        }
    }

    private var tracksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("轨迹记录", icon: "point.topleft.down.curvedto.point.bottomright.up")
            Button { haptic(); showTracks = true } label: {
                HStack(spacing: 13) {
                    rowIcon(recorder.recording ? "stop.circle.fill" : "record.circle",
                            recorder.recording ? .red : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recorder.recording ? "记录中 \(recorder.distanceText)" : "开始记录 / 查看轨迹")
                            .font(.system(size: 16)).foregroundColor(ink)
                        Text("已保存 \(store.tracks.count) 条轨迹")
                            .font(.system(size: 13)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundColor(.secondary.opacity(0.6))
                }
                .padding(.horizontal, 15).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .glassCard(radius: 26)
        }
    }

    private var preferenceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("偏好", icon: "slider.horizontal.3")
            VStack(spacing: 0) {
                toggleRow(icon: "mappin.circle.fill", color: .red, title: "显示收藏标注", isOn: $store.showAnnotations)
                Divider().padding(.leading, 66)
                toggleRow(icon: "clock.fill", color: .purple, title: "保存搜索记录", isOn: $store.saveHistory)
                Divider().padding(.leading, 66)
                toggleRow(icon: "car.fill", color: .green, title: "显示实时路况", isOn: $store.showTraffic)
                Divider().padding(.leading, 66)
                toggleRow(icon: "arrow.down.circle.fill", color: .blue, title: "离线地图模式", isOn: $store.offlineMode)
                Divider().padding(.leading, 66)
                Button { haptic(); showClearHistory = true } label: {
                    HStack(spacing: 13) {
                        rowIcon("trash.fill", .gray)
                        Text("清除搜索记录").font(.system(size: 16)).foregroundColor(ink)
                        Spacer()
                        Text("\(store.searchHistory.count) 条").font(.system(size: 15)).foregroundColor(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundColor(.secondary.opacity(0.6))
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
            .glassCard(radius: 26)
        }
    }

    private func rowIcon(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
            .frame(width: 38, height: 38)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func toggleRow(icon: String, color: Color, title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 13) {
            rowIcon(icon, color)
            Text(title).font(.system(size: 16)).foregroundColor(ink)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(mint)
                .onChange(of: isOn.wrappedValue) { _ in haptic() }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("关于", icon: "info.circle.fill")
            Button { haptic(); showChangelog = true } label: {
                HStack(spacing: 13) {
                    rowIcon("list.bullet.rectangle.fill", .indigo)
                    Text("版本日志").font(.system(size: 16)).foregroundColor(ink)
                    Spacer()
                    Text("1.3").font(.system(size: 15)).foregroundColor(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundColor(.secondary.opacity(0.6))
                }
                .padding(.horizontal, 15).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .glassCard(radius: 26)
        }
    }
}

struct ChangelogView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("版本日志").font(.system(size: 30, weight: .bold))
            Text("Kiko地图的更新记录").font(.system(size: 15)).foregroundColor(.secondary)
                .padding(.top, 4).padding(.bottom, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    versionBlock(version: "1.3", date: "导航大升级", items: [
                        "导航+语音：驾车/步行/公交算路线，中文语音播报每一步",
                        "商家详情：电话、类别、距离，点开就能收藏和导航",
                        "最近去过：导航和点开过的商家自动记录",
                        "三种地图风格：标准、卫星、混合，地图右上角切换",
                        "离线地图：下载当前区域，没网也能看",
                        "测速小仪表 + 轨迹记录：距离、时长、平均速度",
                        "视频去水印加链接解析：粘贴链接去水印",
                        "修卡顿：搜索防抖、标注上限、定位节流",
                        "主题颜色：10 套可选，「我的」页切换全 app 生效",
                        "导航语音包：普通话/粤语/台湾腔等可选，可试听，语速三档",
                        "周边快捷：美食、加油站、停车场、厕所、超市等一键找",
                        "天气：当前温度、逐小时和未来 7 天预报",
                        "车主工具：违章查询跳交管12123、限行提醒、停车记录",
                        "指南针、海拔、测距、分享位置、家人位置（手动版）",
                        "路况开关和卫星图在地图右上角图层菜单",
                    ])
                    versionBlock(version: "1.2", date: "视频页", items: [
                        "底部导航加「视频」：地图 / 设备 / 视频 / 我的",
                        "从相册或文件选视频，复制一份存进 App 本机",
                        "视频列表显示封面、时长和大小，点开全屏播放",
                        "删除视频二次确认，只删 App 里保存的这份",
                    ])
                    versionBlock(version: "1.1", date: "设备页", items: [
                        "底部导航加「设备」：地图 / 设备 / 我的",
                        "设备页真天气：按定位城市显示温度和天气",
                        "添加摄像头：填名称和视频流地址，存本机",
                        "在线检测是真的：连得上流地址才显示在线",
                        "HLS 和 HTTP 流点开直接播放，RTSP 会明确提示播不了",
                        "搜索设备、全部/在线/离线筛选、删除二次确认",
                    ])
                    versionBlock(version: "1.0", date: "首个版本", items: [
                        "真地图：定位到当前位置，底部胶囊导航切换地图和我的",
                        "搜索地点：当前城市优先、按距离排序，联想自动过滤跨城结果",
                        "收藏地点：地点卡片点 ☆ 收藏，长按地图也能收藏这里",
                        "地图风格三款：清爽、极简、夜间，切换立即生效",
                        "我的页：昵称头像可改，收藏、搜索、使用天数都是真实统计",
                        "数据只存本机，退出再打开还在",
                    ])
                }
            }

            Button {
                haptic(.medium)
                dismiss()
            } label: {
                Text("知道了")
                    .font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 58)
                    .background(LinearGradient(colors: [Color(red: 0.1, green: 0.55, blue: 1), Color(red: 0.04, green: 0.42, blue: 0.95)],
                                               startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: Color.blue.opacity(0.30), radius: 8, x: 0, y: 4)
            }
            .buttonStyle(PressStyle())
            .padding(.top, 18)
        }
        .padding(24)
        .background(Color(red: 0.97, green: 0.97, blue: 0.98).ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func versionBlock(version: String, date: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Circle().fill(Color.secondary.opacity(0.5)).frame(width: 9, height: 9)
                Text(version).font(.system(size: 24, weight: .bold))
                Spacer()
                Text(date).font(.system(size: 15)).foregroundColor(.secondary)
            }
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 8) {
                    Text("·").foregroundColor(.secondary)
                    Text(item).font(.system(size: 16)).foregroundColor(.primary.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 17)
            }
        }
    }
}
