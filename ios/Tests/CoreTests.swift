import XCTest
import Foundation
@testable import Qibi

final class CoreTests: XCTestCase {
    func testSearchURLUsesDocumentedSFWFiltersAndEscapesQuery() throws {
        let query = "+山水 +forest &purity=111 #雪"
        let filters = SearchFilters(category: .anime, minimum: .phoneHD, ratio: .portrait)
        let url = try WallhavenAPI.buildSearchURL(query: "  \(query)  ", kind: .toplist,
                                                   filters: filters, page: 2, seed: "abc123")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let values = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "wallhaven.cc")
        XCTAssertEqual(components.path, "/api/v1/search")
        XCTAssertNil(components.fragment)
        XCTAssertEqual(values["q"], query)
        XCTAssertTrue(url.absoluteString.contains("%2B"))
        XCTAssertEqual(values["purity"], "100")
        XCTAssertEqual(values["categories"], "010")
        XCTAssertEqual(values["sorting"], "toplist")
        XCTAssertEqual(values["topRange"], "1M")
        XCTAssertEqual(values["atleast"], "1080x1920")
        XCTAssertEqual(values["ratios"], "portrait")
        XCTAssertEqual(values["page"], "2")
        XCTAssertNil(values["seed"])
        XCTAssertNil(values["apikey"])
    }

    func testFullTopicFavoritesSortingDoesNotChangePopularHotSorting() throws {
        for (kind, sorting) in [(FeedKind.favorites, "favorites"), (.popular, "hot")] {
            let url = try WallhavenAPI.buildSearchURL(query: "space", kind: kind,
                                                       filters: SearchFilters(), page: 2)
            let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let values = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map {
                ($0.name, $0.value ?? "")
            })
            XCTAssertEqual(values["q"], "space")
            XCTAssertEqual(values["sorting"], sorting)
            XCTAssertEqual(values["page"], "2")
            XCTAssertEqual(values["purity"], "100")
            XCTAssertNil(values["apikey"])
            XCTAssertNil(values["topRange"])
            XCTAssertNil(values["seed"])
        }
    }

    func testDefaultAndRandomURLsAndInvalidParameters() throws {
        let latest = try WallhavenAPI.buildSearchURL(query: " \n", kind: .latest, filters: SearchFilters())
        let items = try XCTUnwrap(URLComponents(url: latest, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "sorting" }?.value, "date_added")
        XCTAssertFalse(items.contains { ["q", "seed", "atleast", "ratios", "topRange"].contains($0.name) })
        let random = try WallhavenAPI.buildSearchURL(query: "", kind: .random, filters: SearchFilters(), page: 3, seed: "aB012Z")
        XCTAssertTrue(random.absoluteString.contains("seed=aB012Z"))
        XCTAssertThrowsError(try WallhavenAPI.buildSearchURL(query: "", kind: .latest, filters: SearchFilters(), page: 0))
        XCTAssertThrowsError(try WallhavenAPI.buildSearchURL(query: "", kind: .random, filters: SearchFilters(), seed: "bad&seed"))
        XCTAssertFalse(SearchFilters().isActive)
        XCTAssertTrue(SearchFilters(category: .people).isActive)
        XCTAssertEqual(WallpaperCategory.allCases.map(\.apiValue), ["111", "100", "010", "001", "110", "101", "011"])
    }

    func testWallpaperDecodesSnakeCaseDefaultsAndRoundTrips() throws {
        var object = wallpaperObject()
        object["dimension_x"] = 1080
        object["dimension_y"] = 1920
        object["file_size"] = 2048
        object["file_type"] = "image/png"
        object["created_at"] = "2026-01-02 03:04:05"
        object["tags"] = [["id": 1, "name": "山", "extra": "ignored"]]
        object["uploader"] = ["username": "artist", "group": "User"]
        let item = try decodeWallpaper(object)
        XCTAssertEqual(item.dimensionX, 1080)
        XCTAssertEqual(item.resolution, "1080x1920")
        XCTAssertEqual(item.fileSize, 2048)
        XCTAssertEqual(item.fileType, "image/png")
        XCTAssertEqual(item.createdAt, "2026-01-02 03:04:05")
        XCTAssertEqual(item.tags?.first?.name, "山")
        XCTAssertEqual(item.uploader?.username, "artist")
        XCTAssertEqual(item.views, 0)
        XCTAssertEqual(item.colors, [])
        XCTAssertEqual(item.source, "")
        XCTAssertEqual(item.url.absoluteString, "https://wallhaven.cc/w/aaaaaa")
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(Wallpaper.self, from: data), item)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(encoded["file_size"] as? Int, 2048)
        XCTAssertNil(encoded["fileSize"])
    }

    func testInvalidCoreFieldsFailAndUnknownPurityIsNotSFW() throws {
        for path in ["relative/image.jpg", "http://w.wallhaven.cc/full/a.jpg", "https://", "not a url"] {
            var object = wallpaperObject()
            object["path"] = path
            XCTAssertThrowsError(try decodeWallpaper(object), path)
        }
        for key in ["id", "path", "thumbs"] {
            var object = wallpaperObject()
            object.removeValue(forKey: key)
            XCTAssertThrowsError(try decodeWallpaper(object), key)
        }
        var object = wallpaperObject()
        object["id"] = ""
        XCTAssertThrowsError(try decodeWallpaper(object))
        object = wallpaperObject()
        object["thumbs"] = ["large": "http://th.wallhaven.cc/test.jpg"]
        XCTAssertThrowsError(try decodeWallpaper(object))
        object = wallpaperObject()
        object.removeValue(forKey: "purity")
        XCTAssertFalse(try decodeWallpaper(object).isSFW)
    }

    func testPageMetaUsesOfficialJSONKeys() throws {
        for encodedSize in ["24", "\"24\""] {
            let json = "{\"data\":[],\"meta\":{\"current_page\":1,\"last_page\":0,\"per_page\":\(encodedSize),\"total\":0,\"seed\":null}}"
            let page = try JSONDecoder().decode(SearchPage.self, from: Data(json.utf8))
            XCTAssertEqual(page.meta.currentPage, 1)
            XCTAssertEqual(page.meta.lastPage, 0)
            XCTAssertEqual(page.meta.perPage, 24)
            XCTAssertEqual(page.meta.total, 0)
            XCTAssertNil(page.meta.seed)
        }
        let invalid = Data(#"{"current_page":0,"last_page":1,"per_page":24,"total":1}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(PageMeta.self, from: invalid))
    }

    func testPageMetaRejectsInvalidPageSizeRepresentations() {
        let invalid = ["null", "true", "0", "-2", "1.5", "[]", "{}", "\"\"", "\"0\"", "\"-24\"",
                       "\"24.0\"", "\"+24\"", "\" 24\"", "\"9999999999999999999999999999999\""]
        for value in invalid {
            let text = "{\"current_page\":1,\"last_page\":1,\"per_page\":\(value),\"total\":24}"
            XCTAssertThrowsError(try JSONDecoder().decode(PageMeta.self, from: Data(text.utf8)), value)
        }
    }

    func testHTTPStatusOfflineAndTimeoutMapping() async throws {
        let cases: [(Int, WallhavenAPIError)] = [(401, .unauthorized), (403, .forbidden),
                                               (404, .notFound), (503, .httpStatus(503))]
        for (status, expected) in cases {
            let harness = HTTPHarness { request in (httpResponse(request, status: status), Data()) }
            await assertSearchError(harness.api, expected)
        }
        for (code, expected) in [(URLError.Code.timedOut, WallhavenAPIError.timedOut),
                                 (.notConnectedToInternet, .offline)] {
            let harness = HTTPHarness { _ in throw URLError(code) }
            await assertSearchError(harness.api, expected)
        }
    }

    func testHTTPRejectsHTMLMalformedJSONAndInsecureResponse() async throws {
        let html = HTTPHarness { request in
            (httpResponse(request, mime: "text/html"), Data("<html>challenge</html>".utf8))
        }
        await assertSearchError(html.api, .invalidResponse)
        let malformed = HTTPHarness { request in (httpResponse(request), Data("broken".utf8)) }
        await assertSearchError(malformed.api, .invalidData)
        let insecure = HTTPHarness { _ in
            (HTTPURLResponse(url: URL(string: "http://wallhaven.cc/api/v1/search")!,
                             statusCode: 200, httpVersion: nil,
                             headerFields: ["Content-Type": "application/json"])!, Data("{}".utf8))
        }
        await assertSearchError(insecure.api, .invalidResponse)
    }

    func testHTTPDecodesSFWAndRejectsUnsafeSearchAndDetail() async throws {
        let goodData = try searchJSON([wallpaperObject()], current: 1, last: 1)
        let good = HTTPHarness { request in (httpResponse(request), goodData) }
        let result = try await good.api.search(query: "", kind: .latest, filters: SearchFilters(), page: 1, seed: nil)
        XCTAssertEqual(result.data.map(\.id), ["aaaaaa"])
        var unsafe = wallpaperObject()
        unsafe["purity"] = "sketchy"
        let unsafeData = try searchJSON([unsafe], current: 1, last: 1)
        let unsafeSearch = HTTPHarness { request in (httpResponse(request), unsafeData) }
        await assertSearchError(unsafeSearch.api, .unsafeContent)
        let detailData = try JSONSerialization.data(withJSONObject: ["data": unsafe])
        let detail = HTTPHarness { request in (httpResponse(request), detailData) }
        do { _ = try await detail.api.detail(id: "aaaaaa"); XCTFail("Unsafe detail must fail") }
        catch { XCTAssertEqual(error as? WallhavenAPIError, .unsafeContent) }
        do { _ = try await detail.api.detail(id: "../unsafe"); XCTFail("Invalid ID must fail") }
        catch { XCTAssertEqual(error as? WallhavenAPIError, .invalidParameters) }
    }

    func testRateLimiterHonors45PerMinuteAndSharedCooldown() async throws {
        let clock = LockedBox(Date(timeIntervalSince1970: 1_000))
        let limiter = APIRequestLimiter(now: { clock.read() })
        for _ in 0..<45 { try await limiter.reserve() }
        do { try await limiter.reserve(); XCTFail("46th request must be blocked") }
        catch { XCTAssertEqual(error as? WallhavenAPIError, .rateLimited(retryAfter: 60)) }
        clock.update { $0.addTimeInterval(60) }
        try await limiter.reserve()
        await limiter.coolDown(seconds: 90)
        await limiter.coolDown(seconds: 10) // A shorter cooldown cannot shorten an existing one.
        do { try await limiter.reserve(); XCTFail("Cooldown must be respected") }
        catch { XCTAssertEqual(error as? WallhavenAPIError, .rateLimited(retryAfter: 90)) }
    }

    func test429DoesNotAutomaticallyRetryAndBlocksNextRequest() async throws {
        let clock = LockedBox(Date(timeIntervalSince1970: 1_000))
        let limiter = APIRequestLimiter(now: { clock.read() })
        let count = LockedBox(0)
        let harness = HTTPHarness(limiter: limiter) { request in
            count.update { $0 += 1 }
            return (httpResponse(request, status: 429, headers: ["Retry-After": "90"]), Data())
        }
        await assertSearchError(harness.api, .rateLimited(retryAfter: 90))
        await assertSearchError(harness.api, .rateLimited(retryAfter: 90))
        XCTAssertEqual(count.read(), 1)
        clock.update { $0.addTimeInterval(90) }
        await assertSearchError(harness.api, .rateLimited(retryAfter: 90))
        XCTAssertEqual(count.read(), 2)
    }

    func testRetryAfterSupportsSecondsAndHTTPDate() {
        let epoch = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(WallhavenAPI.retryAfterSeconds("120", now: epoch), 120)
        XCTAssertEqual(WallhavenAPI.retryAfterSeconds("Thu, 01 Jan 1970 00:02:00 GMT", now: epoch), 120)
        XCTAssertEqual(WallhavenAPI.retryAfterSeconds(nil, now: epoch), 60)
        XCTAssertEqual(WallhavenAPI.retryAfterSeconds("invalid", now: epoch), 60)
    }

    @MainActor
    func testFeedPaginationDeduplicatesAndKeepsReturnedRandomSeed() async throws {
        let first = try makePage(["aaaaaa", "aaaaaa", "bbbbbb"], current: 1, last: 2, seed: "seed01")
        let second = try makePage(["bbbbbb", "cccccc"], current: 2, last: 2, seed: "seed01")
        let api = QueueAPI([.success(first), .success(second)])
        let store = FeedStore(api: api, seedGenerator: { "init01" })
        await store.reload(query: "nature", kind: .random, filters: SearchFilters())
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertTrue(store.hasMore)
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb", "cccccc"])
        XCTAssertFalse(store.hasMore)
        XCTAssertFalse(store.isLoading)
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.page), [1, 2])
        XCTAssertEqual(calls.map(\.seed), ["init01", "seed01"])
        await store.loadMore()
        let finalCalls = await api.recordedCalls()
        XCTAssertEqual(finalCalls.count, 2)
    }

    @MainActor
    func testPublicRandomHandlesValidSeedDriftAndDuplicateOnlyPage() async throws {
        let first = try makePage(["aaaaaa", "bbbbbb"], current: 1, last: 4, seed: "4q4gGg")
        let drift = try makePage(["bbbbbb", "cccccc"], current: 2, last: 4, seed: "mzSqve")
        let duplicates = try makePage(["cccccc", "aaaaaa"], current: 3, last: 4, seed: "BA1DhE")
        let last = try makePage(["dddddd", "aaaaaa"], current: 4, last: 4, seed: "gI6Gyl")
        let api = QueueAPI([.success(first), .success(drift), .success(duplicates), .success(last)])
        let store = FeedStore(api: api, seedGenerator: { "A1B2C3" })
        await store.reload(query: "", kind: .random, filters: SearchFilters())
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb", "cccccc"])
        XCTAssertNil(store.apiError)
        await store.loadMore()
        XCTAssertEqual(store.pageRevision, 3)
        XCTAssertTrue(store.hasMore)
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb", "cccccc", "dddddd"])
        XCTAssertEqual(store.pageRevision, 4)
        XCTAssertFalse(store.hasMore)
        XCTAssertNil(store.errorMessage)
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.page), [1, 2, 3, 4])
        XCTAssertEqual(calls.map(\.seed), ["A1B2C3", "4q4gGg", "4q4gGg", "4q4gGg"])
    }

    @MainActor
    func testPublicRandomStillRejectsWrongPageMalformedSeedAndUnsafeRows() async throws {
        let first = try makePage(["aaaaaa"], current: 1, last: 2) // omitted server seed
        let wrongPage = try makePage(["bbbbbb"], current: 1, last: 2, seed: "new001")
        let second = try makePage(["cccccc"], current: 2, last: 2, seed: "new002")
        let invalidSeed = SearchPage(data: second.data,
                                     meta: PageMeta(currentPage: 2, lastPage: 2, total: 3, seed: "bad"))
        var forbiddenWallpaper = wallpaperObject(id: "bbbbbb")
        forbiddenWallpaper["purity"] = "sketchy"
        let unsafe = try JSONDecoder().decode(SearchPage.self,
            from: searchJSON([forbiddenWallpaper], current: 2, last: 2, seed: "new001"))
        let api = QueueAPI([.success(first), .success(wrongPage), .success(invalidSeed), .success(unsafe), .success(second)])
        let store = FeedStore(api: api, seedGenerator: { "init01" })
        await store.reload(query: "", kind: .random, filters: SearchFilters())
        for error in [WallhavenAPIError.invalidResponse, .invalidResponse, .unsafeContent] {
            await store.loadMore()
            XCTAssertEqual(store.apiError, error)
            XCTAssertEqual(store.pageRevision, 1)
            XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa"])
            XCTAssertTrue(store.hasMore)
        }
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "cccccc"])
        XCTAssertNil(store.apiError)
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.page), [1, 2, 2, 2, 2])
        XCTAssertTrue(calls.allSatisfy { $0.seed == "init01" })
    }

    @MainActor
    func testHomeResumeRetainsAcceptedPagesAndExplicitRefreshStillWorks() async throws {
        let first = try makePage(["aaaaaa"], current: 1, last: 3, seed: "seed01")
        let second = try makePage(["bbbbbb"], current: 2, last: 3, seed: "seed02")
        let third = try makePage(["cccccc"], current: 3, last: 3, seed: "seed03")
        let refresh = try makePage(["dddddd"], current: 1, last: 1, seed: "seed04")
        let api = QueueAPI([.success(first), .success(second), .success(third), .success(refresh)])
        let store = FeedStore(api: api, seedGenerator: { "init01" })
        let selection = FeedStore.Request(query: "", kind: .random, filters: SearchFilters(), authorizationRevision: UUID())
        await store.loadIfNeeded(selection)
        await store.loadMore()
        await store.loadIfNeeded(selection) // returning from another tab
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertEqual(store.pageRevision, 2)
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb", "cccccc"])
        await store.loadIfNeeded(selection)
        XCTAssertFalse(store.hasMore)
        let beforeRefresh = await api.recordedCalls()
        XCTAssertEqual(beforeRefresh.map(\.page), [1, 2, 3])
        XCTAssertEqual(beforeRefresh.map(\.seed), ["init01", "seed01", "seed01"])
        await store.reload(selection) // user gesture, not tab visibility
        XCTAssertEqual(store.wallpapers.map(\.id), ["dddddd"])
        let afterRefresh = await api.recordedCalls()
        XCTAssertEqual(afterRefresh.map(\.page), [1, 2, 3, 1])
    }

    @MainActor
    func testHomeResumeKeepsErrorsForManualRetryAndDiscardsPriorAuthorization() async throws {
        let initial = try makePage(["aaaaaa"], current: 1, last: 1)
        let afterGrantChange = try makePage(["bbbbbb"], current: 1, last: 1)
        let api = QueueAPI([.failure(WallhavenAPIError.offline), .success(initial), .success(afterGrantChange)])
        let store = FeedStore(api: api)
        let firstRevision = UUID(), newRevision = UUID()
        let first = FeedStore.Request(query: "", kind: .latest, filters: SearchFilters(), authorizationRevision: firstRevision)
        let next = FeedStore.Request(query: "", kind: .latest, filters: SearchFilters(), authorizationRevision: newRevision)
        await store.loadIfNeeded(first)
        await store.loadIfNeeded(first)
        let failedCalls = await api.recordedCalls()
        XCTAssertEqual(failedCalls.count, 1)
        XCTAssertEqual(store.apiError, .offline)
        await store.loadMore()
        store.discardStaleAuthorization(keeping: firstRevision)
        XCTAssertTrue(store.matches(first))
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa"])
        XCTAssertFalse(store.matches(next))
        store.discardStaleAuthorization(keeping: newRevision)
        XCTAssertFalse(store.matches(first))
        XCTAssertTrue(store.wallpapers.isEmpty)
        await store.loadIfNeeded(next)
        store.discardStaleAuthorization(keeping: newRevision)
        XCTAssertTrue(store.matches(next))
        XCTAssertEqual(store.wallpapers.map(\.id), ["bbbbbb"])
    }

    @MainActor
    func testFeedDuplicateOnlyPageAdvancesRevisionAndCanLoadThirdPage() async throws {
        let first = try makePage(["aaaaaa", "bbbbbb"], current: 1, last: 3)
        let duplicateOnly = try makePage(["bbbbbb", "aaaaaa", "bbbbbb"], current: 2, last: 3)
        let third = try makePage(["bbbbbb", "cccccc"], current: 3, last: 3)
        let api = QueueAPI([.success(first), .success(duplicateOnly), .success(third)])
        let store = FeedStore(api: api)
        XCTAssertEqual(store.pageRevision, 0)
        await store.reload(query: "nature", kind: .favorites, filters: SearchFilters())
        XCTAssertEqual(store.pageRevision, 1)
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertTrue(store.hasMore)

        await store.loadMore()
        XCTAssertEqual(store.pageRevision, 2, "An accepted all-duplicate page must still advance pagination")
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertTrue(store.hasMore, "A nonempty duplicate page is not the end of the feed")
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.apiError)
        XCTAssertFalse(store.isLoading)

        await store.loadMore()
        XCTAssertEqual(store.pageRevision, 3)
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb", "cccccc"])
        XCTAssertFalse(store.hasMore)
        await store.loadMore()
        XCTAssertEqual(store.pageRevision, 3)
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.page), [1, 2, 3])
        XCTAssertEqual(calls.map(\.query), ["nature", "nature", "nature"])
    }

    @MainActor
    func testFeedFailedNextPageKeepsRevisionAndRetriesSamePage() async throws {
        for error in [WallhavenAPIError.offline, .rateLimited(retryAfter: 90)] {
            let first = try makePage(["aaaaaa", "bbbbbb"], current: 1, last: 2)
            let second = try makePage(["bbbbbb", "cccccc"], current: 2, last: 2)
            let api = QueueAPI([.success(first), .failure(error), .success(second)])
            let store = FeedStore(api: api)
            await store.reload(query: "nature", kind: .favorites, filters: SearchFilters())
            XCTAssertEqual(store.pageRevision, 1)
            await store.loadMore()
            XCTAssertEqual(store.pageRevision, 1, "A failed page must not advance the revision")
            XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
            XCTAssertEqual(store.apiError, error)
            XCTAssertNotNil(store.errorMessage)
            XCTAssertTrue(store.hasMore)
            XCTAssertFalse(store.isLoading)
            let failedCalls = await api.recordedCalls()
            XCTAssertEqual(failedCalls.map(\.page), [1, 2])

            await store.loadMore()
            XCTAssertEqual(store.pageRevision, 2)
            XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb", "cccccc"])
            XCTAssertNil(store.errorMessage)
            XCTAssertNil(store.apiError)
            XCTAssertFalse(store.hasMore)
            let calls = await api.recordedCalls()
            XCTAssertEqual(calls.map(\.page), [1, 2, 2])
        }
    }

    @MainActor
    func testFeedReloadAndAccessClearResetPageRevision() async throws {
        let first = try makePage(["aaaaaa"], current: 1, last: 2)
        let second = try makePage(["bbbbbb"], current: 2, last: 2)
        let replacement = try makePage(["cccccc"], current: 1, last: 1)
        let api = QueueAPI([.success(first), .success(second), .failure(.offline), .success(replacement)])
        let store = FeedStore(api: api)
        await store.reload(query: "nature", kind: .favorites, filters: SearchFilters())
        await store.loadMore()
        XCTAssertEqual(store.pageRevision, 2)

        await store.reload(query: " nature ", kind: .favorites, filters: SearchFilters())
        XCTAssertEqual(store.pageRevision, 0, "Reload resets the revision even when its first page fails")
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertEqual(store.apiError, .offline)
        XCTAssertTrue(store.hasMore)
        await store.loadMore()
        XCTAssertEqual(store.pageRevision, 1)
        XCTAssertEqual(store.wallpapers.map(\.id), ["cccccc"])
        XCTAssertFalse(store.hasMore)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.apiError)

        store.clearForAccessChange()
        XCTAssertEqual(store.pageRevision, 0)
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertEqual(store.total, 0)
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.apiError)
        await store.loadMore()
        XCTAssertEqual(store.pageRevision, 0, "Cleared configuration must not issue another request")
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.page), [1, 2, 1, 1])
        XCTAssertEqual(calls.map(\.query), ["nature", "nature", "nature", "nature"])
    }

    @MainActor
    func testFailedChangedSearchClearsOldDataAndRetriesSameFirstPage() async throws {
        let old = try makePage(["aaaaaa"], current: 1, last: 1)
        let new = try makePage(["bbbbbb"], current: 1, last: 1)
        let api = QueueAPI([.success(old), .failure(.offline), .success(new)])
        let store = FeedStore(api: api)
        await store.reload(query: "old", kind: .latest, filters: SearchFilters())
        await store.reload(query: "new", kind: .latest, filters: SearchFilters())
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.isLoading)
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["bbbbbb"])
        XCTAssertNil(store.errorMessage)
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.page), [1, 1, 1])
        XCTAssertEqual(calls.map(\.query), ["old", "new", "new"])
    }

    @MainActor
    func testFailedSameSelectionRefreshRetainsExistingResults() async throws {
        let old = try makePage(["aaaaaa"], current: 1, last: 1)
        let api = QueueAPI([.success(old), .failure(.offline)])
        let store = FeedStore(api: api)
        await store.reload(query: "nature", kind: .latest, filters: SearchFilters())
        await store.reload(query: " nature ", kind: .latest, filters: SearchFilters())
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa"])
        XCTAssertNotNil(store.errorMessage)
    }

    @MainActor
    func testFailedChangedCategoryClearsOldResults() async throws {
        let old = try makePage(["aaaaaa"], current: 1, last: 1)
        let api = QueueAPI([.success(old), .failure(.offline)])
        let store = FeedStore(api: api)
        await store.reload(query: "", kind: .latest, filters: SearchFilters())
        await store.reload(query: "", kind: .latest, filters: SearchFilters(category: .anime))
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertEqual(store.total, 0)
    }

    @MainActor
    func testLateCancelledResponseCannotOverwriteNewFeed() async throws {
        let api = ControlledAPI()
        let store = FeedStore(api: api)
        let oldTask = Task { await store.reload(query: "old", kind: .latest, filters: SearchFilters()) }
        await api.waitUntilRequested("old")
        let newTask = Task { await store.reload(query: "new", kind: .latest, filters: SearchFilters()) }
        await api.waitUntilRequested("new")
        await api.resolve("new", page: try makePage(["bbbbbb"], current: 1, last: 1))
        await newTask.value
        await api.resolve("old", page: try makePage(["aaaaaa"], current: 1, last: 1))
        await oldTask.value
        XCTAssertEqual(store.wallpapers.map(\.id), ["bbbbbb"])
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.errorMessage)
    }

    @MainActor
    func testFavoritesPersistNewestFirstAndCanRemove() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("favorites.json")
        let a = try decodeWallpaper(wallpaperObject(id: "aaaaaa"))
        let b = try decodeWallpaper(wallpaperObject(id: "bbbbbb"))
        let store = FavoritesStore(fileURL: file)
        store.toggle(a)
        store.toggle(b)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.wallpapers.map(\.id), ["bbbbbb", "aaaaaa"])
        let restored = FavoritesStore(fileURL: file)
        XCTAssertEqual(restored.wallpapers, store.wallpapers)
        XCTAssertTrue(restored.contains(a))
        restored.toggle(a)
        XCTAssertFalse(restored.contains(a))
        restored.removeAll()
        XCTAssertTrue(restored.wallpapers.isEmpty)
        XCTAssertTrue(FavoritesStore(fileURL: file).wallpapers.isEmpty)
    }

    @MainActor
    func testFavoritesPreserveCorruptFileAndFailedWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("favorites.json")
        let corrupt = Data("not-json-but-must-be-kept".utf8)
        try corrupt.write(to: file)
        let item = try decodeWallpaper(wallpaperObject())
        let protected = FavoritesStore(fileURL: file)
        XCTAssertNotNil(protected.errorMessage)
        protected.toggle(item)
        protected.removeAll()
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        XCTAssertTrue(protected.wallpapers.isEmpty)

        let blockedFile = directory.appendingPathComponent("blocked.json")
        let blocked = FavoritesStore(fileURL: blockedFile, writeData: { _, _ in
            throw CocoaError(.fileWriteNoPermission)
        })
        blocked.toggle(item)
        XCTAssertTrue(blocked.wallpapers.isEmpty)
        XCTAssertNotNil(blocked.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: blockedFile.path))
    }
}

