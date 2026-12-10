import SwiftUI
import UIKit

// Original visual identity. No images or artwork are bundled from Wallhaven.
enum QibiTheme {
    static let accent = Color("AccentColor")
    static let mint = Color(red: 0.69, green: 0.87, blue: 0.79)
    static let canvas = Color(uiColor: .systemBackground)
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
    var body: some View {
        QibiTheme.canvas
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
    var showsFavoriteBadge = true
    var openWallpaper: ((Wallpaper) -> Void)? = nil
    var fixedWidth: CGFloat? = nil
    var searchResultID: UUID? = nil
    // Standalone grids such as Favorites have no purity selector. This only
    // scopes related results; authorized originals are still shown and opened.
    var relatedPurity: PurityFilter = .sfw
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @State private var containerWidth: CGFloat = 0

    var body: some View {
        // Fail closed BEFORE planning or creating RemoteImage views, including on revocation.
        let visible = wallpapers.filter { access.snapshot.canView($0) }
        let items = visible.map {
            MasonryLayout.Item(id: $0.id,
                               aspectRatio: MasonryLayout.aspectRatio(width: $0.dimensionX,
                                                                      height: $0.dimensionY))
        }
        let gridWidth = fixedWidth ?? containerWidth
        let plan = MasonryLayout.plan(
            items: items, containerWidth: Double(gridWidth),
            columnCount: MasonryLayout.columnCount(containerWidth: Double(gridWidth),
                                                   isTablet: UIDevice.current.userInterfaceIdiom == .pad)
        )

        Group {
            if gridWidth > 0, !visible.isEmpty {
                HStack(alignment: .top, spacing: CGFloat(plan.spacing)) {
                    ForEach(plan.columns.indices, id: \.self) { column in
                        LazyVStack(spacing: CGFloat(plan.spacing)) {
                            ForEach(plan.columns[column]) { placement in
                                wallpaperLink(visible[placement.index], placement: placement)
                                    .accessibilitySortPriority(Double(visible.count - placement.index))
                            }
                        }
                        .frame(width: CGFloat(plan.columnWidth),
                               height: CGFloat(plan.columnHeights[column]), alignment: .top)
                    }
                }
                // The scroll view knows the exact total height, not a lazy estimate.
                .frame(height: CGFloat(plan.height), alignment: .top)
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            if fixedWidth == nil {
                GeometryReader { geometry in
                    Color.clear
                        .onChange(of: geometry.size.width, initial: true) { _, width in
                            guard width.isFinite, width > 0, containerWidth != width else { return }
                            containerWidth = width
                        }
                }
            }
        }
    }

    @ViewBuilder private func wallpaperActivation<Label: View>(_ wallpaper: Wallpaper, label: Label) -> some View {
        if let openWallpaper {
            let card = label
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { openWallpaper(wallpaper) }
            if #available(iOS 18.0, *) {
                card.gesture(HomeCardTap { openWallpaper(wallpaper) })
            } else {
                // On iOS 17 use a tap recognizer, never a NavigationLink competing
                // with the native paging scroll view.
                card.onTapGesture { openWallpaper(wallpaper) }
            }
        } else if let searchResultID {
            let route = SearchResultRoute.detail(resultID: searchResultID, wallpaper: wallpaper, purity: relatedPurity)
            NavigationLink(value: route) { label }
                .buttonStyle(.plain)
        } else {
            NavigationLink { [relatedPurity] in
                WallpaperDetailView(wallpaper: wallpaper, relatedPurity: relatedPurity)
            } label: { label }
            .buttonStyle(.plain)
        }
    }

    private func wallpaperLink(_ wallpaper: Wallpaper,
                               placement: MasonryLayout.Placement) -> some View {
        return wallpaperActivation(wallpaper, label: WallpaperCard(wallpaper: wallpaper,
                                    isFavorite: favorites.contains(wallpaper), showsFavoriteBadge: showsFavoriteBadge)
            .frame(width: CGFloat(placement.width), height: CGFloat(placement.height)))
        .accessibilityIdentifier("wallpaper.\(wallpaper.id)")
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

private struct WallpaperCard: View {
    let wallpaper: Wallpaper
    let isFavorite: Bool
    let showsFavoriteBadge: Bool
    private let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

    var body: some View {
        RemoteImage(url: wallpaper.thumbs.large, maxPixel: 800)
            .background(Color.secondary.opacity(0.08))
            .clipShape(shape)
            .overlay(alignment: .topTrailing) {
                if isFavorite && showsFavoriteBadge {
                    Image(systemName: "heart.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.52), in: Circle())
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topLeading) {
                if !wallpaper.isSFW {
                    Text(wallpaper.purity.lowercased() == "nsfw" ? "NSFW" : "Sketchy")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(categoryTitle)壁纸，\(wallpaper.resolution)\(purityDescription)\(isFavorite ? "，已收藏" : "")")
            .accessibilityHint("轻点查看大图和下载，长按收藏或分享")
    }

    private var purityDescription: String {
        guard !wallpaper.isSFW else { return "" }
        return wallpaper.purity.lowercased() == "nsfw" ? "，成人内容 NSFW" : "，敏感内容 Sketchy"
    }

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
