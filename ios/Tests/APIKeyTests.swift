import XCTest
import Foundation
@testable import Qibi

// Deliberately fake alphanumeric keys. Fixtures contain only synthetic metadata;
// URLProtocol intercepts every API request and no image bytes are requested.
private let offlineAPIKey = "QibiDummyKeyForOfflineTests0001"
private let replacementAPIKey = "QibiDummyKeyForOfflineTests0002"

final class APIKeyTests: XCTestCase {
    @MainActor
    func testLatestPeopleNSFWFeedsAndPaginatesWithStringPageSize() async throws {
        // Reproduce the official authenticated response shape with synthetic rows only.
        let first = try AuthFixture.searchData(AuthFixture.page(["aaaaaa"], purity: "nsfw", current: 1, last: 2),
                                               perPageAsString: true)
        let second = try AuthFixture.searchData(AuthFixture.page(["aaaaaa", "bbbbbb"], purity: "nsfw", current: 2, last: 2),
                                                perPageAsString: true)
        let pages = KeyTestBox<[String]>([])
        let harness = AuthHTTPHarness { request in
            let url = try XCTUnwrap(request.url)
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let page = try XCTUnwrap(items.first { $0.name == "page" }?.value)
            pages.update { $0.append(page) }
            XCTAssertEqual(url.path, "/api/v1/search")
            XCTAssertEqual(items.first { $0.name == "categories" }?.value, "001")
            XCTAssertEqual(items.first { $0.name == "purity" }?.value, "001")
            XCTAssertEqual(items.first { $0.name == "sorting" }?.value, "date_added")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), offlineAPIKey)
            XCTAssertFalse(items.contains { $0.name.lowercased() == "apikey" })
            return (AuthFixture.response(request), page == "1" ? first : second)
        }
        let feed = FeedStore(api: harness.api)
        await feed.reload(query: "", kind: .latest, filters: SearchFilters(category: .people, purity: .nsfw),
                          access: APIAccess(apiKey: offlineAPIKey, allowsSensitive: true))
        XCTAssertNil(feed.errorMessage)
        XCTAssertEqual(feed.wallpapers.map(\.id), ["aaaaaa"])
        XCTAssertTrue(feed.hasMore)
        await feed.loadMore()
        XCTAssertNil(feed.errorMessage)
        XCTAssertEqual(feed.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertTrue(feed.wallpapers.allSatisfy { $0.purity == "nsfw" })
        XCTAssertFalse(feed.hasMore)
        XCTAssertEqual(pages.read(), ["1", "2"])
    }

    @MainActor
    func testEveryPurityCombinationUsesExactBitsAndPaginatesThroughHTTP() async throws {
        let combinations: [(PurityFilter, String, [String])] = [
            (.sfw, "100", ["sfw"]), (.sketchyOnly, "010", ["sketchy"]),
            (.nsfw, "001", ["nsfw"]), (.sfwAndSketchy, "110", ["sfw", "sketchy"]),
            (.sfwAndNsfw, "101", ["sfw", "nsfw"]),
            (.sketchyAndNsfw, "011", ["sketchy", "nsfw"]),
            (.all, "111", ["sfw", "sketchy", "nsfw"])
        ]
        for kind in FeedKind.allCases {
            for (filter, bits, purities) in combinations {
                let firstIDs = Array(["aaaaaa", "bbbbbb", "cccccc"].prefix(purities.count))
                let moreIDs = Array(["dddddd", "eeeeee", "ffffff"].prefix(purities.count))
                let firstRows = zip(firstIDs, purities).map { AuthFixture.wallpaper($0.0, purity: $0.1) }
                let moreRows = zip(moreIDs, purities).map { AuthFixture.wallpaper($0.0, purity: $0.1) }
                let first = SearchPage(data: firstRows,
                    meta: PageMeta(currentPage: 1, lastPage: 2, total: purities.count * 2))
                let second = SearchPage(data: [firstRows[0]] + moreRows,
                    meta: PageMeta(currentPage: 2, lastPage: 2, total: purities.count * 2))
                let firstData = try AuthFixture.searchData(first, perPageAsString: true)
                let secondData = try AuthFixture.searchData(second, perPageAsString: true)
                // Synthetic authorized snapshots only; no real keys or images are used.
                let access = filter.requiresSensitiveAccess
                    ? APIAccess(apiKey: offlineAPIKey, allowsSensitive: true) : .publicOnly
                let pages = KeyTestBox<[String]>([])
                let harness = AuthHTTPHarness { request in
                    let url = try XCTUnwrap(request.url)
                    let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
                    let page = try XCTUnwrap(items.first { $0.name == "page" }?.value)
                    pages.update { $0.append(page) }
                    XCTAssertEqual(url.host, "wallhaven.cc")
                    XCTAssertEqual(url.path, "/api/v1/search", "Only JSON metadata may be requested")
                    XCTAssertEqual(items.count, Set(items.map(\.name)).count)
                    XCTAssertEqual(items.first { $0.name == "purity" }?.value, bits)
                    XCTAssertNotEqual(items.first { $0.name == "purity" }?.value, "000")
                    XCTAssertEqual(items.first { $0.name == "categories" }?.value, "101")
                    XCTAssertEqual(items.first { $0.name == "sorting" }?.value, kind.apiValue)
                    XCTAssertEqual(items.first { $0.name == "order" }?.value, kind == .random ? "desc" : "asc")
                    XCTAssertEqual(items.first { $0.name == "q" }?.value, "+forest &purity=000")
                    XCTAssertEqual(items.first { $0.name == "topRange" }?.value, kind == .toplist ? "3d" : nil)
                    XCTAssertEqual(items.first { $0.name == "seed" }?.value, kind == .random ? "seed01" : nil)
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), access.apiKey)
                    XCTAssertFalse(items.contains { $0.name.lowercased().contains("key") })
                    guard page == "1" || page == "2" else { throw WallhavenAPIError.invalidParameters }
                    return (AuthFixture.response(request), page == "1" ? firstData : secondData)
                }
                let store = FeedStore(api: harness.api, seedGenerator: { "seed01" })
                let filters = SearchFilters(category: .generalPeople, purity: filter,
                                            topRange: .threeDays, order: .ascending)
                await store.reload(query: "  +forest &purity=000  ", kind: kind, filters: filters, access: access)
                XCTAssertNil(store.apiError)
                XCTAssertEqual(store.wallpapers.map(\.id), firstIDs)
                XCTAssertEqual(store.wallpapers.map(\.purity), purities)
                XCTAssertTrue(store.hasMore)
                await store.loadMore()
                XCTAssertNil(store.apiError)
                XCTAssertEqual(store.wallpapers.map(\.id), firstIDs + moreIDs)
                XCTAssertEqual(store.wallpapers.map(\.purity), purities + purities)
                XCTAssertEqual(store.total, purities.count * 2)
                XCTAssertFalse(store.hasMore)
                await store.loadMore()
                XCTAssertEqual(pages.read(), ["1", "2"], "Exhausted mixed feeds must not request a third page")
            }
        }
    }

    @MainActor
    func testNewPurityPairsRejectUnselectedOrUnknownPaginationWithoutAdvancing() async {
        let combinations: [(PurityFilter, String, String)] = [
            (.sfwAndNsfw, "nsfw", "sketchy"), (.sketchyAndNsfw, "sketchy", "sfw")
        ]
        for (filter, permitted, excluded) in combinations {
            for rejected in [excluded, "unknown"] {
                let first = AuthFixture.page(purity: permitted, last: 2)
                let unsafe = AuthFixture.page(["bbbbbb"], purity: rejected, current: 2, last: 2)
                let second = AuthFixture.page(["aaaaaa", "cccccc"], purity: permitted, current: 2, last: 2)
                let api = AuthQueueAPI([.success(first), .success(unsafe), .success(second)])
                let store = FeedStore(api: api)
                let access = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
                await store.reload(query: "", kind: .latest, filters: SearchFilters(purity: filter), access: access)
                await store.loadMore()
                XCTAssertEqual(store.apiError, .unsafeContent)
                XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa"])
                XCTAssertTrue(store.hasMore)
                await store.loadMore()
                XCTAssertNil(store.apiError)
                XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "cccccc"])
                XCTAssertFalse(store.hasMore)
                let calls = await api.recordedCalls()
                XCTAssertEqual(calls.map(\.page), [1, 2, 2])
                XCTAssertTrue(calls.allSatisfy { $0.filters.purity == filter && $0.access == access })
            }
        }
    }

    @MainActor
    func testDiagnosticsUsesOnlyPublicImageAndRedactsAllRequests() async throws {
        let requests = KeyTestBox<[URLRequest]>([])
        let images = KeyTestBox<[URL]>([])
        let harness = AuthHTTPHarness { request in
            requests.update { $0.append(request) }
            let path = request.url!.path
            let data: Data
            if path == "/api/v1/settings" { data = AuthFixture.settingsData }
            else if path.contains("/w/") { data = try AuthFixture.detailData(AuthFixture.wallpaper()) }
            else {
                let purity = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?
                    .first { $0.name == "purity" }?.value
                data = try AuthFixture.searchData(AuthFixture.page(purity: purity == "001" ? "nsfw" : "sfw"))
            }
            return (AuthFixture.response(request), data)
        }
        let diagnostics = ConnectionDiagnostics(api: harness.api, imageCheck: { url in images.update { $0.append(url) } })
        let failure = await diagnostics.run(access: APIAccess(apiKey: offlineAPIKey, allowsSensitive: true))
        XCTAssertNil(failure)
        XCTAssertEqual(diagnostics.checks.count, 5)
        XCTAssertEqual(images.read().count, 1)
        XCTAssertEqual(requests.read().count, 4)
        XCTAssertNil(requests.read()[0].value(forHTTPHeaderField: "X-API-Key"))
        XCTAssertNil(requests.read()[1].value(forHTTPHeaderField: "X-API-Key"))
        XCTAssertEqual(requests.read()[2].value(forHTTPHeaderField: "X-API-Key"), offlineAPIKey)
        XCTAssertFalse(diagnostics.report.contains(offlineAPIKey))
        XCTAssertFalse(diagnostics.report.contains("fixtures.invalid"))
        XCTAssertFalse(diagnostics.report.contains("aaaaaa"))
        XCTAssertNotNil(diagnostics.completedAt)
        XCTAssertFalse(diagnostics.isRunning)
    }

    @MainActor
    func testDiagnosticsDoesNotRequestSensitiveMetadataWithoutConsent() async throws {
        let requests = KeyTestBox<[URLRequest]>([])
        let harness = AuthHTTPHarness { request in
            requests.update { $0.append(request) }
            let data: Data
            if request.url!.path == "/api/v1/settings" { data = AuthFixture.settingsData }
            else if request.url!.path.contains("/w/") { data = try AuthFixture.detailData(AuthFixture.wallpaper()) }
            else { data = try AuthFixture.searchData(AuthFixture.page()) }
            return (AuthFixture.response(request), data)
        }
        let diagnostics = ConnectionDiagnostics(api: harness.api, imageCheck: { _ in })
        _ = await diagnostics.run(access: APIAccess(apiKey: offlineAPIKey))
        XCTAssertEqual(requests.read().count, 3)
        XCTAssertFalse(requests.read().contains { $0.url!.absoluteString.contains("purity=001") })
    }

    @MainActor
    func testDiagnosticErrorsNeverExposeArbitraryErrorDescriptions() {
        let error = NSError(domain: offlineAPIKey, code: 9,
                            userInfo: [NSLocalizedDescriptionKey: offlineAPIKey + " https://example.invalid/private"])
        let message = ConnectionDiagnostics.safeMessage(error)
        XCTAssertFalse(message.contains(offlineAPIKey))
        XCTAssertFalse(message.contains("example.invalid"))
    }

    func testValidationAcceptsObservedOfficialSettingsShape() async throws {
        // Only the public schema is reproduced; no actual account, key or image metadata.
        let data = Data(#"{"data":{"thumb_size":"small","per_page":"24","purity":["sfw","sketchy"],"categories":["general","anime","people"]}}"#.utf8)
        let harness = AuthHTTPHarness { request in (AuthFixture.response(request), data) }
        try await harness.api.validateAPIKey(offlineAPIKey)
    }
    func testPurityFiltersAreExplicitAndRejectUnknownMetadata() {
        XCTAssertEqual(Set(PurityFilter.allCases.map(\.apiValue)),
                       Set(["100", "010", "001", "110", "101", "011", "111"]))
        XCTAssertEqual(PurityFilter.allCases.count, 7)
        XCTAssertEqual(SearchFilters().purity, .sfw)
        XCTAssertFalse(SearchFilters().isActive)
        for filter in PurityFilter.allCases {
            XCTAssertEqual(filter.requiresSensitiveAccess, filter != .sfw)
            XCTAssertEqual(SearchFilters(purity: filter).isActive, filter != .sfw)
            for unknown in ["unknown", "", "000", "100", "sketchyOnly", "sfwAndNsfw",
                            "sfw+nsfw", "sfw,nsfw", " sfw", "nsfw ", "sfw\n"] {
                XCTAssertFalse(filter.includes(unknown), "Only known individual purity metadata is accepted")
            }
        }
        XCTAssertTrue(PurityFilter.sfw.includes("SFW"))
        XCTAssertFalse(PurityFilter.sfw.includes("sketchy"))
        XCTAssertTrue(PurityFilter.sfwAndSketchy.includes("sketchy"))
        XCTAssertFalse(PurityFilter.sfwAndSketchy.includes("nsfw"))
        XCTAssertFalse(PurityFilter.nsfw.includes("sfw"))
        XCTAssertTrue(PurityFilter.nsfw.includes("NSFW"))
    }

    func testPublicAndAuthenticatedSearchDefaultToSFWWithoutQueryCredentials() async throws {
        let payload = try AuthFixture.searchData(AuthFixture.page())
        for access in [APIAccess.publicOnly, APIAccess(apiKey: offlineAPIKey),
                       APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)] {
            let seen = KeyTestBox<[URLRequest]>([])
            let harness = AuthHTTPHarness { request in
                seen.update { $0.append(request) }
                return (AuthFixture.response(request), payload)
            }
            _ = try await harness.api.search(query: "+forest &apikey=notAKey", kind: .latest,
                                             filters: SearchFilters(), page: 1, seed: nil, access: access)
            let request = try XCTUnwrap(seen.read().first)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), access.apiKey)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let url = try XCTUnwrap(request.url)
            let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(parts.scheme, "https")
            XCTAssertEqual(parts.host, "wallhaven.cc")
            XCTAssertEqual(parts.path, "/api/v1/search")
            XCTAssertEqual(parts.queryItems?.first { $0.name == "purity" }?.value, "100")
            XCTAssertFalse(parts.queryItems?.contains { $0.name.lowercased().contains("key") } ?? true)
            XCTAssertFalse(url.absoluteString.contains(offlineAPIKey))
            XCTAssertNil(request.httpBody)
        }
    }

    func testEveryRestrictedFilterRequiresKeyAndExplicitGateBeforeNetwork() async {
        let count = KeyTestBox(0)
        let harness = AuthHTTPHarness { _ in
            count.update { $0 += 1 }
            throw URLError(.badServerResponse)
        }
        for purity in PurityFilter.allCases where purity.requiresSensitiveAccess {
            for access in [APIAccess.publicOnly, APIAccess(allowsSensitive: true),
                           APIAccess(apiKey: offlineAPIKey)] {
                let expected: WallhavenAPIError = access.hasAPIKey ? .sensitiveAccessDisabled : .missingAPIKey
                await expectAPIError(expected) {
                    _ = try await harness.api.search(query: "", kind: .latest,
                        filters: SearchFilters(purity: purity), page: 1, seed: nil, access: access)
                }
            }
        }
        XCTAssertEqual(count.read(), 0)
    }

    @MainActor
    func testEverySensitiveCombinationRequiresVerifiedOwnKeyAndExplicitConsent() async throws {
        for filter in PurityFilter.allCases where filter.requiresSensitiveAccess {
            let validatedKeys = KeyTestBox<[String]>([])
            let access = AccessStore(secureStore: AuthMemoryKeyStore(key: offlineAPIKey), validator: { key in
                validatedKeys.update { $0.append(key) }
            })
            let count = KeyTestBox(0)
            let requestedKeys = KeyTestBox<[String]>([])
            let matching = filter.includes("sfw") ? "sfw" : filter.includes("sketchy") ? "sketchy" : "nsfw"
            let data = try AuthFixture.searchData(AuthFixture.page(purity: matching))
            let harness = AuthHTTPHarness { request in
                count.update { $0 += 1 }
                requestedKeys.update { $0.append(request.value(forHTTPHeaderField: "X-API-Key") ?? "") }
                XCTAssertEqual(request.url?.path, "/api/v1/search")
                let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
                XCTAssertEqual(items?.first { $0.name == "purity" }?.value, filter.apiValue)
                return (AuthFixture.response(request), data)
            }
            let store = FeedStore(api: harness.api)
            let filters = SearchFilters(purity: filter)
            XCTAssertFalse(access.isKeyVerified)
            access.setSensitiveEnabled(true) // A saved but unverified key cannot grant consent.
            XCTAssertFalse(access.snapshot.canAccessSensitive)
            await store.reload(query: "", kind: .latest, filters: filters, access: access.snapshot)
            XCTAssertEqual(store.apiError, .sensitiveAccessDisabled)
            XCTAssertEqual(count.read(), 0)

            await access.validateSavedKey()
            XCTAssertTrue(access.isKeyVerified)
            XCTAssertFalse(access.snapshot.canAccessSensitive, "Successful verification alone is not consent")
            await store.reload(query: "", kind: .latest, filters: filters, access: access.snapshot)
            XCTAssertEqual(store.apiError, .sensitiveAccessDisabled)
            XCTAssertEqual(count.read(), 0)

            access.setSensitiveEnabled(true)
            XCTAssertTrue(access.snapshot.canAccessSensitive)
            await store.reload(query: "", kind: .latest, filters: filters, access: access.snapshot)
            XCTAssertNil(store.apiError)
            XCTAssertEqual(store.wallpapers.count, 1)
            XCTAssertEqual(count.read(), 1)

            access.setSensitiveEnabled(false)
            await store.reload(query: "", kind: .latest, filters: filters, access: access.snapshot)
            XCTAssertEqual(store.apiError, .sensitiveAccessDisabled)
            XCTAssertTrue(store.wallpapers.isEmpty)
            XCTAssertEqual(count.read(), 1)

            XCTAssertTrue(access.saveKey(replacementAPIKey))
            access.setSensitiveEnabled(true)
            XCTAssertFalse(access.isKeyVerified, "A new key must never inherit the previous key's verification")
            XCTAssertFalse(access.snapshot.canAccessSensitive)
            await access.validateSavedKey()
            XCTAssertTrue(access.isKeyVerified)
            XCTAssertFalse(access.snapshot.canAccessSensitive, "The replacement key also requires fresh explicit consent")
            await store.reload(query: "", kind: .latest, filters: filters, access: access.snapshot)
            XCTAssertEqual(store.apiError, .sensitiveAccessDisabled)
            XCTAssertEqual(count.read(), 1)
            access.setSensitiveEnabled(true)
            await store.reload(query: "", kind: .latest, filters: filters, access: access.snapshot)
            XCTAssertNil(store.apiError)
            XCTAssertEqual(count.read(), 2)
            XCTAssertEqual(validatedKeys.read(), [offlineAPIKey, replacementAPIKey])
            XCTAssertEqual(requestedKeys.read(), [offlineAPIKey, replacementAPIKey])

            XCTAssertTrue(access.removeKey())
            await store.reload(query: "", kind: .latest, filters: filters, access: access.snapshot)
            XCTAssertEqual(store.apiError, .missingAPIKey)
            XCTAssertTrue(store.wallpapers.isEmpty)
            XCTAssertEqual(count.read(), 2)
        }
    }

    func testExplicitAuthorizedFiltersAcceptOnlyTheirMatchingMetadata() async throws {
        let access = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
        for filter in PurityFilter.allCases {
            for purity in ["sfw", "sketchy", "nsfw", "unknown"] {
                let data = try AuthFixture.searchData(AuthFixture.page(purity: purity))
                let harness = AuthHTTPHarness { request in
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), offlineAPIKey)
                    let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
                    XCTAssertEqual(items?.first { $0.name == "purity" }?.value, filter.apiValue)
                    return (AuthFixture.response(request), data)
                }
                if filter.includes(purity) {
                    let result = try await harness.api.search(query: "", kind: .latest,
                        filters: SearchFilters(purity: filter), page: 1, seed: nil, access: access)
                    XCTAssertEqual(result.data.first?.purity, purity)
                } else {
                    await expectAPIError(.unsafeContent) {
                        _ = try await harness.api.search(query: "", kind: .latest,
                            filters: SearchFilters(purity: filter), page: 1, seed: nil, access: access)
                    }
                }
            }
        }
    }

    func testDetailSendsCredentialButStillChecksAccessAndReturnedID() async throws {
        let data = try AuthFixture.detailData(AuthFixture.wallpaper(purity: "nsfw"))
        let seen = KeyTestBox<[URLRequest]>([])
        let harness = AuthHTTPHarness { request in
            seen.update { $0.append(request) }
            return (AuthFixture.response(request), data)
        }
        let allowed = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
        let result = try await harness.api.detail(id: "aaaaaa", access: allowed)
        XCTAssertEqual(result.purity, "nsfw")
        let request = try XCTUnwrap(seen.read().first)
        XCTAssertEqual(request.url?.absoluteString, "https://wallhaven.cc/api/v1/w/aaaaaa")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), offlineAPIKey)
        await expectAPIError(.unsafeContent) {
            _ = try await harness.api.detail(id: "aaaaaa", access: APIAccess(apiKey: offlineAPIKey))
        }
        await expectAPIError(.unsafeContent) { _ = try await harness.api.detail(id: "aaaaaa") }
        await expectAPIError(.invalidResponse) {
            _ = try await harness.api.detail(id: "bbbbbb", access: allowed)
        }
        XCTAssertNil(seen.read()[2].value(forHTTPHeaderField: "X-API-Key"))
    }

    func testInvalidKeyFormatFailsBeforeNetworkForAllEntryPoints() async {
        let count = KeyTestBox(0)
        let harness = AuthHTTPHarness { _ in
            count.update { $0 += 1 }
            throw URLError(.badServerResponse)
        }
        for key in ["short", String(repeating: "A", count: 257),
                    "FakeKey0000000000\r\nXInjectedYes", String(repeating: "界", count: 20)] {
            await expectAPIError(.invalidAPIKeyFormat) { try await harness.api.validateAPIKey(key) }
            await expectAPIError(.invalidAPIKeyFormat) {
                _ = try await harness.api.search(query: "", kind: .latest, filters: SearchFilters(),
                    page: 1, seed: nil, access: APIAccess(apiKey: key))
            }
            await expectAPIError(.invalidAPIKeyFormat) {
                _ = try await harness.api.detail(id: "aaaaaa", access: APIAccess(apiKey: key))
            }
        }
        XCTAssertEqual(count.read(), 0)
    }

    func testValidationFetchesOnlySettingsAndDoesNotAdoptAccountPurity() async throws {
        let payload = try AuthFixture.searchData(AuthFixture.page())
        let seen = KeyTestBox<[URLRequest]>([])
        let harness = AuthHTTPHarness { request in
            seen.update { $0.append(request) }
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), offlineAPIKey)
            if request.url?.path == "/api/v1/settings" {
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(request.url?.query)
                return (AuthFixture.response(request), AuthFixture.settingsData)
            }
            XCTAssertEqual(request.url?.path, "/api/v1/search")
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first { $0.name == "purity" }?.value, "100")
            return (AuthFixture.response(request), payload)
        }
        try await harness.api.validateAPIKey("  \(offlineAPIKey)  ")
        XCTAssertEqual(seen.read().count, 1)
        _ = try await harness.api.search(query: "", kind: .latest, filters: SearchFilters(),
            page: 1, seed: nil, access: APIAccess(apiKey: offlineAPIKey))
        XCTAssertEqual(seen.read().count, 2)
    }

    func testValidationRejectsMalformedEnvelopesWrongMIMEAndOversizedBodies() async {
        for text in ["{}", #"{"data":{}}"#, #"{"data":[]}"#,
                     #"{"data":{"thumb_size":"large","per_page":"oops","purity":["sfw"],"categories":["general"]}}"#,
                     #"{"data":{"thumb_size":"large","per_page":"24","purity":["unknown"],"categories":["general"]}}"#] {
            let harness = AuthHTTPHarness { request in
                (AuthFixture.response(request), Data(text.utf8))
            }
            await expectAPIError(.invalidData) { try await harness.api.validateAPIKey(offlineAPIKey) }
        }
        let html = AuthHTTPHarness { request in
            (AuthFixture.response(request, headers: ["Content-Type": "text/html"]), Data("<html/>".utf8))
        }
        await expectAPIError(.invalidResponse) { try await html.api.validateAPIKey(offlineAPIKey) }
        for size in [0, 4 * 1_024 * 1_024 + 1] {
            let harness = AuthHTTPHarness { request in
                (AuthFixture.response(request), Data(repeating: 32, count: size))
            }
            await expectAPIError(.invalidResponse) { try await harness.api.validateAPIKey(offlineAPIKey) }
        }
    }

    func testAuthorizedDetailStillRejectsUnknownPurityAndAllowsSafeDetailWithGateOff() async throws {
        for purity in ["sfw", "unknown"] {
            let data = try AuthFixture.detailData(AuthFixture.wallpaper(purity: purity))
            let harness = AuthHTTPHarness { request in (AuthFixture.response(request), data) }
            let access = APIAccess(apiKey: offlineAPIKey, allowsSensitive: purity != "sfw")
            if purity == "sfw" {
                let item = try await harness.api.detail(id: "aaaaaa", access: access)
                XCTAssertTrue(item.isSFW)
            } else {
                await expectAPIError(.unsafeContent) {
                    _ = try await harness.api.detail(id: "aaaaaa", access: access)
                }
            }
        }
    }

    func testValidationAcceptsNumericPageSizeAndIgnoresExtraFields() async throws {
        let data = Data(#"{"data":{"thumb_size":"orig","per_page":24,"purity":["sfw"],"categories":["general","anime"],"extra":"ignored"}}"#.utf8)
        let harness = AuthHTTPHarness { request in (AuthFixture.response(request), data) }
        try await harness.api.validateAPIKey(offlineAPIKey)
    }

    func testRevokedKeyReturns401WithoutEchoingItForEveryEndpoint() async {
        let count = KeyTestBox(0)
        let harness = AuthHTTPHarness { request in
            count.update { $0 += 1 }
            return (AuthFixture.response(request, status: 401), Data("must not echo server body".utf8))
        }
        await expectAPIError(.unauthorized) { try await harness.api.validateAPIKey(offlineAPIKey) }
        await expectAPIError(.unauthorized) {
            _ = try await harness.api.search(query: "", kind: .latest, filters: SearchFilters(),
                page: 1, seed: nil, access: APIAccess(apiKey: offlineAPIKey))
        }
        await expectAPIError(.unauthorized) {
            _ = try await harness.api.detail(id: "aaaaaa", access: APIAccess(apiKey: offlineAPIKey))
        }
        XCTAssertEqual(count.read(), 3) // Exactly one attempt per endpoint, no fallback or retry.
        XCTAssertFalse(WallhavenAPIError.unauthorized.localizedDescription.contains(offlineAPIKey))
    }

    func testValidationShares45RequestBudgetAnd429CooldownWithSearchAndDetail() async throws {
        let clock = KeyTestBox(Date(timeIntervalSince1970: 1_000))
        let limiter = APIRequestLimiter(now: { clock.read() })
        for _ in 0..<44 { try await limiter.reserve() }
        let count = KeyTestBox(0)
        let harness = AuthHTTPHarness(limiter: limiter) { request in
            count.update { $0 += 1 }
            return (AuthFixture.response(request), AuthFixture.settingsData)
        }
        try await harness.api.validateAPIKey(offlineAPIKey)
        await expectAPIError(.rateLimited(retryAfter: 60)) {
            _ = try await harness.api.search(query: "", kind: .latest, filters: SearchFilters(), page: 1, seed: nil)
        }
        await expectAPIError(.rateLimited(retryAfter: 60)) {
            _ = try await harness.api.detail(id: "aaaaaa", access: APIAccess(apiKey: offlineAPIKey))
        }
        XCTAssertEqual(count.read(), 1)
        clock.update { $0.addTimeInterval(60) }
        let throttled = AuthHTTPHarness(limiter: limiter) { request in
            count.update { $0 += 1 }
            return (AuthFixture.response(request, status: 429, headers: ["Retry-After": "90"]), Data())
        }
        await expectAPIError(.rateLimited(retryAfter: 90)) { try await throttled.api.validateAPIKey(offlineAPIKey) }
        await expectAPIError(.rateLimited(retryAfter: 90)) {
            _ = try await harness.api.detail(id: "aaaaaa", access: APIAccess(apiKey: offlineAPIKey))
        }
        XCTAssertEqual(count.read(), 2) // Cooldown does not trigger an automatic retry.
    }

    func testAPIAllowlistRejectsCredentialQueriesAndNonAPIOrigins() throws {
        XCTAssertTrue(WallhavenAPI.isAllowedAPIURL(URL(string: "https://wallhaven.cc/api/v1/settings")!))
        for text in ["http://wallhaven.cc/api/v1/settings", "https://evil.invalid/api/v1/settings",
                     "https://wallhaven.cc.evil.invalid/api/v1/settings", "https://w.wallhaven.cc/api/v1/settings",
                     "https://wallhaven.cc/w/aaaaaa", "https://wallhaven.cc:444/api/v1/settings",
                     "https://user:pass@wallhaven.cc/api/v1/settings", "https://wallhaven.cc/api/v1/settings#fragment",
                     "https://wallhaven.cc/api/v1/search?apikey=dummy", "https://wallhaven.cc/api/v1/search?API_KEY=dummy",
                     "https://wallhaven.cc/api/v1/search?X-API-Key=dummy"] {
            XCTAssertFalse(WallhavenAPI.isAllowedAPIURL(try XCTUnwrap(URL(string: text))), text)
        }
    }

    func testRedirectDelegateRejectsEvenSameOriginAPIWithoutStartingATask() {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let original = URLRequest(url: URL(string: "https://wallhaven.cc/api/v1/settings")!)
        let task = session.dataTask(with: original) // Never resumed: this test cannot reach the network.
        let delegate = APIHTTPSRedirectDelegate()
        let count = KeyTestBox(0)
        for target in ["https://wallhaven.cc/api/v1/search", "https://wallhaven.cc/login",
                       "https://th.wallhaven.cc/image.jpg", "https://evil.invalid/api/v1/settings",
                       "http://wallhaven.cc/api/v1/settings"] {
            var redirected = URLRequest(url: URL(string: target)!)
            redirected.setValue(offlineAPIKey, forHTTPHeaderField: "X-API-Key")
            delegate.urlSession(session, task: task,
                willPerformHTTPRedirection: AuthFixture.response(original, status: 302),
                newRequest: redirected) { request in
                    XCTAssertNil(request)
                    count.update { $0 += 1 }
                }
        }
        XCTAssertEqual(count.read(), 5)
    }

    func testRedirectHTTPStatusesAndChangedFinalURLCannotReturnSuccess() async {
        for status in [301, 302, 303, 307, 308] {
            let count = KeyTestBox(0)
            let harness = AuthHTTPHarness { request in
                count.update { $0 += 1 }
                return (AuthFixture.response(request, status: status,
                    headers: ["Location": "https://wallhaven.cc/api/v1/search"]), AuthFixture.settingsData)
            }
            await expectAPIError(.httpStatus(status)) { try await harness.api.validateAPIKey(offlineAPIKey) }
            XCTAssertEqual(count.read(), 1)
        }
        for target in ["https://evil.invalid/api/v1/settings", "https://wallhaven.cc/api/v1/search"] {
            let harness = AuthHTTPHarness { _ in
                let response = HTTPURLResponse(url: URL(string: target)!, statusCode: 200,
                    httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, AuthFixture.settingsData)
            }
            await expectAPIError(.invalidResponse) { try await harness.api.validateAPIKey(offlineAPIKey) }
        }
    }

    @MainActor
    func testAuthenticatedPagingPreservesSnapshotDeduplicatesAndRetriesSamePage() async {
        let access = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
        let first = AuthFixture.page(["aaaaaa", "aaaaaa", "bbbbbb"], purity: "nsfw", last: 2, seed: "seed01")
        let second = AuthFixture.page(["bbbbbb", "cccccc"], purity: "nsfw", current: 2, last: 2, seed: "seed01")
        let api = AuthQueueAPI([.success(first), .failure(.offline), .success(second)])
        let store = FeedStore(api: api, seedGenerator: { "init01" })
        await store.reload(query: "synthetic", kind: .random, filters: SearchFilters(purity: .nsfw), access: access)
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb"])
        XCTAssertNotNil(store.errorMessage)
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "bbbbbb", "cccccc"])
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.hasMore)
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.page), [1, 2, 2])
        XCTAssertEqual(calls.map(\.seed), ["init01", "seed01", "seed01"])
        XCTAssertTrue(calls.allSatisfy { $0.access == access && $0.filters.purity == .nsfw })
    }

    @MainActor
    func testAuthenticatedRandomAcceptsChangedSeedsForEveryPurityMask() async throws {
        let access = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
        for filter in PurityFilter.allCases {
            let tiers = ["sfw", "sketchy", "nsfw"].filter { filter.includes($0) }
            let first = tiers.enumerated().map { offset, tier in
                AuthFixture.wallpaper("first\(offset)", purity: tier)
            }
            let last = AuthFixture.wallpaper("last01", purity: try XCTUnwrap(tiers.last))
            let pages = [first, first, [first[0], last]]
            // Also cover a missing page-one seed; otherwise the returned seed is pinned.
            let initialSeed: String? = filter == .sfwAndNsfw ? nil : "seed01"
            let seeds: [String?] = [initialSeed, "seed02", "seed03"]
            let counts = KeyTestBox<[Int]>([])
            let mask = filter.apiValue
            let harness = AuthHTTPHarness { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(url.host, "wallhaven.cc")
                XCTAssertEqual(url.path, "/api/v1/search")
                let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
                let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
                let number = try XCTUnwrap(Int(query["page"] ?? ""))
                guard (1...3).contains(number) else { throw WallhavenAPIError.invalidParameters }
                counts.update { $0.append(number) }
                XCTAssertEqual(query["sorting"], "random")
                XCTAssertEqual(query["purity"], mask)
                XCTAssertEqual(query["seed"], number == 1 ? "init01" : initialSeed ?? "init01")
                XCTAssertFalse(url.absoluteString.contains(offlineAPIKey))
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), offlineAPIKey)
                let page = SearchPage(data: pages[number - 1], meta: PageMeta(currentPage: number, lastPage: 3,
                                      total: 24 * 3, seed: seeds[number - 1]))
                return (AuthFixture.response(request), try AuthFixture.searchData(page, perPageAsString: true))
            }
            let store = FeedStore(api: harness.api, seedGenerator: { "init01" })
            await store.reload(query: "", kind: .random, filters: SearchFilters(purity: filter), access: access)
            XCTAssertEqual(store.wallpapers.map(\.id), first.map(\.id), mask)
            await store.loadMore() // The entire page repeats, but its accepted revision advances.
            XCTAssertEqual(store.wallpapers.map(\.id), first.map(\.id), mask)
            XCTAssertNil(store.apiError, mask)
            XCTAssertEqual(store.pageRevision, 2, mask)
            XCTAssertTrue(store.hasMore, mask)
            await store.loadMore()
            XCTAssertEqual(store.wallpapers.map(\.id), (first + [last]).map(\.id), mask)
            XCTAssertNil(store.errorMessage, mask)
            XCTAssertEqual(store.pageRevision, 3, mask)
            XCTAssertFalse(store.hasMore, mask)
            XCTAssertEqual(counts.read(), [1, 2, 3], mask)
        }
    }

    @MainActor
    func testAuthenticatedPaginationRejectsWrongPageMalformedSeedAndExcludedRowsWithoutAdvancing() async {
        let first = AuthFixture.page(purity: "nsfw", last: 2, seed: "seed01")
        let wrongPage = AuthFixture.page(["bbbbbb"], purity: "nsfw", current: 1, last: 2, seed: "seed02")
        let malformed = AuthFixture.page(["bbbbbb"], purity: "nsfw", current: 2, last: 2, seed: "seed02\n")
        let excludedDuplicate = AuthFixture.page(["aaaaaa"], purity: "sketchy", current: 2, last: 2, seed: "seed02")
        let unknown = AuthFixture.page(["bbbbbb"], purity: "unknown", current: 2, last: 2, seed: "seed02")
        let correct = AuthFixture.page(["cccccc"], purity: "nsfw", current: 2, last: 2, seed: "seed02")
        let api = AuthQueueAPI([.success(first), .success(wrongPage), .success(malformed),
                                .success(excludedDuplicate), .success(unknown), .success(correct)])
        let store = FeedStore(api: api, seedGenerator: { "init01" })
        await store.reload(query: "", kind: .random, filters: SearchFilters(purity: .nsfw),
                           access: APIAccess(apiKey: offlineAPIKey, allowsSensitive: true))
        for error in [WallhavenAPIError.invalidResponse, .invalidResponse, .unsafeContent, .unsafeContent] {
            await store.loadMore()
            XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa"])
            XCTAssertEqual(store.apiError, error)
            XCTAssertEqual(store.pageRevision, 1)
            XCTAssertTrue(store.hasMore)
        }
        await store.loadMore()
        XCTAssertEqual(store.wallpapers.map(\.id), ["aaaaaa", "cccccc"])
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.hasMore)
        let calls = await api.recordedCalls()
        XCTAssertEqual(calls.map(\.page), [1, 2, 2, 2, 2, 2])
        XCTAssertEqual(calls.map(\.seed), ["init01", "seed01", "seed01", "seed01", "seed01", "seed01"])
    }

    @MainActor
    func testAccessOrPurityChangeClearsSensitiveDataEvenWhenReloadFails() async {
        let allowed = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
        let transitions: [(APIAccess, PurityFilter)] = [
            (.publicOnly, .sfw), // Removed key with safe filters.
            (.publicOnly, .all), // Removed key while a restricted filter is still selected.
            (APIAccess(apiKey: offlineAPIKey), .all), // Gate disabled, otherwise unchanged.
            (APIAccess(apiKey: replacementAPIKey, allowsSensitive: true), .all), // Replaced key alone.
            (allowed, .sfw) // Purity changed without changing the access snapshot.
        ]
        for (access, purity) in transitions {
            let api = AuthQueueAPI([.success(AuthFixture.page(purity: "nsfw")), .failure(.offline)])
            let store = FeedStore(api: api)
            await store.reload(query: "same", kind: .latest, filters: SearchFilters(purity: .all), access: allowed)
            XCTAssertEqual(store.wallpapers.count, 1)
            await store.reload(query: "same", kind: .latest, filters: SearchFilters(purity: purity), access: access)
            XCTAssertTrue(store.wallpapers.isEmpty)
            XCTAssertEqual(store.total, 0)
            XCTAssertFalse(store.isLoading)
            XCTAssertNotNil(store.errorMessage)
        }
    }

    @MainActor
    func testFeedRejectsUnauthorizedModesBeforeCallingMockAndRejectsMismatchedPayloads() async {
        let api = AuthQueueAPI([.success(AuthFixture.page(purity: "nsfw"))])
        let store = FeedStore(api: api)
        await store.reload(query: "", kind: .latest, filters: SearchFilters(purity: .all))
        XCTAssertEqual(store.errorMessage, WallhavenAPIError.missingAPIKey.errorDescription)
        await store.reload(query: "", kind: .latest, filters: SearchFilters(purity: .all),
                           access: APIAccess(apiKey: offlineAPIKey))
        XCTAssertEqual(store.errorMessage, WallhavenAPIError.sensitiveAccessDisabled.errorDescription)
        let calls = await api.recordedCalls()
        XCTAssertTrue(calls.isEmpty)
        await store.reload(query: "", kind: .latest, filters: SearchFilters(),
                           access: APIAccess(apiKey: offlineAPIKey, allowsSensitive: true))
        XCTAssertEqual(store.errorMessage, WallhavenAPIError.unsafeContent.errorDescription)
        XCTAssertTrue(store.wallpapers.isEmpty)
    }

    @MainActor
    func testLateAuthenticatedPageCannotRepopulateAfterSafeReload() async {
        let api = AuthControlledAPI()
        let store = FeedStore(api: api)
        let access = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
        let initial = Task {
            await store.reload(query: "restricted", kind: .latest, filters: SearchFilters(purity: .nsfw), access: access)
        }
        await api.waitUntilRequested("restricted")
        await api.resolve("restricted", page: AuthFixture.page(purity: "nsfw", last: 2))
        await initial.value
        XCTAssertEqual(store.wallpapers.count, 1)
        let oldPage = Task { await store.loadMore() }
        await api.waitUntilRequested("restricted")
        let safeReload = Task { await store.reload(query: "safe", kind: .latest, filters: SearchFilters()) }
        await api.waitUntilRequested("safe")
        XCTAssertTrue(store.wallpapers.isEmpty) // Cleared before the safe request completes.
        XCTAssertEqual(store.total, 0)
        await api.resolve("restricted", page: AuthFixture.page(["bbbbbb"], purity: "nsfw", current: 2, last: 2))
        await oldPage.value
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertTrue(store.isLoading) // The stale task cannot clear a newer task's loading state.
        await api.resolve("safe", page: AuthFixture.page(["cccccc"]))
        await safeReload.value
        XCTAssertEqual(store.wallpapers.map(\.id), ["cccccc"])
        XCTAssertNil(store.errorMessage)
    }

    @MainActor
    func testExplicitAccessClearInvalidatesPendingResponseWithoutReload() async {
        let api = AuthControlledAPI()
        let store = FeedStore(api: api)
        let task = Task {
            await store.reload(query: "restricted", kind: .latest, filters: SearchFilters(purity: .all),
                               access: APIAccess(apiKey: offlineAPIKey, allowsSensitive: true))
        }
        await api.waitUntilRequested("restricted")
        store.clearForAccessChange()
        await store.loadMore() // Clearing drops the old configuration; cannot request more under old credentials.
        await api.resolve("restricted", page: AuthFixture.page(purity: "nsfw"))
        await task.value
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertEqual(store.total, 0)
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.errorMessage)
    }

    @MainActor
    func testFavoritesKeepSensitiveMetadataWhenAccessIsRemovedAndPermitRemoval() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("favorites.json")
        let safe = AuthFixture.wallpaper()
        let sketchy = AuthFixture.wallpaper("bbbbbb", purity: "sketchy")
        let sensitive = AuthFixture.wallpaper("cccccc", purity: "nsfw")
        let allowed = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
        let store = FavoritesStore(fileURL: file)
        store.toggle(safe)
        let originalData = try Data(contentsOf: file)
        for access in [APIAccess.publicOnly, APIAccess(allowsSensitive: true), APIAccess(apiKey: offlineAPIKey)] {
            store.toggle(sensitive, access: access)
            XCTAssertFalse(store.contains(sensitive))
            XCTAssertEqual(try Data(contentsOf: file), originalData)
        }
        store.toggle(sketchy, access: allowed)
        store.toggle(sensitive, access: allowed)
        XCTAssertNil(store.errorMessage)
        let archive = try Data(contentsOf: file)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: archive) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertFalse(String(decoding: archive, as: UTF8.self).contains(offlineAPIKey))
        let restored = FavoritesStore(fileURL: file) // No key is needed to preserve an existing library.
        XCTAssertEqual(restored.wallpapers.map(\.id), ["cccccc", "bbbbbb", "aaaaaa"])
        XCTAssertEqual(restored.wallpapers.filter { APIAccess.publicOnly.canView($0) }.map(\.id), ["aaaaaa"])
        restored.toggle(sensitive) // Removal is allowed even after key removal.
        XCTAssertFalse(restored.contains(sensitive))
        XCTAssertNil(restored.errorMessage)
        XCTAssertEqual(FavoritesStore(fileURL: file).wallpapers.map(\.id), ["bbbbbb", "aaaaaa"])
    }

    @MainActor
    func testUnknownFavoriteArchiveIsProtectedAndFailedWritesDoNotDropSensitiveEntries() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("favorites.json")
        let allowed = APIAccess(apiKey: offlineAPIKey, allowsSensitive: true)
        let sensitive = AuthFixture.wallpaper(purity: "nsfw")
        let unknown = AuthFixture.wallpaper("bbbbbb", purity: "unknown")
        let store = FavoritesStore(fileURL: file)
        store.toggle(unknown, access: allowed)
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        store.toggle(sensitive, access: allowed)
        let validData = try Data(contentsOf: file)
        let failed = FavoritesStore(fileURL: file, writeData: { _, _ in throw CocoaError(.fileWriteNoPermission) })
        failed.toggle(sensitive)
        XCTAssertEqual(failed.wallpapers, [sensitive])
        XCTAssertNotNil(failed.errorMessage)
        XCTAssertEqual(try Data(contentsOf: file), validData)
        let unknownData = try AuthFixture.archiveData([unknown])
        try unknownData.write(to: file, options: .atomic)
        let protected = FavoritesStore(fileURL: file)
        XCTAssertNotNil(protected.errorMessage)
        protected.toggle(sensitive, access: allowed)
        protected.removeAll()
        XCTAssertEqual(try Data(contentsOf: file), unknownData)
        // The earlier store also detects a changed-on-disk archive before writing.
        store.toggle(sensitive)
        XCTAssertEqual(store.wallpapers, [sensitive])
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(try Data(contentsOf: file), unknownData)
    }
}

