import XCTest
import Foundation
@testable import Qibi

@MainActor
final class RelatedWallpaperPolicyTests: XCTestCase {
    private let grant = APIAccess(apiKey: "QibiRelatedOfflineDummyKey0001", allowsSensitive: true)

    func testGuestKeyOnlyAndConsentWithoutKeyRemainPublicSFW() throws {
        for access in [APIAccess.publicOnly, APIAccess(apiKey: grant.apiKey),
                       APIAccess(allowsSensitive: true), APIAccess(apiKey: "", allowsSensitive: true)] {
            let revision = UUID()
            let request = try XCTUnwrap(RelatedWallpaperPolicy.request(
                origin: relatedWallpaper("aaaaaa"), access: access, authorizationRevision: revision))
            XCTAssertEqual(request.query, "like:aaaaaa")
            XCTAssertEqual(request.kind, .favorites)
            XCTAssertEqual(request.filters, SearchFilters())
            XCTAssertEqual(request.access, .publicOnly, "A public related request never needs the saved key")
            XCTAssertEqual(request.authorizationRevision, revision)
            for purity in ["sketchy", "nsfw", "unknown", ""] {
                XCTAssertNil(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", purity),
                    access: access, authorizationRevision: revision))
            }
        }
    }

    func testExistingGrantSearchesAllKnownTiersForEveryAuthorizedOrigin() throws {
        for originPurity in ["sfw", "sketchy", "nsfw", "SKETCHY"] {
            let request = try XCTUnwrap(RelatedWallpaperPolicy.request(
                origin: relatedWallpaper("aaaaaa", originPurity), access: grant,
                authorizationRevision: UUID()))
            XCTAssertEqual(request.query, "like:aaaaaa")
            XCTAssertEqual(request.kind, .favorites)
            XCTAssertEqual(request.filters, SearchFilters(purity: .all))
            XCTAssertEqual(request.access, grant)
            XCTAssertEqual(request.filters.purity.apiValue, "111")
            for purity in ["sfw", "sketchy", "nsfw"] { XCTAssertTrue(request.filters.purity.includes(purity)) }
            XCTAssertFalse(request.filters.purity.includes("unknown"))
            let url = try WallhavenAPI.buildSearchURL(query: request.query, kind: request.kind,
                filters: request.filters, page: 2)
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(items.first { $0.name == "q" }?.value, "like:aaaaaa")
            XCTAssertEqual(items.first { $0.name == "purity" }?.value, "111")
            XCTAssertEqual(items.first { $0.name == "page" }?.value, "2")
            XCTAssertFalse(items.contains { $0.name.lowercased().contains("key") })
        }
        XCTAssertNil(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", "unknown"),
            access: grant, authorizationRevision: UUID()))
    }

    func testVisibleRowsRejectSelfDuplicatesBlockedUnknownAndRevokedAccess() throws {
        let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", "sketchy"),
            access: grant, authorizationRevision: UUID()))
        let rows = [relatedWallpaper("aaaaaa", "sketchy"), relatedWallpaper("bbbbbb"),
                    relatedWallpaper("cccccc", "sketchy"), relatedWallpaper("cccccc", "sketchy"),
                    relatedWallpaper("dddddd", "nsfw"), relatedWallpaper("eeeeee", "unknown"),
                    relatedWallpaper("ffffff")]
        let visible = RelatedWallpaperPolicy.visibleWallpapers(rows, originID: "aaaaaa", request: request,
            access: grant, isBlocked: { $0 == "ffffff" })
        XCTAssertEqual(visible.map(\.id), ["bbbbbb", "cccccc", "dddddd"])
        let revoked = RelatedWallpaperPolicy.visibleWallpapers(rows, originID: "aaaaaa", request: request,
            access: .publicOnly, isBlocked: { $0 == "ffffff" })
        XCTAssertEqual(revoked.map(\.id), ["bbbbbb"])
    }

    func testInvalidSourceAndReplacementRevisionCannotReuseOldRequest() throws {
        XCTAssertNil(RelatedWallpaperPolicy.request(origin: relatedWallpaper("bad/id"), access: grant,
            authorizationRevision: UUID()))
        let origin = relatedWallpaper("aaaaaa", "sketchy")
        let first = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: origin, access: grant,
            authorizationRevision: UUID()))
        let replacement = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: origin, access: grant,
            authorizationRevision: UUID()))
        XCTAssertNotEqual(first, replacement)
    }

    func testSelfDuplicateAndBlockedOnlyPagesStillAdvanceToUsefulPage() async throws {
        let api = RelatedFixtureAPI(pages: [
            .success(relatedPage([relatedWallpaper("aaaaaa", "sketchy")], 1, last: 3)),
            .success(relatedPage([relatedWallpaper("aaaaaa", "sketchy"), relatedWallpaper("bbbbbb")], 2, last: 3)),
            .success(relatedPage([relatedWallpaper("bbbbbb"), relatedWallpaper("cccccc", "nsfw"),
                                  relatedWallpaper("dddddd", "sketchy"), relatedWallpaper("eeeeee")], 3, last: 3))
        ])
        let store = FeedStore(api: api)
        let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", "sketchy"),
            access: grant, authorizationRevision: UUID()))
        await store.loadIfNeeded(request)
        func visible() -> [Wallpaper] {
            RelatedWallpaperPolicy.visibleWallpapers(store.wallpapers, originID: "aaaaaa", request: request,
                access: grant, isBlocked: { $0 == "bbbbbb" })
        }
        for revision in 1...2 {
            XCTAssertTrue(visible().isEmpty)
            XCTAssertEqual(store.pageRevision, revision)
            XCTAssertEqual(RelatedWallpaperPolicy.nextPageTrigger(pageRevision: store.pageRevision,
                hasMore: store.hasMore, hasError: store.errorMessage != nil, attempted: true,
                isExpanded: true, nearFooter: true), revision)
            await store.loadMore()
        }
        XCTAssertEqual(visible().map(\.id), ["cccccc", "dddddd", "eeeeee"])
        XCTAssertFalse(store.hasMore)
        XCTAssertNil(RelatedWallpaperPolicy.nextPageTrigger(pageRevision: store.pageRevision,
            hasMore: store.hasMore, hasError: false, attempted: true, isExpanded: true, nearFooter: true))
        let calls = await api.recorded()
        XCTAssertEqual(calls.map(\.page), [1, 2, 3])
        XCTAssertTrue(calls.allSatisfy { $0.query == request.query && $0.filters.purity == .all && $0.access == grant })
    }

    func testFailureRetriesSamePageAndOldAuthorizationIsDiscarded() async throws {
        let api = RelatedFixtureAPI(pages: [
            .success(relatedPage([relatedWallpaper("bbbbbb", "nsfw")], 1, last: 2)),
            .failure(.timedOut),
            .success(relatedPage([relatedWallpaper("cccccc", "sketchy")], 2, last: 2))
        ])
        let store = FeedStore(api: api)
        let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", "sketchy"),
            access: grant, authorizationRevision: UUID()))
        await store.reload(request)
        await store.loadMore()
        XCTAssertEqual(store.apiError, .timedOut)
        XCTAssertNil(RelatedWallpaperPolicy.nextPageTrigger(pageRevision: store.pageRevision,
            hasMore: store.hasMore, hasError: true, attempted: true, isExpanded: true, nearFooter: true))
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["bbbbbb", "cccccc"])
        let calls = await api.recorded()
        XCTAssertEqual(calls.map(\.page), [1, 2, 2])
        store.discardStaleAuthorization(keeping: UUID())
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertFalse(store.matches(request))
    }

    func testFeedStillRejectsUnknownPurityEvenForFullGrant() async throws {
        let api = RelatedFixtureAPI(pages: [.success(relatedPage([relatedWallpaper("bbbbbb", "unknown")], 1))])
        let store = FeedStore(api: api)
        let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", "nsfw"),
            access: grant, authorizationRevision: UUID()))
        await store.reload(request)
        XCTAssertEqual(store.apiError, .unsafeContent)
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertEqual(store.pageRevision, 0)
    }
}

