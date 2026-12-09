import SwiftUI
import UIKit

enum QibiRootTab: Int, CaseIterable {
    // Keep the surviving destinations' accessibility IDs stable.
    case home = 0, favorites = 2, settings = 3

    var title: LocalizedStringKey {
        switch self {
        case .home: "首页"
        case .favorites: "收藏"
        case .settings: "设置"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .favorites: "heart.fill"
        case .settings: "gearshape.fill"
        }
    }
}

@main
struct QibiApp: App {
    @StateObject private var favorites = FavoritesStore()
    @StateObject private var access = QibiApp.makeAccessStore()
    @AppStorage("appearance") private var appearance = 0

    @MainActor private static func makeAccessStore() -> AccessStore {
        #if DEBUG && targetEnvironment(simulator)
        if PresentationFixture.authorizedPreview { return PresentationFixture.authorizedAccessStore() }
        #endif
        return AccessStore()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(favorites)
                .environmentObject(access)
                .tint(QibiTheme.accent)
                .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
        }
    }
}

@MainActor
private struct RootView: View {
    private enum NativeSelection: Hashable {
        case root(QibiRootTab)
        case search
    }

    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @Environment(\.scenePhase) private var scenePhase
    // The native search tab can suspend or rebuild the Home view hierarchy.
    // Keep its loaded feed at the scene root, separate from search results.
    @StateObject private var homeFeed = HomeFeedShelf()
    @State private var selectedTab: QibiRootTab
    @State private var storageError: String?
    @State private var showsStorageError = false
    @AppStorage("search.history") private var searchHistory = "[]"
    @State private var showsSearch: Bool
    @State private var searchDraft = ""
    // Editing from the minimized results toolbar must not erase the committed
    // query that the search root will show when the user goes back.
    @State private var resultSearchDraft = ""
    @State private var nativeSearchPresented = false
    @State private var searchResult: CollectionBrowsingSession?

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        _selectedTab = State(initialValue: args.contains("--qibi-preview-settings") ? .settings : .home)
        _showsSearch = State(initialValue: args.contains("--qibi-preview-search"))
        #else
        _selectedTab = State(initialValue: .home)
        _showsSearch = State(initialValue: false)
        #endif
    }

    var body: some View {
        tabs
            .onChange(of: access.revision) { _, revision in
                homeFeed.discardStaleAuthorization(keeping: revision)
                if searchResult?.authorizationRevision != revision { discardSearchResult() }
                nativeSearchPresented = false
            }
            .task { await access.restoreSavedAccessIfNeeded() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await access.restoreSavedAccessIfNeeded() } }
            }
            .onAppear { showStorageError(favorites.errorMessage) }
            .onChange(of: favorites.errorMessage) { _, message in showStorageError(message) }
            .alert("收藏存储提示", isPresented: $showsStorageError) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(storageError ?? "暂时无法保存收藏，请检查设备存储空间。")
            }
    }

    @ViewBuilder private var tabs: some View {
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .phone {
            nativeTabs
        } else {
            fallbackTabs
        }
    }

    @available(iOS 26.0, *)
    private var nativeTabs: some View {
        TabView(selection: nativeSelection) {
            ForEach(QibiRootTab.allCases, id: \.self) { tab in
                Tab(tab.title, systemImage: tab.symbol, value: NativeSelection.root(tab)) {
                    rootStack(for: tab)
                }
                .accessibilityIdentifier("navigation.tab.\(tab.rawValue)")
            }
            Tab(value: NativeSelection.search, role: .search) {
                searchStack(usesNativeField: true)
            }
            .accessibilityIdentifier("navigation.search")
        }
        .tabViewStyle(.tabBarOnly)
        .searchable(text: nativeSearchText, isPresented: nativeSearchPresentation, prompt: Text("搜索"))
        .onSubmit(of: .search) { submitSearch(nativeSearchText.wrappedValue) }
        .tabViewSearchActivation(.automatic)
        .searchToolbarBehavior(searchResult == nil ? .automatic : .minimize)
        .tabBarMinimizeBehavior(.never)
    }

    private var nativeSelection: Binding<NativeSelection> {
        Binding(get: { showsSearch ? .search : .root(selectedTab) }, set: { selection in
            switch selection {
            case .root(let tab):
                activateRoot(tab)
            case .search:
                // Selecting the role reveals the field but does not focus it.
                showsSearch = true
            }
        })
    }

    private var nativeSearchText: Binding<String> {
        Binding(get: { searchResult == nil ? searchDraft : resultSearchDraft }, set: { text in
            guard showsSearch else { return }
            if searchResult == nil { searchDraft = text } else { resultSearchDraft = text }
        })
    }

    private var nativeSearchPresentation: Binding<Bool> {
        Binding(get: { nativeSearchPresented }, set: { presented in
            guard showsSearch else { return }
            // Focus can change during the push. It is not a request to pop.
            nativeSearchPresented = presented
        })
    }

    private var fallbackTabs: some View {
        TabView(selection: nativeSelection) {
            ForEach(QibiRootTab.allCases, id: \.self) { tab in
                rootStack(for: tab, usesFallbackDock: true)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(NativeSelection.root(tab))
            }
            searchStack(usesNativeField: false)
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(NativeSelection.search)
        }
        .toolbar(.hidden, for: .tabBar)
    }

    private func searchStack(usesNativeField: Bool) -> some View {
        NavigationStack {
            // Entry and results are two states of one search root. Native
            // keyboard submission must not push a second system header.
            Group {
                if let result = searchResult, result.authorizationRevision == access.revision {
                    WallpaperCollectionView(title: result.query, query: result.query, style: .search,
                                            session: result, isActive: showsSearch, backFromSearch: closeSearchResults)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if !usesNativeField { floatingDock }
                        }
                        .id(result.id)
                } else {
                    WallpaperSearchView(draft: $searchDraft, historyJSON: $searchHistory,
                                        usesNativeField: usesNativeField,
                                        isNativeFieldActive: showsSearch,
                                        submit: submitSearch, close: leaveSearch)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(usesNativeField ? .automatic : .hidden, for: .tabBar)
        }
        .id(access.revision)
    }

    private func submitSearch(_ value: String) {
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard showsSearch, !query.isEmpty else { return }
        // Capture the term before dismissing native editing. An empty field
        // write during dismissal can only affect its own draft, not the route.
        nativeSearchPresented = false
        if let updated = WallpaperSearchHistory.record(query, in: searchHistory) { searchHistory = updated }
        searchDraft = query
        if searchResult?.query != query || searchResult?.authorizationRevision != access.revision {
            discardSearchResult()
            searchResult = CollectionBrowsingSession(query: query, authorizationRevision: access.revision)
        }
        resultSearchDraft = ""
    }

    private func closeSearchResults() {
        nativeSearchPresented = false
        if let route = searchResult { searchDraft = route.query }
        discardSearchResult()
    }

    private func discardSearchResult() {
        let old = searchResult
        searchResult = nil
        old?.discard()
        resultSearchDraft = ""
    }

    private func leaveSearch() { activateRoot(selectedTab) }

    private func activateRoot(_ tab: QibiRootTab) {
        if showsSearch {
            // Changing roots is not the search screen's explicit back action.
            showsSearch = false
            nativeSearchPresented = false
            resultSearchDraft = ""
            searchResult?.suspend()
        }
        selectedTab = tab
    }

    private func rootStack(for tab: QibiRootTab, usesFallbackDock: Bool = false) -> some View {
        NavigationStack {
            if usesFallbackDock {
                rootPage(for: tab)
                    .toolbar(.hidden, for: .tabBar)
                    .overlay(alignment: .bottom) { floatingDock }
            } else {
                rootPage(for: tab)
            }
        }
        // Invalidate content stacks, not Settings, when access changes.
        .id(tab == .settings ? nil : access.revision)
    }

    @ViewBuilder private func rootPage(for tab: QibiRootTab) -> some View {
        switch tab {
        case .home: HomeView(feed: homeFeed)
        case .favorites: FavoritesView()
        case .settings: SettingsView()
        }
    }

    // Only fallback destinations render this dock; all taps share the native selection path.
    private var floatingDock: some View {
        FloatingNavigationBar(selection: Binding(get: { selectedTab }, set: activateRoot),
                              searchSelected: showsSearch) { showsSearch = true }
            .padding(.horizontal, 18)
            .padding(.bottom, 6)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
    }

    private func showStorageError(_ message: String?) {
        guard let message else { return }
        storageError = message
        showsStorageError = true
    }
}
