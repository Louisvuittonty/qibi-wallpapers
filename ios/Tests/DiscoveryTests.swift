import XCTest
import Foundation
@testable import Qibi

final class DiscoveryTests: XCTestCase {
    func testStableEnglishQueriesAndEditorialOrder() {
        XCTAssertEqual(DiscoveryTopic.allCases.map(\.query), [
            "space", "photography", "mountain", "ocean", "forest", "underwater",
            "abstract", "cityscape", "science fiction"
        ])
        XCTAssertEqual(Set(DiscoveryTopic.allCases.map(\.id)).count, 9)
        XCTAssertEqual(DiscoverySection.allCases.map(\.title), ["太空", "摄影", "自然", "抽象"])
        XCTAssertEqual(DiscoveryTopic.natureTopics.map(\.title), ["山峦", "海洋", "森林", "水下世界"])
        XCTAssertEqual(DiscoverySection.allCases.compactMap(\.portraitTopic), [.space, .photography, .abstract])
    }

    @MainActor
    func testEveryPreviewUsesPopularDefaultSFWFiltersAndPublicAccess() async throws {
        let page = try discoveryPage(ids: ["aaaaaa"])
        let responses = Dictionary(uniqueKeysWithValues: DiscoveryTopic.allCases.map {
            ($0.query, [Result<SearchPage, WallhavenAPIError>.success(page)])
        })
        let api = DiscoveryTestAPI(responses)
        let store = DiscoveryStore(api: api)
        let initialCalls = await api.recordedCalls()
        XCTAssertTrue(initialCalls.isEmpty, "Creating the store must not fetch the whole catalogue")
        for topic in DiscoveryTopic.allCases { await store.loadIfNeeded(topic) }
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.query), DiscoveryTopic.allCases.map(\.query))
        for call in calls {
            XCTAssertEqual(call.kind, .popular)
            XCTAssertEqual(call.filters, SearchFilters())
            XCTAssertEqual(call.filters.purity, .sfw)
            XCTAssertEqual(call.filters.purity.apiValue, "100")
            XCTAssertEqual(call.access, .publicOnly)
            XCTAssertNil(call.access.apiKey)
            XCTAssertFalse(call.access.canAccessSensitive)
            XCTAssertEqual(call.page, 1)
            XCTAssertNil(call.seed)
        }
    }

    @MainActor
    func testRepeatedAppearanceCachesSuccessAndDoesNotLoadOtherTopics() async throws {
        let api = DiscoveryTestAPI(["space": [.success(try discoveryPage(ids: ["aaaaaa"]))]])
        let store = DiscoveryStore(api: api)
        await store.loadIfNeeded(.space)
        await store.loadIfNeeded(.space)
        XCTAssertEqual(store.preview(for: .space).phase, .loaded)
        XCTAssertEqual(store.preview(for: .space).wallpapers.map(\.id), ["aaaaaa"])
        XCTAssertEqual(store.preview(for: .photography).phase, .idle)
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.query), ["space"])
    }

    @MainActor
    func testEmptyPreviewIsCachedUntilExplicitRetry() async throws {
        let api = DiscoveryTestAPI(["ocean": [
            .success(try discoveryPage(ids: [])), .success(try discoveryPage(ids: ["bbbbbb"]))
        ]])
        let store = DiscoveryStore(api: api)
        await store.loadIfNeeded(.ocean)
        await store.loadIfNeeded(.ocean)
        XCTAssertEqual(store.preview(for: .ocean).phase, .loaded)
        XCTAssertTrue(store.preview(for: .ocean).wallpapers.isEmpty)
        let cachedCalls = await api.recordedCalls()
        XCTAssertEqual(cachedCalls.count, 1)
        await store.retry(.ocean)
        XCTAssertEqual(store.preview(for: .ocean).wallpapers.map(\.id), ["bbbbbb"])
        let retriedCalls = await api.recordedCalls()
        XCTAssertEqual(retriedCalls.count, 2)
    }

    @MainActor
    func testPerTopicFailureDoesNotAffectSuccessfulRowAndManualRetryRecovers() async throws {
        let api = DiscoveryTestAPI([
            "space": [.failure(.offline), .success(try discoveryPage(ids: ["bbbbbb"]))],
            "photography": [.success(try discoveryPage(ids: ["aaaaaa"]))]
        ])
        let store = DiscoveryStore(api: api)
        await store.loadIfNeeded(.space)
        await store.loadIfNeeded(.photography)
        await store.loadIfNeeded(.space)
        XCTAssertEqual(store.preview(for: .space).phase, .failed)
        XCTAssertEqual(store.preview(for: .space).apiError, .offline)
        XCTAssertNotNil(store.preview(for: .space).errorMessage)
        XCTAssertEqual(store.preview(for: .photography).wallpapers.map(\.id), ["aaaaaa"])
        let before = await api.recordedCalls()
        XCTAssertEqual(before.count, 2)
        await store.retry(.space)
        XCTAssertEqual(store.preview(for: .space).phase, .loaded)
        XCTAssertNil(store.preview(for: .space).errorMessage)
    }

    @MainActor
    func testRateLimitNeverAutomaticallyRetriesOnAppearanceOrOffscreenRefresh() async throws {
        let api = DiscoveryTestAPI([
            "space": [.failure(.rateLimited(retryAfter: 90)), .success(try discoveryPage(ids: ["bbbbbb"]))],
            "photography": [.success(try discoveryPage(ids: ["aaaaaa"]))]
        ])
        let store = DiscoveryStore(api: api)
        await store.loadIfNeeded(.space)
        for _ in 0..<5 { await store.loadIfNeeded(.space) }
        await store.refresh(visibleTopics: [.photography])
        await store.loadIfNeeded(.space)
        XCTAssertEqual(store.preview(for: .space).apiError, .rateLimited(retryAfter: 90))
        let before = await api.recordedCalls()
        XCTAssertEqual(before.filter { $0.query == "space" }.count, 1)
        await store.retry(.space)
        let after = await api.recordedCalls()
        XCTAssertEqual(after.filter { $0.query == "space" }.count, 2)
        XCTAssertEqual(store.preview(for: .space).phase, .loaded)
    }

    @MainActor
    func testUnsafeServiceResponseIsRejectedEvenWithoutRealHTTPService() async throws {
        let api = DiscoveryTestAPI(["space": [.success(try discoveryPage(ids: ["aaaaaa"], purity: "nsfw"))]])
        let store = DiscoveryStore(api: api)
        await store.loadIfNeeded(.space)
        XCTAssertTrue(store.preview(for: .space).wallpapers.isEmpty)
        XCTAssertEqual(store.preview(for: .space).apiError, .unsafeContent)
        XCTAssertEqual(store.preview(for: .space).phase, .failed)
    }

    @MainActor
    func testRefreshReloadsOnlyVisibleRowsAndInvalidatesSuccessfulOffscreenCache() async throws {
        let first = try discoveryPage(ids: ["aaaaaa"])
        let second = try discoveryPage(ids: ["bbbbbb"])
        let api = DiscoveryTestAPI(["space": [.success(first), .success(second)],
                                    "photography": [.success(first), .success(second)]])
        let store = DiscoveryStore(api: api)
        await store.loadIfNeeded(.space)
        await store.loadIfNeeded(.photography)
        await store.refresh(visibleTopics: [.space])
        XCTAssertEqual(store.preview(for: .space).wallpapers.map(\.id), ["bbbbbb"])
        XCTAssertEqual(store.preview(for: .photography).phase, .idle)
        XCTAssertEqual(store.preview(for: .photography).wallpapers.map(\.id), ["aaaaaa"])
        let refreshed = await api.recordedCalls()
        XCTAssertEqual(refreshed.map(\.query), ["space", "photography", "space"])
        await store.loadIfNeeded(.photography)
        XCTAssertEqual(store.preview(for: .photography).wallpapers.map(\.id), ["bbbbbb"])
        let final = await api.recordedCalls()
        XCTAssertEqual(final.map(\.query), ["space", "photography", "space", "photography"])
    }

    @MainActor
    func testFailedRefreshKeepsPreviouslyValidatedPublicImages() async throws {
        let api = DiscoveryTestAPI(["space": [
            .success(try discoveryPage(ids: ["aaaaaa"])), .failure(.offline)
        ]])
        let store = DiscoveryStore(api: api)
        await store.loadIfNeeded(.space)
        await store.refresh(visibleTopics: [.space])
        XCTAssertEqual(store.preview(for: .space).wallpapers.map(\.id), ["aaaaaa"])
        XCTAssertEqual(store.preview(for: .space).phase, .failed)
        XCTAssertEqual(store.preview(for: .space).apiError, .offline)
    }

    @MainActor
    func testInFlightRequestSurvivesCancelledWaiterAndIsSharedWithRefresh() async throws {
        let api = DiscoveryHeldAPI()
        let store = DiscoveryStore(api: api)
        let firstAppearance = Task { await store.loadIfNeeded(.space) }
        await api.waitUntilRequested()
        firstAppearance.cancel() // Simulate SwiftUI cancelling the hidden tab's .task.
        let secondAppearance = Task { await store.loadIfNeeded(.space) }
        let page = try discoveryPage(ids: ["aaaaaa"])
        let resolver = Task { await api.resolve(page) }
        await store.refresh(visibleTopics: [.space])
        await resolver.value
        await firstAppearance.value
        await secondAppearance.value
        let count = await api.requestCount()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(store.preview(for: .space).phase, .loaded)
        XCTAssertEqual(store.preview(for: .space).wallpapers.map(\.id), ["aaaaaa"])
    }
}

