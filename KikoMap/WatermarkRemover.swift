// WatermarkRemover.swift
// 视频去水印（并入 KikoMap，从「视频」页进入）
// iOS 16+，仅用于处理你自己拥有或已获授权的视频。

import SwiftUI
import PhotosUI
import AVFoundation
import CoreImage
import Photos
import UniformTypeIdentifiers

// MARK: - 视频导入

struct VideoFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("input_\(UUID().uuidString).mov")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return VideoFile(url: dest)
        }
    }
}

// MARK: - 去水印核心

enum WatermarkRemover {

    enum Mode: String, CaseIterable, Identifiable {
        case clonePatch = "邻近填补"
        case blur = "模糊遮盖"
        var id: String { rawValue }
    }

    enum RemoverError: LocalizedError {
        case exportFailed(String)
        var errorDescription: String? {
            switch self {
            case .exportFailed(let msg): return "导出失败：\(msg)"
            }
        }
    }

    /// normalizedRect：相对画面的归一化矩形（0...1），原点在左上角
    static func process(inputURL: URL,
                        normalizedRect r: CGRect,
                        mode: Mode,
                        onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let asset = AVURLAsset(url: inputURL)
        let context = CIContext()

        let composition = try await AVMutableVideoComposition.videoComposition(
            with: asset,
            applyingCIFiltersWithHandler: { request in
                let output = render(request.sourceImage, r, mode)
                request.finish(with: output, context: context)
            }
        )

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("output_\(UUID().uuidString).mov")

        guard let export = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw RemoverError.exportFailed("无法创建导出会话")
        }
        export.videoComposition = composition
        export.outputURL = outURL
        export.outputFileType = .mov

        // 导出进度轮询
        let progressTask = Task {
            while !Task.isCancelled {
                onProgress(Double(export.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        defer { progressTask.cancel() }

        // await export.export() 是 iOS 18+ 的 API，旧系统走回调版
        if #available(iOS 18.0, *) {
            await export.export()
        } else {
            await withCheckedContinuation { cont in
                export.exportAsynchronously { cont.resume() }
            }
        }
        onProgress(1)

        guard export.status == .completed else {
            throw RemoverError.exportFailed(
                export.error?.localizedDescription ?? "未知错误"
            )
        }
        return outURL
    }

    /// 单帧处理
    private static func render(_ src: CIImage, _ r: CGRect, _ mode: Mode) -> CIImage {
        let e = src.extent
        // CoreImage 坐标原点在左下角，需要翻转 y
        let dest = CGRect(
            x: e.minX + r.minX * e.width,
            y: e.minY + (1 - r.maxY) * e.height,
            width: r.width * e.width,
            height: r.height * e.height
        ).integral

        let f = max(3, min(dest.width, dest.height) * 0.15)   // 羽化宽度
        let clamped = src.clampedToExtent()

        let patch: CIImage
        switch mode {
        case .blur:
            let sigma = max(dest.width, dest.height) * 0.12
            patch = clamped.applyingGaussianBlur(sigma: sigma)

        case .clonePatch:
            // 从水印正上方（放不下就取正下方）复制一块背景盖上去
            let expanded = dest.insetBy(dx: -f * 2, dy: -f * 2)
            var shift = expanded.height
            if expanded.maxY + shift > e.maxY { shift = -shift }
            let srcRect = expanded.offsetBy(dx: 0, dy: shift)
            patch = clamped
                .cropped(to: srcRect)
                .transformed(by: CGAffineTransform(translationX: 0, y: -shift))
        }

        // 羽化遮罩，让边缘自然过渡
        let mask = CIImage(color: .white)
            .cropped(to: dest.insetBy(dx: -f * 0.5, dy: -f * 0.5))
            .applyingGaussianBlur(sigma: f * 0.4)

        let blended = patch.applyingFilter(
            "CIBlendWithAlphaMask",
            parameters: [
                kCIInputBackgroundImageKey: src,
                kCIInputMaskImageKey: mask
            ]
        )
        return blended.cropped(to: e)
    }

    static func thumbnail(for url: URL) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        // 很短的视频在 0.5 秒处可能取不到帧，按时长钳制
        let duration = (try? await asset.load(.duration).seconds) ?? 1
        let seconds = min(0.5, max(duration / 2, 0.1))
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard let result = try? await gen.image(at: time) else { return nil }
        return UIImage(cgImage: result.image)
    }

    static func saveToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw LinkWatermark.ResolveError.noPhotoPermission
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        } catch {
            throw LinkWatermark.ResolveError.saveFailed
        }
    }
}

// MARK: - 界面

