import Foundation
import Combine

/// A small, view-lifetime cache. A topic is fetched only when its preview enters
/// the viewport, not when a LazyVStack happens to preconstruct an offscreen row.
@MainActor
final class DiscoveryStore: ObservableObject {
    enum Phase: Equatable { case idle, loading, loaded, failed }

    struct Preview {
        var wallpapers: [Wallpaper] = []
        var phase: Phase = .idle
        var errorMessage: String?
        var apiError: WallhavenAPIError?
        var hasMore = false
        var pageRevision = 0

        var isLoading: Bool { phase == .loading }
    }

    @Published private var previews: [DiscoveryTopic: Preview] = [:]
    private let api: any WallhavenServing
    private var feeds: [DiscoveryTopic: FeedStore] = [:]
    private var requests: [DiscoveryTopic: Task<Void, Never>] = [:]
    private var refreshTask: Task<Void, Never>?

    init(api: any WallhavenServing = WallhavenAPI.shared) {
        self.api = api
    }

    func preview(for topic: DiscoveryTopic) -> Preview {
        previews[topic] ?? Preview()
    }

    /// Completed empty/error states are cached too. Tab switches and repeated
    /// geometry updates must not silently retry, especially after HTTP 429.
    func loadIfNeeded(_ topic: DiscoveryTopic) async {
        if let request = requests[topic] {
            await request.value
            return
        }
        guard preview(for: topic).phase == .idle else { return }
        await startRequest(for: topic).value
    }

    /// Retry is always a deliberate user action; there are no retry timers.
    func retry(_ topic: DiscoveryTopic) async {
        if let feed = feeds[topic], !feed.wallpapers.isEmpty, feed.hasMore {
            await startPagination(for: topic, feed: feed).value
        } else {
            await startRequest(for: topic).value
        }
    }

    /// Fetch the next page only when the user reaches the end of a horizontal preview.
    func loadMore(_ topic: DiscoveryTopic) async {
        guard preview(for: topic).phase == .loaded,
              preview(for: topic).errorMessage == nil,
              let feed = feeds[topic] else { return }
        await startPagination(for: topic, feed: feed).value
    }

    /// Reload visible previews only. Successful offscreen previews become stale
    /// and reload on their next actual appearance. Offscreen errors stay put:
    /// merely scrolling back must never auto-retry a rate-limited request.
    /// An already-running request is shared rather than cancelled and duplicated.
    func refresh(visibleTopics: Set<DiscoveryTopic>) async {
        if let refreshTask {
            await refreshTask.value
            return
        }
        for topic in Array(previews.keys) where !visibleTopics.contains(topic) && requests[topic] == nil {
            guard var state = previews[topic], state.phase == .loaded else { continue }
            state.phase = .idle
            previews[topic] = state
        }
        let pending = DiscoveryTopic.allCases.filter { visibleTopics.contains($0) }
            .map { startRequest(for: $0) }
        let task = Task { @MainActor in
            for request in pending { await request.value }
        }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    private func startPagination(for topic: DiscoveryTopic, feed: FeedStore) -> Task<Void, Never> {
        if let request = requests[topic] { return request }
        guard feed.hasMore else { return Task { @MainActor in } }
        var state = preview(for: topic)
        state.phase = .loading
        state.errorMessage = nil
        state.apiError = nil
        previews[topic] = state

        let request = Task { @MainActor [weak self] in
            await feed.loadMore()
            guard let self else { return }
            var result = self.preview(for: topic)
            result.wallpapers = feed.wallpapers.filter { $0.isSFW && APIAccess.publicOnly.canView($0) }
            result.errorMessage = feed.errorMessage
            result.apiError = feed.apiError
            result.hasMore = feed.hasMore
            result.pageRevision = feed.pageRevision
            result.phase = feed.errorMessage == nil ? .loaded : .failed
            self.previews[topic] = result
            self.requests[topic] = nil
        }
        requests[topic] = request
        return request
    }

    private func startRequest(for topic: DiscoveryTopic) -> Task<Void, Never> {
        if let request = requests[topic] { return request }
        let feed: FeedStore
        if let existing = feeds[topic] {
            feed = existing
        } else {
            feed = FeedStore(api: api)
            feeds[topic] = feed
        }
        var state = preview(for: topic)
        state.phase = .loading
        state.errorMessage = nil
        state.apiError = nil
        previews[topic] = state

        // This task belongs to the store, not an individual row's .task. A tab
        // switch may cancel SwiftUI's waiter without cancelling useful work or
        // turning it into a second request when the tab becomes visible again.
        let request = Task { @MainActor [weak self] in
            await feed.reload(query: topic.query, kind: .favorites,
                              filters: .init(), access: .publicOnly)
            guard let self else { return }
            var result = Preview()
            // FeedStore already rejects unsafe mixed responses; this is a second
            // display boundary, independent of the current sensitive access state.
            result.wallpapers = feed.wallpapers.filter { $0.isSFW && APIAccess.publicOnly.canView($0) }
            result.errorMessage = feed.errorMessage
            result.apiError = feed.apiError
            result.hasMore = feed.hasMore
            result.pageRevision = feed.pageRevision
            result.phase = feed.errorMessage == nil ? .loaded : .failed
            self.previews[topic] = result
            self.requests[topic] = nil
        }
        requests[topic] = request
        return request
    }
}
