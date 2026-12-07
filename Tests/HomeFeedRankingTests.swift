import XCTest
@testable import Qibi

@MainActor
final class HomeFeedRankingTests: XCTestCase {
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
        let service = HomeRankingFixtureAPI()
        let store = FeedStore(api: service)
        let filters = SearchFilters(category: .animePeople, purity: .sketchyOnly, topRange: .threeDays)
        // A fictitious key never leaves this in-memory service.
        let access = APIAccess(apiKey: "QibiHomeOfflineDummyKey0001", allowsSensitive: true)
        await store.reload(query: "", kind: .toplist, filters: filters, access: access)
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.purity), ["sketchy", "sketchy"])
        let calls = await service.recorded()
        XCTAssertEqual(calls.count, 2)
        XCTAssertTrue(calls.allSatisfy { $0.access == access && $0.filters == filters })
        store.clearForAccessChange()
        XCTAssertTrue(store.wallpapers.isEmpty)
        await store.reload(query: "", kind: .toplist, filters: filters, access: .publicOnly)
        XCTAssertEqual(store.apiError, .missingAPIKey)
        XCTAssertTrue(store.wallpapers.isEmpty)
        let after = await service.recorded()
        XCTAssertEqual(after.count, 2, "The gate must fail before calling the service")
    }
}

private actor HomeRankingFixtureAPI: WallhavenServing {
    struct Call: Sendable {
        let kind: FeedKind
        let filters: SearchFilters
        let page: Int
        let seed: String?
        let access: APIAccess
    }
    private var calls: [Call] = []
    private let failsYear: Bool
    init(failsYear: Bool = false) { self.failsYear = failsYear }
    func recorded() -> [Call] { calls }

    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage {
        calls.append(Call(kind: kind, filters: filters, page: page, seed: seed, access: access))
        if failsYear && filters.topRange == .oneYear { throw WallhavenAPIError.timedOut }
        let purity = filters.purity == .sketchyOnly ? "sketchy" : "sfw"
        let ids = page == 1 ? ["aaaaaa"] : ["aaaaaa", "bbbbbb"]
        let data = ids.map { id -> Wallpaper in
            let url = URL(string: "https://fixtures.invalid/metadata/\(id).jpg")!
            return Wallpaper(id: id, path: url,
                             thumbs: WallpaperThumbs(large: url, original: url, small: url),
                             dimensionX: 1080, dimensionY: 1920, purity: purity)
        }
        return SearchPage(data: data, meta: PageMeta(currentPage: page, lastPage: 2, total: 2))
    }
    func detail(id: String, access: APIAccess) async throws -> Wallpaper {
        throw WallhavenAPIError.notFound
    }
}
