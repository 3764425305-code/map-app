import Foundation
import MapKit
import CoreLocation
import AVFoundation

enum TransportMode: String, CaseIterable, Identifiable {
    case driving = "驾车"
    case walking = "步行"
    case transit = "公交"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .driving: return "car.fill"
        case .walking: return "figure.walk"
        case .transit: return "bus.fill"
        }
    }
    var mkType: MKDirectionsTransportType {
        switch self {
        case .driving: return .automobile
        case .walking: return .walking
        case .transit: return .transit
        }
    }
}

enum RouteState {
    case idle        // 没有路线
    case planning    // 计算中
    case preview     // 已算好，看步骤
    case navigating  // 导航中
    case arrived     // 已到达
}


// MARK: - 导航语音包

/// 一个可选的系统语音
struct VoiceOption: Identifiable {
    let voice: AVSpeechSynthesisVoice
    var id: String { voice.identifier }
    var name: String { voice.name }
    var languageLabel: String {
        switch voice.language {
        case "zh-CN": return "普通话"
        case "zh-HK": return "粤语"
        case "zh-TW": return "台湾腔"
        case "en-US": return "英语 · 美国"
        case "en-GB": return "英语 · 英国"
        case "ja-JP": return "日语"
        case "ko-KR": return "韩语"
        default: return voice.language
        }
    }
    var qualityLabel: String? {
        switch voice.quality {
        case .premium: return "高级"
        case .enhanced: return "增强"
        default: return nil
        }
    }
    /// 试听句子（按语言选，听起来才对味）
    var previewText: String {
        if voice.language.hasPrefix("zh") { return "前方路口左转，继续直行五百米" }
        if voice.language.hasPrefix("ja") { return "次の交差点を左折し、五百メートル直進してください" }
        if voice.language.hasPrefix("ko") { return "앞 교차로에서 좌회전한 뒤 오백 미터 직진하세요" }
        return "Turn left at the intersection ahead, then continue for five hundred meters"
    }
}

enum VoiceCatalog {
    /// 可选语音：全部中文语音 + 几个好听的外语语音（系统自带）
    static func options() -> [VoiceOption] {
        let all = AVSpeechSynthesisVoice.speechVoices()
        let chinese = all.filter { $0.language.hasPrefix("zh") }
            .sorted { ($0.quality.rawValue, $1.language) > ($1.quality.rawValue, $0.language) }
        var foreign: [AVSpeechSynthesisVoice] = []
        for (language, limit) in [("en-US", 2), ("en-GB", 1), ("ja-JP", 1), ("ko-KR", 1)] {
            let matches = all.filter { $0.language == language }
                .sorted { $0.quality.rawValue > $1.quality.rawValue }
            foreign += matches.prefix(limit)
        }
        var seen = Set<String>()
        return (chinese + foreign)
            .filter { seen.insert($0.identifier).inserted }
            .map { VoiceOption(voice: $0) }
    }

    /// 按保存的标识取语音；没选过或语音已被系统移除时回落默认普通话
    static func voice(identifier: String) -> AVSpeechSynthesisVoice? {
        if !identifier.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            return voice
        }
        return AVSpeechSynthesisVoice(language: "zh-CN")
    }
}

/// 试听播放器（「我的」页选语音时用）
final class VoicePreviewPlayer: ObservableObject {
    private let synthesizer = AVSpeechSynthesizer()

    func preview(_ option: VoiceOption?, rate: SpeechRate) {
        synthesizer.stopSpeaking(at: .immediate)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
        try? session.setActive(true)
        let text = option?.previewText ?? "前方路口左转，继续直行五百米"
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = option?.voice ?? AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = rate.value
        synthesizer.speak(utterance)
    }
}

/// 路线规划 + 语音导航
final class RouteModel: NSObject, ObservableObject {
    @Published var state: RouteState = .idle
    @Published var transport: TransportMode = .driving
    @Published var destination: PlaceItem?
    @Published var route: MKRoute?
    @Published var errorText: String?
    @Published var currentStepIndex: Int = 0
    /// 剩余距离（米，估算）
    @Published var remainingDistance: Double = 0
    /// 路线变化计数，地图靠它判断要不要重画路线
    @Published var routeToken: Int = 0

