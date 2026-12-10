#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

/// Opt-in, offline visual regression data. No credentials, files or production
/// responses are changed. The device archive does not contain this code.
enum PresentationFixture {
    static let enabled = ProcessInfo.processInfo.arguments.contains("--qibi-test-presentation")
    static let holdsOriginal = ProcessInfo.processInfo.arguments.contains("--qibi-test-hold-original")
    static let exercisesFeedContinuity = ProcessInfo.processInfo.arguments.contains("--qibi-test-feed-continuity")
    static let exercisesHomePager = ProcessInfo.processInfo.arguments.contains("--qibi-test-home-pager")
    static let exercisesSearchReturn = ProcessInfo.processInfo.arguments.contains("--qibi-test-search-return")
    static let exercisesFavoritesBatch = enabled && ProcessInfo.processInfo.arguments.contains("--qibi-test-favorites-batch")
    // Observe lifecycle without changing the search data, page timing, or masks.
    static let observesSearchReturn = exercisesSearchReturn || ProcessInfo.processInfo.arguments.contains("--qibi-test-search-lifecycle")
    static let usesNonanimatedSearchReturn = ProcessInfo.processInfo.arguments.contains("--qibi-test-nonanimated-search-return")
    static let exercisesRelatedScope = ProcessInfo.processInfo.arguments.contains("--qibi-test-related-scope")
    static let exercisesHomeMotion = ProcessInfo.processInfo.arguments.contains("--qibi-test-home-motion")
    static let exercisesPreviewProgress = enabled && ProcessInfo.processInfo.arguments.contains("--qibi-test-preview-progress")
    static let host = "qibi-ui-fixture.invalid"
    static let authorizedPreview = enabled && ProcessInfo.processInfo.arguments.contains("--qibi-test-authorized-preview")
    static var authorizedRelatedPreview: Bool { authorizedPreview && exercisesRelatedScope }
    static let exercisesSafeRelatedScope = authorizedRelatedPreview && ProcessInfo.processInfo.arguments.contains("--qibi-test-safe-related-scope")
    // Sentinel for the offline URLProtocol only; this is not a Wallhaven credential.
    static let testCredential = "OfflinePreviewFixtureNotARealKey"
    private static let homeStarts = HomeStarts()

    @MainActor private final class FixtureKeyStore: APIKeySecureStore {
        private var key: String?
        init(key: String? = testCredential) { self.key = key }
        func readKey() -> String? { key }
        func saveKey(_ key: String) { self.key = key }
        func deleteKey() { key = nil }
    }

    @MainActor static func authorizedAccessStore() -> AccessStore {
        let grant = RememberedAccess(keyFingerprint: APIKeyFingerprint.make(for: testCredential),
                                     isKeyVerified: true, sensitiveConsent: true)
        return AccessStore(secureStore: FixtureKeyStore(), preferences: MemoryAccessPreferences(rememberedAccess: grant))
    }

    @MainActor static func guestAccessStore() -> AccessStore {
        AccessStore(secureStore: FixtureKeyStore(key: nil), preferences: MemoryAccessPreferences())
    }

    @MainActor static func favoriteBatchStore() -> FavoritesStore {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("QibiFavoritesBatch-\(UUID().uuidString).json")
        let store = FavoritesStore(fileURL: file)
        let grant = APIAccess(apiKey: testCredential, allowsSensitive: true)
        for index in [8002, 8001, 2] { store.toggle(wallpaper(index), access: grant) }
        return store
    }

    @MainActor static func favoriteBatchOriginal(for url: URL) throws -> URL {
        guard ["qa0002", "qa8001", "qa8002"].contains(url.deletingPathExtension().lastPathComponent),
              url.path.hasPrefix("/original/"), let jpeg = image(for: url).jpegData(compressionQuality: 0.88) else {
            throw ImagePipelineError.invalidImage
        }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try jpeg.write(to: file, options: .atomic)
        return file
    }

    static func purity(of index: Int) -> String {
        switch index {
        case 8001: return "sketchy"
        case 8002, 8003: return "nsfw"
        default: return "sfw"
        }
    }

    /// Distinct results make an accidental page-one fetch observable in the real UI.
    private final class HomeStarts: @unchecked Sendable {
        private var count: [String: Int] = [:]
        private let lock = NSLock()