private func wallpaperObject(id: String = "aaaaaa") -> [String: Any] {
    ["id": id, "path": "https://w.wallhaven.cc/full/aa/wallhaven-\(id).jpg", "purity": "sfw",
     "thumbs": ["large": "https://th.wallhaven.cc/lg/aa/\(id).jpg",
                "original": "https://th.wallhaven.cc/orig/aa/\(id).jpg",
                "small": "https://th.wallhaven.cc/small/aa/\(id).jpg"]]
}

private func decodeWallpaper(_ object: [String: Any]) throws -> Wallpaper {
    try JSONDecoder().decode(Wallpaper.self, from: JSONSerialization.data(withJSONObject: object))
}

private func searchJSON(_ items: [[String: Any]], current: Int, last: Int, seed: String? = nil) throws -> Data {
    var meta: [String: Any] = ["current_page": current, "last_page": last,
                               "per_page": 24, "total": max(items.count, last * 24)]
    if let seed { meta["seed"] = seed }
    return try JSONSerialization.data(withJSONObject: ["data": items, "meta": meta])
}

private func makePage(_ ids: [String], current: Int, last: Int, seed: String? = nil) throws -> SearchPage {
    let data = try searchJSON(ids.map { wallpaperObject(id: $0) }, current: current, last: last, seed: seed)
    return try JSONDecoder().decode(SearchPage.self, from: data)
}

