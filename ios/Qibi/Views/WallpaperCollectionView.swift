import SwiftUI

/// Search results own their filters; theme collections use the quieter, SFW theme route.
@MainActor
struct WallpaperCollectionView: View {
    enum Style: Equatable { case theme, search }

    let title: String
    let query: String
    private let style: Style
    private let isActive: Bool
    private let backFromSearch: (() -> Void)?
    @StateObject private var session: CollectionBrowsingSession

    init(title: String, query: String, filters: SearchFilters = .init(), style: Style = .theme,
         session retained: CollectionBrowsingSession? = nil, isActive: Bool = true,
         backFromSearch: (() -> Void)? = nil) {
        self.title = title
        self.query = query
        self.style = style
        self.isActive = isActive
        self.backFromSearch = backFromSearch
        _session = StateObject(wrappedValue: retained ?? CollectionBrowsingSession(query: query, filters: filters))
    }

    var body: some View {
        CollectionBrowsingBody(title: title, query: query, style: style, isActive: isActive,
                               backFromSearch: backFromSearch, session: session, feed: session.feed)
    }
}

@MainActor
private struct CollectionBrowsingBody: View {
    let title: String
    let query: String
    let style: WallpaperCollectionView.Style
    let isActive: Bool
    let backFromSearch: (() -> Void)?
    @ObservedObject var session: CollectionBrowsingSession
    @ObservedObject var feed: FeedStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var access: AccessStore
    @State private var showsFilters = false
    @State private var showsAccessSettings = false
    @State private var imageRetryEpoch = 0
    // Unlike hot, favorites searches the full matching catalogue.
    private let kind: FeedKind = .favorites

    private var isCurrent: Bool {
        session.isValid && (session.authorizationRevision == nil || session.authorizationRevision == access.revision)
    }
    private var effectiveFilters: SearchFilters {
        var result = session.filters
        if style == .theme || !access.snapshot.canAccessSensitive { result.purity = .sfw }
        return result
    }
    private var request: FeedStore.Request {
        let filters = effectiveFilters
        return FeedStore.Request(query: query, kind: kind, filters: filters,
                                 access: filters.purity.requiresSensitiveAccess ? access.snapshot : .publicOnly,
                                 authorizationRevision: access.revision)
    }
    private func visible(for selection: FeedStore.Request) -> [Wallpaper] {
        guard isCurrent, feed.matches(selection) else { return [] }
        let policy = access.snapshot
        return feed.wallpapers.filter {
            policy.canView($0) && selection.filters.purity.includes($0.purity)
        }
    }

