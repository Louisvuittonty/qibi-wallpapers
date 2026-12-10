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
            XCTAssertEqual(model.path, [.results(session.id)])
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
        XCTAssertEqual(model.path, [.results(session.id)])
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
        model.acceptPath([.results(a.id)])
        XCTAssertTrue(model.result === b)
        XCTAssertEqual(model.path, [.results(b.id)])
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

    func testDetailPopReturnsToExistingResultsWithoutReloading() async throws {
        let api = ReturnFixtureAPI()
        let session = CollectionBrowsingSession(query: "nature", api: api)
        await session.feed.reload(query: session.query, kind: .favorites, filters: session.filters)
        let wallpaper = try XCTUnwrap(session.feed.wallpapers.first)
        session.viewport.offset = 460
        let model = SearchResultNavigation()
        model.show(session)
        let detail = SearchResultRoute.detail(resultID: session.id, wallpaper: wallpaper, purity: .sfw)
        model.acceptPath([.results(session.id), detail])
        XCTAssertEqual(model.path, [.results(session.id), detail])
        model.acceptPath([.results(session.id)])
        XCTAssertEqual(model.path, [.results(session.id)])
        XCTAssertNil(model.shortcutReturnID)
        XCTAssertTrue(model.result === session)
        XCTAssertTrue(session.isValid)
        XCTAssertEqual(session.feed.wallpapers, [wallpaper])
        XCTAssertEqual(session.viewport.offset, 460)
        let calls = await api.calls()
        XCTAssertEqual(calls, [1])
    }

    func testMatchingDetailShortcutClearsBothRoutesAndRetainsSessionUntilCompletion() async throws {
        let session = CollectionBrowsingSession(query: "nature", filters: SearchFilters(ratio: .portrait), api: ReturnFixtureAPI())
        await session.feed.reload(query: session.query, kind: .favorites, filters: session.filters)
        await session.feed.loadMore()
        let wallpaper = try XCTUnwrap(session.feed.wallpapers.first)
        session.viewport.offset = 405
        session.showsPurity = false
        let model = SearchResultNavigation()
        model.show(session)
        let detail = SearchResultRoute.detail(resultID: session.id, wallpaper: wallpaper, purity: .sfw)
        let resultPath: [SearchResultRoute] = [.results(session.id)]
        let detailPath = resultPath + [detail]
        model.acceptPath(detailPath)
        model.requestReturnFromDetail(detail)
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(model.shortcutReturnID, session.id)

        model.requestReturnFromDetail(detail)
        model.acceptPath([])
        model.restoreCancelledReturn(of: session.id)
        XCTAssertEqual(model.path, [])
        model.acceptPath(resultPath)
        XCTAssertEqual(model.path, [])
        model.acceptPath(detailPath)
        XCTAssertEqual(model.path, [])
        model.show(session)
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(model.shortcutReturnID, session.id)
        XCTAssertTrue(model.result === session)
        XCTAssertTrue(session.isValid)
        XCTAssertEqual(session.feed.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertEqual(session.feed.pageRevision, 2)
        XCTAssertEqual(session.viewport.offset, 405)
        XCTAssertEqual(session.filters.ratio, .portrait)
        XCTAssertFalse(session.showsPurity)

        XCTAssertTrue(model.finishReturn(of: session.id))
        XCTAssertFalse(model.finishReturn(of: session.id))
        XCTAssertNil(model.shortcutReturnID)
        XCTAssertNil(model.result)
        XCTAssertFalse(session.isValid)
        XCTAssertTrue(session.feed.wallpapers.isEmpty)
        XCTAssertEqual(session.viewport.offset, 0)
    }

    func testOnlyTheExactActiveDetailCanRequestTheShortcut() {
        let model = SearchResultNavigation()
        let session = CollectionBrowsingSession(query: "nature")
        let wallpaper = returnFixtureWallpaper(id: "aaaaaa")
        let root = SearchResultRoute.results(session.id)
        let detail = SearchResultRoute.detail(resultID: session.id, wallpaper: wallpaper, purity: .sfw)
        model.show(session)
        model.requestReturnFromDetail(detail)
        XCTAssertEqual(model.path, [root])
        XCTAssertNil(model.shortcutReturnID)

        model.acceptPath([root, detail])
        model.requestReturnFromDetail(root)
        model.requestReturnFromDetail(.detail(resultID: session.id, wallpaper: wallpaper, purity: .all))
        model.requestReturnFromDetail(.detail(resultID: session.id, wallpaper: returnFixtureWallpaper(id: "bbbbbb"), purity: .sfw))
        model.requestReturn()
        model.restoreCancelledReturn(of: session.id)
        XCTAssertEqual(model.path, [root, detail])
        XCTAssertNil(model.shortcutReturnID)
    }

    func testPathRejectsUnrootedForeignAndDeeperRoutes() {
        let model = SearchResultNavigation()
        let session = CollectionBrowsingSession(query: "nature")
        let wallpaper = returnFixtureWallpaper(id: "aaaaaa")
        let foreignID = UUID()
        let root = SearchResultRoute.results(session.id)
        let detail = SearchResultRoute.detail(resultID: session.id, wallpaper: wallpaper, purity: .sfw)
        let foreignRoot = SearchResultRoute.results(foreignID)
        let foreignDetail = SearchResultRoute.detail(resultID: foreignID, wallpaper: wallpaper, purity: .sfw)
        model.show(session)
        for invalid in [[detail], [foreignRoot], [root, foreignDetail], [foreignRoot, detail],
                        [root, root], [root, detail, detail]] {
            model.acceptPath(invalid)
            XCTAssertEqual(model.path, [root])
        }
    }

    func testNewSessionSupersedesPendingShortcutAndRejectsStaleDetailCallbacks() {
        let model = SearchResultNavigation()
        let a = CollectionBrowsingSession(query: "nature")
        let b = CollectionBrowsingSession(query: "cos")
        let wallpaper = returnFixtureWallpaper(id: "aaaaaa")
        let oldDetail = SearchResultRoute.detail(resultID: a.id, wallpaper: wallpaper, purity: .sfw)
        let newDetail = SearchResultRoute.detail(resultID: b.id, wallpaper: wallpaper, purity: .sfw)
        model.show(a)
        model.acceptPath([.results(a.id), oldDetail])
        model.requestReturnFromDetail(oldDetail)
        XCTAssertEqual(model.shortcutReturnID, a.id)
        model.show(b)
        XCTAssertFalse(a.isValid)
        XCTAssertEqual(model.path, [.results(b.id)])
        XCTAssertNil(model.shortcutReturnID)

        model.acceptPath([.results(b.id), newDetail])
        model.requestReturnFromDetail(oldDetail)
        model.acceptPath([.results(a.id), oldDetail])
        model.restoreCancelledReturn(of: a.id)
        XCTAssertFalse(model.finishReturn(of: a.id))
        XCTAssertEqual(model.path, [.results(b.id), newDetail])
        XCTAssertNil(model.shortcutReturnID)
        XCTAssertTrue(model.result === b)
        XCTAssertTrue(b.isValid)

        model.requestReturnFromDetail(newDetail)
        XCTAssertEqual(model.shortcutReturnID, b.id)
        model.discard()
        XCTAssertNil(model.shortcutReturnID)
        XCTAssertNil(model.result)
        XCTAssertEqual(model.path, [])
        XCTAssertFalse(b.isValid)
    }

    func testTabSuspensionAndDetailNavigationDoNotBecomeResultReturn() {
        let session = CollectionBrowsingSession(query: "nature")
        let model = SearchResultNavigation()
        model.show(session)
        session.viewport.offset = 380
        session.suspend()
        XCTAssertEqual(model.path, [.results(session.id)])
        XCTAssertTrue(model.result === session)
        XCTAssertFalse(session.canPrefetch)
        XCTAssertTrue(session.isValid)
        XCTAssertEqual(session.viewport.offset, 380)
    }
}

private func returnFixtureWallpaper(id: String) -> Wallpaper {
    let thumb = URL(string: "https://th.wallhaven.cc/small/\(id.prefix(2))/\(id).jpg")!
    let path = URL(string: "https://w.wallhaven.cc/full/\(id.prefix(2))/wallhaven-\(id).jpg")!
    return Wallpaper(id: id, path: path,
                     thumbs: WallpaperThumbs(large: thumb, original: thumb, small: thumb), purity: "sfw")
}

private actor ReturnFixtureAPI: WallhavenServing {
    private var pages: [Int] = []
    func search(query: String, kind: FeedKind, filters: SearchFilters, page: Int,
                seed: String?, access: APIAccess) async throws -> SearchPage {
        pages.append(page)
        let row = returnFixtureWallpaper(id: page == 1 ? "aaaaaa" : "bbbbbb")
        return SearchPage(data: [row], meta: PageMeta(currentPage: page, lastPage: 2, total: 2))
    }
    func detail(id: String, access: APIAccess) async throws -> Wallpaper { throw WallhavenAPIError.invalidParameters }
    func calls() -> [Int] { pages }
}
