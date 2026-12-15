import SwiftUI
import AVKit
import Network
import CoreLocation

// MARK: - 设备模型

struct CameraDevice: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var streamURL: String
    var remark: String
    var createdAt: Date

    init(id: String = UUID().uuidString, name: String, streamURL: String, remark: String = "", createdAt: Date = Date()) {
        self.id = id; self.name = name; self.streamURL = streamURL
        self.remark = remark; self.createdAt = createdAt
    }

    var scheme: String {
        URL(string: streamURL.trimmingCharacters(in: .whitespaces))?.scheme?.lowercased() ?? ""
    }
    var isRTSP: Bool { scheme == "rtsp" }
    var typeLabel: String {
        if isRTSP { return "RTSP" }
        if streamURL.lowercased().contains(".m3u8") { return "HLS" }
        return "HTTP"
    }
}

// MARK: - 在线检测（真实连通性）

enum DeviceProbe {
    /// 能连通流地址判在线：HTTP(S) 收到任意响应（含 401）算在线；RTSP 做 TCP 连接。
    static func check(_ device: CameraDevice) async -> Bool {
        let raw = device.streamURL.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "rtsp" {
            guard let host = url.host else { return false }
            return await tcpConnect(host: host, port: url.port ?? 554)
        }
        guard scheme == "http" || scheme == "https" else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 6
        req.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 6
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            let (_, response) = try await session.data(for: req)
            return response is HTTPURLResponse
        } catch {
            // 服务器有响应但中途断开也算能连通
            let ns = error as NSError
            return ns.code == NSURLErrorNetworkConnectionLost
        }
    }

    private static func tcpConnect(host: String, port: Int) async -> Bool {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(host),
                                          port: NWEndpoint.Port(rawValue: UInt16(port)) ?? 554,
                                          using: .tcp)
            var finished = false
            let finish: (Bool) -> Void = { ok in
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: ok)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 6) { finish(false) }
        }
    }
}

// MARK: - 天气（Open-Meteo 免费接口，真数据）

final class WeatherModel: ObservableObject {
    @Published var temperature: Double?
    @Published var weatherCode: Int?
    private var fetchedFor: CLLocationCoordinate2D?

    func fetchIfNeeded(coordinate: CLLocationCoordinate2D?) {
        guard let coordinate else { return }
        if let old = fetchedFor,
           abs(old.latitude - coordinate.latitude) < 0.05,
           abs(old.longitude - coordinate.longitude) < 0.05,
           temperature != nil { return }
        fetchedFor = coordinate
        let urlString = "https://api.open-meteo.com/v1/forecast?latitude=\(coordinate.latitude)&longitude=\(coordinate.longitude)&current=temperature_2m,weather_code&timezone=auto"
        guard let url = URL(string: urlString) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let current = json["current"] as? [String: Any] else { return }
            DispatchQueue.main.async {
                self?.temperature = current["temperature_2m"] as? Double
                self?.weatherCode = current["weather_code"] as? Int
            }
        }.resume()
    }

    var description: String {
        guard let code = weatherCode else { return "--" }
        switch code {
        case 0: return "晴"
        case 1: return "晴间多云"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55: return "毛毛雨"
        case 56, 57: return "冻毛毛雨"
        case 61: return "小雨"
        case 63: return "中雨"
        case 65: return "大雨"
        case 66, 67: return "冻雨"
        case 71: return "小雪"
        case 73: return "中雪"
        case 75: return "大雪"
        case 77: return "雪粒"
        case 80: return "阵雨"
        case 81: return "强阵雨"
        case 82: return "暴雨"
        case 85, 86: return "阵雪"
        case 95: return "雷阵雨"
        case 96, 99: return "雷阵雨伴冰雹"
        default: return "--"
        }
    }

    var icon: String {
        guard let code = weatherCode else { return "cloud" }
        switch code {
        case 0, 1: return "sun.max.fill"
        case 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud"
        }
    }
}

// MARK: - 设备页