        func datasetIndex(sorting: String, page: Int) -> Int {
            lock.lock()
            defer { lock.unlock() }
            if page == 1 { count[sorting, default: 0] += 1 }
            if exercisesHomePager {
                let base = ["date_added": 200, "hot": 600][sorting] ?? 1000
                return (count[sorting] ?? 0) > 1 ? base + 2000 : base
            }
            return (count[sorting] ?? 0) > 1 ? 800 : 200
        }
    }

    private static let searchStarts = SearchStarts()

    private final class SearchStarts: @unchecked Sendable {
        private var pages: [(page: Int, filtered: Bool)] = []
        private let lock = NSLock()

        func start(page: Int, filtered: Bool) -> Int {
            lock.lock()
            defer { lock.unlock() }
            pages.append((page, filtered))
            let starts = pages.filter { $0.filtered == filtered && $0.page == 1 }.count
            return (filtered ? 700 : 500) + (starts <= 1 ? 0 : 2000)
        }

        var summary: String {
            lock.lock()
            defer { lock.unlock() }
            func describe(_ rows: [(page: Int, filtered: Bool)]) -> String {
                rows.map { String($0.page) }.joined(separator: ",")
            }
            return "filtered=\(describe(pages.filter { $0.filtered }));all=\(describe(pages))"
        }
    }

    static var searchRequestSummary: String { searchStarts.summary }

    static func retainedSearchPage(categories: String, page: Int) -> ([Wallpaper], [String: Any]) {
        let base = searchStarts.start(page: page, filtered: categories != "111")
        let offset = base + (page - 1) * 12
        return ((offset..<(offset + 12)).map(wallpaper),
                ["current_page": page, "last_page": 2, "per_page": 12, "total": 24])
    }

    static func continuityPage(query: String, sorting: String, page: Int) -> ([Wallpaper], [String: Any]) {
        let isHome = query.isEmpty
        let base = isHome ? homeStarts.datasetIndex(sorting: sorting, page: page) : 500
        let pageSize = 12
        let offset = base + max(0, min(3, page - 1)) * pageSize
        var rows = (offset..<(offset + pageSize)).map(wallpaper)
        var meta: [String: Any] = ["current_page": page, "last_page": 4, "per_page": pageSize,
                                   "total": pageSize * 4]
        if isHome, sorting == "random" {
            // Replay Wallhaven's HTTP 200 with a different valid seed on every page.
            meta["seed"] = String(format: "sd%04d", page)
            if page == 2 { rows[0] = wallpaper(base) } // one duplicate from page one
        }
        return (rows, meta)
    }

