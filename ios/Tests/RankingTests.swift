import XCTest
import Foundation
@testable import Qibi

final class RankingTests: XCTestCase {
    func testFeedKindsUseDistinctDocumentedSortingValues() {
        XCTAssertEqual(FeedKind.allCases, [.random, .latest, .popular, .toplist, .favorites, .views])
        XCTAssertEqual(FeedKind.allCases.map(\.apiValue),
                       ["random", "date_added", "hot", "toplist", "favorites", "views"])
        XCTAssertEqual(FeedKind.allCases.map(\.rawValue),
                       ["random", "latest", "popular", "toplist", "favorites", "views"])
        XCTAssertEqual(FeedKind.allCases.map(\.title),
                       ["随机", "最新", "热门", "排行榜", "收藏最多", "浏览最多"])
        for kind in FeedKind.allCases {
            XCTAssertEqual(kind.id, kind.rawValue)
            XCTAssertFalse(kind.title.isEmpty)
            XCTAssertFalse(kind.symbol.isEmpty)
        }
    }

    func testFeedKindsRoundTripThroughPersistedDiscoverSort() throws {
        let suite = "Qibi.RankingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cases: [(FeedKind, String)] = [(.random, "random"), (.latest, "latest"),
            (.popular, "popular"), (.toplist, "toplist"), (.favorites, "favorites"), (.views, "views")]
        for (kind, persistedValue) in cases {
            XCTAssertEqual(kind.rawValue, persistedValue)
            defaults.set(kind.rawValue, forKey: "discover.sort")
            let stored = try XCTUnwrap(defaults.string(forKey: "discover.sort"))
            XCTAssertEqual(stored, persistedValue)
            XCTAssertEqual(FeedKind(rawValue: stored), kind)
            // Exercise restoration of pre-existing preferences as well as new values.
            defaults.set(persistedValue, forKey: "discover.sort")
            XCTAssertEqual(defaults.string(forKey: "discover.sort").flatMap(FeedKind.init(rawValue:)), kind)
        }
        for unknown in ["", "date_added", "hot", "收藏最多", "浏览最多", "FAVORITES", "unknown"] {
            XCTAssertNil(FeedKind(rawValue: unknown))
        }
    }

    func testMostFavoritesAndViewsUseOfficialQueriesWithoutTopRangeOrSeed() throws {
        let cases: [(FeedKind, String)] = [(.favorites, "favorites"), (.views, "views")]
        for (kind, sorting) in cases {
            for category in WallpaperCategory.allCases {
                for purity in PurityFilter.allCases {
                    for page in [1, 2] {
                        let filters = SearchFilters(category: category, minimum: .phoneHD,
                            ratio: .portrait, purity: purity, topRange: .oneYear)
                        let url = try WallhavenAPI.buildSearchURL(query: " +forest &water ", kind: kind,
                            filters: filters, page: page, seed: "aB012Z")
                        XCTAssertEqual(url.scheme, "https")
                        XCTAssertEqual(url.host, "wallhaven.cc")
                        XCTAssertEqual(url.path, "/api/v1/search")
                        let items = try rankingQueryItems(url)
                        XCTAssertEqual(items, ["q": "+forest &water", "categories": category.apiValue,
                            "purity": purity.apiValue, "sorting": sorting, "order": "desc",
                            "page": String(page), "atleast": "1080x1920", "ratios": "portrait"])
                        XCTAssertNil(items["topRange"], "Only toplist accepts a ranking period")
                        XCTAssertNil(items["seed"], "Random state must never leak into counted rankings")
                    }
                }
            }
        }
    }

    func testMostFavoritesAndViewsDecodePublicStringPageSizeWithoutCredentials() async throws {
        let cases: [(FeedKind, String)] = [(.favorites, "favorites"), (.views, "views")]
        for (kind, sorting) in cases {
            let count = RankingBox(0)
            let data = try rankingSearchData(purity: "sfw")
            let harness = RankingHTTPHarness { request in
                count.update { $0 += 1 }
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(request.httpBody)
                XCTAssertNil(request.value(forHTTPHeaderField: "X-API-Key"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertEqual(try rankingQueryItems(url), ["categories": "111", "purity": "100",
                    "sorting": sorting, "order": "desc", "page": "1"])
                let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]))
                return (response, data)
            }
            let page = try await harness.api.search(query: "", kind: kind,
                filters: SearchFilters(topRange: .oneYear), page: 1, seed: "aB012Z", access: .publicOnly)
            XCTAssertEqual(page.data.map(\.id), ["aaaaaa"])
            XCTAssertEqual(page.data.map(\.purity), ["sfw"])
            XCTAssertEqual(page.meta.currentPage, 1)
            XCTAssertEqual(page.meta.lastPage, 1)
            XCTAssertEqual(page.meta.perPage, 24)
            XCTAssertEqual(page.meta.total, 1)
            XCTAssertEqual(count.read(), 1)
        }
    }

    func testTopRangesHaveStableValuesAndChineseTitles() {
        XCTAssertEqual(TopRange.allCases, [.oneDay, .threeDays, .oneWeek, .oneMonth,
                                          .threeMonths, .sixMonths, .oneYear])
        XCTAssertEqual(TopRange.allCases.map(\.rawValue), ["1d", "3d", "1w", "1M", "3M", "6M", "1y"])
        XCTAssertEqual(TopRange.allCases.map(\.title),
                       ["最近1天", "最近3天", "最近1周", "最近1个月", "最近3个月", "最近6个月", "最近1年"])
        for range in TopRange.allCases {
            XCTAssertEqual(range.id, range.rawValue)
            XCTAssertEqual(TopRange(rawValue: range.rawValue), range)
            XCTAssertEqual(range.title, "最近" + range.shortTitle)
        }
    }

    func testDefaultFiltersAndOrderToggleRemainValueSemantics() {
        let defaults = SearchFilters()
        XCTAssertEqual(defaults.topRange, .oneMonth)
        XCTAssertEqual(defaults.order, .descending)
        XCTAssertFalse(defaults.isActive)
        XCTAssertEqual(SearchOrder.allCases.map(\.rawValue), ["desc", "asc"])
        XCTAssertEqual(SearchOrder.allCases.map(\.title), ["降序", "升序"])
        for order in SearchOrder.allCases {
            XCTAssertEqual(order.id, order.rawValue)
            XCTAssertNotEqual(order.toggled, order)
            XCTAssertEqual(order.toggled.toggled, order)
        }
        for range in TopRange.allCases {
            let filters = SearchFilters(topRange: range)
            XCTAssertEqual(filters.isActive, range != .oneMonth)
            XCTAssertEqual(filters == defaults, range == .oneMonth)
        }
        XCTAssertTrue(SearchFilters(order: .ascending).isActive)
        XCTAssertNotEqual(SearchFilters(order: .ascending), defaults)
    }

    func testEveryRangeOnlyAppearsOnToplistAndNonrandomOrderIsRespected() throws {
        for range in TopRange.allCases {
            for kind in FeedKind.allCases {
                for order in SearchOrder.allCases {
                    let filters = SearchFilters(category: .generalAnime, topRange: range, order: order)
                    let url = try WallhavenAPI.buildSearchURL(query: " +forest &purity=111 ", kind: kind,
                                                               filters: filters, page: 2, seed: "abc123")
                    let items = try rankingQueryItems(url)
                    XCTAssertEqual(items["sorting"], kind.apiValue)
                    XCTAssertEqual(items["topRange"], kind == .toplist ? range.rawValue : nil)
                    XCTAssertEqual(items["order"], kind == .random ? "desc" : order.rawValue)
                    XCTAssertEqual(items["categories"], "110")
                    XCTAssertEqual(items["purity"], "100")
                    XCTAssertEqual(items["page"], "2")
                    XCTAssertEqual(items["q"], "+forest &purity=111")
                    XCTAssertEqual(items["seed"], kind == .random ? "abc123" : nil)
                    XCTAssertTrue(url.absoluteString.contains("%2B"))
                    XCTAssertTrue(WallhavenAPI.isAllowedAPIURL(url))
                }
            }
        }
    }

    func testAllCategoryMasksRoundTripAndCombineOnlySelectedSingles() throws {
        let cases: [(WallpaperCategory, String)] = [(.all, "111"), (.general, "100"),
            (.anime, "010"), (.people, "001"), (.generalAnime, "110"),
            (.generalPeople, "101"), (.animePeople, "011")]
        XCTAssertEqual(WallpaperCategory.allCases.count, cases.count)
        for (category, mask) in cases {
            XCTAssertEqual(category.apiValue, mask)
            XCTAssertEqual(category.id, category.rawValue)
            XCTAssertEqual(WallpaperCategory(rawValue: category.rawValue), category)
            for (single, flag) in zip([WallpaperCategory.general, .anime, .people], mask) {
                XCTAssertEqual(category.includes(single), flag == "1")
            }
            let url = try WallhavenAPI.buildSearchURL(query: "", kind: .latest,
                                                       filters: SearchFilters(category: category))
            XCTAssertEqual(try rankingQueryItems(url)["categories"], mask)
        }
        XCTAssertEqual(WallpaperCategory.generalAnime.rawValue, "generalAnime")
        XCTAssertEqual(WallpaperCategory.generalPeople.rawValue, "generalPeople")
        XCTAssertEqual(WallpaperCategory.animePeople.rawValue, "animePeople")
    }

    func testCategoryTogglingExhaustivelyPreservesNonemptySelection() throws {
        for category in WallpaperCategory.allCases {
            for single in [WallpaperCategory.general, .anime, .people] {
                let current = try XCTUnwrap(Int(category.apiValue, radix: 2))
                let bit = try XCTUnwrap(Int(single.apiValue, radix: 2))
                let expected = current ^ bit
                let next = category.toggling(single)
                XCTAssertEqual(Int(next.apiValue, radix: 2), expected == 0 ? current : expected)
                XCTAssertNotEqual(next.apiValue, "000")
                XCTAssertTrue(WallpaperCategory.allCases.contains(next))
                if expected != 0 { XCTAssertEqual(next.toggling(single), category) }
            }
            for nonsingle in [WallpaperCategory.all, .generalAnime, .generalPeople, .animePeople] {
                XCTAssertEqual(category.toggling(nonsingle), category)
                XCTAssertFalse(category.includes(nonsingle))
            }
        }
        XCTAssertEqual(WallpaperCategory.general.toggling(.general), .general)
        XCTAssertEqual(WallpaperCategory.anime.toggling(.anime), .anime)
        XCTAssertEqual(WallpaperCategory.people.toggling(.people), .people)
        XCTAssertEqual(WallpaperCategory.general.toggling(.anime), .generalAnime)
        XCTAssertEqual(WallpaperCategory.generalAnime.toggling(.people), .all)
    }

    func testOrientationFiltersUseBroadAPIRangesAndKeepExactRatios() throws {
        XCTAssertEqual(AspectRatioFilter.portrait.title, "纵向")
        XCTAssertEqual(AspectRatioFilter.landscape.title, "横向")
        let cases: [(AspectRatioFilter, String?)] = [(.any, nil), (.portrait, "portrait"),
            (.landscape, "landscape"), (.square, "1x1"), (.ultrawide, "21x9")]
        for (ratio, expected) in cases {
            XCTAssertEqual(ratio.apiValue, expected)
            let url = try WallhavenAPI.buildSearchURL(query: "", kind: .latest,
                                                       filters: SearchFilters(ratio: ratio))
            XCTAssertEqual(try rankingQueryItems(url)["ratios"], expected)
        }
    }

    func testRandomSeedAndFixedOrderDoNotLeakIntoOtherFeeds() throws {
        for order in SearchOrder.allCases {
            let filters = SearchFilters(topRange: .oneYear, order: order)
            for seed in [nil, "aB012Z"] as [String?] {
                let url = try WallhavenAPI.buildSearchURL(query: "", kind: .random,
                                                           filters: filters, page: 3, seed: seed)
                let items = try rankingQueryItems(url)
                XCTAssertEqual(items["seed"], seed)
                XCTAssertEqual(items["order"], "desc")
                XCTAssertNil(items["topRange"])
            }
        }
        for seed in ["", "short", "toolong", "a&b123", "中文测试种子"] {
            XCTAssertThrowsError(try WallhavenAPI.buildSearchURL(query: "", kind: .random,
                filters: SearchFilters(), seed: seed)) { error in
                XCTAssertEqual(error as? WallhavenAPIError, .invalidParameters)
            }
            for kind in FeedKind.allCases where kind != .random {
                let url = try WallhavenAPI.buildSearchURL(query: "", kind: kind,
                                                           filters: SearchFilters(), seed: seed)
                XCTAssertNil(try rankingQueryItems(url)["seed"])
            }
        }
    }

    func testSketchyOnlyPreservesLegacyPurityAndFailsClosed() {
        XCTAssertEqual(PurityFilter.sketchyOnly.apiValue, "010")
        XCTAssertEqual(PurityFilter.sketchyOnly.title, "敏感 · Sketchy")
        XCTAssertTrue(PurityFilter.sketchyOnly.requiresSensitiveAccess)
        XCTAssertTrue(PurityFilter.sketchyOnly.includes("SKETCHY"))
        for purity in ["sfw", "nsfw", "unknown", ""] {
            XCTAssertFalse(PurityFilter.sketchyOnly.includes(purity))
        }
        XCTAssertEqual(PurityFilter(rawValue: "sfwAndSketchy"), .sfwAndSketchy)
        XCTAssertEqual(PurityFilter.sfwAndSketchy.apiValue, "110")
        XCTAssertTrue(PurityFilter.sfwAndSketchy.includes("sfw"))
        XCTAssertTrue(PurityFilter.sfwAndSketchy.includes("sketchy"))
        XCTAssertFalse(PurityFilter.sfwAndSketchy.includes("nsfw"))
    }

    func testPurityFiltersRepresentAllSevenNonemptyMasks() {
        let cases: [(PurityFilter, String)] = [(.sfw, "100"), (.sketchyOnly, "010"),
            (.nsfw, "001"), (.sfwAndSketchy, "110"), (.sfwAndNsfw, "101"),
            (.sketchyAndNsfw, "011"), (.all, "111")]
        XCTAssertEqual(PurityFilter.allCases.count, 7)
        XCTAssertEqual(Set(PurityFilter.allCases), Set(cases.map { $0.0 }))
        XCTAssertEqual(Set(PurityFilter.allCases.map(\.apiValue)),
                       Set(["100", "010", "001", "110", "101", "011", "111"]))
        XCTAssertEqual(PurityFilter.selectableTiers, [.sfw, .sketchyOnly, .nsfw])
        for (filter, bits) in cases {
            XCTAssertEqual(filter.apiValue, bits)
            XCTAssertEqual(filter.id, filter.rawValue)
            XCTAssertFalse(filter.title.isEmpty)
            XCTAssertEqual(filter.requiresSensitiveAccess, filter != .sfw)
            for (tier, bit) in zip(PurityFilter.selectableTiers, bits) {
                XCTAssertEqual(filter.includes(tier), bit == "1")
            }
            for (purity, bit) in zip(["sfw", "sketchy", "nsfw"], bits) {
                XCTAssertEqual(filter.includes(purity), bit == "1")
                XCTAssertEqual(filter.includes(purity.uppercased()), bit == "1")
            }
        }
    }

    func testPurityTogglingExhaustivelyPreservesNonemptySelectionAndRoundTrips() throws {
        for filter in PurityFilter.allCases {
            for tier in PurityFilter.selectableTiers {
                let current = try XCTUnwrap(Int(filter.apiValue, radix: 2))
                let bit = try XCTUnwrap(Int(tier.apiValue, radix: 2))
                let expected = current ^ bit
                let next = filter.toggling(tier)
                XCTAssertEqual(Int(next.apiValue, radix: 2), expected == 0 ? current : expected)
                XCTAssertNotEqual(next.apiValue, "000")
                XCTAssertTrue(PurityFilter.allCases.contains(next))
                if expected != 0 { XCTAssertEqual(next.toggling(tier), filter) }
            }
            for combined in [PurityFilter.sfwAndSketchy, .sfwAndNsfw, .sketchyAndNsfw, .all] {
                XCTAssertEqual(filter.toggling(combined), filter, "Only individual switches can be toggled")
                XCTAssertFalse(filter.includes(combined))
            }
        }
        for last in PurityFilter.selectableTiers {
            XCTAssertEqual(last.toggling(last), last, "Removing the final selected tier must be a no-op")
        }
        XCTAssertEqual(PurityFilter.sfw.toggling(.nsfw), .sfwAndNsfw)
        XCTAssertEqual(PurityFilter.sfwAndNsfw.toggling(.sfw), .nsfw)
        XCTAssertEqual(PurityFilter.nsfw.toggling(.sketchyOnly), .sketchyAndNsfw)
        XCTAssertEqual(PurityFilter.sketchyAndNsfw.toggling(.sfw), .all)
        XCTAssertEqual(PurityFilter.all.toggling(.nsfw), .sfwAndSketchy)
    }

    func testPurityPreferencesKeepEveryLegacyRawValueAndRestoreNewPairsWithoutCollapsing() throws {
        let suite = "Qibi.PurityPreferences.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cases: [(PurityFilter, String)] = [(.sfw, "sfw"), (.sketchyOnly, "sketchyOnly"),
            (.sfwAndSketchy, "sfwAndSketchy"), (.nsfw, "nsfw"), (.all, "all"),
            (.sfwAndNsfw, "sfwAndNsfw"), (.sketchyAndNsfw, "sketchyAndNsfw")]
        for (filter, raw) in cases {
            XCTAssertEqual(filter.rawValue, raw)
            defaults.set(raw, forKey: "discover.purity")
            let restored = try XCTUnwrap(defaults.string(forKey: "discover.purity").flatMap(PurityFilter.init(rawValue:)))
            XCTAssertEqual(restored, filter)
            XCTAssertEqual(restored.apiValue, filter.apiValue, "Restoration must not migrate combinations to SFW")
            defaults.set(filter.rawValue, forKey: "discover.purity")
            XCTAssertEqual(defaults.string(forKey: "discover.purity"), raw)
        }
        for unknown in ["", "000", "100", "sketchy", "SFW", "unknown"] {
            XCTAssertNil(PurityFilter(rawValue: unknown))
        }
    }

    func testSensitiveFeedsRequireKeyAndConsentBeforeAnyNetworkRequest() async {
        let count = RankingBox(0)
        let harness = RankingHTTPHarness { _ in
            count.update { $0 += 1 }
            throw URLError(.badServerResponse)
        }
        for kind in FeedKind.allCases {
            for purity in PurityFilter.allCases where purity.requiresSensitiveAccess {
                for access in [APIAccess.publicOnly, APIAccess(allowsSensitive: true),
                               APIAccess(apiKey: rankingDummyKey)] {
                    do {
                        _ = try await harness.api.search(query: "", kind: kind,
                            filters: SearchFilters(purity: purity), page: 1, seed: nil, access: access)
                        XCTFail("Sensitive feeds require a valid key and explicit consent: \(kind), \(purity)")
                    } catch {
                        XCTAssertEqual(error as? WallhavenAPIError,
                                       access.hasAPIKey ? .sensitiveAccessDisabled : .missingAPIKey)
                    }
                }
            }
        }
        XCTAssertEqual(count.read(), 0)
    }

    func testMostFavoritesAndViewsRejectMismatchedSensitiveResponses() async throws {
        let cases: [(FeedKind, String)] = [(.favorites, "favorites"), (.views, "views")]
        for (kind, sorting) in cases {
            for purity in ["sketchy", "sfw", "nsfw", "unknown"] {
                let count = RankingBox(0)
                let data = try rankingSearchData(purity: purity)
                let harness = RankingHTTPHarness { request in
                    count.update { $0 += 1 }
                    let url = try XCTUnwrap(request.url)
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), rankingDummyKey)
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    XCTAssertNil(request.httpBody)
                    XCTAssertFalse(url.absoluteString.contains(rankingDummyKey))
                    XCTAssertEqual(try rankingQueryItems(url), ["categories": "011", "purity": "010",
                        "sorting": sorting, "order": "desc", "page": "1"])
                    let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"]))
                    return (response, data)
                }
                do {
                    let page = try await harness.api.search(query: "", kind: kind,
                        filters: SearchFilters(category: .animePeople, purity: .sketchyOnly, topRange: .oneYear),
                        page: 1, seed: "aB012Z", access: APIAccess(apiKey: rankingDummyKey, allowsSensitive: true))
                    XCTAssertEqual(purity, "sketchy", "Mismatched purity must fail closed")
                    XCTAssertEqual(page.data.map(\.purity), ["sketchy"])
                    XCTAssertEqual(page.meta.perPage, 24)
                } catch {
                    XCTAssertNotEqual(purity, "sketchy")
                    XCTAssertEqual(error as? WallhavenAPIError, .unsafeContent)
                }
                XCTAssertEqual(count.read(), 1)
            }
        }
    }

    func testAuthorizedSketchyRankingUsesPrivateHeaderAndRejectsOtherPurities() async throws {
        for purity in ["sketchy", "sfw", "nsfw", "unknown"] {
            let data = try rankingSearchData(purity: purity)
            let harness = RankingHTTPHarness { request in
                let url = try XCTUnwrap(request.url)
                let items = try rankingQueryItems(url)
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), rankingDummyKey)
                XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"),
                               "Qibi/1.3.4 (Unofficial Wallhaven client)")
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(request.httpBody)
                XCTAssertFalse(url.absoluteString.contains(rankingDummyKey))
                XCTAssertFalse(items.keys.contains { $0.lowercased().contains("key") })
                XCTAssertEqual(items["purity"], "010")
                XCTAssertEqual(items["categories"], "011")
                XCTAssertEqual(items["sorting"], "toplist")
                XCTAssertEqual(items["topRange"], "3d")
                XCTAssertEqual(items["order"], "asc")
                let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]))
                return (response, data)
            }
            do {
                let page = try await harness.api.search(query: "", kind: .toplist,
                    filters: SearchFilters(category: .animePeople, purity: .sketchyOnly,
                                           topRange: .threeDays, order: .ascending),
                    page: 1, seed: nil, access: APIAccess(apiKey: rankingDummyKey, allowsSensitive: true))
                XCTAssertEqual(purity, "sketchy", "A mismatched purity must fail closed")
                XCTAssertEqual(page.data.first?.purity, "sketchy")
                XCTAssertEqual(page.meta.perPage, 24)
            } catch {
                XCTAssertNotEqual(purity, "sketchy")
                XCTAssertEqual(error as? WallhavenAPIError, .unsafeContent)
            }
        }
    }

    func testRankingKeepsStrictFlexiblePageSizeDecoder() throws {
        for size in ["24", "\"24\""] {
            let json = "{\"data\":[],\"meta\":{\"current_page\":1,\"last_page\":1,\"per_page\":\(size),\"total\":0}}"
            let page = try JSONDecoder().decode(SearchPage.self, from: Data(json.utf8))
            XCTAssertEqual(page.meta.perPage, 24)
        }
        for size in ["null", "true", "0", "-24", "24.5", "\"\"", "\" 24\"", "\"24 \"",
                     "\"+24\"", "\"24.0\"", "\"２４\"", "\"999999999999999999999999999999\""] {
            let json = "{\"current_page\":1,\"last_page\":1,\"per_page\":\(size),\"total\":0}"
            XCTAssertThrowsError(try JSONDecoder().decode(PageMeta.self, from: Data(json.utf8)), size)
        }
    }
}

