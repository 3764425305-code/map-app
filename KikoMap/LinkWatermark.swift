// LinkWatermark.swift
// 链接去水印：粘贴分享链接，解析无水印视频并保存到相册
// iOS 16+，仅用于处理你自己拥有或已获授权的视频。

import SwiftUI
import AVKit
import Photos

// MARK: - 解析核心

enum LinkWatermark {

    enum ResolveError: LocalizedError {
        case noURL
        case notFound
        case downloadFailed(String)
        var errorDescription: String? {
            switch self {
            case .noURL: return "没有识别到链接，请粘贴完整的分享文案或链接"
            case .notFound: return "解析失败，这个链接暂时不支持或视频已被删除"
            case .downloadFailed(let msg): return "下载失败：\(msg)"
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

    /// 解析无水印视频直链
    static func resolve(_ pageURL: URL) async throws -> URL {
        var request = URLRequest(url: pageURL)
        request.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await URLSession.shared.data(for: request)
        let finalURL = response.url ?? pageURL
        let html = String(data: data, encoding: .utf8) ?? ""

        // 抖音：优先走分享页接口拿无水印地址
        if finalURL.host?.contains("douyin") == true,
           let videoID = douyinVideoID(from: finalURL, html: html),
           let url = try? await douyinPlayURL(videoID: videoID) {
            return url
        }

        // 通用：从页面里提取视频直链
        if let url = extractVideoURL(from: html) {
            return url
        }
        throw ResolveError.notFound
    }

    /// 下载视频到临时文件
    static func download(_ videoURL: URL, referer: URL?) async throws -> URL {
        var request = URLRequest(url: videoURL)
        request.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        if let referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        }
        let (tempURL, response) = try await URLSession.shared.download(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ResolveError.downloadFailed("服务器返回 \(http.statusCode)")
        }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("link_\(UUID().uuidString).mp4")
        try FileManager.default.moveItem(at: tempURL, to: dest)
        return dest
    }

    static func saveToPhotos(_ url: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }

    // MARK: 抖音

    private static func douyinVideoID(from url: URL, html: String) -> String? {
        // 链接形如 .../share/video/7123456789012345678/ 或 ?modal_id=...
        let patterns = [#"/video/(\d{10,})"#, #"modal_id=(\d{10,})"#,
                        #""aweme_id"\s*:\s*"(\d{10,})""#]
        for pattern in patterns {
            if let id = firstCapture(pattern, in: url.absoluteString) { return id }
            if let id = firstCapture(pattern, in: html) { return id }
        }
        return nil
    }

    private static func douyinPlayURL(videoID: String) async throws -> URL {
        let api = "https://www.iesdouyin.com/web/api/v2/aweme/iteminfo/?item_ids=\(videoID)"
        var request = URLRequest(url: URL(string: api)!)
        request.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = String(data: data, encoding: .utf8) ?? ""
        guard let raw = firstCapture(#""play_addr"\s*:\s*\{[^}]*"url_list"\s*:\s*\[\s*"([^"]+)""#,
                                     in: json) else {
            throw ResolveError.notFound
        }
        // playwm 是带水印地址，换成 play 即无水印
        let cleaned = unescape(raw).replacingOccurrences(of: "playwm", with: "play")
        guard let url = URL(string: cleaned) else { throw ResolveError.notFound }
        return url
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
    @State private var status: String?
    @State private var downloadedURL: URL?
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 16) {
            // 输入卡片（玻璃拟态）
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
                        status = nil
                        downloadedURL = nil
                        player = nil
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

            // 解析按钮（薄荷绿到蓝渐变）
            Button {
                Task { await run() }
            } label: {
                if isWorking {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text("解析中…")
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
            .background(
                KikoTheme.primaryGradient
            )
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .disabled(isWorking || inputText.isEmpty)
            .opacity(inputText.isEmpty ? 0.5 : 1)

            if let player {
                VideoPlayer(player: player)
                    .frame(height: 380)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
            }

            if downloadedURL != nil {
                Button {
                    Task { await save() }
                } label: {
                    Label("保存到相册", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                }
                .buttonStyle(.borderedProminent)
            }

            if let status {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Text("支持抖音、快手、小红书等分享链接，仅处理你自己或已获授权的视频。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
    }

    private func run() async {
        guard let pageURL = LinkWatermark.extractURL(from: inputText) else {
            status = LinkWatermark.ResolveError.noURL.localizedDescription
            return
        }
        isWorking = true
        status = "正在解析链接…"
        downloadedURL = nil
        player = nil
        defer { isWorking = false }

        do {
            let videoURL = try await LinkWatermark.resolve(pageURL)
            status = "解析成功，正在下载…"
            let fileURL = try await LinkWatermark.download(videoURL, referer: pageURL)
            downloadedURL = fileURL
            player = AVPlayer(url: fileURL)
            status = "下载完成，点下面保存到相册"
        } catch {
            status = error.localizedDescription
        }
    }

    private func save() async {
        guard let downloadedURL else { return }
        do {
            try await LinkWatermark.saveToPhotos(downloadedURL)
            status = "已保存到相册"
        } catch {
            status = "保存失败：\(error.localizedDescription)"
        }
    }
}
