import Foundation

protocol WallhavenServing: Sendable {
    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?) async throws -> SearchPage
    func detail(id: String) async throws -> Wallpaper
}

enum WallhavenAPIError: Error, LocalizedError, Equatable, Sendable {
    case invalidParameters, invalidResponse, invalidData, unsafeContent
    case unauthorized, forbidden, notFound, timedOut, offline, networkFailure
    case httpStatus(Int)
    case rateLimited(retryAfter: Int)

    var errorDescription: String? {
        switch self {
        case .invalidParameters: return "搜索参数无效，请调整后重试。"
        case .invalidResponse: return "服务器响应异常，请稍后重试。"
        case .invalidData: return "壁纸数据暂时无法解析，请稍后重试。"
        case .unsafeContent: return "该内容未被标记为安全壁纸，栖壁仅展示 SFW 内容。"
        case .unauthorized: return "此内容需要访问授权，栖壁仅提供无需账户的 SFW 壁纸。"
        case .forbidden: return "Wallhaven 暂时拒绝访问，请稍后重试。"
        case .notFound: return "该壁纸已被移除或不存在。"
        case .timedOut: return "请求超时，请检查网络后重试。"
        case .offline: return "网络不可用，请连接网络后重试。"
        case .networkFailure: return "暂时无法连接 Wallhaven，请稍后重试。"
        case .httpStatus(let code):
            return code >= 500 ? "Wallhaven 服务暂时不可用（\(code)），请稍后重试。"
                : "请求未成功（\(code)），请稍后重试。"
        case .rateLimited(let seconds):
            return "请求过于频繁，请在 \(seconds) 秒后重试（每分钟最多 45 次）。"
        }
    }
}

/// Shared by search AND detail, including different default API instances.
/// Never automatically retries, rotates hosts, or bypasses a server cooldown.
actor APIRequestLimiter {
    static let shared = APIRequestLimiter()
    private var starts: [Date] = []
    private var blockedUntil: Date?
    private let now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    func reserve() throws {
        let instant = now()
        if let blockedUntil, blockedUntil > instant {
            throw WallhavenAPIError.rateLimited(retryAfter: Self.seconds(blockedUntil.timeIntervalSince(instant)))
        }
        starts.removeAll { instant.timeIntervalSince($0) >= 60 }
        if starts.count >= 45, let earliest = starts.first {
            throw WallhavenAPIError.rateLimited(retryAfter: Self.seconds(60 - instant.timeIntervalSince(earliest)))
        }
        starts.append(instant)
    }

    func coolDown(seconds: Int) {
        let until = now().addingTimeInterval(TimeInterval(max(1, seconds)))
        blockedUntil = max(blockedUntil ?? until, until)
    }

    private static func seconds(_ interval: TimeInterval) -> Int {
        guard interval < Double(Int.max) else { return Int.max }
        return max(1, Int(ceil(interval)))
    }
}

