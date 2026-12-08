import SwiftUI

struct FavoritesView: View {
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @State private var search = ""

    private var visible: [Wallpaper] {
        let policy = access.snapshot
        return favorites.wallpapers.filter { policy.canView($0) }
    }

    private func filtered(_ wallpapers: [Wallpaper]) -> [Wallpaper] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return wallpapers }
        return wallpapers.filter {
            $0.id.localizedCaseInsensitiveContains(term) ||
            $0.resolution.localizedCaseInsensitiveContains(term) ||
            $0.category.localizedCaseInsensitiveContains(term) ||
            ($0.tags ?? []).contains { $0.name.localizedCaseInsensitiveContains(term) }
        }
    }

    var body: some View {
        let available = visible
        return Group {
            if available.isEmpty {
                ContentUnavailableView {
                    Label(favorites.wallpapers.isEmpty ? "把喜欢的风景留下" : "没有当前可显示的收藏",
                          systemImage: favorites.wallpapers.isEmpty ? "heart" : "lock.shield")
                } description: {
                    Text(favorites.wallpapers.isEmpty
                         ? "打开一张壁纸，点一下爱心即可收藏。\n收藏保存在本机，不需要登录。"
                         : "部分收藏因内容授权而隐藏，记录没有删除。")
                }
            } else {
                let results = filtered(available)
                ScrollView {
                    Group {
                        if results.isEmpty {
                            ContentUnavailableView {
                                Label("收藏中没有找到", systemImage: "magnifyingglass")
                            } description: {
                                Text("试试壁纸编号、分辨率或已经加载过的英文标签。")
                            }
                        } else {
                            WallpaperGrid(wallpapers: results)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                    .padding(.bottom, 100)
                    .frame(maxWidth: 1400)
                    .frame(maxWidth: .infinity)
                }
                .searchable(text: $search, prompt: "搜索编号、分辨率或已有标签")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { QibiCanvas() }
        .navigationTitle("收藏")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !available.isEmpty {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("收藏").font(.headline)
                        Text("(\(available.count))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("收藏，\(available.count) 张")
                    .accessibilityAddTraits(.isHeader)
                }
            }
        }
        .accessibilityIdentifier("favorites.screen")
    }
}
