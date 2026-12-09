import SwiftUI
import UIKit

enum QibiRootTab: Int, CaseIterable {
    case home, discover, favorites, settings

    var title: LocalizedStringKey {
        switch self {
        case .home: "首页"
        case .discover: "发现"
        case .favorites: "收藏"
        case .settings: "设置"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .discover: "sparkles"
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
    @StateObject private var homeFeed = FeedStore()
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
    @State private var searchPath: [WallpaperSearchRoute] = []

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        _selectedTab = State(initialValue: args.contains("--qibi-preview-settings") ? .settings
                             : args.contains("--qibi-preview-discover") ? .discover : .home)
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
                searchPath.removeAll()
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
        .searchToolbarBehavior(searchPath.isEmpty ? .automatic : .minimize)
        .tabBarMinimizeBehavior(.never)
    }

    private var nativeSelection: Binding<NativeSelection> {
        Binding(get: { showsSearch ? .search : .root(selectedTab) }, set: { selection in
            switch selection {
            case .root(let tab):
                selectedTab = tab
                if showsSearch { leaveSearch() }
            case .search:
                // Selecting the role reveals the field but does not focus it.
                showsSearch = true
            }
        })
    }

    private var nativeSearchText: Binding<String> {
        Binding(get: { searchPath.isEmpty ? searchDraft : resultSearchDraft }, set: { text in
            guard showsSearch else { return }
            if searchPath.isEmpty { searchDraft = text } else { resultSearchDraft = text }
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
        NavigationStack(path: $searchPath) {
            WallpaperSearchView(draft: $searchDraft, historyJSON: $searchHistory,
                                usesNativeField: usesNativeField,
                                isNativeFieldActive: showsSearch && searchPath.isEmpty,
                                submit: submitSearch, close: leaveSearch)
                .toolbar(usesNativeField ? .automatic : .hidden, for: .tabBar)
                .navigationDestination(for: WallpaperSearchRoute.self) { route in
                    WallpaperCollectionView(title: route.query, query: route.query, style: .search)
                        .toolbar(usesNativeField ? .automatic : .hidden, for: .tabBar)
                }
        }
        .id(access.revision)
    }

    private func submitSearch(_ value: String) {
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard showsSearch, !query.isEmpty else { return }
        if let updated = WallpaperSearchHistory.record(query, in: searchHistory) { searchHistory = updated }
        // Only a real submit opens/replaces results. Back always leads to the
        // search root with the last submitted term, not another results page.
        searchPath = [WallpaperSearchRoute(query: query)]
        searchDraft = query
        resultSearchDraft = ""
        nativeSearchPresented = false
    }

    private func leaveSearch() {
        showsSearch = false
        nativeSearchPresented = false
        searchPath.removeAll()
        searchDraft = ""
        resultSearchDraft = ""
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
        // Invalidate the three content stacks, not Settings, when access changes.
        .id(tab == .settings ? nil : access.revision)
    }

    @ViewBuilder private func rootPage(for tab: QibiRootTab) -> some View {
        switch tab {
        case .home: HomeView(feed: homeFeed)
        case .discover: ThemedDiscoverView()
        case .favorites: FavoritesView()
        case .settings: SettingsView()
        }
    }

    // Only fallback root pages own this overlay; the native branch never renders it.
    private var floatingDock: some View {
        FloatingNavigationBar(selection: $selectedTab) { showsSearch = true }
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