private enum AuthFixture {
    static let settingsData = Data(#"{"data":{"thumb_size":"large","per_page":"24","purity":["nsfw"],"categories":["general"]}}"#.utf8)

    static func wallpaper(_ id: String = "aaaaaa", purity: String = "sfw") -> Wallpaper {
        let image = URL(string: "https://fixtures.invalid/metadata/\(id).jpg")!
        return Wallpaper(id: id, url: URL(string: "https://fixtures.invalid/source/\(id)")!,
            path: image, thumbs: WallpaperThumbs(large: image, original: image, small: image), purity: purity)
    }

    static func page(_ ids: [String] = ["aaaaaa"], purity: String = "sfw",
                     current: Int = 1, last: Int = 1, seed: String? = nil) -> SearchPage {
        SearchPage(data: ids.map { wallpaper($0, purity: purity) },
                   meta: PageMeta(currentPage: current, lastPage: last, total: max(ids.count, last * 24), seed: seed))
    }

    static func searchData(_ page: SearchPage, perPageAsString: Bool = false) throws -> Data {
        var meta: [String: Any] = ["current_page": page.meta.currentPage, "last_page": page.meta.lastPage,
                                  "per_page": page.meta.perPage, "total": page.meta.total]
        if perPageAsString { meta["per_page"] = String(page.meta.perPage) }
        if let seed = page.meta.seed { meta["seed"] = seed }
        let objects = try page.data.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        return try JSONSerialization.data(withJSONObject: ["data": objects, "meta": meta])
    }

    static func detailData(_ wallpaper: Wallpaper) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(wallpaper))
        return try JSONSerialization.data(withJSONObject: ["data": object])
    }

    static func archiveData(_ wallpapers: [Wallpaper]) throws -> Data {
        let objects = try wallpapers.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        return try JSONSerialization.data(withJSONObject: ["version": 1, "wallpapers": objects])
    }

    static func response(_ request: URLRequest, status: Int = 200,
                         headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"].merging(headers) { _, new in new })!
    }
}