    static func relatedScopePage(items: [URLQueryItem], header: String?) throws -> ([Wallpaper], [String: Any]) {
        func value(_ name: String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        guard let rawPage = value("page"), let page = Int(rawPage), (1...2).contains(page),
              let sorting = value("sorting"), value("order") == "desc" else {
            throw URLError(.badServerResponse)
        }
        let mask = value("purity")
        let publicSafe = mask == "100" && header == nil
        let explicitAll = !exercisesSafeRelatedScope && mask == "111" && header == testCredential
        let queries = items.filter { $0.name == "q" }
        guard queries.count <= 1, queries.allSatisfy({ $0.value != nil }) else {
            throw URLError(.badServerResponse)
        }
        let query = queries.first?.value ?? ""
        let pages: [[Int]]
        switch (query, sorting) {
        case ("", "date_added") where publicSafe:
            // Home may start a public request before AccessStore restores the grant.
            pages = [[1]]
        case ("", "date_added") where explicitAll:
            pages = [[1, 8001, 8002]]
        case ("like:qa0001", "favorites") where exercisesSafeRelatedScope && publicSafe:
            pages = [[1, 10], [11]]   // Source + safe-only related; page two must stay public too.
        case ("like:qa0001", "favorites") where explicitAll:
            pages = [[1, 0, 8001, 8002], [8003]]   // Same SFW origin; only selection changes the scope.
        case ("like:qa0010", "favorites") where exercisesSafeRelatedScope && publicSafe:
            pages = [[10, 20]]
        case ("nature", "favorites") where publicSafe:
            pages = [[30]]
        case ("like:qa0030", "favorites") where publicSafe:
            pages = [[30, 31]]
        default:
            throw URLError(.badServerResponse)
        }
        guard page <= pages.count else { throw URLError(.badServerResponse) }
        return (pages[page - 1].map(wallpaper), ["current_page": page, "last_page": pages.count,
            "per_page": pages[0].count, "total": pages.reduce(0) { $0 + $1.count }])
    }

    static func authorizedRandomPage(mask: String, page: Int, seed: String?) throws -> ([Wallpaper], [String: Any]) {
        guard mask.count == 3, let bits = Int(mask, radix: 2), (1...7).contains(bits),
              (1...3).contains(page), let seed, seed.utf8.count == 6, Wallpaper.isValidID(seed),
              page == 1 || seed == "ap0001" else { throw URLError(.badServerResponse) }
        let tiers = [(4, "sfw"), (2, "sketchy"), (1, "nsfw")].filter { (bits & $0.0) != 0 }.map { $0.1 }
        let base = [2: 3000, 1: 4000][bits] ?? (5000 + 100 * bits)
        let size = 12
        func row(_ offset: Int) -> Wallpaper { wallpaper(base + offset, purity: tiers[offset % tiers.count]) }
        let offset = (page - 1) * size
        var rows = (offset..<(offset + size)).map(row)
        if page == 2 { rows[0] = row(0) }
        // HTTP 200 with valid but changed response seeds and the authenticated
        // string page size. Each continuation must send the pinned first seed.
        return (rows, ["current_page": page, "last_page": 3, "per_page": String(size),
                       "total": 3 * size, "seed": String(format: "ap%04d", page)])
    }

    static func wallpaper(_ index: Int) -> Wallpaper { wallpaper(index, purity: purity(of: index)) }

    static func wallpaper(_ index: Int, purity: String) -> Wallpaper {
        let id = String(format: "qa%04d", index)
        let path = URL(string: "https://\(host)/original/\(id).jpg")!
        let thumb = URL(string: "https://\(host)/thumb/\(id).jpg")!
        return Wallpaper(id: id, path: path, thumbs: WallpaperThumbs(large: thumb, original: thumb, small: thumb),
                         resolution: index % 3 == 0 ? "1200x1600" : "1600x1000",
                         dimensionX: index % 3 == 0 ? 1200 : 1600,
                         dimensionY: index % 3 == 0 ? 1600 : 1000,
                         category: "general", purity: purity, fileSize: 1_200_000, fileType: "image/jpeg")
    }

    /// Simulates finite download updates only; thumbnails still use image(for:) through the normal preview pipeline.
    @MainActor static func progressPreview(for url: URL, onProgress: (@Sendable (Int) -> Void)?) async throws -> UIImage {
        guard exercisesPreviewProgress, url.scheme == "https", url.host == host, url.path == "/original/qa0000.jpg" else {
            throw ImagePipelineError.invalidImage
        }
        try Task.checkCancellation()
        onProgress?(26)
        try await Task.sleep(for: .seconds(8))   // Leave time for the loading AX frame and screenshot.
        onProgress?(78)
        try await Task.sleep(for: .seconds(5))
        try Task.checkCancellation()

        // qa0000's normal 300x400 thumbnail has warm horizontal bands. The synthetic
        // HD frame is larger and cool-toned, so even the two screenshots show the swap.
        let size = CGSize(width: 1200, height: 1600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.12, green: 0.45, blue: 0.84, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.08, green: 0.67, blue: 0.92, alpha: 1).setFill()
            for x in stride(from: 0, to: 1200, by: 240) {
                context.fill(CGRect(x: CGFloat(x), y: 0, width: 120, height: size.height))
            }
        }
    }

    @MainActor static func image(for url: URL) -> UIImage {
        let index = Int(url.deletingPathExtension().lastPathComponent.dropFirst(2)) ?? 0
        let size = index % 3 == 0 ? CGSize(width: 300, height: 400) : CGSize(width: 400, height: 250)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            for band in 0..<6 {
                let hue = CGFloat((index * 37 + band * 3) % 100) / 100
                UIColor(hue: hue, saturation: 0.42, brightness: 0.35 + CGFloat(band) * 0.09, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: CGFloat(band) * size.height / 6,
                                    width: size.width, height: size.height / 6 + 1))
            }
        }
    }
}

