import SwiftUI

@MainActor
struct WallpaperDetailView: View {
    let wallpaper: Wallpaper
    @EnvironmentObject var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var photoSaver = PhotoSaver()
    @State private var verifiedDetail: (wallpaper: Wallpaper, revision: UUID)?
    @State private var showsInformation = false
    @State private var detailLoading = false
    @State private var detailError: String?
    @State private var detailRetry = 0
    @State private var detailRequest = UUID()
    @State private var saveTask: Task<Void, Never>?

    private let accent = Color(red: 0.38, green: 0.72, blue: 0.60)
    private let background = Color(red: 0.045, green: 0.055, blue: 0.055)

    init(wallpaper: Wallpaper) { self.wallpaper = wallpaper }

    private var detailedWallpaper: Wallpaper? {
        guard let verifiedDetail, verifiedDetail.revision == access.revision,
              verifiedDetail.wallpaper.id == wallpaper.id else { return nil }
        return verifiedDetail.wallpaper
    }
    private var current: Wallpaper { detailedWallpaper ?? wallpaper }
    private var originalURL: URL? { Self.externalURL(current.url.absoluteString) }
    private var sourceURL: URL? { Self.externalURL(current.source) }
    // Sensitive previews need fresh authorization on the details endpoint before loading the image.
    private var canDisplay: Bool {
        let policy = access.snapshot
        return policy.canView(wallpaper) && policy.canView(current)
            && (wallpaper.isSFW || detailedWallpaper != nil)
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            if canDisplay {
                ZoomableImageView(url: current.path)
                    .id(current.path)
            } else {
                lockedPreview
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            header
                .padding(.horizontal, WallpaperPreviewChrome.inset)
                .padding(.top, 4)
        }
        .overlay(alignment: .bottomTrailing) {
            if canDisplay {
                actionBar
                    .padding(.trailing, WallpaperPreviewChrome.inset)
                    .padding(.bottom, WallpaperPreviewChrome.inset)
            }
        }
        .overlay(alignment: .bottom) {
            if canDisplay { actionFeedback }
        }
        .foregroundStyle(.white)
        .tint(accent)
        .environment(\.colorScheme, .dark)
        // The destination owns this preference. Popping restores the root tab chrome.
        .toolbar(.hidden, for: .navigationBar, .tabBar)
        .accessibilityAction(.escape) { dismiss() }
        .sheet(isPresented: $showsInformation) { informationSheet }
        .task(id: "\(wallpaper.id)|\(detailRetry)|\(access.revision)") { await loadDetail() }
        .onChange(of: access.revision) { _, revision in
            saveTask?.cancel()
            if verifiedDetail?.revision != revision { verifiedDetail = nil }
            showsInformation = false
        }
        .onDisappear {
            // An already-started Photos transaction is allowed to finish.
            saveTask?.cancel()
        }
    }

