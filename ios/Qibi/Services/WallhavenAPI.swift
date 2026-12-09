import Foundation

protocol WallhavenServing: Sendable {
    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess) async throws -> SearchPage
    func detail(id: String, access: APIAccess) async throws -> Wallpaper
}

enum WallhavenAPIError: Error, LocalizedError, Equatable, Sendable {
    case invalidParameters, invalidResponse, invalidData, unsafeContent
    case missingAPIKey, sensitiveAccessDisabled, invalidAPIKeyFormat
    case unauthorized, forbidden, notFound, timedOut, offline, networkFailure
    case httpStatus(Int)
    case rateLimited(retryAfter: Int)

    var errorDescription: String? {
        switch self {
        case .invalidParameters: return "搜索参数无效，请调整后重试。"
        case .invalidResponse: return "服务器响应异常，请稍后重试。"
        case .invalidData: return "壁纸数据暂时无法解析，请稍后重试。"
        case .unsafeContent: return "返回内容与所选筛选或当前访问授权不符，已阻止展示。"
        case .missingAPIKey: return "访问所选内容需要先保存有效的 Wallhaven API Key。"
        case .sensitiveAccessDisabled: return "敏感内容访问尚未开启，请先确认年龄与当地法律要求。"
        case .invalidAPIKeyFormat: return "API Key 格式无效，请检查后重新保存。"
        case .unauthorized: return "API Key 缺失、无效、已过期或无权访问，请检查或更换。"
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

/// Shared by search, detail AND key validation, including different default API instances.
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
    private let redirectDelegate = APIHTTPSRedirectDelegate()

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
            #if DEBUG && targetEnvironment(simulator)
            if PresentationFixture.enabled { configuration.protocolClasses = [PresentationFixtureProtocol.self] }
            #endif
            self.session = URLSession(configuration: configuration,
                                      delegate: APIHTTPSRedirectDelegate(), delegateQueue: nil)
        }
    }

    /// Pure, synchronous URL construction; literal '+' tag operators are percent encoded.
    static func buildSearchURL(query: String, kind: FeedKind, filters: SearchFilters,
                               page: Int = 1, seed: String? = nil) throws -> URL {
        guard page > 0 else { throw WallhavenAPIError.invalidParameters }
        var items = [URLQueryItem(name: "categories", value: filters.category.apiValue),
                     URLQueryItem(name: "purity", value: filters.purity.apiValue),
                     URLQueryItem(name: "sorting", value: kind.apiValue),
                     URLQueryItem(name: "order", value: kind == .random ? "desc" : filters.order.rawValue),
                     URLQueryItem(name: "page", value: String(page))]
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if kind == .toplist { items.append(URLQueryItem(name: "topRange", value: filters.topRange.rawValue)) }
        if let minimum = filters.minimum.apiValue { items.append(URLQueryItem(name: "atleast", value: minimum)) }
        if let ratio = filters.ratio.apiValue { items.append(URLQueryItem(name: "ratios", value: ratio)) }
        if kind == .random, let seed {
            guard Wallpaper.isValidID(seed) else { throw WallhavenAPIError.invalidParameters }
            items.append(URLQueryItem(name: "seed", value: seed))
        }
        return try buildURL(path: "/api/v1/search", items: items)
    }

    func search(query: String, kind: FeedKind, filters: SearchFilters,
                page: Int, seed: String?, access: APIAccess = .publicOnly) async throws -> SearchPage {
        let key = try Self.validatedAPIKey(access.apiKey)
        if filters.purity.requiresSensitiveAccess {
            guard key != nil else { throw WallhavenAPIError.missingAPIKey }
            guard access.canAccessSensitive else { throw WallhavenAPIError.sensitiveAccessDisabled }
        }
        let url = try Self.buildSearchURL(query: query, kind: kind, filters: filters, page: page, seed: seed)
        let result = try await fetch(url, as: SearchPage.self, apiKey: key)
        guard result.meta.currentPage == page else { throw WallhavenAPIError.invalidResponse }
        guard result.data.allSatisfy({ filters.purity.includes($0.purity) && access.canView($0) }) else {
            throw WallhavenAPIError.unsafeContent
        }
        return result
    }

