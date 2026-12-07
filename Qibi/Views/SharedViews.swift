import SwiftUI

// Original visual identity. No images or artwork are bundled from Wallhaven.
enum QibiTheme {
    static let accent = Color("AccentColor")
    static let mint = Color(red: 0.69, green: 0.87, blue: 0.79)
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
}

// Liquid Glass is reserved for controls and floating surfaces, never wallpaper pixels.
// Keep these helpers in an existing target member so no project-file change is needed.
extension View {
    func qibiGlass(cornerRadius: CGFloat = 22, tint: Color? = nil,
                   interactive: Bool = false) -> some View {
        modifier(QibiGlassModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }
}

private struct QibiGlassModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(QibiTheme.surface, in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
        } else if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(tint).interactive(interactive && !reduceMotion), in: shape)
                .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder((tint ?? Color.primary).opacity(0.12), lineWidth: 0.5))
        }
    }
}

/// Group adjacent glass controls without adding glass behind the entire screen.
struct QibiGlassControls<Content: View>: View {
    let spacing: CGFloat
    private let content: Content

    init(spacing: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

struct QibiCanvas: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        ZStack(alignment: .topLeading) {
            QibiTheme.canvas
            if !reduceTransparency {
                RadialGradient(colors: [QibiTheme.mint.opacity(0.24), .clear],
                               center: .topLeading, startRadius: 12, endRadius: 500)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A single readable glass surface per settings group, rather than one per row.
struct QibiGlassSection<Content: View>: View {
    let title: String
    let footer: String?
    private let content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !title.isEmpty {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 16) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .qibiGlass()
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
        }
    }
}

// Only an explicit user refresh changes this value. Image views opt in to retry
// failed loads without discarding successful images or changing grid identity.
private struct QibiImageRetryEpochKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var qibiImageRetryEpoch: Int {
        get { self[QibiImageRetryEpochKey.self] }
        set { self[QibiImageRetryEpochKey.self] = newValue }
    }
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
