import SwiftUI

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
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: Int
    @State private var storageError: String?
    @State private var showsStorageError = false
    @State private var showsSearch = false

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        _selectedTab = State(initialValue: args.contains("--qibi-preview-settings") ? 3
                             : args.contains("--qibi-preview-discover") ? 1 : 0)
        #else
        _selectedTab = State(initialValue: 0)
        #endif
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                HomeView().toolbar(.hidden, for: .tabBar)
                    .overlay(alignment: .bottom) { floatingDock }
            }
            .id(access.revision)
            .tabItem { Label("首页", systemImage: "house.fill") }
            .tag(0)
            NavigationStack {
                ThemedDiscoverView().toolbar(.hidden, for: .tabBar)
                    .overlay(alignment: .bottom) { floatingDock }
            }
            .id(access.revision)
            .tabItem { Label("发现", systemImage: "sparkles") }
            .tag(1)
            NavigationStack {
                FavoritesView().toolbar(.hidden, for: .tabBar)
                    .overlay(alignment: .bottom) { floatingDock }
            }
            .id(access.revision)
            .tabItem { Label("收藏", systemImage: "heart.fill") }
            .tag(2)
            NavigationStack {
                SettingsView().toolbar(.hidden, for: .tabBar)
                    .overlay(alignment: .bottom) { floatingDock }
            }
            .tabItem { Label("设置", systemImage: "gearshape.fill") }
            .tag(3)
        }
        .toolbar(.hidden, for: .tabBar)
        .sheet(isPresented: $showsSearch) {
            NavigationStack { WallpaperSearchView() }
                .id(access.revision)
        }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--qibi-preview-search") { showsSearch = true }
            #endif
        }
        .overlay {
            if access.sensitiveEnabled && scenePhase != .active {
                ZStack {
                    QibiTheme.canvas.ignoresSafeArea()
                    Label("栖壁", systemImage: "lock.shield").font(.title2)
                }
                .accessibilityLabel("内容已隐藏")
            }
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

    // Attach the dock to each root, not the TabView: pushed detail/settings
    // destinations then have no overlapping dock and keep their own controls.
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
