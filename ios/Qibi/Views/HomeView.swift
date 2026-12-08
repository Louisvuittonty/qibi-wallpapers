import SwiftUI

/// The previous discovery feed becomes Home. Existing discover.* preferences are
/// intentionally retained so an update never loses the user's authorized choices.
@MainActor
struct HomeView: View {
    @StateObject private var feed = FeedStore()
    @EnvironmentObject private var access: AccessStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("discover.sort") private var kind: FeedKind = .latest
    @AppStorage("discover.category") private var categoryRaw = WallpaperCategory.all.rawValue
    @AppStorage("discover.minimum") private var minimumRaw = MinimumResolution.any.rawValue
    @AppStorage("discover.ratio") private var ratioRaw = AspectRatioFilter.any.rawValue
    @AppStorage("discover.purity") private var purityRaw = PurityFilter.sfw.rawValue
    @AppStorage("home.topRange") private var range: TopRange = .oneWeek
    @AppStorage("home.showsPurity") private var showsPurity = true
    @State private var activeRequestID: String?
    @State private var imageRetryEpoch = 0
    @State private var showsFilters = false
    @State private var showsAccessSettings = false
    @ScaledMetric(relativeTo: .subheadline) private var sortRailHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .subheadline) private var purityRailHeight: CGFloat = 46

    private var preferredFilters: SearchFilters {
        SearchFilters(category: WallpaperCategory(rawValue: categoryRaw) ?? .all,
                      minimum: MinimumResolution(rawValue: minimumRaw) ?? .any,
                      ratio: AspectRatioFilter(rawValue: ratioRaw) ?? .any,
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
    private var visible: [Wallpaper] {
        guard activeRequestID == requestID else { return [] }
        return feed.wallpapers.filter { access.snapshot.canView($0) && filters.purity.includes($0.purity) }
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Color.clear.frame(height: 1).id("home.top")
                    Section {
                        notices
                            .padding(.horizontal, 14)
                        WallpaperFeedResults(feed: feed, wallpapers: visible,
                                             reload: refresh, paginate: paginate)
                            .padding(.horizontal, 5)
                            .padding(.top, 5)
                            .padding(.bottom, 112)
                    } header: { homeHeader }
                }
                .frame(maxWidth: 1400)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .scrollClipDisabled()
            .accessibilityIdentifier("home.wallpaperScroll")
            .onChange(of: requestID) { _, _ in scroll.scrollTo("home.top", anchor: .top) }
            .refreshable {
                imageRetryEpoch &+= 1
                await refresh()
            }
        }
        .navigationTitle("首页")
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showsFilters) {
            FiltersView(filters: preferredFilters, apply: rememberFilters)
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
        .task(id: requestID) { await refresh() }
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
        .accessibilityIdentifier("home.screen")
    }

    private var homeHeader: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        QibiGlassControls(spacing: 12) {
                            HStack(spacing: 4) {
                                sortChip(.random)
                                sortChip(.latest)
                                sortChip(.popular)
                                rankingMenu.id(FeedKind.toplist.rawValue)
                                sortChip(.favorites)
                                sortChip(.views)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(2)
                        }
                    }
                    .frame(height: sortRailHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Only the vertical feed draws past its viewport. Keep the
                    // horizontal rail out of the arrow's separate hit region.
                    .scrollClipDisabled(false)
                    .scrollBounceBehavior(.basedOnSize)
                    .accessibilityIdentifier("home.sortMenu")
                    .onAppear { proxy.scrollTo(kind.rawValue, anchor: .center) }
                    .onChange(of: kind) { _, value in proxy.scrollTo(value.rawValue, anchor: .center) }
                }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        showsPurity.toggle()
                    }
                } label: {
                    Image(systemName: showsPurity ? "chevron.up" : "chevron.down")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 46, height: 46)
                        .qibiGlass(cornerRadius: 24, interactive: true)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(showsPurity ? "收起内容分级" : "展开内容分级")
                .accessibilityValue(showsPurity ? "已展开" : "已收起")
                .accessibilityHint("只控制第二排内容分级的显示，不更改排序或筛选")
                .accessibilityIdentifier("home.togglePurity")
            }
            if showsPurity {
                purityBar.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 5)
        .padding(.bottom, 8)
        // Keep the pinned rail floating over the feed. Individual controls provide
        // the glass, so wallpaper remains visible while scrolling beneath it.
        .background(Color.clear)
    }

    private func sortChip(_ item: FeedKind) -> some View {
        let selected = kind == item
        return Button { kind = item } label: {
            Text(item.title)
                .font(.system(.subheadline, design: .default).weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .qibiGlass(cornerRadius: 24,
                           tint: selected ? QibiTheme.accent.opacity(0.20) : nil,
                           interactive: true)
        }
        .buttonStyle(.plain)
        .id(item.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("home.sort.\(item.rawValue)")
    }

    private var rankingMenu: some View {
        Menu {
            Section("排行榜") {
                ForEach(TopRange.allCases) { item in
                    Button {
                        range = item
                        kind = .toplist
                    } label: {
                        if range == item && kind == .toplist {
                            Label(item.title, systemImage: "checkmark")
                        } else { Text(item.title) }
                    }
                    .accessibilityIdentifier("home.topRange.\(item.rawValue)")
                }
            }
        } label: {
            HStack(spacing: 5) {
                VStack(spacing: 1) {
                    Text("排行榜").lineLimit(1)
                    if kind == .toplist {
                        Text(range.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.bold())
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(kind == .toplist ? Color.primary : Color.secondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .qibiGlass(cornerRadius: 24,
                       tint: kind == .toplist ? QibiTheme.accent.opacity(0.20) : nil,
                       interactive: true)
        }
        .accessibilityLabel("排行榜，\(range.title)，选择时间范围")
        .accessibilityIdentifier("home.sort.toplist")
    }

    private var purityBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            QibiGlassControls(spacing: 12) {
                HStack(spacing: 5) {
                    purityChip("安全", value: .sfw, sample: "sfw")
                    purityChip("敏感", value: .sketchyOnly, sample: "sketchy")
                    purityChip("成人", value: .nsfw, sample: "nsfw")
                    Button { showsFilters = true } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 20, weight: .medium))
                            .frame(width: 44, height: 42)
                            .qibiGlass(cornerRadius: 23, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("筛选方向、类型及分辨率")
                    .accessibilityIdentifier("home.filters")
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(2)
            }
        }
        .frame(height: purityRailHeight)
        .scrollClipDisabled(false)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("home.purityMenu")
    }

    private func purityChip(_ title: String, value: PurityFilter, sample: String) -> some View {
        let selected = filters.purity.includes(sample)
        return Button {
            if value.requiresSensitiveAccess && !access.snapshot.canAccessSensitive {
                showsAccessSettings = true
            } else { purityRaw = value.rawValue }
        } label: {
            HStack(spacing: 4) {
                if value.requiresSensitiveAccess && !access.snapshot.canAccessSensitive {
                    Image(systemName: "lock.fill").font(.system(size: 9))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 14)
            .frame(minHeight: 42)
            .qibiGlass(cornerRadius: 23,
                       tint: selected ? QibiTheme.accent.opacity(0.20) : nil,
                       interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)内容\(selected ? "，已选中" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("home.purity.\(value.rawValue)")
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

    private func refresh() async {
        guard !Task.isCancelled else { return }
        let revision = access.revision
        let value = filters
        let policy = value.purity.requiresSensitiveAccess ? access.snapshot : .publicOnly
        activeRequestID = requestID
        await feed.reload(query: "", kind: kind, filters: value, access: policy)
        if !Task.isCancelled && policy.hasAPIKey {
            access.reportAuthorizationFailure(feed.apiError, for: revision)
        }
    }

    private func paginate() async {
        guard !Task.isCancelled else { return }
        guard activeRequestID == requestID else { await refresh(); return }
        let revision = access.revision
        let restricted = filters.purity.requiresSensitiveAccess
        await feed.loadMore()
        if !Task.isCancelled && restricted {
            access.reportAuthorizationFailure(feed.apiError, for: revision)
        }
    }
}

/// Shared first-page/error/empty/pagination UI. A failed footer never auto-retries,
/// so scrolling cannot hammer the API or bypass a rate-limit cooldown.
@MainActor
struct WallpaperFeedResults: View {
    @ObservedObject var feed: FeedStore
    let wallpapers: [Wallpaper]
    let reload: () async -> Void
    let paginate: () async -> Void

    var body: some View {
        // Keep the footer independently lazy, not eagerly mounted with the full grid.
        // Near-viewport prefetch is permitted; failures still require an explicit retry.
        LazyVStack(spacing: 12) {
            if wallpapers.isEmpty {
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
                } else {
                    ContentUnavailableView {
                        Label("没有找到壁纸", systemImage: "photo.on.rectangle.angled")
                    } description: { Text("试试其他关键词，或放宽类型、方向及分辨率筛选。") } actions: {
                        Button("刷新") { Task { await reload() } }.buttonStyle(.bordered)
                    }
                }
            } else {
                WallpaperGrid(wallpapers: wallpapers)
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