struct DevicesView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var location: LocationManager
    @StateObject private var weather = WeatherModel()
    @State private var keyword = ""
    @State private var filter: Int = 0 // 0 全部 1 在线 2 离线
    @State private var online: [String: Bool] = [:]
    @State private var checking = false
    @State private var showAdd = false
    @State private var editing: CameraDevice?
    @State private var playing: CameraDevice?
    @State private var deleting: CameraDevice?

    private let ink = Color(red: 0.07, green: 0.13, blue: 0.16)
    private let mint = Color(red: 0.05, green: 0.72, blue: 0.58)

    private var filtered: [CameraDevice] {
        store.devices.filter { device in
            let matchKeyword = keyword.isEmpty
                || device.name.localizedCaseInsensitiveContains(keyword)
                || device.remark.localizedCaseInsensitiveContains(keyword)
            guard matchKeyword else { return false }
            switch filter {
            case 1: return online[device.id] == true
            case 2: return online[device.id] == false
            default: return true
            }
        }
    }

    private var onlineCount: Int { store.devices.filter { online[$0.id] == true }.count }
    private var offlineCount: Int { store.devices.filter { online[$0.id] == false }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                searchRow
                filterRow
                if store.devices.isEmpty {
                    emptyState
                } else if filtered.isEmpty {
                    Text("没有符合条件的设备")
                        .font(.system(size: 15)).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 36)
                } else {
                    ForEach(filtered) { device in
                        deviceCard(device)
                    }
                }
                helpCard
                Spacer(minLength: 110)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
        }
        .background(LinearGradient(colors: [Color(red: 0.93, green: 0.97, blue: 0.96),
                                            Color(red: 0.96, green: 0.97, blue: 0.99)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .onAppear {
            weather.fetchIfNeeded(coordinate: location.location?.coordinate)
            Task { await checkAll() }
        }
        .onChange(of: location.city) { _ in
            weather.fetchIfNeeded(coordinate: location.location?.coordinate)
        }
        .sheet(isPresented: $showAdd) {
            DeviceFormView(device: nil) { name, url, remark in
                store.addDevice(name: name, streamURL: url, remark: remark)
                Task { await checkAll() }
            }
        }
        .sheet(item: $editing) { device in
            DeviceFormView(device: device) { name, url, remark in
                store.updateDevice(id: device.id, name: name, streamURL: url, remark: remark)
                online[device.id] = nil
                Task { await checkAll() }
            }
        }
        .sheet(item: $playing) { device in
            PlayerView(device: device)
        }
        .confirmationDialog("删除设备「\(deleting?.name ?? "")」？",
                            isPresented: Binding(get: { deleting != nil },
                                                 set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("确认删除", role: .destructive) {
                if let device = deleting {
                    haptic(.medium)
                    store.removeDevice(device)
                    online[device.id] = nil
                }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text("删掉后这个设备的地址就没了，要重新添加。")
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("设备").font(.system(size: 34, weight: .bold)).foregroundColor(ink)
                Text("摄像头 · 实时画面").font(.system(size: 14)).foregroundColor(.secondary)
            }
            Spacer()
            HStack(spacing: 7) {
                Image(systemName: weather.icon)
                    .font(.system(size: 17))
                    .foregroundColor(Color(red: 0.98, green: 0.62, blue: 0.1))
                Text(weather.temperature.map { "\(Int($0.rounded()))°" } ?? "--°")
                    .font(.system(size: 19, weight: .bold)).foregroundColor(ink)
                Text("· \(weather.description)")
                    .font(.system(size: 14)).foregroundColor(.secondary)
                if let city = location.city {
                    HStack(spacing: 2) {
                        Image(systemName: "mappin").font(.system(size: 12, weight: .semibold))
                        Text(city).font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(ink)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .glassCard(radius: 22)
        }
    }

    private var searchRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("搜索设备", text: $keyword)
                    .font(.system(size: 16))
                    .autocorrectionDisabled()
                if !keyword.isEmpty {
                    Button { keyword = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                }
            }
            .padding(.horizontal, 14).frame(height: 50)
            .glassCard(radius: 18)

            Button {
                haptic(.medium)
                showAdd = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 21, weight: .bold)).foregroundColor(.white)
                    .frame(width: 50, height: 50)
                    .background(LinearGradient(colors: [Color(red: 0.05, green: 0.78, blue: 0.62),
                                                        Color(red: 0.02, green: 0.55, blue: 0.75)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: mint.opacity(0.4), radius: 12, x: 0, y: 6)
            }
            .buttonStyle(PressStyle())

            Button {
                haptic()
                Task { await checkAll() }
            } label: {
                Group {
                    if checking {
                        ProgressView().tint(ink)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 19, weight: .semibold)).foregroundColor(ink)
                    }
                }
                .frame(width: 50, height: 50)
                .glassCard(radius: 18)
            }
            .buttonStyle(PressStyle())
            .disabled(checking)
        }
    }

    private var filterRow: some View {
        HStack(spacing: 4) {
            filterItem(title: "全部", count: store.devices.count, index: 0)
            filterItem(title: "在线", count: onlineCount, index: 1)
            filterItem(title: "离线", count: offlineCount, index: 2)
        }
        .padding(5)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func filterItem(title: String, count: Int, index: Int) -> some View {
        Button {
            haptic()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { filter = index }
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text("\(count)").font(.system(size: 14, weight: .semibold))
                    .foregroundColor(filter == index ? .secondary : .secondary.opacity(0.7))
            }
            .foregroundColor(filter == index ? ink : .secondary)
            .frame(maxWidth: .infinity).frame(height: 42)
            .background(filter == index ? Color.white : Color.clear,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: filter == index ? Color.black.opacity(0.08) : .clear, radius: 8, x: 0, y: 3)
        }
        .buttonStyle(PressStyle())
    }

    private func deviceCard(_ device: CameraDevice) -> some View {
        let state = online[device.id]
        return VStack(spacing: 0) {
            Button {
                haptic(.medium)
                playing = device
            } label: {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.08, green: 0.16, blue: 0.2),
                                            Color(red: 0.13, green: 0.3, blue: 0.33)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "video.fill")
                        .font(.system(size: 54))
                        .foregroundColor(.white.opacity(0.16))
                    VStack {
                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(state == nil ? Color.orange : (state! ? Color.green : Color.red))
                                    .frame(width: 8, height: 8)
                                Text(state == nil ? "检测中" : (state! ? "LIVE" : "离线"))
                                    .font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                            }
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(Color.black.opacity(0.45), in: Capsule())
                            Text(device.name)
                                .font(.system(size: 19, weight: .bold)).foregroundColor(.white)
                                .lineLimit(1)
                            Spacer()
                        }
                        Spacer()
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: "play.circle.fill").font(.system(size: 19))
                                Text(device.isRTSP ? "RTSP 地址" : "点击预览")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            Spacer()
                        }
                    }
                    .padding(16)
                }
                .frame(height: 168)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .buttonStyle(PressStyle())

            HStack(spacing: 8) {
                tag(device.typeLabel)
                if !device.remark.isEmpty {
                    Text(device.remark)
                        .font(.system(size: 13)).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer()
                Text(state == nil ? "检测中…" : (state! ? "在线" : "离线"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(state == nil ? .orange : (state! ? mint : .red))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background((state == nil ? Color.orange : (state! ? mint : Color.red)).opacity(0.12), in: Capsule())
                Menu {
                    Button { editing = device } label: { Label("编辑", systemImage: "pencil") }
                    Button(role: .destructive) { deleting = device } label: { Label("删除", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .bold)).foregroundColor(.secondary)
                        .frame(width: 36, height: 36)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
            }
            .padding(.top, 11)
        }
        .padding(12)
        .glassCard(radius: 30)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold)).foregroundColor(.secondary)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(red: 0.05, green: 0.78, blue: 0.62),
                                                      Color(red: 0.02, green: 0.55, blue: 0.75)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 84, height: 84)
                Image(systemName: "video.fill").font(.system(size: 36)).foregroundColor(.white)
            }
            Text("还没有设备").font(.system(size: 20, weight: .bold)).foregroundColor(ink)
            Text("把摄像头的视频流地址填进来\n就能在这里看实时画面")
                .font(.system(size: 15)).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button {
                haptic(.medium)
                showAdd = true
            } label: {
                Text("添加设备")
                    .font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                    .padding(.horizontal, 30).frame(height: 52)
                    .background(LinearGradient(colors: [Color(red: 0.05, green: 0.78, blue: 0.62),
                                                        Color(red: 0.02, green: 0.55, blue: 0.75)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Capsule())
                    .shadow(color: mint.opacity(0.4), radius: 14, x: 0, y: 7)
            }
            .buttonStyle(PressStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .glassCard(radius: 30)
    }

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundColor(mint)
                Text("萤石云摄像头怎么填").font(.system(size: 16, weight: .bold)).foregroundColor(ink)
            }
            Text("这个 App 没有萤石账号登录（要萤石开发者密钥才能接，暂时做不了）。想在这里看萤石摄像头：先在萤石 App 里打开摄像头的 RTSP / 局域网直播，把生成的流地址复制出来，点右上角 + 填进来。HLS（.m3u8）和 HTTP 流能直接播放；RTSP 地址苹果播放器不支持，需要先转成 HLS 再填，填 RTSP 只能检测在不在线。")
                .font(.system(size: 14)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 26)
    }

    private func checkAll() async {
        guard !store.devices.isEmpty, !checking else { return }
        checking = true
        defer { checking = false }
        let devices = store.devices
        await withTaskGroup(of: (String, Bool).self) { group in
            for device in devices {
                group.addTask { (device.id, await DeviceProbe.check(device)) }
            }
            for await (id, ok) in group {
                online[id] = ok
            }
        }
    }
}

