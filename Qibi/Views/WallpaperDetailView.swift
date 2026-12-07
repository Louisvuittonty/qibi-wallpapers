import SwiftUI

@MainActor
struct WallpaperDetailView: View {
    let wallpaper: Wallpaper
    @EnvironmentObject var favorites: FavoritesStore
    @StateObject private var photoSaver = PhotoSaver()
    @State private var detailedWallpaper: Wallpaper?
    @State private var detailLoading = false
    @State private var detailError: String?
    @State private var detailRetry = 0
    @State private var detailRequest = UUID()
    @State private var saveTask: Task<Void, Never>?

    private let accent = Color(red: 0.38, green: 0.72, blue: 0.60)
    private let background = Color(red: 0.045, green: 0.055, blue: 0.055)

    init(wallpaper: Wallpaper) { self.wallpaper = wallpaper }

    private var current: Wallpaper {
        if let detailedWallpaper, detailedWallpaper.id == wallpaper.id { return detailedWallpaper }
        return wallpaper
    }
    private var originalURL: URL? { Self.externalURL(current.url.absoluteString) }
    private var sourceURL: URL? { Self.externalURL(current.source) }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ZoomableImageView(url: current.path)
                        .frame(height: min(max(geometry.size.height * 0.58, 300), 700))
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    overview
                    detailStatus
                    information
                    if let tags = current.tags, !tags.isEmpty {
                        tagsSection(tags)
                    }
                    sourceSection
                    Text("预览已优化内存占用，保存时下载原图。图片版权归原作者所有；其他用途请先确认授权。")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
        }
        .background(background.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(accent)
        .environment(\.colorScheme, .dark)
        .navigationTitle("壁纸预览")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .task(id: "\(wallpaper.id)|\(detailRetry)") { await loadDetail() }
        .onDisappear {
            // Cancels an unfinished network transfer. An already-started Photos write is allowed to finish.
            saveTask?.cancel()
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(current.resolution.isEmpty ? "壁纸 \(current.id)" : current.resolution)
                .font(.system(.title, design: .rounded).weight(.semibold))
                .textSelection(.enabled)
            HStack(spacing: 8) {
                Text(categoryName(current.category))
                Text("·").accessibilityHidden(true)
                Text("安全内容")
                Spacer()
                Text("#\(current.id)").monospaced()
            }
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.6))
        }
    }

    @ViewBuilder private var detailStatus: some View {
        if detailLoading {
            HStack(spacing: 10) {
                ProgressView().tint(accent)
                Text("正在补充标签和图片信息…").font(.footnote)
            }
            .foregroundStyle(.white.opacity(0.65))
        } else if let detailError {
            VStack(alignment: .leading, spacing: 10) {
                Label(detailError, systemImage: "info.circle")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Button { detailRetry += 1 } label: {
                    Label("重试获取详情", systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
            .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 15) {
            sectionTitle("图片信息", symbol: "info.circle")
            infoRow("分辨率", value: current.resolution.isEmpty
                    ? "\(current.dimensionX) × \(current.dimensionY)" : current.resolution)
            infoRow("原图大小", value: formattedSize)
            infoRow("图片格式", value: current.fileType.isEmpty ? "未知" : current.fileType)
            infoRow("浏览 / 原站收藏", value: "\(current.views.formatted()) / \(current.favorites.formatted())")
            if let uploader = current.uploader, !uploader.username.isEmpty {
                infoRow("原站上传者", value: uploader.username)
            }
            if !current.createdAt.isEmpty {
                infoRow("原站发布于", value: current.createdAt)
            }
            let swatches = current.colors.compactMap(Self.swatch)
            if !swatches.isEmpty {
                HStack(spacing: 7) {
                    Text("主要色彩").font(.subheadline).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    ForEach(Array(swatches.prefix(8).enumerated()), id: \.offset) { _, color in
                        Circle().fill(color).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 1))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("壁纸主要色彩，共 \(min(swatches.count, 8)) 种")
            }
        }
        .padding(18)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 18))
    }

    private func tagsSection(_ tags: [WallpaperTag]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("标签", symbol: "number")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                    Text(tag.name)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(accent)
                }
            }
        }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("原站与来源", symbol: "link")
            if let originalURL {
                Link(destination: originalURL) {
                    Label("查看 Wallhaven 原站页面", systemImage: "arrow.up.right.square")
                        .frame(minHeight: 36)
                }
                .accessibilityHint("在浏览器中打开壁纸原站页面")
            }
            if let sourceURL {
                Link(destination: sourceURL) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("打开外部图片来源", systemImage: "safari")
                        Text(sourceURL.host ?? "外部网站")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityHint("跳转到作者或来源网站，内容由外部网站提供")
            } else {
                Text("暂无可安全打开的外部来源链接。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private var actionBar: some View {
        VStack(spacing: 8) {
            if let message = photoSaver.message {
                HStack(spacing: 8) {
                    if photoSaver.isSaving { ProgressView().tint(accent) }
                    Text(message)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            if let error = favorites.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Color(red: 1, green: 0.73, blue: 0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                Button { favorites.toggle(current) } label: {
                    actionLabel(favorites.contains(current) ? "已收藏" : "收藏",
                                symbol: favorites.contains(current) ? "heart.fill" : "heart")
                }
                .accessibilityHint("收藏仅保存在本机，不需要账号")
                Button {
                    guard saveTask == nil, !photoSaver.isSaving else { return }
                    let selected = current
                    saveTask = Task {
                        await photoSaver.save(selected)
                        saveTask = nil
                    }
                } label: {
                    actionLabel(photoSaver.isSaving ? "保存中…" : "保存原图",
                                symbol: "square.and.arrow.down")
                }
                .disabled(photoSaver.isSaving)
                .accessibilityHint("点击后才申请照片添加权限，并将原图保存到系统相册")
                if let originalURL {
                    ShareLink(item: originalURL) {
                        actionLabel("分享原站", symbol: "square.and.arrow.up")
                    }
                    .accessibilityHint("分享原站页面链接，不上传图片")
                } else {
                    actionLabel("无法分享", symbol: "square.and.arrow.up")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5) }
    }

    private func actionLabel(_ text: String, symbol: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium))
            Text(text).font(.caption.weight(.medium))
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }

    private func sectionTitle(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.headline)
            .foregroundStyle(.white.opacity(0.9))
    }

    private func infoRow(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).foregroundStyle(.white.opacity(0.55))
            Spacer(minLength: 6)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.subheadline)
    }

    private var formattedSize: String {
        guard current.fileSize > 0 else { return "未知（保存上限 50 MiB）" }
        return ByteCountFormatter.string(fromByteCount: Int64(current.fileSize), countStyle: .file)
    }

    private func categoryName(_ category: String) -> String {
        switch category.lowercased() {
        case "general": return "综合"
        case "anime": return "动漫"
        case "people": return "人物"
        default: return "壁纸"
        }
    }

    private static func externalURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }

    private static func swatch(_ value: String) -> Color? {
        let hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard hex.count == 6, let number = UInt32(hex, radix: 16) else { return nil }
        return Color(red: Double((number >> 16) & 0xff) / 255,
                     green: Double((number >> 8) & 0xff) / 255,
                     blue: Double(number & 0xff) / 255)
    }

    private func loadDetail() async {
        let token = UUID()
        detailRequest = token
        detailLoading = true
        detailError = nil
        defer { if detailRequest == token { detailLoading = false } }
        do {
            let detail = try await WallhavenAPI.shared.detail(id: wallpaper.id)
            try Task.checkCancellation()
            guard detailRequest == token else { return }
            guard detail.id == wallpaper.id, detail.purity.lowercased() == "sfw" else {
                detailError = "未能获取符合安全内容要求的详情，仍展示已有信息。"
                return
            }
            detailedWallpaper = detail
        } catch {
            guard !Task.isCancelled, detailRequest == token else { return }
            let reason = (error as? LocalizedError)?.errorDescription
                ?? "暂时无法补充完整详情，请稍后重试。"
            detailError = reason + " 当前仍展示已有信息。"
        }
    }
}
