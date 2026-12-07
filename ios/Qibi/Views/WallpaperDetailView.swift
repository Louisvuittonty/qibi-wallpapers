import SwiftUI

@MainActor
struct WallpaperDetailView: View {
    let wallpaper: Wallpaper
    @EnvironmentObject var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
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
    // Sensitive previews need fresh authorization on the details endpoint before loading the image.
    private var canDisplay: Bool {
        let policy = access.snapshot
        return policy.canView(wallpaper) && policy.canView(current)
            && (wallpaper.isSFW || detailedWallpaper != nil)
    }

    var body: some View {
        Group {
            if canDisplay {
                preview
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    Label("敏感内容预览", systemImage: "lock.shield").font(.headline)
                    Text(access.snapshot.canView(wallpaper)
                         ? "原站确认访问授权后才会加载图片。"
                         : "请先在设置中验证 API Key，并开启敏感内容。")
                        .font(.subheadline)
                    detailStatus
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(background.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(accent)
        .environment(\.colorScheme, .dark)
        .navigationTitle("壁纸预览")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        // Let the iOS 26 navigation bar use its native Liquid Glass appearance.
        .toolbarColorScheme(.dark, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 8) {
            if canDisplay {
                actionBar
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
        }
        .task(id: "\(wallpaper.id)|\(detailRetry)|\(access.revision)") { await loadDetail() }
        .onChange(of: access.revision) { _, _ in
            saveTask?.cancel()
            detailedWallpaper = nil
        }
        .onDisappear {
            // An already-started Photos transaction is allowed to finish.
            saveTask?.cancel()
        }
    }

    private var preview: some View {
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
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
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
                Text(current.isSFW ? "安全 · SFW" : current.purity.lowercased() == "nsfw" ? "成人 · NSFW" : "敏感 · Sketchy")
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
                    Text("主要色彩").font(.subheadline).foregroundStyle(.white.opacity(0.7))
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
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityHint("跳转到作者或来源网站，内容由外部网站提供")
            } else {
                Text("暂无可安全打开的外部来源链接。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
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
                Button { favorites.toggle(current, access: access.snapshot) } label: {
                    actionLabel(favorites.contains(current) ? "已收藏" : "收藏",
                                symbol: favorites.contains(current) ? "heart.fill" : "heart")
                }
                .accessibilityHint("收藏记录仅保存在本机")
                .accessibilityIdentifier("detail.favorite")
                Button {
                    guard canDisplay, saveTask == nil, !photoSaver.isSaving else { return }
                    let selected = current
                    let revision = access.revision
                    saveTask = Task {
                        defer { saveTask = nil }
                        guard !Task.isCancelled, access.revision == revision,
                              access.snapshot.canView(selected) else { return }
                        await photoSaver.save(selected)
                    }
                } label: {
                    actionLabel(photoSaver.isSaving ? "保存中…" : "保存原图",
                                symbol: "square.and.arrow.down")
                }
                .disabled(photoSaver.isSaving)
                .accessibilityHint("点击后才申请照片添加权限，并将原图保存到系统相册")
                .accessibilityIdentifier("detail.save")
                if let originalURL {
                    ShareLink(item: originalURL) {
                        actionLabel("分享原站", symbol: "square.and.arrow.up")
                    }
                    .accessibilityHint("分享原站页面链接，不上传图片")
                    .accessibilityIdentifier("detail.share")
                } else {
                    actionLabel("无法分享", symbol: "square.and.arrow.up")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .qibiGlass(cornerRadius: 28)
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("detail.actionBar")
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
            Text(title).foregroundStyle(.white.opacity(0.7))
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
        let revision = access.revision
        let policy = access.snapshot
        guard policy.canView(wallpaper) else { return }
        let requestAccess: APIAccess = wallpaper.isSFW ? .publicOnly : policy
        let token = UUID()
        detailRequest = token
        detailLoading = true
        detailError = nil
        defer { if detailRequest == token { detailLoading = false } }
        do {
            let detail = try await WallhavenAPI.shared.detail(id: wallpaper.id, access: requestAccess)
            try Task.checkCancellation()
            guard detailRequest == token, access.revision == revision else { return }
            guard access.snapshot.canView(detail) else { throw WallhavenAPIError.unsafeContent }
            detailedWallpaper = detail
        } catch {
            guard !Task.isCancelled, detailRequest == token, access.revision == revision else { return }
            let apiError = error as? WallhavenAPIError
            if requestAccess.hasAPIKey {
                access.reportAuthorizationFailure(apiError, for: revision)
            }
            let reason = apiError?.errorDescription ?? "暂时无法补充完整详情，请稍后重试。"
            detailError = wallpaper.isSFW ? reason + " 当前仍展示已有信息。" : reason
        }
    }
}