    /// 到达回调（记最近去过）
    var onArrive: ((PlaceItem) -> Void)?
    /// 开始导航回调（记最近去过）
    var onStart: ((PlaceItem) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var lastSpokenStep = -1
    /// 每步终点缓存（原来每次定位都重新解析 polyline 坐标，导航时很费）
    private var stepEndCache: [CLLocation] = []
    private var stepEndCacheRoute: MKRoute?

    var steps: [MKRoute.Step] { route?.steps ?? [] }
    var isActive: Bool { destination != nil }

    var summaryText: String {
        guard let route else { return "" }
        let km = route.distance / 1000
        let dist = km < 1 ? "\(Int(route.distance)) 米" : String(format: "%.1f 公里", km)
        let mins = Int((route.expectedTravelTime / 60).rounded())
        let time = mins < 60 ? "约 \(mins) 分钟" : "约 \(mins / 60) 小时 \(mins % 60) 分钟"
        return "\(dist) · \(time)"
    }

    var currentInstruction: String {
        guard steps.indices.contains(currentStepIndex) else { return "" }
        let text = steps[currentStepIndex].instructions
        return text.isEmpty ? "继续前行" : text
    }

    // MARK: 规划

    func plan(to place: PlaceItem, from user: CLLocation?, transport: TransportMode? = nil) {
        if let transport { self.transport = transport }
        destination = place
        route = nil
        errorText = nil
        currentStepIndex = 0
        lastSpokenStep = -1
        guard let user else {
            state = .preview
            errorText = "还没定位到你的位置，先点右上角定位按钮"
            routeToken += 1
            return
        }
        state = .planning
        routeToken += 1

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: user.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: place.coordinate))
        request.transportType = self.transport.mkType
        request.requestsAlternateRoutes = false

        let mode = self.transport
        MKDirections(request: request).calculate { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self, self.destination?.id == place.id else { return }
                if let route = response?.routes.first {
                    self.route = route
                    self.remainingDistance = route.distance
                    self.state = .preview
                } else {
                    self.route = nil
                    self.state = .preview
                    if mode == .transit {
                        self.errorText = "该地区暂无公交数据，换驾车或步行试试"
                    } else {
                        self.errorText = "路线计算失败：\(error?.localizedDescription ?? "附近没有可走的路")"
                    }
                }
                self.routeToken += 1
            }
        }
    }

    func changeTransport(_ mode: TransportMode, from user: CLLocation?) {
        guard transport != mode else { return }
        transport = mode
        if state == .navigating { stopSpeech() }
        if let destination {
            plan(to: destination, from: user, transport: mode)
        }
    }

    // MARK: 导航

    func start() {
        guard let destination, route != nil else { return }
        state = .navigating
        currentStepIndex = firstMeaningfulStep()
        lastSpokenStep = currentStepIndex
        activateAudio()
        speak("开始导航，前往\(destination.name)，全程\(summaryText)。\(currentInstruction)")
        onStart?(destination)
    }

    func end() {
        stopSpeech()
        state = .idle
        destination = nil
        route = nil
        errorText = nil
        currentStepIndex = 0
        remainingDistance = 0
        routeToken += 1
    }

    /// 定位更新时调用：接近步骤终点自动推进并播报
    func onLocation(_ loc: CLLocation) {
        guard state == .navigating, let destination else { return }
        let destLoc = CLLocation(latitude: destination.latitude, longitude: destination.longitude)
        let toDest = loc.distance(from: destLoc)
        if toDest < 50 {
            state = .arrived
            speak("已到达\(destination.name)附近，导航结束")
            onArrive?(destination)
            return
        }
        // 剩余距离估算：到当前步骤终点 + 后面所有步骤
        if steps.indices.contains(currentStepIndex) {
            let stepEndDist = loc.distance(from: endLocation(ofStep: currentStepIndex))
            var remain = stepEndDist
            for i in (currentStepIndex + 1)..<steps.count {
                remain += steps[i].distance
            }
            // 变化 ≥10 米才发布，避免导航时界面跟着定位每秒重绘
            if abs(remain - remainingDistance) >= 10 {
                remainingDistance = remain
            }

            if stepEndDist < 40, currentStepIndex < steps.count - 1 {
                currentStepIndex += 1
                if currentStepIndex != lastSpokenStep {
                    lastSpokenStep = currentStepIndex
                    speak(currentInstruction)
                }
            }
        }
    }

    private func firstMeaningfulStep() -> Int {
        for (i, step) in steps.enumerated() where !step.instructions.isEmpty {
            return i
        }
        return 0
    }

    private func endLocation(ofStep index: Int) -> CLLocation {
        if stepEndCacheRoute !== route {
            stepEndCacheRoute = route
            stepEndCache = steps.map { step in
                let polyline = step.polyline
                guard polyline.pointCount > 0 else {
                    return CLLocation(latitude: destination?.latitude ?? 0,
                                      longitude: destination?.longitude ?? 0)
                }
                var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid,
                                                      count: polyline.pointCount)
                polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
                let last = coords[coords.count - 1]
                return CLLocation(latitude: last.latitude, longitude: last.longitude)
            }
        }
        guard stepEndCache.indices.contains(index) else {
            return CLLocation(latitude: destination?.latitude ?? 0,
                              longitude: destination?.longitude ?? 0)
        }
        return stepEndCache[index]
    }

    // MARK: 语音

    private func activateAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
        try? session.setActive(true)
    }

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        // 用「我的」页选的语音包和语速；没选过是默认普通话 + 正常语速
        let defaults = UserDefaults.standard
        utterance.voice = VoiceCatalog.voice(identifier: defaults.string(forKey: "voiceIdentifier") ?? "")
        utterance.rate = (SpeechRate(rawValue: defaults.string(forKey: "speechRate") ?? "") ?? .normal).value
        synthesizer.speak(utterance)
    }

    private func stopSpeech() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }
}