private func discoveryPage(ids: [String], purity: String = "sfw") throws -> SearchPage {
    let items = ids.map { id -> [String: Any] in
        ["id": id, "purity": purity,
         "path": "https://w.wallhaven.cc/full/aa/wallhaven-\(id).jpg",
         "thumbs": ["large": "https://th.wallhaven.cc/lg/aa/\(id).jpg",
                    "original": "https://th.wallhaven.cc/orig/aa/\(id).jpg",
                    "small": "https://th.wallhaven.cc/small/aa/\(id).jpg"]]
    }
    let json = try JSONSerialization.data(withJSONObject: [
        "data": items,
        "meta": ["current_page": 1, "last_page": ids.isEmpty ? 0 : 1,
                 "per_page": 24, "total": ids.count]
    ])
    return try JSONDecoder().decode(SearchPage.self, from: json)
}

private actor DiscoveryTestAPI: WallhavenServing {
    struct Call: Sendable {
        let query: String
        let kind: FeedKind
        let filters: SearchFilters
        let page: Int
        let seed: String?
        let access: APIAccess
    }

    private var responses: [String: [Result<SearchPage, WallhavenAPIError>]]
    private var calls: [Call] = []

    init(_ responses: [String: [Result<SearchPage, WallhavenAPIError>]]) {
        self.responses = responses
    }

    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage {
        calls.append(Call(query: query, kind: kind, filters: filters,
                          page: page, seed: seed, access: access))
        guard var queue = responses[query], !queue.isEmpty else { throw WallhavenAPIError.invalidResponse }
        let result = queue.removeFirst()
        responses[query] = queue
        return try result.get()
    }

    func detail(id: String, access: APIAccess) async throws -> Wallpaper {
        throw WallhavenAPIError.notFound
    }

    func recordedCalls() -> [Call] { calls }
}

private actor DiscoveryHeldAPI: WallhavenServing {
    private var continuation: CheckedContinuation<SearchPage, Error>?
    private var waiter: CheckedContinuation<Void, Never>?
    private var count = 0

    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage {
        count += 1
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            waiter?.resume()
            waiter = nil
        }
    }

    func detail(id: String, access: APIAccess) async throws -> Wallpaper {
        throw WallhavenAPIError.notFound
    }

    func waitUntilRequested() async {
        if continuation != nil { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func resolve(_ page: SearchPage) {
        continuation?.resume(returning: page)
        continuation = nil
    }

    func requestCount() -> Int { count }
}
