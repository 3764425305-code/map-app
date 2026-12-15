import SwiftUI
import AVKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - 本地视频模型

struct LocalVideo: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var fileName: String
    var sizeBytes: Int64
    var duration: Double
    var importedAt: Date

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
    var durationText: String {
        let total = Int(duration.rounded())
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

final class VideoLibrary: ObservableObject {
    @Published var videos: [LocalVideo] = []
    @Published var importing = false
    @Published var errorText: String?

    private var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Videos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private var metaURL: URL { folder.appendingPathComponent("videos.json") }

    init() { load() }

    func url(for video: LocalVideo) -> URL { folder.appendingPathComponent(video.fileName) }

    private func load() {
        guard let data = try? Data(contentsOf: metaURL),
              let decoded = try? JSONDecoder().decode([LocalVideo].self, from: data) else {
            videos = []
            return
        }
        // 文件已不在的条目去掉，列表只显示真能播的
        videos = decoded.filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(videos) {
            try? data.write(to: metaURL, options: .atomic)
        }
    }

    /// 把外部视频文件复制进 App 本地保存
    func importFile(from source: URL, displayName: String?) {
        importing = true
        errorText = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
            let id = UUID().uuidString
            let fileName = "\(id).\(ext)"
            let dest = self.folder.appendingPathComponent(fileName)
            do {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: source, to: dest)
            } catch {
                DispatchQueue.main.async {
                    self.importing = false
                    self.errorText = "导入失败，这个视频读不出来，换一个试试"
                }
                return
            }
            let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let asset = AVURLAsset(url: dest)
            let duration = CMTimeGetSeconds(asset.duration)
            let rawName = displayName ?? source.deletingPathExtension().lastPathComponent
            let name = rawName.trimmingCharacters(in: .whitespaces).isEmpty ? "视频" : rawName
            let item = LocalVideo(id: id, name: name, fileName: fileName,
                                  sizeBytes: size,
                                  duration: duration.isFinite ? duration : 0,
                                  importedAt: Date())
            DispatchQueue.main.async {
                self.videos.insert(item, at: 0)
                self.save()
                self.importing = false
            }
        }
    }

    func remove(_ video: LocalVideo) {
        try? FileManager.default.removeItem(at: url(for: video))
        videos.removeAll { $0.id == video.id }
        save()
    }
}

// MARK: - 相册选视频（PHPicker，拿到文件再复制进 App）

struct PhotoVideoPicker: UIViewControllerRepresentable {
    var onPick: (URL, String?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .videos
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoVideoPicker
        init(_ parent: PhotoVideoPicker) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.dismiss()
            guard let provider = results.first?.itemProvider else { return }
            let type = UTType.movie.identifier
            guard provider.hasItemConformingToTypeIdentifier(type) else { return }
            let name = provider.suggestedName
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url else { return }
                // 系统给的是临时文件，先复制到自己的临时位置再交给导入
                let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("pick-\(UUID().uuidString).\(ext)")
                try? FileManager.default.copyItem(at: url, to: tmp)
                DispatchQueue.main.async { self.parent.onPick(tmp, name) }
            }
        }
    }
}

// MARK: - 文件选视频

