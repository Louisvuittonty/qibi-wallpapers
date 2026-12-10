import XCTest
@testable import Qibi

@MainActor
final class SearchResultNavigationTests: XCTestCase {
    func testPathPopKeepsDestinationFeedFiltersAndViewportUntilNativeCompletion() async throws {
        let session = CollectionBrowsingSession(query: "nature", authorizationRevision: UUID(), api: ReturnFixtureAPI())
        await session.feed.reload(query: session.query, kind: .favorites, filters: session.filters)
        await session.feed.loadMore()
        session.viewport.offset = 612
        session.showsPurity = false
        let model = SearchResultNavigation()
        model.show(session)
        model.acceptPath([])
        XCTAssertTrue(model.result === session)
        XCTAssertTrue(session.isValid)
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(session.feed.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertEqual(session.feed.pageRevision, 2)
        XCTAssertEqual(session.viewport.offset, 612)
        XCTAssertFalse(session.showsPurity)
        XCTAssertTrue(model.finishReturn(of: session.id))
        XCTAssertNil(model.result)
        XCTAssertFalse(session.isValid)
        XCTAssertTrue(session.feed.wallpapers.isEmpty)
        XCTAssertEqual(session.viewport.offset, 0)
    }

    func testExplicitReturnOnlyMutatesThePathNotTheDestination() {
        let model = SearchResultNavigation()
        let session = CollectionBrowsingSession(query: "cos", filters: SearchFilters(ratio: .portrait))
        model.show(session)
        model.requestReturn()
        XCTAssertTrue(model.result === session)
        XCTAssertTrue(session.isValid)
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(session.filters.ratio, .portrait)
        XCTAssertEqual(session.query, "cos")
    }

    func testCancelledPopRestoresSameSessionWithoutReloading() async {
        let api = ReturnFixtureAPI()
        let session = CollectionBrowsingSession(query: "nature", api: api)
        await session.feed.reload(query: session.query, kind: .favorites, filters: session.filters)
        session.viewport.offset = 290
        let model = SearchResultNavigation()
        model.show(session)
        for _ in 0..<3 {
            model.acceptPath([])
            model.restoreCancelledReturn(of: session.id)
            XCTAssertEqual(model.path, [session.id])
            XCTAssertTrue(model.result === session)
            XCTAssertTrue(session.isValid)
            XCTAssertEqual(session.viewport.offset, 290)
            XCTAssertEqual(session.feed.wallpapers.map(\.id), ["aaaaaa"])
        }
        let calls = await api.calls()
        XCTAssertEqual(calls, [1])
    }

    func testNativeCompletionBeforeBindingWriteConvergesAndDuplicateIsIgnored() {
        let model = SearchResultNavigation()
        let session = CollectionBrowsingSession(query: "nature")
        model.show(session)
        XCTAssertEqual(model.path, [session.id])
        XCTAssertTrue(model.finishReturn(of: session.id))
        model.acceptPath([])
        XCTAssertNil(model.result)
        XCTAssertEqual(model.path, [])
        XCTAssertFalse(model.finishReturn(of: session.id))
    }

    func testOldCompletionOrCancellationCannotCloseOrRepushNewQuery() {
        let model = SearchResultNavigation()
        let a = CollectionBrowsingSession(query: "nature")
        let b = CollectionBrowsingSession(query: "cos")
        model.show(a)
        model.acceptPath([])
        model.show(b)
        XCTAssertFalse(a.isValid)
        XCTAssertFalse(model.finishReturn(of: a.id))
        model.restoreCancelledReturn(of: a.id)
        model.acceptPath([a.id])
        XCTAssertTrue(model.result === b)
        XCTAssertEqual(model.path, [b.id])
        XCTAssertTrue(b.isValid)
    }

    func testAuthorizationInvalidationDoesNotWaitForAnimation() async {
        let session = CollectionBrowsingSession(query: "nature", authorizationRevision: UUID(), api: ReturnFixtureAPI())
        await session.feed.reload(query: session.query, kind: .favorites, filters: session.filters)
        let model = SearchResultNavigation()
        model.show(session)
        model.acceptPath([])
        model.discard()
        XCTAssertFalse(session.isValid)
        XCTAssertTrue(session.feed.wallpapers.isEmpty)
        XCTAssertNil(model.result)
        XCTAssertEqual(model.path, [])
        model.restoreCancelledReturn(of: session.id)
        XCTAssertFalse(model.finishReturn(of: session.id))
        XCTAssertNil(model.result)
        XCTAssertEqual(model.path, [])
    }

    func testTabSuspensionAndDetailNavigationDoNotBecomeResultReturn() {
        let session = CollectionBrowsingSession(query: "nature")
        let model = SearchResultNavigation()
        model.show(session)
        session.viewport.offset = 380
        session.suspend()
        XCTAssertEqual(model.path, [session.id])
        XCTAssertTrue(model.result === session)
        XCTAssertFalse(session.canPrefetch)
        XCTAssertTrue(session.isValid)
        XCTAssertEqual(session.viewport.offset, 380)
    }
}

private actor ReturnFixtureAPI: WallhavenServing {
    private var pages: [Int] = []
    func search(query: String, kind: FeedKind, filters: SearchFilters, page: Int,
                seed: String?, access: APIAccess) async throws -> SearchPage {
        pages.append(page)
        let id = page == 1 ? "aaaaaa" : "bbbbbb"
        let thumb = URL(string: "https://th.wallhaven.cc/small/aa/aaaaaa.jpg")!
        let row = Wallpaper(id: id, path: URL(string: "https://w.wallhaven.cc/full/aa/wallhaven-aaaaaa.jpg")!,
            thumbs: WallpaperThumbs(large: thumb, original: thumb, small: thumb), purity: "sfw")
        return SearchPage(data: [row], meta: PageMeta(currentPage: page, lastPage: 2, total: 2))
    }
    func detail(id: String, access: APIAccess) async throws -> Wallpaper { throw WallhavenAPIError.invalidParameters }
    func calls() -> [Int] { pages }
}
