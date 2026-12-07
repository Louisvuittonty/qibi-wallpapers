import SwiftUI

@MainActor
struct DiscoverView: View {
    @StateObject private var feed = FeedStore()
    @EnvironmentObject private var access: AccessStore
    @State private var draftQuery = ""
    @State private var query = ""
    // These are preferences only; authorization and API keys never live in UserDefaults.
    // AppStorage survives RootView's .id(access.revision) privacy reset and cold launches.
    @AppStorage("discover.sort") private var kind: FeedKind = .latest
    @AppStorage("discover.category") private var categoryRaw = WallpaperCategory.all.rawValue
    @AppStorage("discover.minimum") private var minimumRaw = MinimumResolution.any.rawValue
    @AppStorage("discover.ratio") private var ratioRaw = AspectRatioFilter.any.rawValue
    @AppStorage("discover.purity") private var purityRaw = PurityFilter.sfw.rawValue
    @State private var activeFeedRequestID: String?
    @State private var imageRetryEpoch = 0
    @State private var showsFilters = false
    @FocusState private var searchFocused: Bool

    private let suggestions = [("自然", "nature"), ("星空", "space"), ("极简", "minimalism"),
                               ("动漫", "anime"), ("城市", "city"), ("海岸", "sea")]
    /// Remember intent separately from the temporarily permitted, effective filter.
    private var preferredFilters: SearchFilters {
        SearchFilters(category: WallpaperCategory(rawValue: categoryRaw) ?? .all,
                      minimum: MinimumResolution(rawValue: minimumRaw) ?? .any,
                      ratio: AspectRatioFilter(rawValue: ratioRaw) ?? .any,
                      purity: PurityFilter(rawValue: purityRaw) ?? .sfw)
    }

    private var filters: SearchFilters {
        var effective = preferredFilters
        if !access.snapshot.canAccessSensitive { effective.purity = .sfw }
        return effective
    }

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
                .accessibilityIdentifier("discover.sort")
                purityControl
                if let notice = access.authorizationNotice {
                    InlineNotice(message: notice, symbol: "lock.shield")
                }
                if preferredFilters.purity.requiresSensitiveAccess && !access.snapshot.canAccessSensitive {
                    InlineNotice(message: "已记住“\(preferredFilters.purity.title)”。当前仅显示 SFW；敏感内容授权恢复后会自动使用记住的分级，无需重新选择。", symbol: "lock.shield")
                        .accessibilityIdentifier("discover.pendingPurity")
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
        .background { QibiCanvas() }
        .navigationTitle("栖壁")
        .navigationBarTitleDisplayMode(.large)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsFilters = true } label: {
                    Image(systemName: filters.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(filters.isActive ? "筛选，已启用" : "筛选壁纸")
                .accessibilityIdentifier("discover.filters")
            }
        }
        .sheet(isPresented: $showsFilters) {
            // Pass remembered intent, not the temporary SFW fallback. Applying other
            // filters while access is restoring must not overwrite the remembered purity.
            FiltersView(filters: preferredFilters, apply: rememberFilters)
        }
        .environment(\.qibiImageRetryEpoch, imageRetryEpoch)
        .task(id: requestID) { await refresh() }
        .refreshable {
            imageRetryEpoch &+= 1
            await refresh()
        }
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
                .accessibilityHidden(true)
            TextField("搜索关键词，如 nature", text: $draftQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit(submitSearch)
                .accessibilityLabel("搜索壁纸")
                .accessibilityIdentifier("discover.searchField")
            if !draftQuery.isEmpty {
                Button {
                    draftQuery = ""
                    query = ""
                    searchFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("清除搜索")
                .accessibilityIdentifier("discover.clearSearch")
            }
            Button("搜索", action: submitSearch)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("discover.submitSearch")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .qibiGlass(cornerRadius: 22)
    }

    private var suggestionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            QibiGlassControls {
                HStack(spacing: 8) {
                    ForEach(suggestions.indices, id: \.self) { index in
                        let selected = query == suggestions[index].1
                        Button {
                            draftQuery = suggestions[index].1
                            submitSearch()
                        } label: {
                            HStack(spacing: 5) {
                                if selected { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                                Text(suggestions[index].0).font(.subheadline.weight(selected ? .semibold : .regular))
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 15)
                            .frame(minHeight: 44)
                            .qibiGlass(cornerRadius: 24, tint: selected ? QibiTheme.mint.opacity(0.5) : nil,
                                       interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("discover.suggestion.\(suggestions[index].1)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .contentMargins(.trailing, 2)
    }

    private var purityControl: some View {
        Button { showsFilters = true } label: {
            HStack(spacing: 8) {
                Image(systemName: filters.purity.requiresSensitiveAccess ? "line.3.horizontal.decrease" : "checkmark.shield")
                    .foregroundStyle(QibiTheme.accent)
                Text(filters.purity.title).font(.subheadline.weight(.medium))
                Spacer(minLength: 4)
                Text("筛选").font(.caption)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .qibiGlass(cornerRadius: 24, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("当前内容分级：\(filters.purity.title)，更改筛选")
        .accessibilityIdentifier("discover.purity")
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
            let responseError = feed.apiError == .invalidData || feed.apiError == .invalidResponse
            ContentUnavailableView {
                Label(responseError ? "无法读取图库数据" : "暂时无法加载图库",
                      systemImage: responseError ? "doc.badge.exclamationmark" : "exclamationmark.circle")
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
                    rememberFilters(SearchFilters())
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

    private func rememberFilters(_ selection: SearchFilters) {
        categoryRaw = selection.category.rawValue
        minimumRaw = selection.minimum.rawValue
        ratioRaw = selection.ratio.rawValue
        purityRaw = selection.purity.rawValue
    }

    private func refresh() async {
        guard !Task.isCancelled else { return }
        let revision = access.revision
        let snapshot = access.snapshot
        var effectiveFilters = preferredFilters
        if !snapshot.canAccessSensitive { effectiveFilters.purity = .sfw }
        // Never persist this temporary SFW fallback over the user's explicit preference.
        activeFeedRequestID = requestID
        // Public browsing remains available without sending a saved or revoked key.
        let requestAccess = effectiveFilters.purity.requiresSensitiveAccess ? snapshot : .publicOnly
        await feed.reload(query: query, kind: kind, filters: effectiveFilters, access: requestAccess)
        if !Task.isCancelled && requestAccess.hasAPIKey {
            access.reportAuthorizationFailure(feed.apiError, for: revision)
        }
    }

    private func paginate() async {
        guard !Task.isCancelled else { return }
        // A tap racing an authorization/filter change must not reuse the previous request.
        guard activeFeedRequestID == requestID else { await refresh(); return }
        let revision = access.revision
        let restricted = filters.purity.requiresSensitiveAccess && access.snapshot.canAccessSensitive
        await feed.loadMore()
        if !Task.isCancelled && restricted {
            access.reportAuthorizationFailure(feed.apiError, for: revision)
        }
    }
}