struct FileVideoPicker: UIViewControllerRepresentable {
    var onPick: (URL, String?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.movie, .video], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: FileVideoPicker
        init(_ parent: FileVideoPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.dismiss()
            guard let url = urls.first else { return }
            parent.onPick(url, url.deletingPathExtension().lastPathComponent)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

// MARK: - 视频页

struct VideosView: View {
    @StateObject private var library = VideoLibrary()
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var playing: LocalVideo?
    @State private var deleting: LocalVideo?
    @State private var showWatermark = false

    private let ink = Color(red: 0.07, green: 0.16, blue: 0.19)
    private let mint = Color(red: 0.05, green: 0.78, blue: 0.62)

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.93, green: 0.97, blue: 0.96),
                                    Color(red: 0.88, green: 0.94, blue: 0.97)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    importButtons
                    watermarkButton
                    if let err = library.errorText {
                        Text(err)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.red)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard(radius: 18)
                    }
                    if library.videos.isEmpty && !library.importing {
                        emptyState
                    } else {
                        ForEach(library.videos) { video in
                            videoRow(video)
                        }
                    }
                    Color.clear.frame(height: 96)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
            }
        }
        .sheet(isPresented: $showPhotoPicker) {
            PhotoVideoPicker { url, name in library.importFile(from: url, displayName: name) }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showFilePicker) {
            FileVideoPicker { url, name in library.importFile(from: url, displayName: name) }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showWatermark) {
            WatermarkRemoverView()
        }
        .fullScreenCover(item: $playing) { video in
            VideoPlayerPage(url: library.url(for: video), title: video.name)
        }
        .confirmationDialog("删除这个视频？", isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible) {
            Button("确认删除", role: .destructive) {
                if let v = deleting { library.remove(v); haptic(.medium) }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text("只删 App 里保存的这份，相册和文件里的原视频不受影响")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("视频")
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(ink)
            Text(library.videos.isEmpty ? "把视频存进 App，随时打开看"
                                        : "已保存 \(library.videos.count) 个视频，存在本机")
                .font(.system(size: 15))
                .foregroundColor(.secondary)
        }
    }

    private var importButtons: some View {
        HStack(spacing: 12) {
            importButton(icon: "photo.on.rectangle.angled", title: "从相册选") {
                haptic(); showPhotoPicker = true
            }
            importButton(icon: "folder", title: "从文件选") {
                haptic(); showFilePicker = true
            }
            if library.importing {
                VStack(spacing: 6) {
                    ProgressView()
                    Text("导入中").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                }
                .frame(width: 64)
            }
        }
    }

    private func importButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                Text(title).font(.system(size: 16, weight: .bold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity).frame(height: 54)
            .background(LinearGradient(colors: [mint, Color(red: 0.02, green: 0.55, blue: 0.75)],
                                       startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: mint.opacity(0.4), radius: 14, x: 0, y: 7)
        }
        .buttonStyle(PressStyle())
        .disabled(library.importing)
    }

    private var watermarkButton: some View {
        Button {
            haptic(); showWatermark = true
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "wand.and.stars").font(.system(size: 19, weight: .semibold))
                Text("视频去水印").font(.system(size: 16, weight: .bold))
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).opacity(0.7)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity).frame(height: 54)
            .background(LinearGradient(colors: [Color(red: 0.45, green: 0.30, blue: 0.95),
                                                Color(red: 0.85, green: 0.30, blue: 0.65)],
                                       startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color(red: 0.45, green: 0.30, blue: 0.95).opacity(0.4), radius: 14, x: 0, y: 7)
        }
        .buttonStyle(PressStyle())
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(mint.opacity(0.15)).frame(width: 92, height: 92)
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 42))
                    .foregroundColor(mint)
            }
            Text("还没有视频")
                .font(.system(size: 19, weight: .bold)).foregroundColor(ink)
            Text("点上面「从相册选」或「从文件选」，\n视频会复制一份存进 App 里")
                .font(.system(size: 15)).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .glassCard(radius: 28)
    }

    private func videoRow(_ video: LocalVideo) -> some View {
        HStack(spacing: 14) {
            VideoThumbnail(url: library.url(for: video))
                .frame(width: 112, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Text(video.durationText)
                        .font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .padding(5)
                }
                .overlay {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 30))
                        .foregroundColor(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 2)
                }

            VStack(alignment: .leading, spacing: 5) {
                Text(video.name)
                    .font(.system(size: 16, weight: .bold)).foregroundColor(ink)
                    .lineLimit(2)
                Text("\(video.durationText) · \(video.sizeText)")
                    .font(.system(size: 13)).foregroundColor(.secondary)
                Text(video.importedAt, style: .date)
                    .font(.system(size: 12)).foregroundColor(.secondary.opacity(0.8))
            }
            Spacer(minLength: 0)

            Menu {
                Button(role: .destructive) {
                    deleting = video
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 40, height: 40)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
        }
        .padding(14)
        .glassCard(radius: 24)
        .contentShape(Rectangle())
        .onTapGesture {
            haptic()
            playing = video
        }
    }
}

// MARK: - 封面缩略图

struct VideoThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.16, blue: 0.19),
                                    Color(red: 0.05, green: 0.35, blue: 0.4)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
        }
        .clipped()
        .task { await load() }
    }

    private func load() async {
        guard image == nil else { return }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 360)
        let time = CMTime(seconds: min(1.0, max(0, CMTimeGetSeconds(asset.duration) / 2)),
                          preferredTimescale: 600)
        if let cg = try? await generator.image(at: time).image {
            image = UIImage(cgImage: cg)
        }
    }
}

// MARK: - 全屏播放

struct VideoPlayerPage: View {
    let url: URL
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                ProgressView().tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 12) {
                Button {
                    haptic()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.black.opacity(0.5), in: Circle())
                }
                .buttonStyle(PressStyle())
                Text(title)
                    .font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.6), radius: 4, x: 0, y: 1)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
        .onAppear {
            let p = AVPlayer(url: url)
            player = p
            p.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