actor WallhavenAPI: WallhavenServing {
    static let shared = WallhavenAPI()
    private let session: URLSession
    private let rateLimiter: APIRequestLimiter

    init(session: URLSession? = nil, rateLimiter: APIRequestLimiter = .shared) {
        self.rateLimiter = rateLimiter
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 45
            configuration.waitsForConnectivity = false
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration,
                                      delegate: APIHTTPSRedirectDelegate(), delegateQueue: nil)
        }
    }

    /// Pure, synchronous URL construction; literal '+' tag operators are percent encoded.
    static func buildSearchURL(query: String, kind: FeedKind, filters: SearchFilters,
                               page: Int = 1, seed: String? = nil) throws -> URL {
        guard page > 0 else { throw WallhavenAPIError.invalidParameters }
        var items = [URLQueryItem(name: "categories", value: filters.category.apiValue),
                     URLQueryItem(name: "purity", value: "100"),
                     URLQueryItem(name: "sorting", value: kind.apiValue),
                     URLQueryItem(name: "order", value: "desc"),
                     URLQueryItem(name: "page", value: String(page))]
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if kind == .popular { items.append(URLQueryItem(name: "topRange", value: "1M")) }
        if let minimum = filters.minimum.apiValue { items.append(URLQueryItem(name: "atleast", value: minimum)) }
        if let ratio = filters.ratio.apiValue { items.append(URLQueryItem(name: "ratios", value: ratio)) }
        if kind == .random, let seed {
            guard Wallpaper.isValidID(seed) else { throw WallhavenAPIError.invalidParameters }
            items.append(URLQueryItem(name: "seed", value: seed))
        }
        return try buildURL(path: "/api/v1/search", items: items)
    }

    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?) async throws -> SearchPage {
        let url = try Self.buildSearchURL(query: query, kind: kind, filters: filters, page: page, seed: seed)
        let result = try await fetch(url, as: SearchPage.self)
        guard result.meta.currentPage == page else { throw WallhavenAPIError.invalidResponse }
        guard result.data.allSatisfy(\.isSFW) else { throw WallhavenAPIError.unsafeContent }
        return result
    }

    func detail(id: String) async throws -> Wallpaper {
        guard Wallpaper.isValidID(id) else { throw WallhavenAPIError.invalidParameters }
        let url = try Self.buildURL(path: "/api/v1/w/\(id)", items: [URLQueryItem(name: "purity", value: "100")])
        let result = try await fetch(url, as: DetailResponse.self).data
        guard result.id == id else { throw WallhavenAPIError.invalidResponse }
        // Detail endpoints can ignore search filters; enforce purity on the payload too.
        guard result.isSFW else { throw WallhavenAPIError.unsafeContent }
        return result
    }

    private struct DetailResponse: Decodable { let data: Wallpaper }

    private static func buildURL(path: String, items: [URLQueryItem]) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "wallhaven.cc"
        components.path = path
        components.queryItems = items
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw WallhavenAPIError.invalidParameters }
        return url
    }

    private func fetch<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        try Task.checkCancellation()
        try await rateLimiter.reserve()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Qibi/1.0 (Unofficial Wallhaven SFW client)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse,
                  let finalURL = http.url, Self.isAllowedAPIURL(finalURL) else {
                throw WallhavenAPIError.invalidResponse
            }
            switch http.statusCode {
            case 200...299: break
            case 401: throw WallhavenAPIError.unauthorized
            case 403: throw WallhavenAPIError.forbidden
            case 404: throw WallhavenAPIError.notFound
            case 429:
                let seconds = Self.retryAfterSeconds(http.value(forHTTPHeaderField: "Retry-After"))
                await rateLimiter.coolDown(seconds: seconds)
                throw WallhavenAPIError.rateLimited(retryAfter: seconds)
            default: throw WallhavenAPIError.httpStatus(http.statusCode)
            }
            let mime = http.mimeType?.lowercased() ?? ""
            guard (mime == "application/json" || mime.hasSuffix("+json")),
                  !data.isEmpty, data.count <= 4 * 1_024 * 1_024 else {
                throw WallhavenAPIError.invalidResponse
            }
            do { return try JSONDecoder().decode(type, from: data) }
            catch { throw WallhavenAPIError.invalidData }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as WallhavenAPIError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw WallhavenAPIError.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
                 .internationalRoamingOff, .callIsActive: throw WallhavenAPIError.offline
            default: throw WallhavenAPIError.networkFailure
            }
        } catch {
            throw WallhavenAPIError.networkFailure
        }
    }

    static func retryAfterSeconds(_ value: String?, now: Date = Date()) -> Int {
        guard let value else { return 60 }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let seconds = Int(text), seconds >= 0 { return max(1, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: text) {
            let interval = ceil(date.timeIntervalSince(now))
            if interval >= Double(Int.max) { return Int.max }
            return max(1, Int(interval))
        }
        return 60
    }

    fileprivate static func isAllowedAPIURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "wallhaven.cc"
            && (url.port == nil || url.port == 443) && url.user == nil && url.password == nil
            && url.path.hasPrefix("/api/v1/")
    }
}

private final class APIHTTPSRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Reject HTTPS downgrades and off-site/challenge redirects BEFORE following them.
        guard let url = request.url, WallhavenAPI.isAllowedAPIURL(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
