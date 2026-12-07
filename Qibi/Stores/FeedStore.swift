import Foundation
import Combine

@MainActor
final class FeedStore: ObservableObject {
    @Published private(set) var wallpapers: [Wallpaper] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var hasMore = true
    @Published private(set) var total = 0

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
        var seed: String?
    }

    init(api: any WallhavenServing = WallhavenAPI.shared,
         seedGenerator: @escaping () -> String = {
             String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6))
         }) {
        self.api = api
        self.seedGenerator = seedGenerator
    }

    func reload(query: String, kind: FeedKind, filters: SearchFilters) async {
        requestTask?.cancel()
        generation = UUID()
        configuration = Configuration(query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                                      kind: kind, filters: filters,
                                      seed: kind == .random ? seedGenerator() : nil)
        nextPage = 1
        replacing = true
        hasMore = true
        // Keep the previous successful list and total until a replacement actually succeeds.
        await fetchPage(generation: generation)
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
        errorMessage = nil
        let api = api
        let task = Task<SearchPage, Error> {
            try Task.checkCancellation()
            let result = try await api.search(query: config.query, kind: config.kind,
                                              filters: config.filters, page: page, seed: config.seed)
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
            guard response.data.allSatisfy(\.isSFW) else { throw WallhavenAPIError.unsafeContent }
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
            replacing = false
            hasMore = response.meta.currentPage < response.meta.lastPage && !response.data.isEmpty
            if page < Int.max { nextPage = page + 1 } else { hasMore = false }
        } catch {
            guard token == generation else { return }
            if error is CancellationError || Task.isCancelled
                || (error as? URLError)?.code == .cancelled { return }
            errorMessage = (error as? WallhavenAPIError)?.errorDescription ?? "加载失败，请稍后重试。"
            // Do not advance nextPage or replace existing data on a failure.
        }
    }
}
