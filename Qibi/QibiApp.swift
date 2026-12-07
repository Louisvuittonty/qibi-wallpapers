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

    init() {
        #if DEBUG
        _selectedTab = State(initialValue: ProcessInfo.processInfo.arguments.contains("--qibi-preview-settings") ? 2 : 0)
        #else
        _selectedTab = State(initialValue: 0)
        #endif
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack { DiscoverView() }
                .id(access.revision)
                .tabItem { Label("发现", systemImage: "square.grid.2x2") }
                .tag(0)
            NavigationStack { FavoritesView() }
                .id(access.revision)
                .tabItem { Label("收藏", systemImage: "heart") }
                .tag(1)
            NavigationStack { SettingsView() }
                .tabItem { Label("设置", systemImage: "slider.horizontal.3") }
                .tag(2)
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

    private func showStorageError(_ message: String?) {
        guard let message else { return }
        storageError = message
        showsStorageError = true
    }
}
