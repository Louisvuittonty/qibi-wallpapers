import SwiftUI

@MainActor
struct WallpaperDetailView: View {
    let wallpaper: Wallpaper
    private let relatedPurity: PurityFilter
    private let returnToSearch: (() -> Void)?
    @EnvironmentObject var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @ObservedObject private var blocked = BlockedWallpaperStore.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .subheadline) private var menuIconWidth: CGFloat = 24
    @StateObject private var photoSaver = PhotoSaver()
    @Namespace private var scrollSpace

    @State private var verifiedDetail: (wallpaper: Wallpaper, revision: UUID)?
    @State private var blockedRevision: UUID?
    @State private var detailLoading = false
    @State private var detailFailure: (message: String, revision: UUID)?
    @State private var detailRetry = 0
    @State private var detailRequest = UUID()
    @State private var saveTask: Task<Void, Never>?
    @State private var headerHeight: CGFloat = 44
    @State private var scrollOffset: CGFloat = 0
    @State private var panel: Panel?
    @State private var confirmsReport = false
    @State private var confirmsBlock = false
    @State private var tagDestination: WallpaperTag?
    @State private var framingRequest = 0
    @State private var previewReady = false
    @State private var imageOnly = false
    @State private var mirrored = false
    @State private var crop: PreviewCrop = .original
    @State private var previewDim = 0.0

    private enum Panel: Equatable { case information, more, crop, tools }
    private enum ScrollAnchor: Hashable { case photo, related }
    private enum PreviewCrop: String, CaseIterable, Identifiable {
        case original, screen, square
        var id: Self { self }
        var title: String {
            switch self {
            case .original: return "原始比例"
            case .screen: return "当前屏幕比例"
            case .square: return "正方形 · 1:1"
            }
        }
        func ratio(for size: CGSize) -> CGFloat? {
            switch self {
            case .original: return nil
            case .screen: return size.width / max(1, size.height)
            case .square: return 1
            }
        }
    }

    private let accent = Color(red: 0.38, green: 0.72, blue: 0.60)
    private let background = Color(red: 0.045, green: 0.055, blue: 0.055)

    init(wallpaper: Wallpaper, relatedPurity: PurityFilter = .sfw, returnToSearch: (() -> Void)? = nil) {
        self.wallpaper = wallpaper
        self.relatedPurity = relatedPurity
        self.returnToSearch = returnToSearch
    }

    private var detailedWallpaper: Wallpaper? {
        guard let verifiedDetail, verifiedDetail.revision == access.revision,
              verifiedDetail.wallpaper.id == wallpaper.id else { return nil }
        return verifiedDetail.wallpaper
    }
    private var current: Wallpaper { detailedWallpaper ?? wallpaper }
    private var originalURL: URL? { Self.externalURL(current.url.absoluteString) }
    private var sourceURL: URL? { Self.externalURL(current.source) }
    private var isSensitive: Bool { !wallpaper.isSFW || !current.isSFW }
    private var locallyBlocked: Bool { blocked.contains(wallpaper.id) }

    private var detailError: String? {
        guard let detailFailure, detailFailure.revision == access.revision else { return nil }
        return detailFailure.message
    }
    private var awaitingPreviewVerification: Bool {
        !wallpaper.isSFW && access.snapshot.canView(wallpaper) && detailedWallpaper == nil
            && blockedRevision != access.revision && detailError == nil
    }

    private var reportURL: URL? { Self.reportPage(for: wallpaper.id) }

    // Never use a source URL or a server-provided redirect as the reporting destination.
    static func reportPage(for id: String) -> URL? {
        guard id.utf8.count == 6, Wallpaper.isValidID(id) else { return nil }
        return URL(string: "https://wallhaven.cc/w/\(id.lowercased())")
    }

    // Check the current gate before instantiating any remote image, even during scene changes.
    private var canDisplay: Bool {
        let policy = access.snapshot
        return !locallyBlocked && blockedRevision != access.revision && policy.canView(wallpaper) && policy.canView(current)
            && (!isSensitive || detailedWallpaper != nil)
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = WallpaperPreviewLayout(size: geometry.size, safeArea: geometry.safeAreaInsets,
                                                headerHeight: headerHeight)
            ZStack(alignment: .top) {
                background.ignoresSafeArea()
                if canDisplay {
                    gallery(layout)
                    // Always mounted: the rails animate outward on image-only
                    // instead of being removed and re-inserted in one frame.
                    photoControls
                        .padding(.horizontal, WallpaperPreviewChrome.inset)
                        .padding(.bottom, layout.railInset)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .opacity(imageOnly ? 0 : 1 - Double(min(108, max(0, scrollOffset))) / 108)
                        .allowsHitTesting(!imageOnly && scrollOffset < 24)
                        .accessibilityHidden(imageOnly || scrollOffset >= 24 || panel != nil)
                } else if locallyBlocked {
                    ContentUnavailableView("这张壁纸已在本机屏蔽", systemImage: "eye.slash",
                                           description: Text("可在「收藏」左上角的本机说明中恢复。"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("detail.blocked")
                } else if awaitingPreviewVerification {
                    WallpaperPreviewLoading()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea(edges: [.top, .bottom])
                } else {
                    unavailablePreview.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if canDisplay && panel != nil {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { closePanel() }
                        .accessibilityHidden(true)
                }
                header
                    .background {
                        GeometryReader { chrome in
                            Color.clear.onChange(of: chrome.size.height, initial: true) { _, height in
                                if height > 0 { headerHeight = height }
                            }
                        }
                    }
                    .padding(.horizontal, WallpaperPreviewChrome.inset)
                    .padding(.top, WallpaperPreviewChrome.headerInset)
                    // The header leaves upward and returns from above, matching
                    // the reference instead of blinking out of existence.
                    .offset(y: imageOnly ? -WallpaperPreviewChrome.headerExitOffset : 0)
                    .opacity(imageOnly ? 0 : 1)
                    .allowsHitTesting(!imageOnly)
                    .accessibilityHidden(imageOnly)
                if canDisplay, let panel { floatingPanel(panel, layout: layout) }
            }
        }
        .foregroundStyle(.white)
        .tint(accent)
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar, .tabBar)
        .accessibilityAction(.escape) { leave() }
        .navigationDestination(item: $tagDestination) { tag in
            WallpaperCollectionView(title: tag.name, query: "id:\(tag.id)")
        }
        .alert("前往 Wallhaven 举报？", isPresented: $confirmsReport) {
            Button("前往官方页面") {
                guard canDisplay, let reportURL else { return }
                openURL(reportURL)
            }
            .accessibilityIdentifier("detail.confirmReport")
            Button("取消", role: .cancel) { }
        } message: {
            Text("将打开 wallhaven.cc 上这张壁纸的页面。请在官网自行决定是否举报；栖壁不会代为发送。")
        }
        .alert("仅在本机屏蔽这张壁纸？", isPresented: $confirmsBlock) {
            Button("屏蔽", role: .destructive) {
                guard canDisplay else { return }
                saveTask?.cancel()
                blocked.block(wallpaper.id)
                dismiss()
            }
            .accessibilityIdentifier("detail.confirmBlock")
            Button("取消", role: .cancel) { }
        } message: {
            Text("将隐藏编号 \(wallpaper.id) 的壁纸，不删除收藏、不更改授权。可在「收藏」左上角的本机说明中恢复。")
        }
        .task(id: "\(wallpaper.id)|\(detailRetry)|\(access.revision)|\(locallyBlocked)") { await loadDetail() }
        .onChange(of: access.revision) { _, revision in
            saveTask?.cancel()
            if verifiedDetail?.revision != revision { verifiedDetail = nil }
            panel = nil
            tagDestination = nil
        }
        .onChange(of: current.path) { _, _ in
            previewReady = false
            imageOnly = false
        }
        .onChange(of: canDisplay) { _, visible in
            if !visible {
                confirmsReport = false
                confirmsBlock = false
                saveTask?.cancel()
                panel = nil
                previewReady = false
                imageOnly = false
                scrollOffset = 0
            }
        }
        .onDisappear { saveTask?.cancel() }
    }

    private func gallery(_ layout: WallpaperPreviewLayout) -> some View {
        let progress: CGFloat = imageOnly ? 0 : min(1, max(0, scrollOffset) / max(100, layout.travel * 0.55))
        return ScrollViewReader { reader in
            ScrollView(.vertical, showsIndicators: false) {
                ZStack(alignment: .top) {
                    galleryPhoto(layout, progress: progress)

                    VStack(spacing: 0) {
                        Color.clear.frame(height: 1).id(ScrollAnchor.photo).allowsHitTesting(false)
                        Color.clear.frame(height: max(0, layout.travel - 1)).allowsHitTesting(false)
                        Color.clear.frame(height: 1).id(ScrollAnchor.related).allowsHitTesting(false)
                        Color.clear.frame(height: max(0, layout.headerEnd - 1)).allowsHitTesting(false)
                        WallpaperRelatedShelf(origin: current, selectedPurity: relatedPurity,
                                              width: layout.size.width, viewportHeight: layout.size.height,
                                              scrollSpace: scrollSpace,
                                              isExpanded: scrollOffset > layout.travel - 50)
                            .frame(minHeight: layout.size.height - layout.headerEnd, alignment: .top)
                            .clipShape(WallpaperShelfClip(topInset: max(0, scrollOffset - layout.travel)))
                            .accessibilityHidden(panel != nil)
                            .overlay(alignment: .top) {
                                if progress < 0.65 {
                                    relatedHandle {
                                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                                            reader.scrollTo(ScrollAnchor.related, anchor: .top)
                                        }
                                    }
                                    .offset(y: -14)
                                }
                            }
                            .opacity(imageOnly ? 0 : 1)
                            .allowsHitTesting(!imageOnly)
                            .accessibilityHidden(imageOnly)
                    }
                }
                .background {
                    GeometryReader { content in
                        Color.clear.onChange(of: -content.frame(in: .named(scrollSpace)).minY, initial: true) { _, offset in
                            if offset.isFinite { scrollOffset = offset }
                        }
                    }
                }
            }
            .coordinateSpace(name: scrollSpace)
            .contentMargins(.vertical, 0, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollDisabled(imageOnly)
            .scrollTargetBehavior(WallpaperShelfSnap(travel: layout.travel))
            .accessibilityIdentifier("detail.galleryScroll")
            .accessibilityAction(named: Text("返回壁纸预览")) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    reader.scrollTo(ScrollAnchor.photo, anchor: .top)
                }
            }
        }
        .ignoresSafeArea(.container, edges: [.top, .bottom])
    }

    private func galleryPhoto(_ layout: WallpaperPreviewLayout, progress: CGFloat) -> some View {
        let onTap: (() -> Void)? = returnToSearch == nil ? nil : { toggleImageOnly() }
        return ZoomableImageView(url: current.path, thumbnailURL: current.thumbs.large,
                                 fallbackThumbnailURL: current.thumbs.small, framingRequest: framingRequest,
                                 cropRatio: crop.ratio(for: layout.size), mirrored: mirrored,
                                 givesVerticalSwipesToShelf: !imageOnly,
                                 imageBlurRadius: reduceTransparency ? 0 : progress * 19,
                                 showsStatus: !imageOnly && scrollOffset < 24 && panel == nil,
                                 onSingleTap: onTap, onImageReady: { previewReady = $0 })
            .id(current.path)
            .overlay {
                Color.black.opacity(previewDim)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .frame(width: layout.size.width, height: layout.size.height)
            .overlay {
                // Keep the wallpaper's colors behind results and preserve text contrast.
                Color.black.opacity(Double(progress) * (reduceTransparency ? 0.82 : 0.16))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .offset(y: scrollOffset)
            .allowsHitTesting(progress < 0.5 && panel == nil)
            .accessibilityHidden(progress >= 0.5 || panel != nil)
    }

    private func relatedHandle(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Capsule().fill(.white.opacity(0.73))
                .frame(width: 38, height: 4)
                .shadow(color: .black.opacity(0.53), radius: 4, y: 1)
                .frame(width: 84, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("上滑查看相似壁纸")
        .accessibilityHint("也可轻点滚动到相似壁纸")
        .accessibilityIdentifier("detail.relatedHandle")
    }

    /// Used for a real failure, expiry, or missing grant, never normal loading.
    private var unavailablePreview: some View {
        VStack(spacing: 12) {
            Text("暂时无法预览壁纸").font(.headline)
            Text(blockedRevision == access.revision ? "当前访问授权与原站的内容分级不符。" :
                 !access.snapshot.canView(wallpaper) ? "请先在设置中验证 API Key，并开启敏感内容。" :
                 detailError ?? "暂时无法确认原站的壁纸详情。")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
            if access.snapshot.canView(wallpaper) {
                Button("重试获取详情", action: retryDetail)
                    .buttonStyle(.bordered)
                    .disabled(detailLoading)
                    .accessibilityIdentifier("detail.retryVerification")
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.previewUnavailable")
    }

    private func retryDetail() {
        detailFailure = nil
        detailRetry += 1
    }

    private func leave() {
        if imageOnly { toggleImageOnly() }
        else if panel != nil { closePanel() }
        else { dismiss() }
    }

    private func toggleImageOnly() {
        guard returnToSearch != nil, canDisplay, panel == nil, previewReady,
              imageOnly || abs(scrollOffset) < 24 else { return }
        // Rails and header travel outward while fading (reference: ~0.15s),
        // rather than the whole overlay disappearing in a single frame.
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            imageOnly.toggle()
        }
    }

    private func togglePanel(_ selected: Panel) {
        guard canDisplay else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            panel = panel == selected ? nil : selected
        }
    }

    private func closePanel() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { panel = nil }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                backControls
                if canDisplay { metadata.fixedSize(horizontal: true, vertical: false) }
                Spacer(minLength: 0)
                if canDisplay { headerActions }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    backControls
                    Spacer(minLength: 0)
                    if canDisplay { headerActions }
                }
                if canDisplay { metadata }
            }
        }
    }

    @ViewBuilder private var backControls: some View {
        if let returnToSearch {
            HStack(spacing: 6) {
                backButton
                Button(action: returnToSearch) {
                    WallpaperPreviewChrome.icon("chevron.left.2")
                }
                .buttonStyle(.plain)
                .wallpaperPreviewGlass(interactive: true)
                .accessibilityLabel("直接返回搜索页")
                .accessibilityIdentifier("detail.backToSearch")
            }
        } else {
            backButton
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
            Text(resolution).font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(current.fileSize > 0 ? formattedSize : "大小未知")
                .font(.caption2).foregroundStyle(.white.opacity(0.78))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .frame(minHeight: WallpaperPreviewChrome.target)
        .wallpaperPreviewGlass()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("分辨率 \(resolution)，原图大小 \(formattedSize)")
        .accessibilityIdentifier("detail.metadata")
    }

    private var headerActions: some View {
        HStack(spacing: 0) {
            Button { togglePanel(.information) } label: { WallpaperPreviewChrome.icon("info", width: 48) }
                .accessibilityLabel("壁纸信息")
                .accessibilityAddTraits(panel == .information ? .isSelected : [])
                .accessibilityIdentifier("detail.info")
            Button { togglePanel(.more) } label: { WallpaperPreviewChrome.icon("ellipsis", width: 48) }
                .accessibilityLabel("更多操作")
                .accessibilityAddTraits(panel == .more ? .isSelected : [])
                .accessibilityIdentifier("detail.more")
        }
        .buttonStyle(.plain)
        .wallpaperPreviewGlass(interactive: true)
    }

    private func floatingPanel(_ selected: Panel, layout: WallpaperPreviewLayout) -> some View {
        let atTop = selected == .information || selected == .more
        let alignment: Alignment = atTop ? .topTrailing : selected == .crop ? .bottomLeading : .bottomTrailing
        let maxWidth: CGFloat = selected == .information ? 312 : selected == .more ? 238 : 278
        let maxHeight = min(420, max(96, layout.safeHeight - headerHeight - (atTop ? 34 : layout.railInset + 60)))
        return ViewThatFits(in: .vertical) {
            panelContents(selected).fixedSize(horizontal: false, vertical: true)
            ScrollView { panelContents(selected) }.scrollIndicators(.hidden)
        }
        .frame(width: max(1, min(maxWidth, layout.size.width - 2 * WallpaperPreviewChrome.inset)))
        // The glass wraps the content, not the maximum scroll allowance.
        .qibiGlass(cornerRadius: 25, tint: .black.opacity(0.46))
        .frame(maxHeight: maxHeight, alignment: atTop ? .top : .bottom)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(selected == .information ? "detail.infoPanel" : selected == .more ? "detail.morePanel" :
                                 selected == .crop ? "detail.cropPanel" : "detail.toolsPanel")
        .padding(.horizontal, WallpaperPreviewChrome.inset)
        .padding(.top, atTop ? headerHeight + WallpaperPreviewChrome.headerInset + 7 : 0)
        .padding(.bottom, atTop ? 0 : layout.railInset + 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .transition(reduceMotion ? .identity : .opacity)
    }

    @ViewBuilder private func panelContents(_ selected: Panel) -> some View {
        Group {
            switch selected {
            case .information: informationPanel
            case .more: morePanel
            case .crop: cropPanel
            case .tools: toolsPanel
            }
        }
        .padding(selected == .more ? 7 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var informationPanel: some View {
        let swatches = Array(current.colors.compactMap(WallpaperDetailSwatch.init).prefix(8))
        let tags = current.tags ?? []
        return VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 3) {
                panelLabel("类型")
                Text(fileFormat).font(.callout.weight(.medium)).accessibilityIdentifier("detail.format")
            }
            if !swatches.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    panelLabel("颜色")
                    WallpaperDetailFlow(spacing: 0) {
                        ForEach(Array(swatches.enumerated()), id: \.offset) { _, swatch in
                            let chip = Circle().fill(swatch.color).frame(width: 27, height: 27)
                                .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                            if let url = swatch.publicSearchURL {
                                Link(destination: url) { chip }
                                    .accessibilityLabel("颜色 #\(swatch.hex)")
                                    .accessibilityHint("打开 Wallhaven 的公开颜色搜索")
                                    .accessibilityIdentifier("detail.color.\(swatch.hex)")
                            } else {
                                chip.accessibilityLabel("颜色 #\(swatch.hex)")
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("detail.colors")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                panelLabel("标签")
                if !tags.isEmpty {
                    WallpaperDetailFlow(spacing: 5) {
                        ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                            if tag.id > 0 {
                                Button {
                                    guard canDisplay else { return }
                                    closePanel()
                                    tagDestination = tag
                                } label: { tagChip(tag.name) }
                                .buttonStyle(.plain)
                                .accessibilityHint("浏览此标签的壁纸")
                                .accessibilityIdentifier("detail.tag.\(tag.id)")
                            } else {
                                tagChip(tag.name)
                            }
                        }
                    }
                } else if !detailLoading && detailError == nil {
                    Text("暂无标签").font(.footnote).foregroundStyle(.white.opacity(0.75))
                }
                detailStatus
            }
            Divider()
            externalLinks
        }
    }

    private var fileFormat: String {
        let mime = current.fileType.trimmingCharacters(in: .whitespacesAndNewlines)
        let format = mime.split(separator: "/").last.map(String.init) ?? current.path.pathExtension
        switch format.lowercased() {
        case "jpg", "jpeg", "pjpeg": return "JPEG"
        case "": return "未知"
        default: return format.uppercased()
        }
    }

    private func panelLabel(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.74))
            .accessibilityAddTraits(.isHeader)
    }

    private func tagChip(_ name: String) -> some View {
        Text(name)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .background(.white.opacity(0.13), in: Capsule())
            .contentShape(Rectangle())
    }

    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard canDisplay else { return }
                closePanel()
                confirmsReport = true
            } label: { menuRow("举报", "flag") }
            .accessibilityHint("确认后前往 Wallhaven 官方页面，自行决定是否举报")
            .accessibilityIdentifier("detail.report")

            Button {
                guard canDisplay else { return }
                closePanel()
                confirmsBlock = true
            } label: { menuRow("屏蔽", "eye.slash") }
            .accessibilityHint("确认后仅在本机隐藏这张壁纸，可恢复")
            .accessibilityIdentifier("detail.block")
        }
        .buttonStyle(.plain)
        .disabled(reportURL == nil)
    }

    private var externalLinks: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let originalURL {
                ShareLink(item: originalURL) { menuRow("分享原站链接", "square.and.arrow.up") }
                    .accessibilityHint("分享原站页面链接，不上传图片")
                    .accessibilityIdentifier("detail.share")
                Link(destination: originalURL) { menuRow("在 Wallhaven 查看", "arrow.up.right.square") }
            }
            if let sourceURL {
                Link(destination: sourceURL) { menuRow("打开图片来源", "safari") }
                    .accessibilityHint("打开外部来源网站")
            }
            if originalURL == nil && sourceURL == nil {
                Text("暂无可用的外部链接").font(.footnote).padding(12)
            }
        }
        .buttonStyle(.plain)
    }

    private func menuRow(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .frame(width: menuIconWidth, alignment: .center)
                .accessibilityHidden(true)
            Text(title)
                .multilineTextAlignment(.leading)
        }
        .font(.subheadline)
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var cropPanel: some View {
        VStack(alignment: .leading, spacing: 3) {
            panelLabel("居中裁剪预览")
            ForEach(PreviewCrop.allCases) { option in
                Button {
                    crop = option
                    closePanel()
                } label: {
                    HStack {
                        Text(option.title)
                        Spacer(minLength: 8)
                        if crop == option { Image(systemName: "checkmark").foregroundStyle(accent) }
                    }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(crop == option ? .isSelected : [])
                .accessibilityIdentifier("detail.crop.\(option.rawValue)")
            }
            previewOnlyNote
        }
    }

    private var toolsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            panelLabel("预览工具")
            Text("压暗画面").font(.subheadline)
            Slider(value: $previewDim, in: 0...0.55) { Text("压暗画面") }
                .accessibilityIdentifier("detail.dim")
            Button {
                mirrored = false
                crop = .original
                previewDim = 0
            } label: { menuRow("重置预览效果", "arrow.counterclockwise") }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail.resetPreview")
            previewOnlyNote
        }
    }

    private var previewOnlyNote: some View {
        Text("仅调整当前预览；保存按钮仍下载原图。")
            .font(.footnote).foregroundStyle(.white.opacity(0.74))
    }

    private var photoControls: some View {
        ZStack(alignment: .bottom) {
            HStack(alignment: .bottom) {
                leftRail
                    // Slide each rail toward its own screen edge while fading,
                    // instead of removing the whole overlay in one frame.
                    .offset(x: imageOnly ? -WallpaperPreviewChrome.exitOffset : 0)
                    .opacity(imageOnly ? 0 : 1)
                Spacer(minLength: 0)
                rightRail
                    .offset(x: imageOnly ? WallpaperPreviewChrome.exitOffset : 0)
                    .opacity(imageOnly ? 0 : 1)
            }
            actionFeedback
        }
    }

    @ViewBuilder private var leftRail: some View {
        if previewReady {
            VStack(spacing: 0) {
                Button { togglePanel(.crop) } label: { WallpaperPreviewChrome.icon("crop") }
                    .accessibilityLabel("裁剪预览")
                    .accessibilityIdentifier("detail.crop")
                Button { framingRequest &+= 1 } label: {
                    WallpaperPreviewChrome.icon("arrow.up.left.and.arrow.down.right")
                }
                .accessibilityLabel("切换预览构图")
                .accessibilityHint("在完整画面与全幅预览之间切换")
                .accessibilityIdentifier("detail.zoom")
                Button { mirrored.toggle() } label: {
                    WallpaperPreviewChrome.icon("arrow.left.and.right")
                        .foregroundStyle(mirrored ? accent : .white)
                }
                .accessibilityLabel("水平翻转预览")
                .accessibilityAddTraits(mirrored ? .isSelected : [])
                .accessibilityIdentifier("detail.flip")
            }
            .buttonStyle(.plain)
            .wallpaperPreviewGlass(interactive: true)
            // Hide the whole rail here: its children form their own AX
            // containers, so an ancestor-only flag would not suppress them.
            .accessibilityHidden(imageOnly)
        }
    }

    @ViewBuilder private var rightRail: some View {
        VStack(spacing: 4) {
            if previewReady {
                Button { togglePanel(.tools) } label: { WallpaperPreviewChrome.icon("slider.horizontal.3") }
                    .buttonStyle(.plain)
                    .wallpaperPreviewGlass(interactive: true)
                    .accessibilityLabel("预览工具")
                    .accessibilityIdentifier("detail.tools")
            }
            actionBar
        }
        .accessibilityHidden(imageOnly)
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
                Button(action: retryDetail) {
                    Label("重试获取详情", systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
            .foregroundStyle(.white.opacity(0.7))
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
                  !blocked.contains(selected.id), access.snapshot.canView(selected) else { return }
            await photoSaver.save(selected)
        }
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

    private static func externalURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }

    private func loadDetail() async {
        let revision = access.revision
        let policy = access.snapshot
        guard !Task.isCancelled, !locallyBlocked, policy.canView(wallpaper) else { return }
        let requestAccess: APIAccess = wallpaper.isSFW ? .publicOnly : policy
        let token = UUID()
        detailRequest = token
        detailLoading = true
        detailFailure = nil
        defer { if detailRequest == token { detailLoading = false } }
        do {
            let detail = try await WallhavenAPI.shared.detail(id: wallpaper.id, access: requestAccess)
            try Task.checkCancellation()
            guard detailRequest == token, access.revision == revision, !locallyBlocked else { return }
            guard access.snapshot.canView(detail) else { throw WallhavenAPIError.unsafeContent }
            blockedRevision = nil
            verifiedDetail = (detail, revision)
        } catch {
            guard !Task.isCancelled, detailRequest == token, access.revision == revision, !locallyBlocked else { return }
            let apiError = error as? WallhavenAPIError
            if apiError == .unsafeContent { blockedRevision = revision }
            if requestAccess.hasAPIKey {
                access.reportAuthorizationFailure(apiError, for: revision)
            }
            let reason = apiError?.errorDescription ?? "暂时无法补充完整详情，请稍后重试。"
            let message = wallpaper.isSFW && apiError != .unsafeContent
                ? reason + " 当前仍展示已有信息。" : reason
            detailFailure = (message, revision)
        }
    }
}

