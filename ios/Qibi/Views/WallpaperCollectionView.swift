import SwiftUI

/// Search results own their filters; theme collections use the quieter, SFW theme route.
@MainActor
struct WallpaperCollectionView: View {
    enum Style: Equatable { case theme, search }

    let title: String
    let query: String
    private let style: Style
    private let backFromSearch: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var access: AccessStore
    @StateObject private var feed = FeedStore()
    @State private var selection: SearchFilters
    @State private var showsPurity = true
    @State private var showsFilters = false
    @State private var showsAccessSettings = false
    @State private var imageRetryEpoch = 0
    @State private var activeRequestID: String?
    // `hot` limits the candidate pool to the site's currently trending wallpapers.
    // A theme/search route must query the full matching catalogue instead.
    private let kind: FeedKind = .favorites

    init(title: String, query: String, filters: SearchFilters = .init(), style: Style = .theme,
         backFromSearch: (() -> Void)? = nil) {
        self.title = title
        self.query = query
        self.style = style
        self.backFromSearch = backFromSearch
        var visibleFilters = filters
        visibleFilters.minimum = .any
        if ![AspectRatioFilter.any, .landscape, .portrait].contains(visibleFilters.ratio) {
            visibleFilters.ratio = .any
        }
        _selection = State(initialValue: visibleFilters)
    }

    private var effectiveFilters: SearchFilters {
        var result = selection
        if style == .theme || !access.snapshot.canAccessSensitive { result.purity = .sfw }
        return result
    }
    private var requestID: String {
        let value = effectiveFilters
        return [query, kind.rawValue, value.category.rawValue, value.minimum.rawValue,
                value.ratio.rawValue, value.purity.rawValue, value.topRange.rawValue,
                value.order.rawValue, access.revision.uuidString].joined(separator: "\u{001F}")
    }
    private var visible: [Wallpaper] {
        guard activeRequestID == requestID else { return [] }
        return feed.wallpapers.filter {
            access.snapshot.canView($0) && effectiveFilters.purity.includes($0.purity)
        }
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("collection.top").accessibilityHidden(true)
                    notices
                    WallpaperFeedResults(feed: feed, wallpapers: visible, reload: refresh, paginate: paginate)
                        .padding(.bottom, 24)
                }
                .frame(maxWidth: 1400)
                .frame(maxWidth: .infinity)
            }
            .scrollClipDisabled()
            .accessibilityIdentifier("collection.screen")
            .accessibilityValue("\(visible.count)")
            .qibiBrowseTopBar { header }
            .onChange(of: requestID) { _, _ in scroll.scrollTo("collection.top", anchor: .top) }
        }
        .background(QibiTheme.canvas.ignoresSafeArea())
        .navigationTitle(style == .theme ? title : "")
        .navigationBarBackButtonHidden(style == .search)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showsFilters) {
            FiltersView(filters: selection, entry: .collection) { selection = $0 }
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
        .refreshable {
            imageRetryEpoch &+= 1
            await refresh()
        }
        .accessibilityAction(.escape) { goBack() }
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
                            showsPurity.toggle()
                        }
                    } label: {
                        glassControl {
                            BrowseFoldMark(expanded: showsPurity)
                                .stroke(.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                                .frame(width: 18, height: 18)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showsPurity ? "收起内容分级" : "展开内容分级")
                    .accessibilityValue(showsPurity ? "已展开" : "已收起")
                    .accessibilityIdentifier("collection.togglePurity")
                } else {
                    Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                }
            }
            if style == .search && showsPurity { purityRail }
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
            if option == .sfw { selection.purity = .sfw }
            else { showsAccessSettings = true }
            return
        }
        selection.purity = selection.purity.toggling(option)
    }

    @ViewBuilder private var notices: some View {
        if let notice = access.authorizationNotice {
            InlineNotice(message: notice, symbol: "lock.shield")
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
        if selection.purity.requiresSensitiveAccess && !access.snapshot.canAccessSensitive {
            InlineNotice(message: "已记住此页的分级选择。授权恢复前仅显示安全内容。", symbol: "lock.shield")
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
    }

    private func refresh() async {
        guard !Task.isCancelled else { return }
        let revision = access.revision
        let value = effectiveFilters
        let policy = value.purity.requiresSensitiveAccess ? access.snapshot : .publicOnly
        activeRequestID = requestID
        await feed.reload(query: query, kind: kind, filters: value, access: policy)
        if !Task.isCancelled && policy.hasAPIKey {
            access.reportAuthorizationFailure(feed.apiError, for: revision)
        }
    }

    private func paginate() async {
        guard !Task.isCancelled else { return }
        guard activeRequestID == requestID else { await refresh(); return }
        let revision = access.revision
        let restricted = effectiveFilters.purity.requiresSensitiveAccess
        await feed.loadMore()
        if !Task.isCancelled && restricted {
            access.reportAuthorizationFailure(feed.apiError, for: revision)
        }
    }
}
