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

    var body: some View {
        VStack(spacing: 16) {
            // 输入卡片
            VStack(alignment: .leading, spacing: 12) {
                Text("粘贴视频分享链接")
                    .font(.headline)
                TextField("把分享文案或链接粘贴到这里", text: $inputText, axis: .vertical)
                    .lineLimit(3...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                HStack(spacing: 12) {
                    Button {
                        if let pasted = UIPasteboard.general.string {
                            inputText = pasted
                        }
                    } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        inputText = ""
                        resetResult()
                        status = nil
                    } label: {
                        Label("清空", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(18)
            .background(Color(.systemBackground).opacity(0.94))
            .clipShape(RoundedRectangle(cornerRadius: 26))
            .overlay(
                RoundedRectangle(cornerRadius: 26)
                    .stroke(Color.white.opacity(0.55), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.10), radius: 8, y: 4)

            // 解析按钮（主题渐变）
            Button {
                Task { await run() }
            } label: {
                if isWorking {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text(progressText)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                } else {
                    Text("解析无水印视频")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                }
            }
            .foregroundStyle(.white)
            .background(KikoTheme.primaryGradient)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .disabled(isWorking || inputText.isEmpty)
            .opacity(inputText.isEmpty ? 0.5 : 1)

            if isWorking, let progress {
                ProgressView(value: progress)
                    .tint(KikoTheme.mint)
            }

            // 本地文件预览（下载完才播，不黑屏）
            if let player {
                VideoPlayer(player: player)
                    .frame(height: 380)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
            }

            if let first = images.first {
                VStack(spacing: 8) {
                    Image(uiImage: first)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 380)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                    Text("图文作品，共 \(images.count) 张图片")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if downloadedURL != nil || !images.isEmpty {
                Button {
                    Task { await save() }
                } label: {
                    if isSaving {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("保存中…")
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                    } else {
                        Label(images.isEmpty ? "保存到相册" : "保存 \(images.count) 张图片到相册",
                              systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving)
            }

            if failed && !isWorking {
                Button {
                    Task { await run() }
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .buttonStyle(.bordered)
            }

            if let status {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Text("支持抖音、快手、小红书等分享链接，图文作品保存图片。仅处理你自己或已获授权的内容。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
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
