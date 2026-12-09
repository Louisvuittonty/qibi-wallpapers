import SwiftUI

/// The previous discovery feed becomes Home. Existing discover.* preferences are
/// intentionally retained so an update never loses the user's authorized choices.
@MainActor
struct HomeView: View {
    @ObservedObject var feed: FeedStore
    @EnvironmentObject private var access: AccessStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var horizontalSlide: CGFloat = 0
    @State private var nativeHorizontalSlide: CGFloat = 0
    @AppStorage("discover.sort") private var kind: FeedKind = .latest
    @AppStorage("discover.category") private var categoryRaw = WallpaperCategory.all.rawValue
    @AppStorage("discover.minimum") private var minimumRaw = MinimumResolution.any.rawValue
    @AppStorage("discover.ratio") private var ratioRaw = AspectRatioFilter.any.rawValue
    @AppStorage("discover.purity") private var purityRaw = PurityFilter.sfw.rawValue
    @AppStorage("home.topRange") private var range: TopRange = .oneWeek
    @AppStorage("home.showsPurity") private var showsPurity = true
    @State private var imageRetryEpoch = 0
    @State private var showsFilters = false
    @State private var showsAccessSettings = false
    @State private var selectedWallpaper: Wallpaper?
    private let sortOptions = FeedKind.allCases