    var body: some View {
        // Use one request snapshot for both the rows and their detail links.
        let selection = request
        let wallpapers = visible(for: selection)
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("collection.top").accessibilityHidden(true)
                    notices
                    WallpaperFeedResults(feed: feed, wallpapers: wallpapers, reload: refresh, paginate: paginate,
                                         relatedPurity: selection.filters.purity,
                                         awaitingFirstPage: !feed.matches(selection),
                                         automaticPagination: isActive && session.canPrefetch,
                                         resumesPagination: style == .search,
                                         searchResultID: style == .search ? session.id : nil)
                        .padding(.bottom, 24)
                }
                .frame(maxWidth: 1400)
                .frame(maxWidth: .infinity)
                .background {
                    if style == .search {
                        FeedViewportBookmark(position: session.viewport, feed: feed, isActive: isActive,
                                             onUserScroll: session.canPrefetch ? nil : { session.resumePrefetch() })
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(true).allowsHitTesting(false)
                    }
                }
            }
            .scrollClipDisabled()
            .accessibilityIdentifier("collection.screen")
            .accessibilityValue("\(wallpapers.count)")
            .qibiBrowseTopBar { header }
            .onChange(of: selection) { _, _ in
                session.viewport.offset = 0
                scroll.scrollTo("collection.top", anchor: .top)
            }
        }
        .background(QibiTheme.canvas.ignoresSafeArea())
        .navigationTitle(style == .theme ? title : "")
        .navigationBarBackButtonHidden(style == .search)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showsFilters) {
            FiltersView(filters: session.filters, entry: .collection, apply: applyFilters)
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
        .task(id: selection) { await activate() }
        .refreshable {
            imageRetryEpoch &+= 1
            await refresh()
        }
        .accessibilityAction(.escape) { goBack() }
        #if DEBUG && targetEnvironment(simulator)
        .overlay(alignment: .bottomLeading) {
            if style == .search && PresentationFixture.exercisesSearchReturn {
                Text(PresentationFixture.searchRequestSummary).font(.system(size: 8))
                    .padding(2).background(.regularMaterial)
                    .accessibilityIdentifier("collection.requestProof")
                    .allowsHitTesting(false)
            }
        }
        #endif
    }

    private func goBack() {
        if let backFromSearch { backFromSearch() } else { dismiss() }
    }

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: goBack) {
                    controlImage("chevron.left")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                .accessibilityIdentifier("collection.back")

                heading.frame(maxWidth: .infinity)

                if style == .search {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            session.showsPurity.toggle()
                        }
                    } label: {
                        glassControl {
                            BrowseFoldMark(expanded: session.showsPurity)
                                .stroke(.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                                .frame(width: 18, height: 18)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(session.showsPurity ? "收起内容分级" : "展开内容分级")
                    .accessibilityValue(session.showsPurity ? "已展开" : "已收起")
                    .accessibilityIdentifier("collection.togglePurity")
                } else {
                    Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                }
            }
            if style == .search && session.showsPurity { purityRail }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 3)
    }

    private var heading: some View {
        Group {
            if style == .search {
                Text("“\(title)” 的搜索结果")
            } else {
                Text(verbatim: title)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .qibiGlass(cornerRadius: 20)
            }
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .truncationMode(.middle)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("collection.title")
    }

    private func controlImage(_ symbol: String, size: CGFloat = 38, tint: Color? = nil) -> some View {
        glassControl(size: size, tint: tint) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
        }
    }

    private func glassControl<Icon: View>(size: CGFloat = 38, tint: Color? = nil,
                                          @ViewBuilder icon: () -> Icon) -> some View {
        icon()
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .qibiGlass(cornerRadius: size / 2, tint: tint, interactive: true)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var purityRail: some View {
        BrowsePurityRail(effective: effectiveFilters.purity,
                         canAccessSensitive: access.snapshot.canAccessSensitive,
                         id: "collection", select: selectPurity) {
            showsFilters = true
        }
    }

    private func selectPurity(_ option: PurityFilter) {
        guard access.snapshot.canAccessSensitive else {
            if option == .sfw { session.filters.purity = .sfw }
            else { showsAccessSettings = true }
            return
        }
        var next = session.filters
        next.purity = next.purity.toggling(option)
        applyFilters(next)
    }

    @ViewBuilder private var notices: some View {
        if let notice = access.authorizationNotice {
            InlineNotice(message: notice, symbol: "lock.shield")
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
        if session.filters.purity.requiresSensitiveAccess && !access.snapshot.canAccessSensitive {
            InlineNotice(message: "已记住此页的分级选择。授权恢复前仅显示安全内容。", symbol: "lock.shield")
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
    }

    private func applyFilters(_ filters: SearchFilters) {
        guard filters != session.filters else { return }
        session.viewport.offset = 0
        session.resumePrefetch()
        session.filters = filters
    }

    private func activate() async {
        guard isCurrent, !Task.isCancelled else { return }
        let selection = request
        if style == .search {
            // Scene-owned request, not an appearance-driven refresh. It can
            // finish in the background, unless the session is discarded.
            await Task {
                guard isCurrent, selection == request else { return }
                await feed.loadIfNeeded(selection)
                reportError(for: selection)
            }.value
        } else {
            await feed.loadIfNeeded(selection)
            reportError(for: selection)
        }
    }

    private func refresh() async {
        guard isCurrent, isActive, !Task.isCancelled else { return }
        let selection = request
        session.resumePrefetch()
        await feed.reload(selection)
        reportError(for: selection)
    }

    private func paginate() async {
        guard isCurrent, isActive, !Task.isCancelled else { return }
        let selection = request
        guard feed.matches(selection) else { return }
        if style == .search {
            await Task {
                guard isCurrent, selection == request, feed.matches(selection) else { return }
                await feed.loadMore()
                reportError(for: selection)
            }.value
        } else {
            await feed.loadMore()
            reportError(for: selection)
        }
    }

    private func reportError(for selection: FeedStore.Request) {
        guard isCurrent, !Task.isCancelled, feed.matches(selection), selection.access.hasAPIKey,
              let revision = selection.authorizationRevision else { return }
        access.reportAuthorizationFailure(feed.apiError, for: revision)
    }
}