private func expectAPIError(_ expected: WallhavenAPIError, file: StaticString = #filePath, line: UInt = #line,
                            operation: () async throws -> Void) async {
    do {
        try await operation()
        XCTFail("Expected an API error", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? WallhavenAPIError, expected, file: file, line: line)
    }
}

private final class KeyTestBox<Value>: @unchecked Sendable {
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

private final class AuthStubProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    static let handlers = KeyTestBox<[String: Handler]>([:])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let id = request.value(forHTTPHeaderField: "X-Qibi-Auth-Test-ID"),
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

private final class AuthHTTPHarness {
    let api: WallhavenAPI
    private let identifier = UUID().uuidString
    private let session: URLSession

    init(limiter: APIRequestLimiter = APIRequestLimiter(), handler: @escaping AuthStubProtocol.Handler) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuthStubProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Qibi-Auth-Test-ID": identifier]
        session = URLSession(configuration: configuration)
        api = WallhavenAPI(session: session, rateLimiter: limiter)
        let id = identifier
        AuthStubProtocol.handlers.update { $0[id] = handler }
    }
    deinit {
        session.invalidateAndCancel()
        let id = identifier
        AuthStubProtocol.handlers.update { $0.removeValue(forKey: id) }
    }
}

private actor AuthQueueAPI: WallhavenServing {
    struct Call: Sendable {
        let page: Int
        let seed: String?
        let filters: SearchFilters
        let access: APIAccess
    }
    private var results: [Result<SearchPage, WallhavenAPIError>]
    private var calls: [Call] = []
    init(_ results: [Result<SearchPage, WallhavenAPIError>]) { self.results = results }
    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage {
        calls.append(Call(page: page, seed: seed, filters: filters, access: access))
        guard !results.isEmpty else { throw WallhavenAPIError.invalidResponse }
        return try results.removeFirst().get()
    }
    func detail(id: String, access: APIAccess) async throws -> Wallpaper { throw WallhavenAPIError.notFound }
    func recordedCalls() -> [Call] { calls }
}

/// Test-only storage: never invokes the real Keychain or reads external credentials.
@MainActor
private final class AuthMemoryKeyStore: APIKeySecureStore {
    private var key: String?
    init(key: String?) { self.key = key }
    func readKey() throws -> String? { key }
    func saveKey(_ key: String) throws { self.key = key }
    func deleteKey() throws { key = nil }
}

/// Non-cooperative completion deliberately exercises generation checks after authorization changes.
private actor AuthControlledAPI: WallhavenServing {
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
