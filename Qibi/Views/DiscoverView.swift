import SwiftUI

struct DiscoverView: View {
    @StateObject private var feed = FeedStore()
    @EnvironmentObject private var access: AccessStore
    @State private var draftQuery = ""
    @State private var query = ""
    @State private var kind: FeedKind = .latest
    @State private var filters = SearchFilters()
    @State private var showsFilters = false
    @FocusState private var searchFocused: Bool

    private let suggestions = [("自然", "nature"), ("星空", "space"), ("极简", "minimalism"),
                               ("动漫", "anime"), ("城市", "city"), ("海岸", "sea")]
    private var requestID: String {
        [query, kind.rawValue, filters.category.rawValue, filters.minimum.rawValue,
         filters.ratio.rawValue, filters.purity.rawValue, access.revision.uuidString]
            .joined(separator: "\u{001F}")
    }

    private var visibleWallpapers: [Wallpaper] {
        let policy = access.snapshot
        return feed.wallpapers.filter { policy.canView($0) && filters.purity.includes($0.purity) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                introduction
                searchField
                suggestionChips
                Picker("浏览排序", selection: $kind) {
                    ForEach(FeedKind.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                if let notice = access.authorizationNotice {
                    InlineNotice(message: notice, symbol: "lock.shield")
                }
                resultsHeader
                results
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 30)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(QibiTheme.canvas)
        .navigationTitle("栖壁")
        .navigationBarTitleDisplayMode(.large)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsFilters = true } label: {
                    Image(systemName: filters.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(filters.isActive ? "筛选，已启用" : "筛选壁纸")
            }
        }
        .sheet(isPresented: $showsFilters) {
            FiltersView(filters: filters) { filters = $0 }
        }
        .task(id: requestID) { await refresh() }
        .refreshable { await refresh() }
    }

    private var introduction: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("给屏幕，留一处风景。")
                    .font(.title3.weight(.semibold))
                Text("发现好壁纸 · 收藏小美好")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "mountain.2.fill")
                .font(.system(size: 29, weight: .light))
                .foregroundStyle(QibiTheme.accent)
                .frame(width: 60, height: 60)
                .background(QibiTheme.mint.opacity(0.3), in: RoundedRectangle(cornerRadius: 20))
                .accessibilityHidden(true)
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索关键词，如 nature", text: $draftQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit(submitSearch)
                .accessibilityLabel("搜索壁纸")
            if !draftQuery.isEmpty {
                Button {
                    draftQuery = ""
                    query = ""
                    searchFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("清除搜索")
            }
            Button("搜索", action: submitSearch)
                .font(.subheadline.weight(.semibold))
        }
        .padding(14)
        .background(QibiTheme.surface, in: RoundedRectangle(cornerRadius: 17))
    }

    private var suggestionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(suggestions.indices, id: \.self) { index in
                    Button {
                        draftQuery = suggestions[index].1
                        submitSearch()
                    } label: {
                        Text(suggestions[index].0)
                            .font(.subheadline)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .foregroundStyle(query == suggestions[index].1 ? QibiTheme.accent : .secondary)
                            .background(query == suggestions[index].1 ? QibiTheme.mint.opacity(0.3) : QibiTheme.surface,
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .contentMargins(.trailing, 2)
    }

    private var resultsHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(query.isEmpty ? kind.title + "发现" : "搜索结果")
                    .font(.headline)
                if filters.isActive {
                    Text([filters.category.title, filters.minimum.title, filters.ratio.title, filters.purity.title].joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(QibiTheme.accent)
                        .lineLimit(2)
                } else {
                    Text(query.isEmpty ? "公开图库 · 适合日常浏览" : "原站标签多为英文，英文关键词更容易找到结果")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if feed.isLoading && !visibleWallpapers.isEmpty {
                ProgressView().controlSize(.small)
            } else if kind == .random && query.isEmpty {
                Button {
                    Task { await refresh() }
                } label: {
                    Label("换一批", systemImage: "shuffle").font(.caption.weight(.medium))
                }
            } else if feed.total > 0 {
                Text("\(feed.total.formatted()) 张")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var results: some View {
        if visibleWallpapers.isEmpty && feed.isLoading {
            VStack(spacing: 16) {
                ProgressView()
                Text("正在寻找风景…").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        } else if visibleWallpapers.isEmpty, let error = feed.errorMessage {
            ContentUnavailableView {
                Label("暂时没连上图库", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("重新加载") { Task { await refresh() } }.buttonStyle(.borderedProminent)
            }
        } else if visibleWallpapers.isEmpty {
            ContentUnavailableView {
                Label("还没有找到这处风景", systemImage: "magnifyingglass")
            } description: {
                Text("试试英文关键词，或放宽分类、比例和分辨率。")
            } actions: {
                Button("重置搜索与筛选") {
                    query = ""
                    draftQuery = ""
                    filters = SearchFilters()
                }
                .buttonStyle(.bordered)
            }
        } else {
            if let error = feed.errorMessage {
                InlineNotice(message: error)
                Button("重试当前请求") { Task { await paginate() } }
                    .font(.subheadline)
            }
            WallpaperGrid(wallpapers: visibleWallpapers)
            if feed.hasMore {
                Button {
                    Task { await paginate() }
                } label: {
                    HStack(spacing: 10) {
                        if feed.isLoading { ProgressView().controlSize(.small) }
                        Text(feed.isLoading ? "正在加载…" : "加载更多风景")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
                .disabled(feed.isLoading)
            } else {
                Text("已看到最后一张 · 下拉可刷新")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
            }
        }
    }

    private func submitSearch() {
        let normalized = draftQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchFocused = false
        if normalized == query {
            Task { await refresh() }
        } else {
            query = normalized
        }
    }

    private func refresh() async {
        let revision = access.revision
        let snapshot = access.snapshot
        var effectiveFilters = filters
        if !snapshot.canAccessSensitive { effectiveFilters.purity = .sfw }
        // Public browsing remains available without sending a saved or revoked key.
        let requestAccess = effectiveFilters.purity.requiresSensitiveAccess ? snapshot : .publicOnly
        await feed.reload(query: query, kind: kind, filters: effectiveFilters, access: requestAccess)
        if !Task.isCancelled && requestAccess.hasAPIKey {
            access.reportAuthorizationFailure(feed.apiError, for: revision)
        }
    }

    private func paginate() async {
        let revision = access.revision
        let restricted = filters.purity.requiresSensitiveAccess && access.snapshot.canAccessSensitive
        await feed.loadMore()
        if !Task.isCancelled && restricted {
            access.reportAuthorizationFailure(feed.apiError, for: revision)
        }
    }
}