private struct WallpaperPreviewLayout {
    let size: CGSize
    let safeHeight: CGFloat
    let headerEnd: CGFloat
    let travel: CGFloat
    let railInset: CGFloat

    init(size safeSize: CGSize, safeArea: EdgeInsets, headerHeight: CGFloat) {
        let height = max(1, safeSize.height + safeArea.top + safeArea.bottom)
        size = CGSize(width: max(1, safeSize.width), height: height)
        safeHeight = safeSize.height
        headerEnd = min(max(1, height - 60), safeArea.top + WallpaperPreviewChrome.headerInset + headerHeight + 7)
        let peek = min(88, max(50, height * 0.09))
        let shelfStart = max(headerEnd + 1, height - peek)
        travel = shelfStart - headerEnd
        railInset = max(10, height - shelfStart - safeArea.bottom + 17)
    }
}

private struct WallpaperShelfClip: Shape {
    let topInset: CGFloat
    func path(in rect: CGRect) -> Path {
        let cut = min(rect.height, max(0, topInset))
        return Path(CGRect(x: rect.minX, y: rect.minY + cut, width: rect.width, height: rect.height - cut))
    }
}

/// The intervening preview height is not a stopping point; once in the shelf,
/// scrolling between its rows uses normal drag/deceleration.
private struct WallpaperShelfSnap: ScrollTargetBehavior {
    let travel: CGFloat
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard context.axes.contains(.vertical) else { return }
        let shelf = min(travel, max(0, context.contentSize.height - context.containerSize.height))
        guard shelf > 1 else { return }
        let start = context.originalTarget.rect.minY
        let end = target.rect.minY
        let threshold = min(95, shelf * 0.21)
        if start < shelf - 1 {
            target.rect.origin.y = end > threshold ? shelf : 0
        } else if end < shelf {
            target.rect.origin.y = shelf - end > threshold ? 0 : shelf
        } else {
            return
        }
        target.anchor = .top
    }
}

