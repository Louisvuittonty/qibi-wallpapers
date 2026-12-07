import SwiftUI

// Original visual identity. No images or artwork are bundled from Wallhaven.
enum QibiTheme {
    static let accent = Color("AccentColor")
    static let mint = Color(red: 0.69, green: 0.87, blue: 0.79)
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
}

struct WallpaperGrid: View {
    let wallpapers: [Wallpaper]
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 152, maximum: 240), spacing: 14)], spacing: 18) {
            ForEach(wallpapers.filter { access.snapshot.canView($0) }) { wallpaper in
                NavigationLink {
                    WallpaperDetailView(wallpaper: wallpaper)
                } label: {
                    WallpaperCard(wallpaper: wallpaper, isFavorite: favorites.contains(wallpaper))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        favorites.toggle(wallpaper, access: access.snapshot)
                    } label: {
                        Label(favorites.contains(wallpaper) ? "取消收藏" : "加入收藏",
                              systemImage: favorites.contains(wallpaper) ? "heart.slash" : "heart")
                    }
                    ShareLink(item: wallpaper.url) { Label("分享原站链接", systemImage: "square.and.arrow.up") }
                }
            }
        }
    }
}

private struct WallpaperCard: View {
    let wallpaper: Wallpaper
    let isFavorite: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                RemoteImage(url: wallpaper.thumbs.large, maxPixel: 800)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            }
            .aspectRatio(cardRatio, contentMode: .fit)
            .background(QibiTheme.accent.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(alignment: .topTrailing) {
                if isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.35), in: Circle())
                        .padding(9)
                }
            }
            .overlay(alignment: .topLeading) {
                if !wallpaper.isSFW {
                    Text(wallpaper.purity.lowercased() == "nsfw" ? "NSFW" : "Sketchy")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(9)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(wallpaper.resolution.replacingOccurrences(of: "x", with: " × "))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Text(categoryTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(categoryTitle)壁纸，\(wallpaper.resolution)\(isFavorite ? "，已收藏" : "")")
        .accessibilityHint("轻点查看大图和下载")
    }

    private var cardRatio: CGFloat { 0.82 }
    private var categoryTitle: String {
        switch wallpaper.category {
        case "anime": return "动漫"
        case "people": return "人物"
        default: return "综合"
        }
    }
}

struct InlineNotice: View {
    let message: String
    var symbol = "wifi.exclamationmark"
    var body: some View {
        Label(message, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(QibiTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}
