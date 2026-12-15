// LinkWatermark.swift
// 链接去水印：粘贴分享链接，解析无水印视频（图文作品解析图片）并保存到相册
// iOS 16+，仅用于处理你自己拥有或已获授权的视频。

import SwiftUI
import AVKit
import Photos

// MARK: - 解析核心

enum LinkWatermark {

    enum Resolved {
        case video(URL)
        case images([URL])
    }

    enum ResolveError: LocalizedError {
        case noURL
        case notFound
        case downloadFailed(String)
        case invalidVideo
        case noPhotoPermission
        case saveFailed
        var errorDescription: String? {
            switch self {
            case .noURL: return "没有识别到链接，请粘贴完整的分享文案或链接"
            case .notFound: return "解析失败，这个链接暂时不支持或内容已被删除"
            case .downloadFailed(let msg): return "下载失败：\(msg)，点重试再试一次"
            case .invalidVideo: return "下载到的不是可播放的视频，可能链接已失效，点重试再试一次"
            case .noPhotoPermission: return "没有相册权限，请到「设置 → KikoMap → 照片」里允许添加照片"
            case .saveFailed: return "保存到相册失败，请重试一次"
            }
        }
    }

    private static let mobileUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// 从分享文案里提取第一个链接
    static func extractURL(from text: String) -> URL? {
        let pattern = #"https?://[^\s，。；、）)】\]]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return URL(string: String(text[range]))
    }

    /// 解析无水印视频直链；图文作品返回图片列表
    static func resolve(_ pageURL: URL) async throws -> Resolved {
        var request = URLRequest(url: pageURL)
        request.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await URLSession.shared.data(for: request)
        let finalURL = response.url ?? pageURL
        let html = String(data: data, encoding: .utf8) ?? ""

        // 抖音图文作品：/share/note/ 或 aweme_type 2，play_addr 是背景音乐 mp3，不能当视频
        let isNote = finalURL.path.contains("/share/note/")
            || html.contains(#""aweme_type":2"#)
        if isNote {
            let images = extractNoteImages(from: html)
            if !images.isEmpty { return .images(images) }
            throw ResolveError.notFound
        }

        // 通用：从页面里提取视频直链
        if let url = extractVideoURL(from: html) {
            return .video(url)
        }
        throw ResolveError.notFound
    }

    /// 图文作品图片：每张图取 url_list 第一个地址，按 uri 去重
    private static func extractNoteImages(from html: String) -> [URL] {
        // 只在 images 数组里找，避开 cover 封面（分辨率更低）
        let scope: String
        if let range = html.range(of: #""images":[{"#) {
            scope = String(html[range.lowerBound...])
        } else {
            scope = html
        }
        let pattern = #""uri":"(tos-cn[^"]+)","url_list":\["([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen = Set<String>()
        var urls: [URL] = []
        for match in regex.matches(in: scope, range: NSRange(scope.startIndex..., in: scope)) {
            guard match.numberOfRanges > 2,
                  let uriRange = Range(match.range(at: 1), in: scope),
                  let urlRange = Range(match.range(at: 2), in: scope) else { continue }
            let uri = String(html[uriRange])
            guard !seen.contains(uri) else { continue }
            seen.insert(uri)
            if let url = URL(string: unescape(String(html[urlRange]))) {
                urls.append(url)
            }
        }
        return urls
    }

    // MARK: 下载（带进度）

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
        var continuation: CheckedContinuation<URL, Error>?
        var onProgress: ((Double) -> Void)?

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            if totalBytesExpectedToWrite > 0 {
                onProgress?(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            if let http = downloadTask.response as? HTTPURLResponse,
               http.statusCode != 200 {
                continuation?.resume(throwing:
                    ResolveError.downloadFailed("服务器返回 \(http.statusCode)"))
                continuation = nil
                return
            }
            let type = downloadTask.response?.mimeType ?? ""
            if type.contains("text/html") || type.contains("application/json") {
                continuation?.resume(throwing: ResolveError.invalidVideo)
                continuation = nil
                return
            }
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("link_\(UUID().uuidString).mp4")
            do {
                try FileManager.default.moveItem(at: location, to: dest)
                continuation?.resume(returning: dest)
            } catch {
                continuation?.resume(throwing: ResolveError.downloadFailed("文件保存出错"))
            }
            continuation = nil
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            if let error {
                continuation?.resume(throwing:
                    ResolveError.downloadFailed(error.localizedDescription))
                continuation = nil
            }
        }
    }

    /// 下载视频到临时文件（.mp4），带 Referer/UA 跟随重定向，校验可播放
    static func download(_ videoURL: URL, referer: URL?,
                         onProgress: @escaping (Double) -> Void) async throws -> URL {
        var request = URLRequest(url: videoURL)
        request.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue((referer?.absoluteString) ?? "https://www.douyin.com/",
                         forHTTPHeaderField: "Referer")
        let delegate = DownloadDelegate()
        delegate.onProgress = onProgress
        let session = URLSession(configuration: .default, delegate: delegate,
                                 delegateQueue: nil)
        let fileURL: URL = try await withCheckedThrowingContinuation { cont in
            delegate.continuation = cont
            session.downloadTask(with: request).resume()
        }
        session.finishTasksAndInvalidate()

        // 校验：大小、时长、视频轨道，挡住 mp3/错误页冒充 mp4
        let size = (try? FileManager.default
            .attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
        let asset = AVURLAsset(url: fileURL)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        guard size > 10_000, duration > 0, !videoTracks.isEmpty else {
            try? FileManager.default.removeItem(at: fileURL)
            throw ResolveError.invalidVideo
        }
        return fileURL
    }

    /// 下载图文图片（转 JPEG，相册兼容性最好）
    static func downloadImages(_ urls: [URL], referer: URL?) async throws -> [UIImage] {
        var images: [UIImage] = []
        for url in urls {
            var request = URLRequest(url: url)
            request.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
            request.setValue((referer?.absoluteString) ?? "https://www.douyin.com/",
                             forHTTPHeaderField: "Referer")
            if let (data, _) = try? await URLSession.shared.data(for: request),
               let image = UIImage(data: data) {
                images.append(image)
            }
        }
        guard !images.isEmpty else {
            throw ResolveError.downloadFailed("图片下载不下来")
        }
        return images
    }

    // MARK: 保存到相册

    private static func ensurePhotoPermission() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw ResolveError.noPhotoPermission
        }
    }

