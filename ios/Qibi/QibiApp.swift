import Combine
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
    @StateObject private var favorites = QibiApp.makeFavoritesStore()
    @StateObject private var access = QibiApp.makeAccessStore()
    @AppStorage("appearance") private var appearance = 0

    @MainActor private static func makeFavoritesStore() -> FavoritesStore {
        #if DEBUG && targetEnvironment(simulator)
        if PresentationFixture.exercisesFavoritesBatch { return PresentationFixture.favoriteBatchStore() }
        #endif
        return FavoritesStore()
    }

    @MainActor private static func makeAccessStore() -> AccessStore {
        #if DEBUG && targetEnvironment(simulator)
        if PresentationFixture.authorizedPreview { return PresentationFixture.authorizedAccessStore() }
        if PresentationFixture.exercisesFavoritesBatch { return PresentationFixture.guestAccessStore() }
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
    @State private var nativeSearchPresented = false
    @State private var nativeSearchKeyboardVisible = false
    @State private var pendingNativeSearch: String?
    // A dock presentation hint only; never changes the result or the path.
    @State private var nativeInteractiveReturnID: UUID?
    @StateObject private var searchNavigation = SearchResultNavigation()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var searchResult: CollectionBrowsingSession? { searchNavigation.result }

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
            #if DEBUG && targetEnvironment(simulator)
            .overlay(alignment: .bottomLeading) {
                if PresentationFixture.observesSearchReturn { searchLifecycleProbe }
            }
            #endif
            .onChange(of: access.revision) { _, revision in
                homeFeed.discardStaleAuthorization(keeping: revision)
                if searchResult?.authorizationRevision != revision { discardSearchResult() }
                pendingNativeSearch = nil
                nativeInteractiveReturnID = nil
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
        // The tab/navigation hosts must not change identity when a result opens
        // or finishes popping. Only the landing content may attach/remove its
        // search provider; never swap the root TabView or NavigationStack.
        nativeTabHost
            .tabViewSearchActivation(.automatic)
    }

    @available(iOS 26.0, *)
    private var nativeTabHost: some View {
        TabView(selection: nativeSelection) {
            ForEach(QibiRootTab.allCases, id: \.self) { tab in
                Tab(tab.title, systemImage: tab.symbol, value: NativeSelection.root(tab)) {
                    rootStack(for: tab)
                }
                .accessibilityIdentifier("navigation.tab.\(tab.rawValue)")
            }
            Tab(value: NativeSelection.search, role: .search) {
                searchStack(usesNativeDock: true)
            }
            .accessibilityIdentifier("navigation.search")
        }
        .tabViewStyle(.tabBarOnly)
        .tabBarMinimizeBehavior(.never)
    }

    private var nativeSelection: Binding<NativeSelection> {
        Binding(get: { showsSearch ? .search : .root(selectedTab) }, set: { selection in
            switch selection {
            case .root(let tab):
                activateRoot(tab)
            case .search:
                // Reselect the retained tab without focusing the input.
                showsSearch = true
            }
        })
    }

    private var nativeSearchDraft: Binding<String> {
        Binding(get: { searchResult == nil ? searchDraft : "" }, set: { value in
            // UIKit can write a final empty value while tearing down the search
            // controller. Never replace the committed query during that phase.
            guard showsSearch, searchResult == nil, pendingNativeSearch == nil else { return }
            searchDraft = value
        })
    }

    private var nativeSearchPresentation: Binding<Bool> {
        Binding(get: { nativeSearchPresented }, set: { value in
            guard showsSearch, searchResult == nil, !value || pendingNativeSearch == nil else { return }
            nativeSearchPresented = value
        })
    }

    private var fallbackTabs: some View {
        TabView(selection: nativeSelection) {
            ForEach(QibiRootTab.allCases, id: \.self) { tab in
                rootStack(for: tab, usesFallbackDock: true)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(NativeSelection.root(tab))
            }
            searchStack(usesNativeDock: false)
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(NativeSelection.search)
        }
        .toolbar(.hidden, for: .tabBar)
    }

    private var searchNavigationPath: Binding<[SearchResultRoute]> {
        Binding(get: { searchNavigation.path }, set: { path in
            // Keep the result/feed alive until the actual UIKit completion. The
            // dock can preview the landing independently of this path mutation.
            searchNavigation.acceptPath(path)
        })
    }

    private func searchStack(usesNativeDock: Bool) -> some View {
        NavigationStack(path: searchNavigationPath) {
            searchLanding(usesNativeDock: usesNativeDock)
                .background {
                    SearchLandingReturnCompletion(requestedID: { [navigation = searchNavigation] in
                        navigation.path.isEmpty ? navigation.shortcutReturnID : nil
                    }, onLanded: completeSearchShortcut)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                }
                .navigationDestination(for: SearchResultRoute.self) { route in
                    searchDestination(route, usesNativeDock: usesNativeDock)
                }
                .toolbar(.hidden, for: .navigationBar)
                .toolbar(usesNativeDock ? .automatic : .hidden, for: .tabBar)
        }
        .id(access.revision)
    }

    @ViewBuilder private func searchDestination(_ route: SearchResultRoute, usesNativeDock: Bool) -> some View {
        switch route {
        case .results(let resultID):
            if let result = searchResult, result.id == resultID,
               result.authorizationRevision == access.revision {
                WallpaperCollectionView(title: result.query, query: result.query, style: .search,
                                        session: result, isActive: showsSearch, backFromSearch: closeSearchResults)
                    .background {
                        SearchInteractiveBack(isActive: showsSearch,
                                              returnRequested: { [navigation = searchNavigation] in
                                                  navigation.result?.id == resultID && navigation.path.isEmpty
                                                      && navigation.shortcutReturnID == nil
                                              }) { didPop, source in
                            guard searchNavigation.shortcutReturnID == nil else { return }
                            searchReturnFinished(resultID, didPop: didPop, source: source)
                        } onInteractiveDockChange: { visible in
                            if usesNativeDock { previewNativeSearchDock(visible, for: resultID) }
                        }
                        .frame(width: 0, height: 0)
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !usesNativeDock { floatingDock }
                    }
                    .id(result.id)
            }
        case .detail(let resultID, let wallpaper, let purity):
            if let result = searchResult, result.id == resultID, result.isValid,
               result.authorizationRevision == access.revision {
                WallpaperDetailView(wallpaper: wallpaper, relatedPurity: purity) {
                    closeSearchFromDetail(route)
                }
            }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private var searchLifecycleProbe: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(searchNavigation.returnProof)
                .accessibilityIdentifier("search.returnProof")
            Text("route=\(searchNavigation.path.count);retained=\(searchResult == nil ? 0 : 1);search=\(showsSearch ? 1 : 0);editing=\(nativeSearchPresented ? 1 : 0)")
                .accessibilityIdentifier("search.stateProof")
            if PresentationFixture.exercisesSearchReturn {
                Text(SearchEdgeDockProbe.last)
                    .accessibilityIdentifier("search.edgeDockMotion")
            }
        }
        .font(.system(size: 5))
        .allowsHitTesting(false)
    }
    #endif

    @ViewBuilder private func searchLanding(usesNativeDock: Bool) -> some View {
        if #available(iOS 26.0, *), usesNativeDock {
            // Results keep the full native dock at rest. Preview the same native
            // field during a real side swipe without discarding the result.
            if searchResult == nil || nativeInteractiveReturnID == searchResult?.id {
                searchLandingContent(usesNativeDock: true)
                    .searchable(text: nativeSearchDraft, isPresented: nativeSearchPresentation, prompt: Text("搜索"))
                    .onSubmit(of: .search) { endNativeSearchThenSubmit(searchDraft) }
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                        if showsSearch { nativeSearchKeyboardVisible = true }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                        nativeSearchKeyboardVisible = false
                    }
                    .onChange(of: nativeSearchSubmissionReady) { _, ready in
                        if ready { commitPendingNativeSearch() }
                    }
            } else {
                searchLandingContent(usesNativeDock: true)
            }
        } else {
            searchLandingContent(usesNativeDock: false)
        }
    }

    private func searchLandingContent(usesNativeDock: Bool) -> some View {
        WallpaperSearchView(draft: $searchDraft, historyJSON: $searchHistory,
                            usesNativeDock: usesNativeDock,
                            isActive: showsSearch && searchResult == nil,
                            submit: submitSearch, close: leaveSearch)
    }

    private var nativeSearchSubmissionReady: Bool {
        pendingNativeSearch != nil && !nativeSearchPresented && !nativeSearchKeyboardVisible
    }

    private func endNativeSearchThenSubmit(_ value: String) {
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard showsSearch, searchResult == nil, pendingNativeSearch == nil, !query.isEmpty else { return }
        // Keep landing and its provider installed while the system dismisses search.
        // Pushing in that same update can leave the navigation bar revealed by
        // dismissal on the result. Own the submitted word independently of the
        // field and wait for the keyboard to finish (if present) and a view update.
        pendingNativeSearch = query
        nativeSearchPresented = false
    }

    private func commitPendingNativeSearch() {
        guard showsSearch, searchResult == nil, nativeSearchSubmissionReady,
              let query = pendingNativeSearch else { return }
        pendingNativeSearch = nil
        showSearchResults(query)
    }

    private func submitSearch(_ value: String) {
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard showsSearch, searchResult == nil, pendingNativeSearch == nil, !query.isEmpty else { return }
        if nativeSearchPresented || nativeSearchKeyboardVisible {
            endNativeSearchThenSubmit(query)
        } else {
            showSearchResults(query)
        }
    }

    private func showSearchResults(_ query: String) {
        if let updated = WallpaperSearchHistory.record(query, in: searchHistory) { searchHistory = updated }
        searchDraft = query
        searchNavigation.show(CollectionBrowsingSession(query: query, authorizationRevision: access.revision))
    }

    private func closeSearchResults() {
        mountLandingDockForReturn()
        animateSearchReturn { searchNavigation.requestReturn() }
    }

    private func closeSearchFromDetail(_ route: SearchResultRoute) {
        guard showsSearch, searchNavigation.path.last == route,
              searchResult?.authorizationRevision == access.revision else { return }
        mountLandingDockForReturn()
        // The interactive edge swipe mounts the dock and only pops on the next
        // main-queue turn, so SwiftUI commits the landing's provider first.
        // A programmatic shortcut must do the same, otherwise the pop and the
        // provider install land in one transaction and the dock never adopts.
        DispatchQueue.main.async {
            guard showsSearch, searchNavigation.path.last == route else { return }
            animateSearchReturn { searchNavigation.requestReturnFromDetail(route) }
        }
    }

    /// Re-mount the landing's provider before the pop animates, so the dock is
    /// already laid out when the landing slides back in. Without this the field
    /// is only created after the transition completes, which reads as a snap.
    private func mountLandingDockForReturn() {
        guard #available(iOS 26.0, *), showsSearch, let id = searchResult?.id,
              searchResult?.authorizationRevision == access.revision else { return }
        nativeInteractiveReturnID = id
    }

    private func completeSearchShortcut(_ id: UUID) {
        guard searchNavigation.shortcutReturnID == id, searchNavigation.path.isEmpty,
              searchResult?.authorizationRevision == access.revision else { return }
        searchReturnFinished(id, didPop: true, source: "detail-shortcut,removed=1")
    }

    private func animateSearchReturn(_ pop: () -> Void) {
        nativeSearchPresented = false
        // Do not release the destination while its pop transition is underway.
        #if DEBUG && targetEnvironment(simulator)
        if PresentationFixture.usesNonanimatedSearchReturn {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { pop() }
            return
        }
        #endif
        withAnimation(reduceMotion ? nil : .default) { pop() }
    }

    private func previewNativeSearchDock(_ visible: Bool, for id: UUID) {
        if visible {
            guard showsSearch, searchResult?.id == id, searchResult?.authorizationRevision == access.revision else { return }
            nativeInteractiveReturnID = id
        } else if nativeInteractiveReturnID == id {
            nativeInteractiveReturnID = nil
        }
    }

    private func searchReturnFinished(_ id: UUID, didPop: Bool, source: String) {
        guard searchResult?.id == id else { return }
        #if DEBUG && targetEnvironment(simulator)
        searchNavigation.noteNativeReturn(of: id, didPop: didPop, source: source)
        #endif
        if !didPop {
            previewNativeSearchDock(false, for: id)
            searchNavigation.restoreCancelledReturn(of: id)
            return
        }
        // Leave the coordinator's completion callback before invalidating the
        // retained result/feed and rearming only the landing search configuration.
        // Neither the root TabView nor the NavigationStack is replaced here.
        DispatchQueue.main.async {
            guard searchResult?.id == id else { return }
            nativeSearchPresented = false
            searchDraft = ""
            searchNavigation.finishReturn(of: id)
            previewNativeSearchDock(false, for: id)
        }
    }

    private func discardSearchResult() { searchNavigation.discard() }

    private func leaveSearch() { activateRoot(selectedTab) }

    private func activateRoot(_ tab: QibiRootTab) {
        if showsSearch {
            // Changing roots is not the search screen's explicit back action.
            showsSearch = false
            pendingNativeSearch = nil
            nativeInteractiveReturnID = nil
            nativeSearchKeyboardVisible = false
            nativeSearchPresented = false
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