private func httpResponse(_ request: URLRequest, status: Int = 200,
                          mime: String = "application/json", headers: [String: String] = [:]) -> HTTPURLResponse {
    HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": mime].merging(headers) { _, new in new })!
}

private func assertSearchError(_ api: WallhavenAPI, _ expected: WallhavenAPIError,
                               file: StaticString = #filePath, line: UInt = #line) async {
    do {
        _ = try await api.search(query: "", kind: .latest, filters: SearchFilters(), page: 1, seed: nil)
        XCTFail("Expected an error", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? WallhavenAPIError, expected, file: file, line: line)
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func read() -> Value {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func update(_ action: (inout Value) -> Void) {
        lock.lock(); defer { lock.unlock() }
        action(&value)
    }
}

private final class StubURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    static let handlers = LockedBox<[String: Handler]>([:])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let identifier = request.value(forHTTPHeaderField: "X-Qibi-Test-ID"),
              let handler = Self.handlers.read()[identifier] else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() { }
}

private final class HTTPHarness {
    let api: WallhavenAPI
    private let identifier = UUID().uuidString
    private let session: URLSession

    init(limiter: APIRequestLimiter = APIRequestLimiter(), handler: @escaping StubURLProtocol.Handler) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Qibi-Test-ID": identifier]
        session = URLSession(configuration: configuration)
        api = WallhavenAPI(session: session, rateLimiter: limiter)
        let id = identifier
        StubURLProtocol.handlers.update { $0[id] = handler }
    }
    deinit {
        session.invalidateAndCancel()
        let id = identifier
        StubURLProtocol.handlers.update { $0.removeValue(forKey: id) }
    }
}

