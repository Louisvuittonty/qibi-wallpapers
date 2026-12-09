import Combine
import Foundation

/// One result session per scene. Roots may be reconstructed by TabView without
/// throwing out the accepted pages or starting the query over.
@MainActor
final class CollectionBrowsingSession: ObservableObject, Identifiable {
    let id = UUID()
    let query: String
    let authorizationRevision: UUID?
    let feed: FeedStore
    let viewport = FeedViewportPosition()
    @Published var filters: SearchFilters
    @Published var showsPurity = true
    @Published private(set) var canPrefetch = true
    private(set) var isValid = true

    init(query: String, filters: SearchFilters = .init(), authorizationRevision: UUID? = nil,
         api: any WallhavenServing = WallhavenAPI.shared) {
        self.query = query
        self.authorizationRevision = authorizationRevision
        self.feed = FeedStore(api: api)
        var visible = filters
        visible.minimum = .any
        if ![AspectRatioFilter.any, .landscape, .portrait].contains(visible.ratio) { visible.ratio = .any }
        self.filters = visible
    }

    func suspend() {
        // Footers may remount while the saved offset is being restored. Only
        // subsequent user scrolling or an explicit load-more tap can prefetch.
        if canPrefetch { canPrefetch = false }
    }

    func resumePrefetch() {
        if !canPrefetch { canPrefetch = true }
    }

    func discard() {
        isValid = false
        viewport.offset = 0
        feed.clearForAccessChange()
    }
}

/// Inset-relative Y, deliberately not published at scroll frequency.
@MainActor
final class FeedViewportPosition {
    var offset: CGFloat = 0
    var width: CGFloat = 0
}