    private var lockedPreview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("敏感内容预览", systemImage: "lock.shield").font(.headline)
            Text(access.snapshot.canView(wallpaper)
                 ? "原站确认访问授权后才会加载图片。"
                 : "请先在设置中验证 API Key，并开启敏感内容。")
                .font(.subheadline)
            detailStatus
        }
        .padding(24)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                backButton
                if canDisplay { metadata.fixedSize(horizontal: true, vertical: false) }
                Spacer(minLength: 0)
                if canDisplay { headerActions }
            }
            // Keep the return and action targets intact at large type sizes or narrow widths.
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    backButton
                    Spacer(minLength: 0)
                    if canDisplay { headerActions }
                }
                if canDisplay { metadata }
            }
        }
    }

    private var backButton: some View {
        Button { dismiss() } label: {
            WallpaperPreviewChrome.icon("chevron.left")
        }
        .buttonStyle(.plain)
        .wallpaperPreviewGlass(interactive: true)
        .accessibilityLabel("返回")
        .accessibilityIdentifier("detail.back")
    }

    private var metadata: some View {
        VStack(spacing: 0) {
            Text(resolution)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Text(current.fileSize > 0 ? formattedSize : "大小未知")
                .font(.caption)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: WallpaperPreviewChrome.target)
        .wallpaperPreviewGlass()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("分辨率 \(resolution)，原图大小 \(formattedSize)")
        .accessibilityIdentifier("detail.metadata")
    }

    private var headerActions: some View {
        HStack(spacing: 0) {
            Button {
                if canDisplay { showsInformation = true }
            } label: {
                WallpaperPreviewChrome.icon("info", width: 50)
            }
            .accessibilityLabel("壁纸信息")
            .accessibilityIdentifier("detail.info")

            Menu {
                if let originalURL {
                    ShareLink(item: originalURL) {
                        Label("分享原站", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityHint("分享原站页面链接，不上传图片")
                    .accessibilityIdentifier("detail.share")
                    Link(destination: originalURL) {
                        Label("查看 Wallhaven 原站页面", systemImage: "arrow.up.right.square")
                    }
                }
                if let sourceURL {
                    Link(destination: sourceURL) {
                        Label("打开外部图片来源", systemImage: "safari")
                    }
                }
            } label: {
                WallpaperPreviewChrome.icon("ellipsis", width: 50)
            }
            .disabled(originalURL == nil && sourceURL == nil)
            .accessibilityLabel("更多操作")
            .accessibilityIdentifier("detail.more")
        }
        .buttonStyle(.plain)
        .wallpaperPreviewGlass(interactive: true)
    }

    private var informationSheet: some View {
        NavigationStack {
            // A sheet is above the root's scene privacy cover; gate its content here too.
            if canDisplay && (scenePhase == .active || (wallpaper.isSFW && current.isSFW)) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        overview
                        detailStatus
                        information
                        if let tags = current.tags, !tags.isEmpty { tagsSection(tags) }
                        sourceSection
                        Text("预览已优化内存占用，保存时下载原图。图片版权归原作者所有；其他用途请先确认授权。")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                }
                .navigationTitle("壁纸信息")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { showsInformation = false }
                    }
                }
            } else {
                Label("内容已隐藏", systemImage: "lock.shield")
            }
        }
        .foregroundStyle(.white)
        .tint(accent)
        .environment(\.colorScheme, .dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(background)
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
            infoRow("分辨率", value: resolution)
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
        let isFavorite = favorites.contains(current)
        return VStack(spacing: 0) {
            Button(action: saveOriginal) {
                WallpaperPreviewChrome.icon("square.and.arrow.down", height: WallpaperPreviewChrome.railCellHeight)
            }
            .disabled(photoSaver.isSaving || saveTask != nil)
            .accessibilityLabel(Text(photoSaver.isSaving ? "保存中…" : "保存原图"))
            .accessibilityHint("点击后才申请照片添加权限，并将原图保存到系统相册")
            .accessibilityIdentifier("detail.save")

            Button {
                guard canDisplay else { return }
                favorites.toggle(current, access: access.snapshot)
            } label: {
                WallpaperPreviewChrome.icon(isFavorite ? "heart.fill" : "heart", height: WallpaperPreviewChrome.railCellHeight)
                    .foregroundStyle(isFavorite ? accent : .white)
            }
            .accessibilityLabel(Text(isFavorite ? "已收藏" : "收藏"))
            .accessibilityAddTraits(isFavorite ? .isSelected : [])
            .accessibilityHint("收藏记录仅保存在本机")
            .accessibilityIdentifier("detail.favorite")
        }
        .buttonStyle(.plain)
        .wallpaperPreviewGlass(interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.actionBar")
    }

    @ViewBuilder private var actionFeedback: some View {
        if photoSaver.message != nil || favorites.errorMessage != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let message = photoSaver.message {
                    HStack(spacing: 8) {
                        if photoSaver.isSaving { ProgressView().tint(accent).accessibilityHidden(true) }
                        Text(message).foregroundStyle(.white.opacity(0.85))
                    }
                }
                if let error = favorites.errorMessage {
                    Text(error).foregroundStyle(Color(red: 1, green: 0.73, blue: 0.55))
                }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .wallpaperPreviewGlass()
            .frame(maxWidth: 420)
            .padding(.horizontal, WallpaperPreviewChrome.inset)
            .padding(.bottom, WallpaperPreviewChrome.inset + WallpaperPreviewChrome.railCellHeight * 2 + 10)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        }
    }

    private func saveOriginal() {
        guard canDisplay, saveTask == nil, !photoSaver.isSaving else { return }
        let selected = current
        let revision = access.revision
        saveTask = Task {
            defer { saveTask = nil }
            guard !Task.isCancelled, access.revision == revision,
                  access.snapshot.canView(selected) else { return }
            await photoSaver.save(selected)
        }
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

    private var resolution: String {
        let value = current.resolution.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty, value != "未知" { return value }
        if current.dimensionX > 0, current.dimensionY > 0 { return "\(current.dimensionX)x\(current.dimensionY)" }
        return "未知"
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
            verifiedDetail = (detail, revision)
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

/// Shared dimensions for the two floating rails and the header. The image itself has no glass.
enum WallpaperPreviewChrome {
    static let inset: CGFloat = 20
    static let target: CGFloat = 44
    static let railCellHeight: CGFloat = 54

    @MainActor static func icon(_ symbol: String, width: CGFloat = target, height: CGFloat = target) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 21, weight: .medium))
            .frame(width: width, height: height)
            .contentShape(Rectangle())
    }
}

extension View {
    func wallpaperPreviewGlass(interactive: Bool = false) -> some View {
        qibiGlass(cornerRadius: WallpaperPreviewChrome.target / 2,
                  tint: .black.opacity(0.28), interactive: interactive)
    }
}