// MARK: - 添加 / 编辑设备

struct DeviceFormView: View {
    @Environment(\.dismiss) private var dismiss
    let device: CameraDevice?
    let onSave: (String, String, String) -> Void
    @State private var name: String
    @State private var url: String
    @State private var remark: String
    @State private var errorText: String?

    init(device: CameraDevice?, onSave: @escaping (String, String, String) -> Void) {
        self.device = device
        self.onSave = onSave
        _name = State(initialValue: device?.name ?? "")
        _url = State(initialValue: device?.streamURL ?? "")
        _remark = State(initialValue: device?.remark ?? "")
    }

    private var ink: Color { Color(red: 0.07, green: 0.13, blue: 0.16) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(device == nil ? "添加设备" : "编辑设备")
                            .font(.system(size: 28, weight: .bold)).foregroundColor(ink)
                        Text("填摄像头的视频流地址")
                            .font(.system(size: 14)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 34, height: 34)
                            .background(Color.primary.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(PressStyle())
                }

                field(title: "名称", placeholder: "比如：家里、后门", text: $name)
                field(title: "视频流地址", placeholder: "rtsp://… 或 https://….m3u8", text: $url, mono: true)
                field(title: "备注（可不填）", placeholder: "比如：院子门口", text: $remark)

                Text("HLS（.m3u8）和 HTTP 流能直接播放。RTSP 地址苹果播放器不支持，填了只能检测在不在线，要看画面需先转成 HLS。萤石云摄像头请先在萤石 App 里开 RTSP / 局域网直播，再把地址复制过来。")
                    .font(.system(size: 13)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let errorText {
                    Text(errorText).font(.system(size: 14, weight: .semibold)).foregroundColor(.red)
                }

                Button {
                    save()
                } label: {
                    Text("保存")
                        .font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(LinearGradient(colors: [Color(red: 0.05, green: 0.78, blue: 0.62),
                                                            Color(red: 0.02, green: 0.55, blue: 0.75)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: Color(red: 0.05, green: 0.72, blue: 0.58).opacity(0.4), radius: 14, x: 0, y: 7)
                }
                .buttonStyle(PressStyle())
            }
            .padding(22)
        }
        .background(Color(red: 0.96, green: 0.98, blue: 0.97).ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func field(title: String, placeholder: String, text: Binding<String>, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .bold)).foregroundColor(ink)
            TextField(placeholder, text: text)
                .font(mono ? .system(size: 15, design: .monospaced) : .system(size: 16))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 15).frame(minHeight: 54)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { errorText = "名称还没填"; return }
        guard let parsed = URL(string: u),
              let scheme = parsed.scheme?.lowercased(),
              ["rtsp", "http", "https"].contains(scheme),
              parsed.host != nil else {
            errorText = "地址不对，要以 rtsp://、http:// 或 https:// 开头"
            return
        }
        haptic(.medium)
        onSave(n, u, remark.trimmingCharacters(in: .whitespaces))
        dismiss()
    }
}