final class PresentationFixtureProtocol: URLProtocol {
    private let stateLock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool {
        // In this opt-in mode intercept the entire fixture session. A mismatched
        // route or header fails locally instead of going out to the network.
        if PresentationFixture.authorizedPreview || PresentationFixture.exercisesPreviewProgress { return true }
        guard let url = request.url, url.host == "wallhaven.cc", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil else { return false }
        return url.path == "/api/v1/search" || url.path.hasPrefix("/api/v1/w/qa")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let encoder = JSONEncoder()
        do {
            let data: Data
            var delay: TimeInterval = 0
            let header = request.value(forHTTPHeaderField: "X-API-Key")
            let authorizedFixture = PresentationFixture.authorizedPreview
            if authorizedFixture || PresentationFixture.exercisesPreviewProgress {
                guard url.host == "wallhaven.cc", url.scheme == "https", request.httpMethod == "GET",
                      header == nil || (authorizedFixture && header == PresentationFixture.testCredential) else {
                    throw URLError(.badURL)
                }
            }
            if authorizedFixture && url.path == "/api/v1/settings" {
                guard header != nil else { throw URLError(.badServerResponse) }
                data = try JSONSerialization.data(withJSONObject: ["data": [
                    "thumb_size": "large", "per_page": 24, "purity": ["sfw"], "categories": ["general"],
                ]])
            } else if url.path == "/api/v1/search" {
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let page = Int(items.first(where: { $0.name == "page" })?.value ?? "1") ?? 1
                let query = items.first(where: { $0.name == "q" })?.value ?? ""
                let sorting = items.first(where: { $0.name == "sorting" })?.value ?? ""
                let payload: ([Wallpaper], [String: Any])
                if PresentationFixture.authorizedRelatedPreview {
                    // Do not fall through to the generic catalogue on a wrong mask, header, or route.
                    payload = try PresentationFixture.relatedScopePage(items: items, header: header)
                } else if authorizedFixture && header != nil && query.isEmpty && sorting == "random" {
                    let mask = items.first(where: { $0.name == "purity" })?.value ?? ""
                    let seed = items.first(where: { $0.name == "seed" })?.value
                    payload = try PresentationFixture.authorizedRandomPage(mask: mask, page: page, seed: seed)
                } else if authorizedFixture && header != nil {
                    let mask = Array(items.first(where: { $0.name == "purity" })?.value ?? "100")
                    guard mask.count == 3 else { throw URLError(.badURL) }
                    let indices = [[0], [8001], [8002, 8003]].enumerated().flatMap { bit, indices in
                        mask[bit] == "1" && page == 1 ? indices : []
                    }
                    let rows = indices.map(PresentationFixture.wallpaper)
                    payload = (rows, ["current_page": page, "last_page": 1,
                                      "per_page": max(1, rows.count), "total": rows.count])
                } else if PresentationFixture.exercisesSearchReturn && query == "nature" {
                    let categories = items.first(where: { $0.name == "categories" })?.value ?? "111"
                    payload = PresentationFixture.retainedSearchPage(categories: categories, page: page)
                } else if PresentationFixture.exercisesFeedContinuity && !query.hasPrefix("like:") {
                    payload = PresentationFixture.continuityPage(query: query, sorting: sorting, page: page)
                } else {
                    let base = query.hasPrefix("like:") ? 100 : 0
                    let offset = base + max(0, min(2, page - 1)) * 24
                    payload = ((offset..<(offset + 24)).map(PresentationFixture.wallpaper),
                               ["current_page": page, "last_page": 2, "per_page": 24, "total": 48])
                }
                if PresentationFixture.exercisesPreviewProgress, query == "like:qa0000", page == 1 {
                    // The preview test must observe an in-flight related request without a visible hint.
                    delay = 16
                }
                let list = try JSONSerialization.jsonObject(with: encoder.encode(payload.0))
                data = try JSONSerialization.data(withJSONObject: ["data": list, "meta": payload.1])
            } else if url.path.hasPrefix("/api/v1/w/qa"), let index = Int(url.lastPathComponent.dropFirst(2)) {
                if authorizedFixture && (8001...8003).contains(index) {
                    guard header == PresentationFixture.testCredential else { throw URLError(.userAuthenticationRequired) }
                    delay = PresentationFixture.exercisesFavoritesBatch ? 0 : 12
                    let rating = index == 8003 ? "unknown" : PresentationFixture.purity(of: index)
                    data = try encoder.encode(["data": PresentationFixture.wallpaper(index, purity: rating)])
                } else {
                    data = try encoder.encode(["data": PresentationFixture.wallpaper(index)])
                }
            } else {
                throw URLError(.badURL)
            }
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                 headerFields: ["Content-Type": "application/json"]) else {
                throw URLError(.badServerResponse)
            }
            if delay == 0 {
                deliver(response, data: data)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.deliver(response, data: data)
                }
            }
        } catch {
            client.urlProtocol(self, didFailWithError: error)
        }
    }

    private func deliver(_ response: HTTPURLResponse, data: Data) {
        guard stateLock.withLock({ !stopped }), let client else { return }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: data)
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() { stateLock.withLock { stopped = true } }
}
#endif
