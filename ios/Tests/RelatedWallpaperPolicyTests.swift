import XCTest
import Foundation
@testable import Qibi

@MainActor
final class RelatedWallpaperPolicyTests: XCTestCase {
    private let grant = APIAccess(apiKey: "QibiRelatedOfflineDummyKey0001", allowsSensitive: true)

    func testNoGrantIntersectsEachSelectionWithPublicSFW() throws {
        let safeSelections: Set<PurityFilter> = [.sfw, .sfwAndSketchy, .sfwAndNsfw, .all]
        for access in [APIAccess.publicOnly, APIAccess(apiKey: grant.apiKey),
                       APIAccess(allowsSensitive: true), APIAccess(apiKey: "", allowsSensitive: true)] {
            let revision = UUID()
            for selection in PurityFilter.allCases {
                let candidate = RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa"),
                    selectedPurity: selection, access: access, authorizationRevision: revision)
                guard safeSelections.contains(selection) else {
                    XCTAssertNil(candidate, "No SFW tier was selected: \(selection)")
                    continue
                }
                let request = try XCTUnwrap(candidate)
                XCTAssertEqual(request.query, "like:aaaaaa")
                XCTAssertEqual(request.kind, .favorites)
                XCTAssertEqual(request.filters, SearchFilters())
                XCTAssertEqual(request.access, .publicOnly, "A public related request never needs the saved key")
                XCTAssertEqual(request.authorizationRevision, revision)
            }
            for purity in ["sketchy", "nsfw", "unknown", ""] {
                XCTAssertNil(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", purity),
                    selectedPurity: .all, access: access, authorizationRevision: revision))
            }
        }
    }

    func testGrantPreservesEachOfTheSevenSelectedMasks() throws {
        let choices: [(purity: PurityFilter, wire: String, visibleIDs: [String])] = [
            (.sfw, "100", ["bbbbbb"]),
            (.sketchyOnly, "010", ["cccccc"]),
            (.sfwAndSketchy, "110", ["bbbbbb", "cccccc"]),
            (.nsfw, "001", ["dddddd"]),
            (.all, "111", ["bbbbbb", "cccccc", "dddddd"]),
            (.sfwAndNsfw, "101", ["bbbbbb", "dddddd"]),
            (.sketchyAndNsfw, "011", ["cccccc", "dddddd"])
        ]
        XCTAssertEqual(Set(choices.map { $0.purity }), Set(PurityFilter.allCases))
        let origin = relatedWallpaper("aaaaaa")
        let rows = [relatedWallpaper("bbbbbb"), relatedWallpaper("cccccc", "SKETCHY"),
                    relatedWallpaper("dddddd", "nsfw"), relatedWallpaper("eeeeee", "unknown")]
        let revision = UUID()
        for (selection, wire, visibleIDs) in choices {
            let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: origin,
                selectedPurity: selection, access: grant, authorizationRevision: revision))
            XCTAssertEqual(request.query, "like:aaaaaa")
            XCTAssertEqual(request.kind, .favorites)
            XCTAssertEqual(request.filters, SearchFilters(purity: selection))
            XCTAssertEqual(request.access, selection == .sfw ? .publicOnly : grant)
            XCTAssertEqual(request.authorizationRevision, revision)
            let visible = RelatedWallpaperPolicy.visibleWallpapers(rows, originID: origin.id,
                request: request, access: grant, isBlocked: { _ in false })
            XCTAssertEqual(visible.map(\.id), visibleIDs)
            let url = try WallhavenAPI.buildSearchURL(query: request.query, kind: request.kind,
                filters: request.filters, page: 2)
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(items.first { $0.name == "q" }?.value, "like:aaaaaa")
            XCTAssertEqual(items.first { $0.name == "purity" }?.value, wire)
            XCTAssertEqual(items.first { $0.name == "page" }?.value, "2")
            XCTAssertFalse(items.contains { $0.name.lowercased().contains("key") })
        }
    }

    func testAuthorizedSensitiveFavoriteCanOpenWithPublicSFWSuggestions() throws {
        let origin = relatedWallpaper("aaaaaa", "nsfw")
        XCTAssertTrue(grant.canView(origin))
        let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: origin,
            selectedPurity: .sfw, access: grant, authorizationRevision: UUID()))
        XCTAssertEqual(request.filters.purity, .sfw)
        XCTAssertEqual(request.access, .publicOnly)
    }

    func testNestedRequestKeepsInheritedSelectionRatherThanChildTierOrFullGrant() throws {
        let revision = UUID()
        let parent = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa"),
            selectedPurity: .sfwAndNsfw, access: grant, authorizationRevision: revision))
        let item = relatedWallpaper("bbbbbb", "nsfw")
        let nested = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: item,
            selectedPurity: parent.filters.purity, access: grant, authorizationRevision: revision))
        XCTAssertEqual(nested.query, "like:bbbbbb")
        XCTAssertEqual(nested.filters.purity, .sfwAndNsfw)
        XCTAssertEqual(nested.access, grant)
        XCTAssertEqual(nested.authorizationRevision, revision)
    }

    func testVisibleRowsRejectSelfDuplicatesBlockedMismatchedUnknownAndRevokedAccess() throws {
        let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", "sketchy"),
            selectedPurity: .sfwAndSketchy, access: grant, authorizationRevision: UUID()))
        let rows = [relatedWallpaper("aaaaaa", "sketchy"), relatedWallpaper("bbbbbb"),
                    relatedWallpaper("cccccc", "sketchy"), relatedWallpaper("cccccc", "sketchy"),
                    relatedWallpaper("dddddd", "nsfw"), relatedWallpaper("eeeeee", "unknown"),
                    relatedWallpaper("ffffff")]
        let visible = RelatedWallpaperPolicy.visibleWallpapers(rows, originID: "aaaaaa", request: request,
            access: grant, isBlocked: { $0 == "ffffff" })
        XCTAssertEqual(visible.map(\.id), ["bbbbbb", "cccccc"])
        let revoked = RelatedWallpaperPolicy.visibleWallpapers(rows, originID: "aaaaaa", request: request,
            access: .publicOnly, isBlocked: { $0 == "ffffff" })
        XCTAssertEqual(revoked.map(\.id), ["bbbbbb"])
    }

    func testInvalidSourceAndReplacementRevisionCannotReuseOldRequest() throws {
        let revision = UUID()
        for source in [relatedWallpaper("bad/id"), relatedWallpaper("aaaaaa", "unknown")] {
            XCTAssertNil(RelatedWallpaperPolicy.request(origin: source, selectedPurity: .all,
                access: grant, authorizationRevision: revision))
        }
        let origin = relatedWallpaper("aaaaaa", "sketchy")
        let first = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: origin, selectedPurity: .sfwAndSketchy,
            access: grant, authorizationRevision: revision))
        let replacement = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: origin, selectedPurity: .sfwAndSketchy,
            access: grant, authorizationRevision: UUID()))
        XCTAssertNotEqual(first, replacement)
        let differentMask = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: origin, selectedPurity: .sketchyOnly,
            access: grant, authorizationRevision: revision))
        XCTAssertNotEqual(first, differentMask)
    }

    func testPublicSFWPaginationSurvivesHiddenPagesAndReentryWithGrant() async throws {
        let api = RelatedFixtureAPI(pages: [
            .success(relatedPage([relatedWallpaper("aaaaaa")], 1, last: 3)),
            .success(relatedPage([relatedWallpaper("aaaaaa"), relatedWallpaper("bbbbbb")], 2, last: 3)),
            .success(relatedPage([relatedWallpaper("bbbbbb"), relatedWallpaper("cccccc"),
                                  relatedWallpaper("dddddd"), relatedWallpaper("eeeeee")], 3, last: 3))
        ])
        let store = FeedStore(api: api)
        let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa"),
            selectedPurity: .sfw, access: grant, authorizationRevision: UUID()))
        await store.loadIfNeeded(request)
        func visible() -> [Wallpaper] {
            RelatedWallpaperPolicy.visibleWallpapers(store.wallpapers, originID: "aaaaaa", request: request,
                access: grant, isBlocked: { $0 == "bbbbbb" })
        }
        for revision in 1...2 {
            await store.loadIfNeeded(request)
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
        XCTAssertTrue(calls.allSatisfy { $0.query == "like:aaaaaa" && $0.filters.purity == .sfw && $0.access == .publicOnly })
    }

    func testFailureRetriesSamePageAndOldAuthorizationIsDiscarded() async throws {
        let api = RelatedFixtureAPI(pages: [
            .success(relatedPage([relatedWallpaper("bbbbbb", "nsfw")], 1, last: 2)),
            .failure(.timedOut),
            .success(relatedPage([relatedWallpaper("cccccc", "sketchy")], 2, last: 2))
        ])
        let store = FeedStore(api: api)
        let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", "sketchy"),
            selectedPurity: .sketchyAndNsfw, access: grant, authorizationRevision: UUID()))
        await store.reload(request)
        await store.loadMore()
        XCTAssertEqual(store.apiError, .timedOut)
        XCTAssertNil(RelatedWallpaperPolicy.nextPageTrigger(pageRevision: store.pageRevision,
            hasMore: store.hasMore, hasError: true, attempted: true, isExpanded: true, nearFooter: true))
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["bbbbbb", "cccccc"])
        let calls = await api.recorded()
        XCTAssertEqual(calls.map(\.page), [1, 2, 2])
        XCTAssertTrue(calls.allSatisfy { $0.query == "like:aaaaaa" && $0.filters.purity == .sketchyAndNsfw && $0.access == grant })
        store.discardStaleAuthorization(keeping: UUID())
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertFalse(store.matches(request))
    }

    func testFeedRejectsUnknownAndOutOfMaskRowsEvenWithFullGrant() async throws {
        let cases: [(PurityFilter, String, String)] = [
            (.sfw, "sfw", "sketchy"),
            (.sfw, "sfw", "nsfw"),
            (.sketchyOnly, "sketchy", "sfw"),
            (.sfwAndNsfw, "nsfw", "sketchy"),
            (.all, "nsfw", "unknown")
        ]
        for (selection, allowed, forbidden) in cases {
            let api = RelatedFixtureAPI(pages: [.success(relatedPage([
                relatedWallpaper("bbbbbb", allowed), relatedWallpaper("cccccc", forbidden)
            ], 1))])
            let store = FeedStore(api: api)
            let request = try XCTUnwrap(RelatedWallpaperPolicy.request(origin: relatedWallpaper("aaaaaa", allowed),
                selectedPurity: selection, access: grant, authorizationRevision: UUID()))
            await store.reload(request)
            XCTAssertEqual(store.apiError, .unsafeContent, "\(selection) must reject \(forbidden)")
            XCTAssertTrue(store.wallpapers.isEmpty)
            XCTAssertEqual(store.pageRevision, 0)
        }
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
