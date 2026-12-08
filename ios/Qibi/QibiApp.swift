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
    @StateObject private var access = AccessStore()
    @AppStorage("appearance") private var appearance = 0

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

private struct RootView: View {
    private enum NativeSelection: Hashable {
        case root(QibiRootTab)
        case search
    }

    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: QibiRootTab
    @State private var storageError: String?
    @State private var showsStorageError = false
    @State private var showsSearch = false

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        _selectedTab = State(initialValue: args.contains("--qibi-preview-settings") ? .settings
                             : args.contains("--qibi-preview-discover") ? .discover : .home)
        #else
        _selectedTab = State(initialValue: .home)
        #endif
    }

    var body: some View {
        tabs
            .sheet(isPresented: $showsSearch) {
                NavigationStack { WallpaperSearchView() }
                    .id(access.revision)
                    .overlay { privacyCover }
            }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--qibi-preview-search") { showsSearch = true }
                #endif
            }
            .overlay { privacyCover }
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
                Color.clear.accessibilityHidden(true)
            }
            .accessibilityIdentifier("navigation.search")
        }
        .tabViewStyle(.tabBarOnly)
        .tabBarMinimizeBehavior(.never)
    }

    // Search is a modal action, not a fifth page. Keep the current root and its
    // NavigationStack selected; the search sheet owns its separate navigation.
    private var nativeSelection: Binding<NativeSelection> {
        Binding(get: { .root(selectedTab) }, set: { selection in
            switch selection {
            case .root(let tab): selectedTab = tab
            case .search: showsSearch = true
            }
        })
    }

    private var fallbackTabs: some View {
        TabView(selection: $selectedTab) {
            ForEach(QibiRootTab.allCases, id: \.self) { tab in
                rootStack(for: tab, usesFallbackDock: true)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .toolbar(.hidden, for: .tabBar)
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
        case .home: HomeView()
        case .discover: ThemedDiscoverView()
        case .favorites: FavoritesView()
        case .settings: SettingsView()
        }
    }

    // Only fallback roots own this overlay; no dock is added to a destination
    // or a sheet, and the native branch never renders it.
    private var floatingDock: some View {
        FloatingNavigationBar(selection: $selectedTab) { showsSearch = true }
            .padding(.horizontal, 18)
            .padding(.bottom, 6)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var privacyCover: some View {
        if access.sensitiveEnabled && scenePhase != .active {
            ZStack {
                QibiTheme.canvas.ignoresSafeArea()
                Label("栖壁", systemImage: "lock.shield").font(.title2)
            }
            .accessibilityLabel("内容已隐藏")
        }
    }

    private func showStorageError(_ message: String?) {
        guard let message else { return }
        storageError = message
        showsStorageError = true
    }
}
