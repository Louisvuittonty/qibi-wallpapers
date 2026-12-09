import Combine
import Foundation

/// Identity of a single Home feed. Credentials are never part of this key.
struct HomeFeedKey: Hashable {
    let kind: FeedKind
    let filters: SearchFilters
    let authorizationRevision: UUID

    init(kind: FeedKind, filters: SearchFilters, authorizationRevision: UUID) {
        self.kind = kind
        var effective = filters
        // Only the leaderboard sends this parameter. Changing its period must
        // not discard the random seed, rows or viewport of the other five sorts.
        if kind != .toplist { effective.topRange = .oneMonth }
        self.filters = effective
        self.authorizationRevision = authorizationRevision
    }

    func request(access: APIAccess) -> FeedStore.Request {
        FeedStore.Request(query: "", kind: kind, filters: filters,
                          access: filters.purity.requiresSensitiveAccess ? access : .publicOnly,
                          authorizationRevision: authorizationRevision)
    }
}

@MainActor
final class HomeFeedPage {
    let key: HomeFeedKey
    let feed: FeedStore
    let viewport = FeedViewportPosition()
    // Set by its vertical scroll view, not published on every scroll tick.
    var verticalOffset: CGFloat {
        get { viewport.offset }
        set { viewport.offset = newValue }
    }

    init(key: HomeFeedKey, api: any WallhavenServing) {
        self.key = key
        feed = FeedStore(api: api)
    }
}

/// Scene-owned, in memory only. Retain one page per sort for the current query
/// family, including its accepted empty/error state, pagination and viewport.
@MainActor
final class HomeFeedShelf: ObservableObject {
    private let api: any WallhavenServing
    private var entries: [HomeFeedKey: HomeFeedPage] = [:]

    init(api: any WallhavenServing = WallhavenAPI.shared) { self.api = api }

    func pages(filters: SearchFilters, revision: UUID) -> [HomeFeedPage] {
        let keys = FeedKind.allCases.map { HomeFeedKey(kind: $0, filters: filters, authorizationRevision: revision) }
        retainOnly(keys)
        return keys.map(page(for:))
    }

    /// Purely memoizes scene storage; no feed requests or published changes.
    /// A remounted Home can render from this cache before onAppear/onChange.
    func page(for key: HomeFeedKey) -> HomeFeedPage {
        if let entry = entries[key] { return entry }
        let entry = HomeFeedPage(key: key, api: api)
        entries[key] = entry
        return entry
    }

    func retainOnly(_ keys: [HomeFeedKey]) {
        let keep = Set(keys)
        dropEntries { !keep.contains($0) }
    }

    func discardStaleAuthorization(keeping revision: UUID) {
        dropEntries { $0.authorizationRevision != revision }
    }

    private func dropEntries(where shouldDrop: (HomeFeedKey) -> Bool) {
        for key in entries.keys.filter(shouldDrop) {
            guard let page = entries.removeValue(forKey: key) else { continue }
            page.verticalOffset = 0
            page.feed.clearForAccessChange()
        }
    }
}