/// Keep this detail-only view in the existing target member; the project uses an explicit source list.
@MainActor
private struct WallpaperRelatedShelf: View {
    let origin: Wallpaper
    let selectedPurity: PurityFilter
    let width: CGFloat
    let viewportHeight: CGFloat
    let scrollSpace: Namespace.ID
    let isExpanded: Bool

    @EnvironmentObject private var access: AccessStore
    @ObservedObject var blocked = BlockedWallpaperStore.shared
    @StateObject private var feed = FeedStore()
    @State private var attempted = false
    @State private var nearFooter = false
    @State private var retryEpoch = 0
    @State private var manualTask: Task<Void, Never>?

    private var originID: String { origin.id }
    private var request: FeedStore.Request? {
        guard !blocked.contains(originID) else { return nil }
        return RelatedWallpaperPolicy.request(origin: origin, selectedPurity: selectedPurity,
                                              access: access.snapshot, authorizationRevision: access.revision)
    }

    private var results: [Wallpaper] {
        guard let request, feed.matches(request) else { return [] }
        return RelatedWallpaperPolicy.visibleWallpapers(feed.wallpapers, originID: originID,
                                                        request: request, access: access.snapshot,
                                                        isBlocked: { blocked.contains($0) })
    }

    private var nextPageTrigger: Int? {
        guard let request, feed.matches(request) else { return nil }
        return RelatedWallpaperPolicy.nextPageTrigger(pageRevision: feed.pageRevision,
            hasMore: feed.hasMore, hasError: feed.errorMessage != nil, attempted: attempted,
            isExpanded: isExpanded, nearFooter: nearFooter)
    }