private func rankingQueryItems(_ url: URL) throws -> [String: String] {
    let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
    let items = components.queryItems ?? []
    XCTAssertEqual(Set(items.map(\.name)).count, items.count, "Query parameters must be unique")
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

// Fake key and synthetic metadata only. URLProtocol intercepts every request;
// no account credentials, external requests, or image bytes are used by these tests.
private let rankingDummyKey = "QibiRankingOfflineDummyKey0001"

private func rankingSearchData(purity: String) throws -> Data {
    let image = "https://fixtures.invalid/metadata/aaaaaa.jpg"
    let object: [String: Any] = ["id": "aaaaaa", "path": image, "purity": purity,
        "thumbs": ["large": image, "original": image, "small": image]]
    return try JSONSerialization.data(withJSONObject: ["data": [object],
        "meta": ["current_page": 1, "last_page": 1, "per_page": "24", "total": 1]])
}

private final class RankingBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func read() -> Value {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func update(_ body: (inout Value) -> Void) {
        lock.lock(); defer { lock.unlock() }
        body(&value)
    }
}

private final class RankingURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    static let handlers = RankingBox<[String: Handler]>([:])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let id = request.value(forHTTPHeaderField: "X-Qibi-Ranking-Test-ID"),
              let handler = Self.handlers.read()[id] else {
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

private final class RankingHTTPHarness {
    let api: WallhavenAPI
    private let identifier = UUID().uuidString
    private let session: URLSession
    init(handler: @escaping RankingURLProtocol.Handler) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RankingURLProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Qibi-Ranking-Test-ID": identifier]
        session = URLSession(configuration: configuration)
        api = WallhavenAPI(session: session, rateLimiter: APIRequestLimiter())
        let id = identifier
        RankingURLProtocol.handlers.update { $0[id] = handler }
    }
    deinit {
        session.invalidateAndCancel()
        let id = identifier
        RankingURLProtocol.handlers.update { $0.removeValue(forKey: id) }
    }
}
