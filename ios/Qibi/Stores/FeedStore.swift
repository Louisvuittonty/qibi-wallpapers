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

    private struct Configuration {
        let query: String
        let kind: FeedKind
        let filters: SearchFilters
        let access: APIAccess
        var seed: String?
    }

    init(api: any WallhavenServing = WallhavenAPI.shared,
         seedGenerator: @escaping () -> String = {
             String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6))
         }) {
        self.api = api
        self.seedGenerator = seedGenerator
    }

    func reload(query: String, kind: FeedKind, filters: SearchFilters,
                access: APIAccess = .publicOnly) async {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectionChanged = configuration.map {
            $0.access != access || $0.filters != filters || $0.kind != kind || $0.query != normalizedQuery
        } ?? false
        requestTask?.cancel()
        generation = UUID()
        if selectionChanged {
            // Old results must not masquerade as results for a different search/filter.
            // Clear before suspending so failed and late responses cannot retain them.
            wallpapers = []
            total = 0
        }
        configuration = Configuration(query: normalizedQuery,
                                      kind: kind, filters: filters, access: access,
                                      seed: kind == .random ? seedGenerator() : nil)
        nextPage = 1
        pageRevision = 0
        replacing = true
        hasMore = true
        // Same-access/filter retries may keep the previous successful list until success.
        await fetchPage(generation: generation)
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
        let page = nextPage
        let shouldReplace = replacing
        isLoading = true
        apiError = nil
        errorMessage = nil
        let api = api
        let task = Task<SearchPage, Error> {
            try Task.checkCancellation()
            if config.filters.purity.requiresSensitiveAccess {
                guard config.access.hasAPIKey else { throw WallhavenAPIError.missingAPIKey }
                guard config.access.canAccessSensitive else { throw WallhavenAPIError.sensitiveAccessDisabled }
            }
            let result = try await api.search(query: config.query, kind: config.kind,
                                              filters: config.filters, page: page, seed: config.seed,
                                              access: config.access)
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
                config.filters.purity.includes($0.purity) && config.access.canView($0)
            }) else { throw WallhavenAPIError.unsafeContent }
            if config.kind == .random, let receivedSeed = response.meta.seed {
                guard Wallpaper.isValidID(receivedSeed),
                      shouldReplace || receivedSeed == config.seed else {
                    throw WallhavenAPIError.invalidResponse
                }
                configuration?.seed = receivedSeed
            }
            // The first request already contains a seed, so even an omitted response seed is stable.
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