private func relatedWallpaper(_ id: String, _ purity: String = "sfw") -> Wallpaper {
    let thumb = URL(string: "https://th.wallhaven.cc/small/aa/aaaaaa.jpg")!
    return Wallpaper(id: id, path: URL(string: "https://w.wallhaven.cc/full/aa/wallhaven-aaaaaa.jpg")!,
        thumbs: WallpaperThumbs(large: thumb, original: thumb, small: thumb), purity: purity)
}

private func relatedPage(_ rows: [Wallpaper], _ page: Int, last: Int = 1) -> SearchPage {
    SearchPage(data: rows, meta: PageMeta(currentPage: page, lastPage: last, total: 72))
}

private actor RelatedFixtureAPI: WallhavenServing {
    struct Call: Sendable {
        let query: String
        let page: Int
        let filters: SearchFilters
        let access: APIAccess
    }
    private var pages: [Result<SearchPage, WallhavenAPIError>]
    private var calls: [Call] = []

    init(pages: [Result<SearchPage, WallhavenAPIError>]) { self.pages = pages }

    func search(query: String, kind: FeedKind, filters: SearchFilters, page: Int,
                seed: String?, access: APIAccess) async throws -> SearchPage {
        calls.append(Call(query: query, page: page, filters: filters, access: access))
        guard !pages.isEmpty else { throw WallhavenAPIError.invalidResponse }
        return try pages.removeFirst().get()
    }

    func detail(id: String, access: APIAccess) async throws -> Wallpaper {
        throw WallhavenAPIError.invalidParameters
    }

    func recorded() -> [Call] { calls }
}