    func detail(id: String, access: APIAccess = .publicOnly) async throws -> Wallpaper {
        guard Wallpaper.isValidID(id) else { throw WallhavenAPIError.invalidParameters }
        let url = try Self.buildURL(path: "/api/v1/w/\(id)", items: [])
        let result = try await fetch(url, as: DetailResponse.self, apiKey: access.apiKey).data
        guard result.id == id else { throw WallhavenAPIError.invalidResponse }
        // Detail endpoints do not honor search purity; validate authorization on the payload.
        guard access.canView(result) else { throw WallhavenAPIError.unsafeContent }
        return result
    }

    /// Validates only account settings, never downloads a listing or adopts account defaults.
    func validateAPIKey(_ key: String) async throws {
        let url = try Self.buildURL(path: "/api/v1/settings", items: [])
        _ = try await fetch(url, as: AccountSettingsResponse.self, apiKey: key)
    }

    private struct DetailResponse: Decodable { let data: Wallpaper }

    private struct AccountSettingsResponse: Decodable {
        let data: Settings

        struct Settings: Decodable {
            private enum CodingKeys: String, CodingKey {
                case thumbSize = "thumb_size", perPage = "per_page", purity, categories
            }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                let thumbSize = try values.decode(String.self, forKey: .thumbSize)
                let perPage: Int?
                if let number = try? values.decode(Int.self, forKey: .perPage) {
                    perPage = number
                } else {
                    perPage = Int(try values.decode(String.self, forKey: .perPage))
                }
                let purity = try values.decode([String].self, forKey: .purity)
                let categories = try values.decode([String].self, forKey: .categories)
                guard ["large", "orig", "original", "small"].contains(thumbSize),
                      let perPage, (1...1_000).contains(perPage),
                      purity.allSatisfy({ PurityFilter.all.includes($0) }),
                      categories.allSatisfy({ ["general", "anime", "people"].contains($0) }) else {
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                            debugDescription: "账户设置响应无效。"))
                }
            }
        }
    }

    private static func validatedAPIKey(_ key: String?) throws -> String? {
        guard let key else { return nil }
        do { return try APIKeyFormat.normalize(key) }
        catch { throw WallhavenAPIError.invalidAPIKeyFormat }
    }

    private static func buildURL(path: String, items: [URLQueryItem]) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "wallhaven.cc"
        components.path = path
        components.queryItems = items.isEmpty ? nil : items
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw WallhavenAPIError.invalidParameters }
        return url
    }

    private func fetch<T: Decodable>(_ url: URL, as type: T.Type, apiKey: String? = nil) async throws -> T {
        try Task.checkCancellation()
        guard Self.isAllowedAPIURL(url) else { throw WallhavenAPIError.invalidParameters }
        let key = try Self.validatedAPIKey(apiKey)
        try await rateLimiter.reserve()
        try Task.checkCancellation()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Qibi/1.3.4 (Unofficial Wallhaven client)", forHTTPHeaderField: "User-Agent")
        if let key { request.setValue(key, forHTTPHeaderField: "X-API-Key") }
        do {
            // A task delegate also enforces this rule on injected sessions used by tests.
            let (data, response) = try await session.data(for: request, delegate: redirectDelegate)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse,
                  let finalURL = http.url, Self.isAllowedAPIURL(finalURL), finalURL == url else {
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

    static func isAllowedAPIURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "wallhaven.cc",
              url.port == nil || url.port == 443, url.user == nil, url.password == nil,
              url.fragment == nil, url.path.hasPrefix("/api/v1/"),
              !url.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            return false
        }
        // Defense in depth: credential query parameters are never accepted, even internally.
        let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map {
            $0.name.lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
        } ?? []
        return !names.contains("apikey") && !names.contains("xapikey")
    }
}

final class APIHTTPSRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Reject ALL redirects, including same-origin API redirects, before headers can escape.
        completionHandler(nil)
    }
}