    static func saveVideoToPhotos(_ url: URL) async throws {
        try await ensurePhotoPermission()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        } catch {
            throw ResolveError.saveFailed
        }
    }

    static func saveImagesToPhotos(_ images: [UIImage]) async throws {
        try await ensurePhotoPermission()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for image in images {
                    if let data = image.jpegData(compressionQuality: 0.95) {
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, data: data, options: nil)
                    }
                }
            }
        } catch {
            throw ResolveError.saveFailed
        }
    }

    // MARK: 通用提取

    private static func extractVideoURL(from html: String) -> URL? {
        let patterns = [
            // 抖音分享页：play_addr 的 url_list（playwm 换 play 即无水印）
            #""play_addr"\s*:\s*\{[^}]*"url_list"\s*:\s*\[\s*"([^"]+)""#,
            #"(https?:\\u002F\\u002Faweme\.snssdk\.com[^"]+)""#,
            #"<meta[^>]+property="og:video"[^>]+content="([^"]+)""#,
            #""playAddr"\s*:\s*"([^"]+)""#,
            #""play_url"\s*:\s*"([^"]+)""#,
            #""video_url"\s*:\s*"([^"]+)""#,
            #"(https?://[^"'\s\\]+\.mp4[^"'\s\\]*)"#
        ]
        for pattern in patterns {
            guard let raw = firstCapture(pattern, in: html) else { continue }
            let cleaned = unescape(raw)
                .replacingOccurrences(of: "playwm", with: "play")
            // 背景音乐 mp3 不是视频，跳过
            if cleaned.contains(".mp3") { continue }
            if let url = URL(string: cleaned), url.scheme?.hasPrefix("http") == true {
                return url
            }
        }
        return nil
    }

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