    init(feed: FeedStore) { self.feed = feed }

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
    private var requestID: String {
        [kind.rawValue, filters.category.rawValue, filters.minimum.rawValue,
         filters.ratio.rawValue, filters.purity.rawValue, range.rawValue,
         access.revision.uuidString].joined(separator: "\u{001F}")
    }
    private var request: FeedStore.Request {
        let value = filters
        return FeedStore.Request(query: "", kind: kind, filters: value,
                                 access: value.purity.requiresSensitiveAccess ? access.snapshot : .publicOnly,
                                 authorizationRevision: access.revision)
    }
    private var visible: [Wallpaper] {
        let selection = request
        guard feed.matches(selection) else { return [] }
        return feed.wallpapers.filter { access.snapshot.canView($0) && selection.filters.purity.includes($0.purity) }
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("home.top").accessibilityHidden(true)
                    notices
                        .padding(.horizontal, 14)
                    pagingSurface(
                        WallpaperFeedResults(feed: feed, wallpapers: visible,
                                             reload: refresh, paginate: paginate,
                                             openWallpaper: openWallpaper)
                            .padding(.top, 3)
                            .padding(.bottom, 112)
                    )
                }
                .frame(maxWidth: 1400)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .scrollClipDisabled()
            .accessibilityIdentifier("home.wallpaperScroll")
            .qibiBrowseTopBar { homeHeader }
            .onChange(of: requestID) { _, _ in scroll.scrollTo("home.top", anchor: .top) }
            .refreshable {
                imageRetryEpoch &+= 1
                await refresh()
            }
        }
        .navigationTitle("首页")
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $selectedWallpaper) { wallpaper in
            WallpaperDetailView(wallpaper: wallpaper)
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
        .environment(\.qibiImageRetryEpoch, imageRetryEpoch)
        .task(id: requestID) {
            guard !Task.isCancelled else { return }
            // The scene owns the feed. A tab transition must not cancel its initial load.
            await Task { await load(forceReload: false) }.value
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
                HomeSortStrip(selected: kind, period: range, select: chooseSort, selectPeriod: { range = $0 })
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

    private func openWallpaper(_ wallpaper: Wallpaper) {
        let selection = request
        guard selectedWallpaper == nil, feed.matches(selection),
              selection.filters.purity.includes(wallpaper.purity), access.snapshot.canView(wallpaper),
              !BlockedWallpaperStore.shared.contains(wallpaper.id) else { return }
        selectedWallpaper = wallpaper
    }

    private func chooseSort(_ value: FeedKind) {
        guard kind != value else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { kind = value }
    }

    @ViewBuilder private func pagingSurface<Content: View>(_ content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // Measure in window space: the grid can move while the finger is down.
            content.offset(x: reduceMotion ? 0 : nativeHorizontalSlide)
                .gesture(HomeGridPan(slide: { nativeHorizontalSlide = slideOffset(for: $0) },
                                     finish: { travel, prediction in
                                         nativeHorizontalSlide = 0
                                         completePage(travel, prediction: prediction)
                                     }, cancel: { nativeHorizontalSlide = 0 }))
        } else {
            content.offset(x: reduceMotion ? 0 : horizontalSlide)
                .simultaneousGesture(feedPagingGesture)
        }
    }

    private func slideOffset(for travel: CGFloat) -> CGFloat {
        // A small elastic response at either end never changes the sort.
        guard !reduceMotion else { return 0 }
        return travel * (neighboringSort(for: travel) == nil ? 0.12 : 0.82)
    }

    private func completePage(_ travel: CGFloat, prediction: CGFloat) {
        guard abs(travel) > 20, abs(travel) >= 54 || (travel * prediction > 0 && abs(prediction) >= 110),
              let next = neighboringSort(for: travel) else { return }
        chooseSort(next)
    }

    /// iOS 17 compatibility: card taps do not carry separate drag recognizers.
    private var feedPagingGesture: some Gesture {
        DragGesture(minimumDistance: 22, coordinateSpace: .global)
            .updating($horizontalSlide) { value, slide, _ in
                slide = self.isHorizontal(value.translation) ? self.slideOffset(for: value.translation.width) : 0
            }
            .onEnded { value in
                guard isHorizontal(value.translation) else { return }
                completePage(value.translation.width, prediction: value.predictedEndTranslation.width)
            }
    }

    private func isHorizontal(_ movement: CGSize) -> Bool {
        abs(movement.width) > max(20, abs(movement.height) * 1.65)
    }

    private func neighboringSort(for horizontal: CGFloat) -> FeedKind? {
        guard horizontal != 0, let index = sortOptions.firstIndex(of: kind) else { return nil }
        let next = index + (horizontal < 0 ? 1 : -1)
        return sortOptions.indices.contains(next) ? sortOptions[next] : nil
    }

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

    private func refresh() async { await load(forceReload: true) }

    private func load(forceReload: Bool) async {
        guard !Task.isCancelled else { return }
        let selection = request
        if forceReload { await feed.reload(selection) }
        else { await feed.loadIfNeeded(selection) }
        reportLoadError(for: selection)
    }

    private func paginate() async {
        guard !Task.isCancelled else { return }
        let selection = request
        guard feed.matches(selection) else { await load(forceReload: false); return }
        await feed.loadMore()
        reportLoadError(for: selection)
    }

    private func reportLoadError(for selection: FeedStore.Request) {
        guard !Task.isCancelled, feed.matches(selection), selection.access.hasAPIKey,
              let revision = selection.authorizationRevision else { return }
        access.reportAuthorizationFailure(feed.apiError, for: revision)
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
    var openWallpaper: ((Wallpaper) -> Void)? = nil

    var body: some View {
        // Both Home and WallpaperCollectionView pass their access-filtered results here.
        // Hide IDs at presentation time, without changing server pagination or cached data.
        let visible = wallpapers.filter { !blocked.contains($0.id) }
        // Keep the footer independently lazy, not eagerly mounted with the full grid.
        // Near-viewport prefetch is permitted; failures still require an explicit retry.
        return LazyVStack(spacing: 12) {
            if visible.isEmpty {
                if feed.isLoading {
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
                WallpaperGrid(wallpapers: visible, openWallpaper: openWallpaper)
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
                    .onAppear {
                        if !feed.isLoading && feed.errorMessage == nil {
                            Task { await paginate() }
                        }
                    }
                } else {
                    Text("已看到最后一张 · 下拉可刷新")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
    }
}
