import SwiftUI

@main
struct QibiApp: App {
    @StateObject private var favorites = FavoritesStore()
    @AppStorage("appearance") private var appearance = 0

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(favorites)
                .tint(QibiTheme.accent)
                .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
        }
    }
}

private struct RootView: View {
    @EnvironmentObject private var favorites: FavoritesStore
    @State private var storageError: String?
    @State private var showsStorageError = false

    var body: some View {
        TabView {
            NavigationStack { DiscoverView() }
                .tabItem { Label("发现", systemImage: "square.grid.2x2") }
            NavigationStack { FavoritesView() }
                .tabItem { Label("收藏", systemImage: "heart") }
            NavigationStack { SettingsView() }
                .tabItem { Label("设置", systemImage: "slider.horizontal.3") }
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
