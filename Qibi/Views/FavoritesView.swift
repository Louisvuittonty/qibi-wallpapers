import SwiftUI

struct FavoritesView: View {
    @EnvironmentObject private var favorites: FavoritesStore
    @State private var search = ""

    private var filtered: [Wallpaper] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return favorites.wallpapers }
        return favorites.wallpapers.filter {
            $0.id.localizedCaseInsensitiveContains(term) ||
            $0.resolution.localizedCaseInsensitiveContains(term) ||
            $0.category.localizedCaseInsensitiveContains(term) ||
            ($0.tags ?? []).contains { $0.name.localizedCaseInsensitiveContains(term) }
        }
    }

    var body: some View {
        Group {
            if favorites.wallpapers.isEmpty {
                ContentUnavailableView {
                    Label("把喜欢的风景留下", systemImage: "heart")
                } description: {
                    Text("打开一张壁纸，点一下爱心即可收藏。\n收藏保存在本机，不需要登录。")
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("我的风景集").font(.title3.weight(.semibold))
                            Spacer()
                            Text("\(favorites.wallpapers.count) 张")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text("收藏记录保存在本机；浏览图片仍需联网。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if filtered.isEmpty {
                            ContentUnavailableView {
                                Label("收藏中没有找到", systemImage: "magnifyingglass")
                            } description: {
                                Text("试试壁纸编号、分辨率或已经加载过的英文标签。")
                            }
                        } else {
                            WallpaperGrid(wallpapers: filtered)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
                }
                .searchable(text: $search, prompt: "搜索编号、分辨率或已有标签")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QibiTheme.canvas)
        .navigationTitle("收藏")
    }
}
