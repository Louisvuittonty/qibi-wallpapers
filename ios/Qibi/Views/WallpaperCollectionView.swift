import SwiftUI

/// A full, paginated topic/search destination. Topic previews deliberately start
/// public SFW; users can explicitly change this page's filters when authorized.
@MainActor
struct WallpaperCollectionView: View {
    let title: String
    let query: String
    @EnvironmentObject private var access: AccessStore
    @StateObject private var feed = FeedStore()
    @State private var selection: SearchFilters
    @State private var kind: FeedKind = .popular
    @State private var showsFilters = false
    @State private var imageRetryEpoch = 0
    @State private var activeRequestID: String?

    init(title: String, query: String, filters: SearchFilters = .init()) {
        self.title = title
        self.query = query
        _selection = State(initialValue: filters)
    }

    private var effectiveFilters: SearchFilters {
        var result = selection
        if !access.snapshot.canAccessSensitive { result.purity = .sfw }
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
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(kind == .toplist ? "排行榜 · \(selection.topRange.title)" : kind.title)
                    Text("·").accessibilityHidden(true)
                    Text(effectiveFilters.purity.title)
                    Spacer(minLength: 4)
                    if feed.total > 0 { Text("\(feed.total.formatted()) 张") }
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.top, 8)
                if let notice = access.authorizationNotice {
                    InlineNotice(message: notice, symbol: "lock.shield")
                }
                if selection.purity.requiresSensitiveAccess && !access.snapshot.canAccessSensitive {
                    InlineNotice(message: "已记住此页的分级选择。授权恢复前仅显示安全内容。", symbol: "lock.shield")
                }
                WallpaperFeedResults(feed: feed, wallpapers: visible, reload: refresh, paginate: paginate)
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 24)
            .frame(maxWidth: 1400)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排序", selection: $kind) {
                        ForEach(FeedKind.allCases) { item in Text(item.title).tag(item) }
                    }
                    if kind == .toplist {
                        Picker("排行时段", selection: $selection.topRange) {
                            ForEach(TopRange.allCases) { item in Text(item.title).tag(item) }
                        }
                    }
                    Picker("顺序", selection: $selection.order) {
                        Text("降序").tag(SearchOrder.descending)
                        Text("升序").tag(SearchOrder.ascending)
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                .accessibilityLabel("更改排序和排行时段")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsFilters = true } label: { Image(systemName: "line.3.horizontal.decrease") }
                    .accessibilityLabel("筛选壁纸")
                    .accessibilityIdentifier("collection.filters")
            }
        }
        .sheet(isPresented: $showsFilters) {
            FiltersView(filters: selection) { selection = $0 }
        }
        .environment(\.qibiImageRetryEpoch, imageRetryEpoch)
        .task(id: requestID) { await refresh() }
        .refreshable {
            imageRetryEpoch &+= 1
            await refresh()
        }
        .accessibilityIdentifier("collection.screen")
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
