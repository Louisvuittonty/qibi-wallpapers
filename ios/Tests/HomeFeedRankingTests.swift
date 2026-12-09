import XCTest
@testable import Qibi

@MainActor
final class HomeFeedRankingTests: XCTestCase {
    func testRemountedHomeResolvesExistingPageBeforeLifecycleCallbacks() async throws {
        let api = HomeRankingFixtureAPI()
        let shelf = HomeFeedShelf(api: api)
        let revision = UUID()
        let filters = SearchFilters()
        let first = try XCTUnwrap(shelf.pages(filters: filters, revision: revision).first { $0.key.kind == .latest })
        let request = first.key.request(access: .publicOnly)
        await first.feed.loadIfNeeded(request)
        await first.feed.loadMore()
        first.verticalOffset = 240
        let resumed = shelf.page(for: HomeFeedKey(kind: .latest, filters: filters, authorizationRevision: revision))
        XCTAssertTrue(first === resumed)
        XCTAssertEqual(resumed.verticalOffset, 240)
        XCTAssertEqual(resumed.feed.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        await resumed.feed.loadIfNeeded(request)
        let calls = await api.recorded()
        XCTAssertEqual(calls.map(\.page), [1, 2])
    }

    func testWarmHomeFeedsKeepTheirPagesSeedAndIndependentOffsets() async throws {
        let api = HomeRankingFixtureAPI()
        let shelf = HomeFeedShelf(api: api)
        let revision = UUID()
        let filters = SearchFilters(purity: .sketchyOnly)
        let access = APIAccess(apiKey: "QibiHomeOfflineDummyKey0001", allowsSensitive: true)
        let pages = shelf.pages(filters: filters, revision: revision)
        XCTAssertEqual(pages.count, 6)
        let random = try XCTUnwrap(pages.first { $0.key.kind == .random })
        let hot = try XCTUnwrap(pages.first { $0.key.kind == .popular })
        let request = random.key.request(access: access)
        await random.feed.loadIfNeeded(request)
        await hot.feed.loadIfNeeded(hot.key.request(access: access))
        random.verticalOffset = 480
        hot.verticalOffset = 96
        let again = shelf.pages(filters: filters, revision: revision)
        XCTAssertTrue(again.first { $0.key.kind == .random } === random)
        await random.feed.loadIfNeeded(request)
        await random.feed.loadMore()
        await hot.feed.loadIfNeeded(hot.key.request(access: access))
        XCTAssertEqual(random.verticalOffset, 480)
        XCTAssertEqual(hot.verticalOffset, 96)
        XCTAssertEqual(random.feed.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertEqual(hot.feed.wallpapers.map(\.id), ["aaaaaa"])
        let calls = await api.recorded()
        XCTAssertEqual(calls.map(\.kind), [.random, .popular, .random])
        XCTAssertEqual(calls.map(\.page), [1, 1, 2])
        XCTAssertNotNil(calls.first?.seed)
        XCTAssertEqual(calls.first?.seed, calls.last?.seed)
        XCTAssertTrue(calls.allSatisfy { $0.access == access && $0.filters.purity == .sketchyOnly })
    }

    func testOnlyLeaderboardIsReplacedByPeriodChangeAndOldGrantsArePurged() async throws {
        let api = HomeRankingFixtureAPI()
        let shelf = HomeFeedShelf(api: api)
        let revision = UUID()
        let initial = shelf.pages(filters: SearchFilters(topRange: .oneWeek), revision: revision)
        let latest = try XCTUnwrap(initial.first { $0.key.kind == .latest })
        let ranking = try XCTUnwrap(initial.first { $0.key.kind == .toplist })
        await latest.feed.loadIfNeeded(latest.key.request(access: .publicOnly))
        await ranking.feed.loadIfNeeded(ranking.key.request(access: .publicOnly))
        latest.verticalOffset = 175
        let changed = shelf.pages(filters: SearchFilters(topRange: .oneYear), revision: revision)
        XCTAssertTrue(changed.first { $0.key.kind == .latest } === latest)
        XCTAssertFalse(changed.first { $0.key.kind == .toplist } === ranking)
        XCTAssertTrue(ranking.feed.wallpapers.isEmpty)
        XCTAssertEqual(latest.verticalOffset, 175)
        let replacement = UUID()
        let new = shelf.pages(filters: SearchFilters(), revision: replacement)
        shelf.discardStaleAuthorization(keeping: replacement)
        XCTAssertTrue(shelf.pages(filters: SearchFilters(), revision: replacement).first === new.first)
        XCTAssertTrue(latest.feed.wallpapers.isEmpty)
        XCTAssertEqual(latest.verticalOffset, 0)
    }

    func testMostFavoritesAndViewsKeepFiltersAndDescendingOrderAcrossPages() async {
        for kind in [FeedKind.favorites, .views] {
            for category in WallpaperCategory.allCases {
                for purity in [PurityFilter.sfw, .sketchyOnly] {
                    let service = HomeRankingFixtureAPI()
                    let store = FeedStore(api: service, seedGenerator: { "aB012Z" })
                    let filters = SearchFilters(category: category, minimum: .phoneHD, ratio: .portrait,
                        purity: purity, topRange: .oneYear, order: .descending)
                    let access = purity.requiresSensitiveAccess
                        ? APIAccess(apiKey: "QibiHomeOfflineDummyKey0001", allowsSensitive: true) : .publicOnly
                    await store.reload(query: "  +forest  ", kind: kind, filters: filters, access: access)
                    XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa"])
                    XCTAssertEqual(store.total, 2)
                    XCTAssertTrue(store.hasMore)
                    XCTAssertFalse(store.isLoading)
                    XCTAssertNil(store.apiError)
                    await store.loadMore()
                    XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"], "Pages must deduplicate IDs")
                    XCTAssertEqual(store.wallpapers.map(\.purity), purity == .sketchyOnly
                        ? ["sketchy", "sketchy"] : ["sfw", "sfw"])
                    XCTAssertEqual(store.total, 2)
                    XCTAssertFalse(store.hasMore)
                    XCTAssertFalse(store.isLoading)
                    XCTAssertNil(store.apiError)
                    await store.loadMore()
                    let calls = await service.recorded()
                    XCTAssertEqual(calls.count, 2, "Exhausted rankings must not request another page")
                    XCTAssertEqual(calls.map(\.page), [1, 2])
                    for call in calls {
                        XCTAssertEqual(call.query, "+forest")
                        XCTAssertEqual(call.kind, kind)
                        XCTAssertEqual(call.filters, filters)
                        XCTAssertEqual(call.filters.order, .descending)
                        XCTAssertEqual(call.access, access)
                        XCTAssertNil(call.seed, "Neither generated nor response seeds apply to counted rankings")
                    }
                }
            }
        }
    }

    func testSwitchingToCountedFeedClearsOldResultsAndRetriesPageOneAfterFailure() async {
        for target in [FeedKind.favorites, .views] {
            for previous in FeedKind.allCases where previous != target {
                let service = HomeRankingFixtureAPI(failingKinds: [target])
                let store = FeedStore(api: service, seedGenerator: { "aB012Z" })
                let filters = SearchFilters(category: .generalPeople, ratio: .landscape)
                await store.reload(query: "", kind: previous, filters: filters)
                await store.loadMore()
                XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
                XCTAssertFalse(store.hasMore)
                await store.reload(query: "", kind: target, filters: filters)
                XCTAssertTrue(store.wallpapers.isEmpty, "Old \(previous) results must not masquerade as \(target)")
                XCTAssertEqual(store.total, 0)
                XCTAssertEqual(store.apiError, .timedOut)
                XCTAssertTrue(store.hasMore)
                XCTAssertFalse(store.isLoading)
                await store.loadMore()
                XCTAssertTrue(store.wallpapers.isEmpty)
                XCTAssertEqual(store.total, 0)
                let calls = await service.recorded()
                XCTAssertEqual(calls.map(\.kind), [previous, previous, target, target])
                XCTAssertEqual(calls.map(\.page), [1, 2, 1, 1], "A failed sort reload retries page one")
                XCTAssertTrue(calls.allSatisfy { $0.filters == filters })
                XCTAssertTrue(calls.suffix(2).allSatisfy { $0.seed == nil })
            }
        }
    }

    func testSwitchingCountedFeedsClearsBeforeSuspensionAndRejectsLatePagination() async {
        let transitions: [(FeedKind, FeedKind)] = [(.favorites, .views), (.views, .favorites)]
        for (previous, target) in transitions {
            let service = SuspendedHomeRankingAPI()
            let store = FeedStore(api: service)
            let filters = SearchFilters(category: .generalAnime, ratio: .portrait)
            let initial = Task { await store.reload(query: "", kind: previous, filters: filters) }
            await service.waitUntilRequested(kind: previous, page: 1)
            await service.resolve(kind: previous, page: 1, ids: ["aaaaaa"], last: 2)
            await initial.value
            XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa"])
            XCTAssertEqual(store.total, 2)

            let oldPagination = Task { await store.loadMore() }
            await service.waitUntilRequested(kind: previous, page: 2)
            let replacement = Task { await store.reload(query: "", kind: target, filters: filters) }
            await service.waitUntilRequested(kind: target, page: 1)
            XCTAssertTrue(store.wallpapers.isEmpty, "Clear the previous sort before awaiting its replacement")
            XCTAssertEqual(store.total, 0)
            XCTAssertTrue(store.isLoading)
            XCTAssertTrue(store.hasMore)
            XCTAssertNil(store.apiError)

            await service.resolve(kind: target, page: 1, ids: ["cccccc"], last: 1)
            await replacement.value
            XCTAssertEqual(store.wallpapers.map(\.id), ["cccccc"])
            XCTAssertEqual(store.total, 1)
            XCTAssertFalse(store.hasMore)
            // This service deliberately ignores cancellation; its late page may not append to the new sort.
            await service.resolve(kind: previous, page: 2, ids: ["bbbbbb"], last: 2)
            await oldPagination.value
            XCTAssertEqual(store.wallpapers.map(\.id), ["cccccc"])
            XCTAssertEqual(store.total, 1)
            XCTAssertFalse(store.hasMore)
            XCTAssertFalse(store.isLoading)
            XCTAssertNil(store.apiError)
            await store.loadMore()
            let calls = await service.recorded()
            XCTAssertEqual(calls.map(\.kind), [previous, previous, target])
            XCTAssertEqual(calls.map(\.page), [1, 2, 1])
            XCTAssertTrue(calls.allSatisfy { $0.filters == filters && $0.seed == nil && $0.access == .publicOnly })
        }
    }

    func testEveryRankingPeriodAndCombinationSurvivesPagination() async {
        for period in TopRange.allCases {
            let service = HomeRankingFixtureAPI()
            let store = FeedStore(api: service)
            let filters = SearchFilters(category: .generalAnime, ratio: .portrait,
                                        topRange: period, order: .ascending)
            await store.reload(query: "", kind: .toplist, filters: filters)
            XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa"])
            XCTAssertTrue(store.hasMore)
            await store.loadMore()
            XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
            XCTAssertFalse(store.hasMore)
            let calls = await service.recorded()
            XCTAssertEqual(calls.count, 2)
            XCTAssertEqual(calls.map(\.page), [1, 2])
            for call in calls {
                XCTAssertEqual(call.kind, .toplist)
                XCTAssertEqual(call.filters, filters)
                XCTAssertEqual(call.access, .publicOnly)
                XCTAssertNil(call.seed)
            }
        }
    }

    func testChangingPeriodClearsPreviousRankingBeforeFailedReload() async {
        let service = HomeRankingFixtureAPI(failsYear: true)
        let store = FeedStore(api: service)
        await store.reload(query: "", kind: .toplist, filters: SearchFilters(topRange: .oneMonth))
        XCTAssertFalse(store.wallpapers.isEmpty)
        await store.reload(query: "", kind: .toplist, filters: SearchFilters(topRange: .oneYear))
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertEqual(store.total, 0)
        XCTAssertEqual(store.apiError, .timedOut)
        await store.loadMore()
        let calls = await service.recorded()
        XCTAssertEqual(calls.map(\.page), [1, 1, 1])
        XCTAssertEqual(calls.map { $0.filters.topRange }, [.oneMonth, .oneYear, .oneYear])
    }

    func testSketchyRankingRetainsGateDuringPaginationAndClearsOnRevocation() async {
        for kind in [FeedKind.toplist, .favorites, .views] {
            let service = HomeRankingFixtureAPI()
            let store = FeedStore(api: service)
            let filters = SearchFilters(category: .animePeople, purity: .sketchyOnly, topRange: .threeDays)
            // A fictitious key never leaves this in-memory service.
            let access = APIAccess(apiKey: "QibiHomeOfflineDummyKey0001", allowsSensitive: true)
            await store.reload(query: "", kind: kind, filters: filters, access: access)
            await store.loadMore()
            XCTAssertEqual(store.wallpapers.map(\.purity), ["sketchy", "sketchy"])
            let calls = await service.recorded()
            XCTAssertEqual(calls.count, 2)
            XCTAssertTrue(calls.allSatisfy { $0.kind == kind && $0.access == access && $0.filters == filters })
            store.clearForAccessChange()
            XCTAssertTrue(store.wallpapers.isEmpty)
            XCTAssertEqual(store.total, 0)
            await store.loadMore()
            let afterClear = await service.recorded()
            XCTAssertEqual(afterClear.count, 2, "Revocation must also discard the pagination configuration")
            for denied in [APIAccess.publicOnly, APIAccess(allowsSensitive: true),
                           APIAccess(apiKey: "QibiHomeOfflineDummyKey0001")] {
                await store.reload(query: "", kind: kind, filters: filters, access: denied)
                XCTAssertEqual(store.apiError, denied.hasAPIKey ? .sensitiveAccessDisabled : .missingAPIKey)
                XCTAssertTrue(store.wallpapers.isEmpty)
                XCTAssertEqual(store.total, 0)
                await store.loadMore()
                XCTAssertTrue(store.wallpapers.isEmpty)
            }
            let after = await service.recorded()
            XCTAssertEqual(after.count, 2, "The gate must fail before calling the service, including retries")
        }
    }
}

private actor HomeRankingFixtureAPI: WallhavenServing {
    struct Call: Sendable {
        let query: String
        let kind: FeedKind
        let filters: SearchFilters
        let page: Int
        let seed: String?
        let access: APIAccess
    }
    private var calls: [Call] = []
    private let failsYear: Bool
    private let failingKinds: [FeedKind]
    init(failsYear: Bool = false, failingKinds: [FeedKind] = []) {
        self.failsYear = failsYear
        self.failingKinds = failingKinds
    }
    func recorded() -> [Call] { calls }

    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage {
        calls.append(Call(query: query, kind: kind, filters: filters, page: page, seed: seed, access: access))
        if failingKinds.contains(kind) || (failsYear && filters.topRange == .oneYear) {
            throw WallhavenAPIError.timedOut
        }
        let purity = filters.purity == .sketchyOnly ? "sketchy" : "sfw"
        let ids = page == 1 ? ["aaaaaa"] : ["aaaaaa", "bbbbbb"]
        let data = ids.map { id -> Wallpaper in
            let url = URL(string: "https://fixtures.invalid/metadata/\(id).jpg")!
            return Wallpaper(id: id, path: url,
                             thumbs: WallpaperThumbs(large: url, original: url, small: url),
                             dimensionX: 1080, dimensionY: 1920, purity: purity)
        }
        // A stray response seed must be ignored outside random feeds.
        return SearchPage(data: data, meta: PageMeta(currentPage: page, lastPage: 2, total: 2,
                                                     seed: kind == .random ? seed : "rEs123"))
    }
    func detail(id: String, access: APIAccess) async throws -> Wallpaper {
        throw WallhavenAPIError.notFound
    }
}

// Continuations, not sleeps or live networking, control every suspension and response ordering.
private actor SuspendedHomeRankingAPI: WallhavenServing {
    private var calls: [HomeRankingFixtureAPI.Call] = []
    private var pending: [String: CheckedContinuation<SearchPage, Error>] = [:]
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]

    func recorded() -> [HomeRankingFixtureAPI.Call] { calls }

    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage {
        calls.append(HomeRankingFixtureAPI.Call(query: query, kind: kind, filters: filters,
                                                page: page, seed: seed, access: access))
        let key = "\(kind.rawValue)/\(page)"
        return try await withCheckedThrowingContinuation { continuation in
            pending[key] = continuation
            waiters.removeValue(forKey: key)?.resume()
        }
    }

    func waitUntilRequested(kind: FeedKind, page: Int) async {
        let key = "\(kind.rawValue)/\(page)"
        if pending[key] != nil { return }
        await withCheckedContinuation { waiters[key] = $0 }
    }

    func resolve(kind: FeedKind, page: Int, ids: [String], last: Int) {
        let data = ids.map { id -> Wallpaper in
            let url = URL(string: "https://fixtures.invalid/metadata/\(id).jpg")!
            return Wallpaper(id: id, path: url,
                thumbs: WallpaperThumbs(large: url, original: url, small: url),
                dimensionX: 1080, dimensionY: 1920, purity: "sfw")
        }
        let response = SearchPage(data: data, meta: PageMeta(currentPage: page, lastPage: last,
            total: last == 1 ? ids.count : 2, seed: "rEs123"))
        pending.removeValue(forKey: "\(kind.rawValue)/\(page)")?.resume(returning: response)
    }

    func detail(id: String, access: APIAccess) async throws -> Wallpaper {
        throw WallhavenAPIError.notFound
    }
}
