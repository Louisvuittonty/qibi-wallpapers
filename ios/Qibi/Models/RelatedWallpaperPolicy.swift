import Foundation

/// Related is the official like: catalogue, not a tag-based fallback or a hot subset.
/// Its scope is the current grant, not the source wallpaper's single purity tier.
/// Guest/key-only sessions remain public SFW; only an existing sensitive grant widens it.
enum RelatedWallpaperPolicy {
    static func request(origin: Wallpaper, access: APIAccess,
                        authorizationRevision: UUID) -> FeedStore.Request? {
        guard Wallpaper.isValidID(origin.id), access.canView(origin) else { return nil }
        let filters = SearchFilters(purity: access.canAccessSensitive ? .all : .sfw)
        return FeedStore.Request(query: "like:\(origin.id)", kind: .favorites,
                                 filters: filters,
                                 access: filters.purity.requiresSensitiveAccess ? access : .publicOnly,
                                 authorizationRevision: authorizationRevision)
    }

    static func visibleWallpapers(_ wallpapers: [Wallpaper], originID: String,
                                  request: FeedStore.Request, access: APIAccess,
                                  isBlocked: (String) -> Bool) -> [Wallpaper] {
        var seen: Set<String> = [originID]
        return wallpapers.filter {
            request.filters.purity.includes($0.purity) && access.canView($0)
                && !isBlocked($0.id) && seen.insert($0.id).inserted
        }
    }

    /// Pages containing only the source, duplicates or blocked rows are not exhaustion.
    /// Advance by accepted API pages, never by the visible/unique result count.
    static func nextPageTrigger(pageRevision: Int, hasMore: Bool,
                                hasError: Bool, attempted: Bool,
                                isExpanded: Bool, nearFooter: Bool) -> Int? {
        guard attempted, isExpanded, nearFooter, hasMore, !hasError else { return nil }
        return pageRevision
    }
}