private actor QueueAPI: WallhavenServing {
    struct Call: Sendable { let query: String; let page: Int; let seed: String? }
    private var queue: [Result<SearchPage, WallhavenAPIError>]
    private var calls: [Call] = []
    init(_ queue: [Result<SearchPage, WallhavenAPIError>]) { self.queue = queue }
    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage {
        calls.append(Call(query: query, page: page, seed: seed))
        guard !queue.isEmpty else { throw WallhavenAPIError.invalidResponse }
        return try queue.removeFirst().get()
    }
    func detail(id: String, access: APIAccess) async throws -> Wallpaper { throw WallhavenAPIError.notFound }
    func recordedCalls() -> [Call] { calls }
}

/// Intentionally ignores cancellation so the store's stale-result protection is exercised.
private actor ControlledAPI: WallhavenServing {
    private var pending: [String: CheckedContinuation<SearchPage, Error>] = [:]
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]
    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage {
        try await withCheckedThrowingContinuation { continuation in
            pending[query] = continuation
            waiters.removeValue(forKey: query)?.resume()
        }
    }
    func detail(id: String, access: APIAccess) async throws -> Wallpaper { throw WallhavenAPIError.notFound }
    func waitUntilRequested(_ query: String) async {
        if pending[query] != nil { return }
        await withCheckedContinuation { continuation in waiters[query] = continuation }
    }
    func resolve(_ query: String, page: SearchPage) {
        pending.removeValue(forKey: query)?.resume(returning: page)
    }
}
