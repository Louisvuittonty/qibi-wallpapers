import SwiftUI

/// The previous discovery feed becomes Home. Existing discover.* preferences are
/// intentionally retained so an update never loses the user's authorized choices.
@MainActor
struct HomeView: View {
    let feed: HomeFeedShelf
    @EnvironmentObject private var access: AccessStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("discover.sort") private var kind: FeedKind = .latest
    @AppStorage("discover.category") private var categoryRaw = WallpaperCategory.all.rawValue
    @AppStorage("discover.minimum") private var minimumRaw = MinimumResolution.any.rawValue
    @AppStorage("discover.ratio") private var ratioRaw = AspectRatioFilter.any.rawValue
    @AppStorage("discover.purity") private var purityRaw = PurityFilter.sfw.rawValue
    @AppStorage("home.topRange") private var range: TopRange = .oneWeek
    @AppStorage("home.showsPurity") private var showsPurity = true
    @State private var motion = HomeSwipeMotion()
    @State private var showsFilters = false
    @State private var showsAccessSettings = false
    @State private var selectedWallpaper: DetailSelection?

    private struct DetailSelection: Hashable {
        let wallpaper: Wallpaper
        let relatedPurity: PurityFilter
    }

    init(feed: HomeFeedShelf) { self.feed = feed }

    private var preferredFilters: SearchFilters {
        SearchFilters(category: WallpaperCategory(rawValue: categoryRaw) ?? .all,
                      minimum: .any,
                      ratio: [AspectRatioFilter.any, .landscape, .portrait].contains(AspectRatioFilter(rawValue: ratioRaw) ?? .any)
                          ? (AspectRatioFilter(rawValue: ratioRaw) ?? .any) : .any,
                      purity: PurityFilter(rawValue: purityRaw) ?? .sfw,
                      topRange: range, order: .descending)
    }
    private var filters: SearchFilters {
        var value = preferredFilters
        if !access.snapshot.canAccessSensitive { value.purity = .sfw }
        return value
    }
    private func key(for sort: FeedKind) -> HomeFeedKey {
        HomeFeedKey(kind: sort, filters: filters, authorizationRevision: access.revision)
    }