    private var showsFooter: Bool {
        // First lookup is silent. Keep feedback for pagination, errors and empty results.
        !Wallpaper.isValidID(originID) || (attempted && (!feed.isLoading || feed.pageRevision > 0))
    }

    var body: some View {
        VStack(spacing: 8) {
            if !results.isEmpty { grid(results) }
            if showsFooter {
                footer
                    .padding(.horizontal, 14)
                    .padding(.top, results.isEmpty ? 21 : 2)
                    .padding(.bottom, 14)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.onChange(of: geometry.frame(in: .named(scrollSpace)).minY <= viewportHeight + 160,
                                                 initial: true) { _, near in nearFooter = near }
                        }
                    }
            }
        }
        .frame(width: width)
        .environment(\.qibiImageRetryEpoch, retryEpoch)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("相似壁纸")
        .accessibilityValue("\(results.count)")
        .accessibilityIdentifier("detail.related")
        .task(id: "\(originID)|\(origin.purity)|\(selectedPurity.rawValue)|\(access.revision)|\(blocked.contains(originID))") {
            attempted = false
            guard let request else {
                feed.clearForAccessChange()
                attempted = true
                return
            }
            await feed.loadIfNeeded(request)
            guard !Task.isCancelled, self.request == request else { return }
            attempted = true
            reportAuthorizationFailure(for: request)
        }
        .task(id: nextPageTrigger) {
            guard nextPageTrigger != nil, !Task.isCancelled else { return }
            await loadMore()
        }
        .onChange(of: access.revision) { _, revision in
            manualTask?.cancel()
            feed.discardStaleAuthorization(keeping: revision)
        }
        .onDisappear { manualTask?.cancel() }
    }

    private func grid(_ items: [Wallpaper]) -> some View {
        let plan = MasonryLayout.plan(items: items.map {
            .init(id: $0.id, aspectRatio: MasonryLayout.aspectRatio(width: $0.dimensionX, height: $0.dimensionY))
        }, containerWidth: Double(width), columnCount: 2, spacing: 3)
        return HStack(alignment: .top, spacing: CGFloat(plan.spacing)) {
            ForEach(plan.columns.indices, id: \.self) { column in
                LazyVStack(spacing: CGFloat(plan.spacing)) {
                    ForEach(plan.columns[column]) { placement in
                        let item = items[placement.index]
                        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                        NavigationLink {
                            WallpaperDetailView(wallpaper: item, relatedPurity: selectedPurity)
                        } label: {
                            RemoteImage(url: item.thumbs.large, maxPixel: 800)
                                .frame(width: CGFloat(placement.width), height: CGFloat(placement.height))
                                .clipShape(shape)
                                .contentShape(shape)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("相似壁纸，\(item.resolution)")
                        .accessibilityHint("打开壁纸详情")
                        .accessibilityIdentifier("detail.related.\(item.id)")
                        .accessibilitySortPriority(Double(items.count - placement.index))
                    }
                }
                .frame(width: CGFloat(plan.columnWidth), height: CGFloat(plan.columnHeights[column]), alignment: .top)
            }
        }
        .frame(height: CGFloat(plan.height), alignment: .top)
    }

    @ViewBuilder private var footer: some View {
        if !Wallpaper.isValidID(originID) {
            Text("此壁纸无法查询相似内容").font(.footnote)
        } else if feed.isLoading {
            HStack(spacing: 7) {
                ProgressView().tint(QibiTheme.accent)
                Text("正在加载更多相似壁纸…").font(.footnote)
            }
        } else if let error = feed.errorMessage {
            VStack(spacing: 4) {
                Text(error).font(.footnote).multilineTextAlignment(.center)
                Button { loadNextPage() } label: {
                    Label("重试相似壁纸", systemImage: "arrow.clockwise").font(.footnote.weight(.medium))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("detail.relatedRetry")
            }
        } else if feed.hasMore {
            Button { loadNextPage() } label: {
                Text("加载更多相似壁纸").font(.footnote).frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail.relatedMore")
        } else {
            Text(results.isEmpty ? "没有找到相似壁纸" : "没有更多内容了")
                .font(.caption).foregroundStyle(.white.opacity(0.78))
                .accessibilityIdentifier(results.isEmpty ? "detail.related.empty" : "detail.related.end")
        }
    }

    private func loadNextPage() {
        guard manualTask == nil, !feed.isLoading else { return }
        retryEpoch &+= 1
        manualTask = Task {
            defer { manualTask = nil }
            await loadMore()
        }
    }

    private func loadMore() async {
        guard !Task.isCancelled, let request, feed.matches(request) else { return }
        await feed.loadMore()
        guard !Task.isCancelled, self.request == request else { return }
        reportAuthorizationFailure(for: request)
    }

    private func reportAuthorizationFailure(for request: FeedStore.Request) {
        guard request.access.hasAPIKey, let revision = request.authorizationRevision else { return }
        access.reportAuthorizationFailure(feed.apiError, for: revision)
    }
}

private struct WallpaperDetailSwatch {
    let hex: String
    let color: Color

    init?(_ value: String) {
        let hex = (value.hasPrefix("#") ? String(value.dropFirst()) : value).lowercased()
        guard hex.utf8.count == 6, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let number = UInt32(hex, radix: 16) else { return nil }
        self.hex = hex
        color = Color(red: Double((number >> 16) & 0xff) / 255,
                      green: Double((number >> 8) & 0xff) / 255,
                      blue: Double(number & 0xff) / 255)
    }

    private static let publicColors: Set<String> = [
        "660000", "990000", "cc0000", "cc3333", "ea4c88", "993399", "663399", "333399",
        "0066cc", "0099cc", "66cccc", "77cc33", "669900", "336600", "666600", "999900",
        "cccc33", "ffff00", "ffcc33", "ff9900", "ff6600", "cc6633", "996633", "663300",
        "000000", "999999", "cccccc", "ffffff", "424153"
    ]

    var publicSearchURL: URL? {
        // The API supports a separate `colors` parameter, not a free-text query. Use the
        // official public search page without changing the shared app API or guessing colors.
        guard Self.publicColors.contains(hex) else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "wallhaven.cc"
        url.path = "/search"
        url.queryItems = [URLQueryItem(name: "colors", value: hex),
                          URLQueryItem(name: "categories", value: "111"),
                          URLQueryItem(name: "purity", value: "100")]
        return url.url
    }
}

/// Natural-width wrapping, also usable with Dynamic Type and right-to-left text in tags.
private struct WallpaperDetailFlow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(subviews, width: bounds.width)
        for (index, cell) in result.cells.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + cell.minX, y: bounds.minY + cell.minY),
                                  anchor: .topLeading, proposal: ProposedViewSize(cell.size))
        }
    }

    private func arrange(_ children: Subviews, width: CGFloat) -> (size: CGSize, cells: [CGRect]) {
        var cells: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for child in children {
            let ideal = child.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal : child.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            cells.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            widest = max(widest, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: widest, height: y + rowHeight), cells)
    }
}

/// Shared dimensions for the two floating rails and the fixed header.
private enum WallpaperPreviewChrome {
    static let inset: CGFloat = 16
    static let headerInset: CGFloat = 4
    static let target: CGFloat = 44
    static let railCellHeight: CGFloat = 44
    /// Side rails travel this far outward while fading on image-only, so the
    /// buttons leave toward their own edge instead of collapsing in place.
    static let exitOffset: CGFloat = 28
    /// The header leaves upward along with the rails.
    static let headerExitOffset: CGFloat = 44

    @MainActor static func icon(_ symbol: String, width: CGFloat = target, height: CGFloat = target) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .frame(width: width, height: height)
            .contentShape(Rectangle())
    }
}

private extension View {
    func wallpaperPreviewGlass(interactive: Bool = false) -> some View {
        qibiGlass(cornerRadius: WallpaperPreviewChrome.target / 2,
                  tint: .black.opacity(0.28), interactive: interactive)
    }
}