// MARK: - 界面

struct LinkWatermarkView: View {
    @State private var inputText = ""
    @State private var isWorking = false
    @State private var isSaving = false
    @State private var status: String?
    @State private var failed = false
    @State private var progress: Double?
    @State private var downloadedURL: URL?
    @State private var player: AVPlayer?
    @State private var images: [UIImage] = []
    @FocusState private var inputFocused: Bool

    private var hasResult: Bool { downloadedURL != nil || !images.isEmpty }
    private var linkDetected: Bool {
        LinkWatermark.extractURL(from: inputText) != nil
    }

    var body: some View {
        VStack(spacing: 18) {
            inputCard
            parseButton

            if isWorking, let progress {
                downloadProgress(progress)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            previewArea

            if hasResult {
                saveButton
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if failed && !isWorking {
                retryButton
            }

            if let status {
                statusBanner(status)
            }

            footerHint
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: hasResult)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: isWorking)
    }

    // MARK: 输入卡

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(KikoTheme.primaryGradient, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("粘贴分享链接")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(KikoTheme.ink)
                    Text("整段分享文案粘进来就行")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if linkDetected {
                    Label("已识别链接", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(KikoTheme.mint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(KikoTheme.mint.opacity(0.14), in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                }
            }

            TextField("把分享文案或链接粘贴到这里", text: $inputText, axis: .vertical)
                .lineLimit(3...5)
                .font(.system(size: 15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($inputFocused)
                .padding(14)
                .background(Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(inputFocused ? KikoTheme.mint.opacity(0.7)
                                             : Color.primary.opacity(0.06),
                                lineWidth: inputFocused ? 1.5 : 1)
                )
                .animation(.easeInOut(duration: 0.2), value: inputFocused)

            HStack(spacing: 10) {
                capsuleButton(title: "粘贴", icon: "doc.on.clipboard",
                              tinted: true) {
                    haptic()
                    if let pasted = UIPasteboard.general.string {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                            inputText = pasted
                        }
                    }
                }
                capsuleButton(title: "清空", icon: "trash",
                              tinted: false) {
                    haptic()
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                        inputText = ""
                        resetResult()
                        status = nil
                    }
                }
            }
        }
        .padding(18)
        .glassCard(radius: 26)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: linkDetected)
    }

    private func capsuleButton(title: String, icon: String, tinted: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tinted ? KikoTheme.mint : Color.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(tinted ? KikoTheme.mint.opacity(0.14)
                                   : Color.primary.opacity(0.06),
                            in: Capsule())
        }
        .buttonStyle(PressStyle())
    }

    // MARK: 解析按钮 + 下载进度