struct WatermarkRemoverView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0   // 0 链接去水印 1 本地视频
    @State private var pickerItem: PhotosPickerItem?
    @State private var inputURL: URL?
    @State private var thumbnail: UIImage?
    @State private var rect = CGRect(x: 0.05, y: 0.05, width: 0.25, height: 0.08)
    @State private var mode: WatermarkRemover.Mode = .clonePatch
    @State private var isProcessing = false
    @State private var progress: Double = 0
    @State private var message: String?
    @Namespace private var tabNamespace

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    headerBanner
                    capsuleTabs

                    if tab == 0 {
                        LinkWatermarkView()
                    } else {
                        localContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(LinearGradient(
                colors: [Color(red: 0.93, green: 0.98, blue: 0.96), Color(red: 0.95, green: 0.97, blue: 0.99)],
                startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: pickerItem) { item in
                Task { await load(item) }
            }
        }
    }

    // MARK: 顶部渐变标题区

    private var headerBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(Color.white.opacity(0.22), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                Text("视频去水印")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
                Text("粘贴链接，一键去水印保存")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
            }

            Spacer()

            Button {
                haptic()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.22), in: Circle())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .background(KikoTheme.primaryGradient,
                    in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: KikoTheme.mint.opacity(0.35), radius: 14, y: 7)
    }

    // MARK: 胶囊滑动分段

    private var capsuleTabs: some View {
        HStack(spacing: 4) {
            tabButton(title: "链接去水印", icon: "link", value: 0)
            tabButton(title: "本地视频", icon: "film", value: 1)
        }
        .padding(4)
        .background(Color(.systemBackground).opacity(0.75), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1))
        .shadow(color: .black.opacity(0.07), radius: 8, y: 3)
    }

    private func tabButton(title: String, icon: String, value: Int) -> some View {
        Button {
            haptic()
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                tab = value
            }
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(tab == value ? .white : Color.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background {
                    if tab == value {
                        Capsule()
                            .fill(KikoTheme.primaryGradient)
                            .matchedGeometryEffect(id: "watermarkTab", in: tabNamespace)
                            .shadow(color: KikoTheme.mint.opacity(0.35), radius: 7, y: 3)
                    }
                }
        }
        .buttonStyle(PressStyle())
    }

    private var localContent: some View {
        VStack(spacing: 16) {
                    PhotosPicker(selection: $pickerItem, matching: .videos) {
                        Label("选择视频", systemImage: "video.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    if let thumbnail {
                        Text("在画面上拖动，框住水印")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        selectionPreview(thumbnail)

                        Picker("方式", selection: $mode) {
                            ForEach(WatermarkRemover.Mode.allCases) {
                                Text($0.rawValue).tag($0)
                            }
                        }
                        .pickerStyle(.segmented)

                        Button {
                            Task { await run() }
                        } label: {
                            if isProcessing {
                                HStack {
                                    ProgressView()
                                    Text("处理中 \(Int(progress * 100))%")
                                }
                                .frame(maxWidth: .infinity)
                            } else {
                                Text("去水印并保存到相册")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isProcessing)
                    }

                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
        }
    }

    // 预览图 + 拖动框选
    private func selectionPreview(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .overlay(
                GeometryReader { geo in
                    let size = geo.size
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle())
                        Rectangle()
                            .fill(Color.red.opacity(0.2))
                            .overlay(Rectangle().stroke(Color.red, lineWidth: 2))
                            .frame(width: rect.width * size.width,
                                   height: rect.height * size.height)
                            .offset(x: rect.minX * size.width,
                                    y: rect.minY * size.height)
                            .allowsHitTesting(false)
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                let a = normalize(v.startLocation, in: size)
                                let b = normalize(v.location, in: size)
                                rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                              width: abs(a.x - b.x),
                                              height: abs(a.y - b.y))
                            }
                    )
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func normalize(_ p: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(max(p.x / size.width, 0), 1),
                y: min(max(p.y / size.height, 0), 1))
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        message = nil
        do {
            guard let video = try await item.loadTransferable(type: VideoFile.self) else {
                message = "无法读取该视频"
                return
            }
            inputURL = video.url
            thumbnail = await WatermarkRemover.thumbnail(for: video.url)
        } catch {
            message = "读取失败：\(error.localizedDescription)"
        }
    }

    private func run() async {
        guard let inputURL else { return }
        guard rect.width > 0.01, rect.height > 0.01 else {
            message = "请先在画面上拖出水印区域"
            return
        }
        isProcessing = true
        progress = 0
        message = nil
        defer { isProcessing = false }

        do {
            let out = try await WatermarkRemover.process(
                inputURL: inputURL, normalizedRect: rect, mode: mode,
                onProgress: { value in
                    Task { @MainActor in progress = value }
                }
            )
            try await WatermarkRemover.saveToPhotos(out)
            message = "已保存到相册"
        } catch {
            message = error.localizedDescription
        }
    }
}
