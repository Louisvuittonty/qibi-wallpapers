import Foundation
import Combine

@MainActor
final class FeedStore: ObservableObject {
    @Published private(set) var wallpapers: [Wallpaper] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    private(set) var apiError: WallhavenAPIError?
    @Published private(set) var hasMore = true
    @Published private(set) var total = 0
    /// Advances for every accepted API page, even when de-duplication adds no new IDs.
    @Published private(set) var pageRevision = 0

    private let api: any WallhavenServing
    private let seedGenerator: () -> String
    private var requestTask: Task<SearchPage, Error>?
    private var generation = UUID()
    private var configuration: Configuration?
    private var nextPage = 1
    private var replacing = true

    struct Request: Equatable {
        let query: String
        let kind: FeedKind
        let filters: SearchFilters
        let access: APIAccess
        let authorizationRevision: UUID?

        init(query: String, kind: FeedKind, filters: SearchFilters,
             access: APIAccess = .publicOnly, authorizationRevision: UUID? = nil) {
            self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
            self.kind = kind
            self.filters = filters
            self.access = access
            self.authorizationRevision = authorizationRevision
        }

        var acceptsPublicRandomSeedDrift: Bool {
            kind == .random && !access.hasAPIKey && filters.purity == .sfw
        }
    }

    private struct Configuration {
        let request: Request
        var seed: String?
    }

    init(api: any WallhavenServing = WallhavenAPI.shared,
         seedGenerator: @escaping () -> String = {
             String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6))
         }) {
        self.api = api
        self.seedGenerator = seedGenerator
    }

    func matches(_ request: Request) -> Bool { configuration?.request == request }

    /// Re-entering Home is not a refresh. Preserve all accepted pages and their seed.
    func loadIfNeeded(_ request: Request) async {
        guard !Task.isCancelled else { return }
        if !matches(request) {
            await reload(request)
        } else if pageRevision == 0 && errorMessage == nil {
            // Recover a cancelled initial request, but don't retry a real failure on re-entry.
            await loadMore()
        }
    }

    func reload(query: String, kind: FeedKind, filters: SearchFilters,
                access: APIAccess = .publicOnly) async {
        await reload(Request(query: query, kind: kind, filters: filters, access: access))
    }

    func reload(_ request: Request) async {
        guard !Task.isCancelled else { return }
        let selectionChanged = configuration.map { $0.request != request } ?? false
        requestTask?.cancel()
        generation = UUID()
        if selectionChanged {
            // Old results must not masquerade as results for a different search/filter.
            // Clear before suspending so failed and late responses cannot retain them.
            wallpapers = []
            total = 0
        }
        configuration = Configuration(request: request,
                                      seed: request.kind == .random ? seedGenerator() : nil)
        nextPage = 1
        pageRevision = 0
        replacing = true
        hasMore = true
        // Same-access/filter retries may keep the previous successful list until success.
        await fetchPage(generation: generation)
    }

    /// Home's scene-owned store outlives its tab; don't keep results across an old grant.
    /// A new request for this revision may already have been installed by the view.
    func discardStaleAuthorization(keeping revision: UUID) {
        guard let configuration, configuration.request.authorizationRevision != revision else { return }
        clearForAccessChange()
    }

    /// Allows a gate/key change to clear visible data immediately, even without a reload.
    func clearForAccessChange() {
        requestTask?.cancel()
        requestTask = nil
        generation = UUID()
        configuration = nil
        wallpapers = []
        total = 0
        nextPage = 1
        pageRevision = 0
        replacing = true
        hasMore = true
        isLoading = false
        apiError = nil
        errorMessage = nil
    }

    func loadMore() async {
        guard !isLoading, hasMore, configuration != nil else { return }
        // If a reload failed, nextPage is still 1 and replacing is still true: this retries it.
        await fetchPage(generation: generation)
    }

    private func fetchPage(generation token: UUID) async {
        guard let config = configuration else { return }
        let request = config.request
        let page = nextPage
        let shouldReplace = replacing
        isLoading = true
        apiError = nil
        errorMessage = nil
        let api = api
        let task = Task<SearchPage, Error> {
            try Task.checkCancellation()
            if request.filters.purity.requiresSensitiveAccess {
                guard request.access.hasAPIKey else { throw WallhavenAPIError.missingAPIKey }
                guard request.access.canAccessSensitive else { throw WallhavenAPIError.sensitiveAccessDisabled }
            }
            let result = try await api.search(query: request.query, kind: request.kind,
                                              filters: request.filters, page: page, seed: config.seed,
                                              access: request.access)
            try Task.checkCancellation()
            return result
        }
        requestTask = task
        defer {
            if token == generation {
                isLoading = false
                requestTask = nil
            }
        }
        do {
            let response = try await withTaskCancellationHandler(operation: {
                try await task.value
            }, onCancel: {
                task.cancel()
            })
            try Task.checkCancellation()
            // Cancellation is cooperative; this token also protects against non-cooperative services.
            guard token == generation else { return }
            guard response.meta.currentPage == page else { throw WallhavenAPIError.invalidResponse }
            guard response.data.allSatisfy({
                request.filters.purity.includes($0.purity) && request.access.canView($0)
            }) else { throw WallhavenAPIError.unsafeContent }
            if request.kind == .random, let receivedSeed = response.meta.seed {
                guard Wallpaper.isValidID(receivedSeed),
                      shouldReplace || receivedSeed == config.seed || request.acceptsPublicRandomSeedDrift else {
                    throw WallhavenAPIError.invalidResponse
                }
                // Public SFW responses can advertise a new seed on each page, even
                // with identical parameters. Keep the first seed and append valid rows.
                // Authenticated pages still require the established seed to match.
                if shouldReplace { configuration?.seed = receivedSeed }
            }
            var combined = shouldReplace ? [] : wallpapers
            var ids = Set(combined.map(\.id))
            for wallpaper in response.data where ids.insert(wallpaper.id).inserted {
                combined.append(wallpaper)
            }
            wallpapers = combined
            total = response.meta.total
            pageRevision &+= 1
            replacing = false
            hasMore = response.meta.currentPage < response.meta.lastPage && !response.data.isEmpty
            if page < Int.max { nextPage = page + 1 } else { hasMore = false }
        } catch {
            guard token == generation else { return }
            if error is CancellationError || Task.isCancelled
                || (error as? URLError)?.code == .cancelled { return }
            apiError = error as? WallhavenAPIError
            errorMessage = apiError?.errorDescription ?? "加载失败，请稍后重试。"
            // Do not advance nextPage or replace existing data on a failure.
        }
    }
}