    var body: some View {
        let requestKeys = FeedKind.allCases.map(key(for:))
        HomePagingSurface(selection: $kind, motion: motion) { sort, size in
            // Render an existing page immediately. A rebuilt native tab may
            // appear after the initial change callback or defer it offscreen.
            let page = feed.page(for: key(for: sort))
            HomeFeedViewport(page: page, width: size.width, isActive: sort == kind,
                             notices: notices, open: openWallpaper)
                .id(page.key)
        }
        .background(QibiTheme.canvas.ignoresSafeArea())
        .qibiBrowseTopBar { homeHeader }
        .onChange(of: requestKeys, initial: true) { _, keys in
            feed.retainOnly(keys)
        }
        .navigationTitle("首页")
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $selectedWallpaper) { selection in
            WallpaperDetailView(wallpaper: selection.wallpaper, relatedPurity: selection.relatedPurity)
        }
        .sheet(isPresented: $showsFilters) {
            FiltersView(filters: preferredFilters, entry: .home, apply: rememberFilters)
        }
        .sheet(isPresented: $showsAccessSettings) {
            NavigationStack {
                APIKeySettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showsAccessSettings = false }
                        }
                    }
            }
        }
        .onAppear {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--qibi-preview-home") { kind = .random; showsPurity = true }
            if args.contains("--qibi-preview-toplist") { kind = .toplist; showsPurity = true }
            if args.contains("--qibi-preview-favorites") { kind = .favorites; showsPurity = true }
            if args.contains("--qibi-preview-views") { kind = .views; showsPurity = true }
            if args.contains("--qibi-preview-purity-collapsed") { kind = .random; showsPurity = false }
            if args.contains("--qibi-preview-filters") { showsFilters = true }
            #endif
        }
    }

    private var homeHeader: some View {
        VStack(spacing: 13) {
            HStack(spacing: 8) {
                HomeSortStrip(selected: kind, period: range, motion: motion, select: chooseSort, selectPeriod: { range = $0 })
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showsPurity.toggle() }
                } label: {
                    BrowseFoldMark(expanded: showsPurity)
                        .stroke(.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .frame(width: 19, height: 26)
                        .frame(width: 44, height: 44)
                        .qibiGlass(cornerRadius: 22, interactive: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(showsPurity ? "收起内容分级" : "展开内容分级")
                .accessibilityValue(showsPurity ? "已展开" : "已收起")
                .accessibilityHint("只控制第二排内容分级的显示，不更改排序或筛选")
                .accessibilityIdentifier("home.togglePurity")
            }
            if showsPurity {
                BrowsePurityRail(effective: filters.purity,
                                 canAccessSensitive: access.snapshot.canAccessSensitive,
                                 id: "home", select: choosePurity, filter: { showsFilters = true })
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 3)
    }

    private func choosePurity(_ value: PurityFilter) {
        guard access.snapshot.canAccessSensitive else {
            if value == .sfw { purityRaw = PurityFilter.sfw.rawValue }
            else { showsAccessSettings = true }
            return
        }
        purityRaw = preferredFilters.purity.toggling(value).rawValue
    }

    private func openWallpaper(_ wallpaper: Wallpaper, page: HomeFeedPage) {
        guard !motion.isMoving, selectedWallpaper == nil, page.key == key(for: kind),
              page.feed.matches(page.key.request(access: access.snapshot)),
              page.key.filters.purity.includes(wallpaper.purity), access.snapshot.canView(wallpaper),
              !BlockedWallpaperStore.shared.contains(wallpaper.id) else { return }
        selectedWallpaper = DetailSelection(wallpaper: wallpaper, relatedPurity: page.key.filters.purity)
    }

    private func chooseSort(_ value: FeedKind) { kind = value }

    @ViewBuilder private var notices: some View {
        if let notice = access.authorizationNotice {
            InlineNotice(message: notice, symbol: "lock.shield").padding(.bottom, 8)
        }
        if preferredFilters.purity.requiresSensitiveAccess && !access.snapshot.canAccessSensitive {
            InlineNotice(message: "已记住“\(preferredFilters.purity.title)”。授权恢复前仅显示安全内容，恢复后会自动使用记住的分级。", symbol: "lock.shield")
                .padding(.bottom, 8)
                .accessibilityIdentifier("home.pendingPurity")
        }
    }

    private func rememberFilters(_ selection: SearchFilters) {
        categoryRaw = selection.category.rawValue
        minimumRaw = selection.minimum.rawValue
        ratioRaw = selection.ratio.rawValue
        purityRaw = selection.purity.rawValue
        // Home owns the ranking period; all home modes deliberately use descending order.
    }

}

@MainActor
private struct HomeFeedViewport<Notice: View>: View {
    let page: HomeFeedPage
    let width: CGFloat
    let isActive: Bool
    let notices: Notice
    let open: (Wallpaper, HomeFeedPage) -> Void
    @ObservedObject private var feed: FeedStore
    @EnvironmentObject private var access: AccessStore
    @State private var imageRetryEpoch = 0

    init(page: HomeFeedPage, width: CGFloat, isActive: Bool, notices: Notice,
         open: @escaping (Wallpaper, HomeFeedPage) -> Void) {
        self.page = page
        self.width = width
        self.isActive = isActive
        self.notices = notices
        self.open = open
        _feed = ObservedObject(wrappedValue: page.feed)
    }

    private var request: FeedStore.Request { page.key.request(access: access.snapshot) }
    private var currentGrant: Bool { access.revision == page.key.authorizationRevision }
    private var visible: [Wallpaper] {
        guard currentGrant, feed.matches(request) else { return [] }
        return feed.wallpapers.filter {
            page.key.filters.purity.includes($0.purity) && access.snapshot.canView($0)
        }
    }

    var body: some View {
        let gridWidth = min(1400, width)
        ScrollView {
            LazyVStack(spacing: 0) {
                notices.padding(.horizontal, 14)
                WallpaperFeedResults(feed: feed, wallpapers: visible, reload: refresh, paginate: paginate,
                                     relatedPurity: page.key.filters.purity, openWallpaper: { open($0, page) },
                                     fixedGridWidth: gridWidth, awaitingFirstPage: !feed.matches(request),
                                     automaticPagination: isActive)
                    .padding(.top, 3)
                    .padding(.bottom, 112)
            }
            .frame(width: gridWidth)
            .frame(maxWidth: .infinity)
            .background {
                FeedViewportBookmark(position: page.viewport, feed: feed).frame(width: 0, height: 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .scrollClipDisabled()
        .accessibilityIdentifier(isActive ? "home.wallpaperScroll" : "home.inactive.\(page.key.kind.rawValue)")
        .refreshable {
            imageRetryEpoch &+= 1
            await refresh()
        }
        .environment(\.qibiImageRetryEpoch, imageRetryEpoch)
        .task(id: isActive) {
            guard isActive, currentGrant, !Task.isCancelled else { return }
            let selection = request
            // Switching sorts/tabs does not cancel a request already in flight.
            await Task {
                guard currentGrant else { return }
                await feed.loadIfNeeded(selection)
                reportError(for: selection)
            }.value
        }
    }

    private func refresh() async {
        guard currentGrant, isActive, !Task.isCancelled else { return }
        let selection = request
        await feed.reload(selection)
        reportError(for: selection)
    }

    private func paginate() async {
        guard currentGrant, isActive, !Task.isCancelled else { return }
        let selection = request
        guard feed.matches(selection) else { return }
        await feed.loadMore()
        reportError(for: selection)
    }

    private func reportError(for selection: FeedStore.Request) {
        guard currentGrant, !Task.isCancelled, feed.matches(selection), selection.access.hasAPIKey else { return }
        access.reportAuthorizationFailure(feed.apiError, for: page.key.authorizationRevision)
    }
}

/// Shared first-page/error/empty/pagination UI. A failed footer never auto-retries,
/// so scrolling cannot hammer the API or bypass a rate-limit cooldown.
@MainActor
struct WallpaperFeedResults: View {
    @ObservedObject var feed: FeedStore
    @ObservedObject var blocked = BlockedWallpaperStore.shared
    let wallpapers: [Wallpaper]
    let reload: () async -> Void
    let paginate: () async -> Void
    let relatedPurity: PurityFilter
    var openWallpaper: ((Wallpaper) -> Void)? = nil
    var fixedGridWidth: CGFloat? = nil
    var awaitingFirstPage = false
    var automaticPagination = true
    var resumesPagination = false
    var searchResultID: UUID? = nil

    var body: some View {
        // Both Home and WallpaperCollectionView pass their access-filtered results here.
        // Hide IDs at presentation time, without changing server pagination or cached data.
        let visible = wallpapers.filter { !blocked.contains($0.id) }
        // Keep the footer independently lazy, not eagerly mounted with the full grid.
        // Near-viewport prefetch is permitted; failures still require an explicit retry.
        return LazyVStack(spacing: 12) {
            if visible.isEmpty {
                if awaitingFirstPage || feed.isLoading {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("正在加载壁纸…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 300)
                } else if let message = feed.errorMessage {
                    ContentUnavailableView {
                        Label(feed.apiError == .invalidData ? "无法读取图库数据" : "暂时无法加载", systemImage: "photo.badge.exclamationmark")
                    } description: { Text(message) } actions: {
                        Button("重新加载") { Task { await reload() } }.buttonStyle(.borderedProminent)
                    }
                } else if !wallpapers.isEmpty {
                    ContentUnavailableView {
                        Label("当前结果已在本机屏蔽", systemImage: "eye.slash")
                    } description: { Text("可在「收藏」左上角的本机说明中恢复。") } actions: {
                        if feed.hasMore {
                            Button("加载更多") { Task { await paginate() } }
                                .buttonStyle(.bordered).accessibilityIdentifier("feed.loadMore")
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label("没有找到壁纸", systemImage: "photo.on.rectangle.angled")
                    } description: { Text("试试其他关键词，或放宽类型、方向及分辨率筛选。") } actions: {
                        Button("刷新") { Task { await reload() } }.buttonStyle(.bordered)
                    }
                }
            } else {
                WallpaperGrid(wallpapers: visible, openWallpaper: openWallpaper, fixedWidth: fixedGridWidth,
                              searchResultID: searchResultID, relatedPurity: relatedPurity)
                if let message = feed.errorMessage {
                    InlineNotice(message: message).padding(.horizontal, 10)
                }
                if feed.hasMore {
                    Button {
                        Task { await paginate() }
                    } label: {
                        HStack(spacing: 9) {
                            if feed.isLoading { ProgressView().controlSize(.small) }
                            Text(feed.isLoading ? "正在加载…" : feed.errorMessage == nil ? "加载更多" : "重试加载")
                        }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .disabled(feed.isLoading)
                    .accessibilityIdentifier("feed.loadMore")
                    .id(feed.pageRevision)
                    .onAppear { prefetchIfEligible() }
                    .onChange(of: automaticPagination) { _, allowed in
                        if resumesPagination, allowed { prefetchIfEligible() }
                    }
                } else {
                    Text("已看到最后一张 · 下拉可刷新")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
    }
    private func prefetchIfEligible() {
        if automaticPagination && !feed.isLoading && feed.errorMessage == nil {
            Task { await paginate() }
        }
    }
}