    private var parseButton: some View {
        Button {
            haptic(.medium)
            inputFocused = false
            Task { await run() }
        } label: {
            HStack(spacing: 8) {
                if isWorking {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 17, weight: .bold))
                }
                Text(isWorking ? progressText : "解析无水印视频")
                    .font(.system(size: 17, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(KikoTheme.primaryGradient,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: KikoTheme.mint.opacity(0.38), radius: 12, y: 6)
        }
        .buttonStyle(PressStyle())
        .disabled(isWorking || inputText.isEmpty)
        .opacity(inputText.isEmpty && !isWorking ? 0.45 : 1)
    }

    private func downloadProgress(_ value: Double) -> some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(KikoTheme.primaryGradient)
                        .frame(width: max(10, geo.size.width * value))
                        .animation(.easeInOut(duration: 0.25), value: value)
                }
            }
            .frame(height: 10)
            HStack {
                Label("正在下载", systemImage: "arrow.down.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(value * 100))%")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(KikoTheme.mint)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: 预览区

    @ViewBuilder
    private var previewArea: some View {
        if let player {
            VideoPlayer(player: player)
                .frame(height: 380)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(alignment: .topLeading) { previewBadge("视频", icon: "play.fill") }
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        } else if let first = images.first {
            VStack(spacing: 10) {
                Image(uiImage: first)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 380)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        previewBadge("图文 · \(images.count) 张", icon: "photo.fill")
                    }
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                if images.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 56, height: 56)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
            }
        } else if !isWorking {
            // 空状态占位
            VStack(spacing: 10) {
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(KikoTheme.mint.opacity(0.55))
                Text("解析后在这里预览")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("视频和图文作品都可以")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 190)
            .background(Color(.systemBackground).opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(KikoTheme.mint.opacity(0.35),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
            )
        }
    }

    private func previewBadge(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.45), in: Capsule())
            .padding(12)
    }

    // MARK: 保存 / 重试 / 状态

    private var saveButton: some View {
        Button {
            haptic(.medium)
            Task { await save() }
        } label: {
            HStack(spacing: 8) {
                if isSaving {
                    ProgressView().tint(.white)
                    Text("保存中…")
                        .font(.system(size: 16, weight: .bold))
                } else {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 16, weight: .bold))
                    Text(images.isEmpty ? "保存到相册"
                                        : "保存 \(images.count) 张图片到相册")
                        .font(.system(size: 16, weight: .bold))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(KikoTheme.primaryGradient,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: KikoTheme.mint.opacity(0.35), radius: 10, y: 5)
        }
        .buttonStyle(PressStyle())
        .disabled(isSaving)
    }

    private var retryButton: some View {
        Button {
            haptic()
            Task { await run() }
        } label: {
            Label("重试", systemImage: "arrow.clockwise")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(KikoTheme.mint)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(KikoTheme.mint.opacity(0.12), in: Capsule())
                .overlay(Capsule().stroke(KikoTheme.mint.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(PressStyle())
    }

    private func statusBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: failed ? "exclamationmark.triangle.fill"
                                     : "checkmark.circle.fill")
                .foregroundStyle(failed ? Color.orange : KikoTheme.mint)
            Text(text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background((failed ? Color.orange : KikoTheme.mint).opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var footerHint: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(["抖音", "快手", "小红书"], id: \.self) { name in
                    Text(name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color(.systemBackground).opacity(0.7), in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.06), lineWidth: 1))
                }
            }
            Text("支持以上平台分享链接，图文作品保存图片。\n仅处理你自己或已获授权的内容。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .padding(.top, 2)
    }

    private var progressText: String {
        if let progress {
            return "下载中 \(Int(progress * 100))%"
        }
        return "解析中…"
    }

    private func resetResult() {
        if let downloadedURL {
            try? FileManager.default.removeItem(at: downloadedURL)
        }
        downloadedURL = nil
        player = nil
        images = []
        failed = false
        progress = nil
    }

    private func run() async {
        guard let pageURL = LinkWatermark.extractURL(from: inputText) else {
            status = LinkWatermark.ResolveError.noURL.localizedDescription
            failed = true
            return
        }
        isWorking = true
        failed = false
        status = "正在解析链接…"
        resetResult()
        defer {
            isWorking = false
            progress = nil
        }

        do {
            switch try await LinkWatermark.resolve(pageURL) {
            case .video(let videoURL):
                status = "解析成功，正在下载…"
                let fileURL = try await LinkWatermark.download(
                    videoURL, referer: pageURL
                ) { value in
                    Task { @MainActor in progress = value }
                }
                downloadedURL = fileURL
                player = AVPlayer(url: fileURL)
                status = "下载完成，点下面保存到相册"
            case .images(let urls):
                status = "这是图文作品，正在下载图片…"
                images = try await LinkWatermark.downloadImages(urls, referer: pageURL)
                status = "图片下载完成，点下面保存到相册"
            }
        } catch {
            status = error.localizedDescription
            failed = true
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if !images.isEmpty {
                try await LinkWatermark.saveImagesToPhotos(images)
                status = "已保存 \(images.count) 张图片到相册"
            } else if let downloadedURL {
                try await LinkWatermark.saveVideoToPhotos(downloadedURL)
                status = "已保存到相册"
            }
            failed = false
        } catch {
            status = error.localizedDescription
            failed = true
        }
    }
}