// MARK: - 播放页

struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    let device: CameraDevice
    @State private var player: AVPlayer?
    @State private var failed = false

    private var ink: Color { Color(red: 0.07, green: 0.13, blue: 0.16) }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.name).font(.system(size: 26, weight: .bold)).foregroundColor(ink)
                    if !device.remark.isEmpty {
                        Text(device.remark).font(.system(size: 14)).foregroundColor(.secondary)
                    }
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(PressStyle())
            }

            if device.isRTSP {
                notice(icon: "exclamationmark.triangle.fill", color: .orange,
                       title: "RTSP 地址播不了",
                       text: "苹果播放器不支持 RTSP，这个地址只能检测在不在线。想看画面，要把流转成 HLS（.m3u8）地址再填进来，或者在萤石 App 里看。")
            } else if let player {
                VideoPlayer(player: player)
                    .frame(height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: Color.black.opacity(0.2), radius: 20, x: 0, y: 10)
                if failed {
                    Text("画面没出来：检查摄像头在不在线、地址对不对、手机和摄像头是不是同一个网络。")
                        .font(.system(size: 14)).foregroundColor(.secondary)
                }
                Button {
                    haptic()
                    player.replaceCurrentItem(with: AVPlayerItem(url: URL(string: device.streamURL)!))
                    player.play()
                    failed = false
                    watchFailure()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.clockwise")
                        Text("重新连接")
                    }
                    .font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    .padding(.horizontal, 26).frame(height: 50)
                    .background(LinearGradient(colors: [Color(red: 0.05, green: 0.78, blue: 0.62),
                                                        Color(red: 0.02, green: 0.55, blue: 0.75)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Capsule())
                }
                .buttonStyle(PressStyle())
            }
            Spacer()
        }
        .padding(22)
        .background(Color(red: 0.96, green: 0.98, blue: 0.97).ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear {
            guard !device.isRTSP, let url = URL(string: device.streamURL) else { return }
            let p = AVPlayer(url: url)
            player = p
            p.play()
            watchFailure()
        }
        .onDisappear { player?.pause() }
    }

    private func watchFailure() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            if let item = player?.currentItem, item.status == .failed {
                failed = true
            }
        }
    }

    private func notice(icon: String, color: Color, title: String, text: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 46)).foregroundColor(color)
            Text(title).font(.system(size: 20, weight: .bold)).foregroundColor(ink)
            Text(text)
                .font(.system(size: 15)).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .glassCard(radius: 28)
    }
}
