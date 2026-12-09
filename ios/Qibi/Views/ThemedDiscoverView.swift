import SwiftUI
import UIKit

@MainActor
struct ThemedDiscoverView: View {
    @StateObject private var discovery = DiscoveryStore()
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @ObservedObject private var blocked = BlockedWallpaperStore.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var visibleTopics: Set<DiscoveryTopic> = []
    @State private var imageRetryEpoch = 0

    var body: some View {
        GeometryReader { geometry in
            let metrics = cardMetrics(width: geometry.size.width)
            // Only the wide iPad layout is evidenced. Nil denotes the grouped Nature shelf.
            let sections: [DiscoveryTopic?] = metrics.isWide
                ? [.photography, .space, nil, .abstract, .cityscape]
                : DiscoverySection.allCases.map(\.portraitTopic)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(sections, id: \.self) { topic in
                        VStack(alignment: .leading, spacing: metrics.isWide ? 4 : 8) {
                            sectionHeader(topic, metrics: metrics)
                            if let topic {
                                wallpaperRow(topic, metrics: metrics)
                            } else {
                                natureRow(metrics: metrics)
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("discover.section.\(topic?.id ?? DiscoverySection.nature.id)")
                    }
                    Text("主题预览仅包含公开 SFW 壁纸")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, metrics.inset)
                        .accessibilityIdentifier("discover.sfwNotice")
                }
                .padding(.top, metrics.isWide ? 18 : 10)
                .padding(.bottom, 110)
            }
            .coordinateSpace(name: DiscoveryPreviewBounds.spaceName)
            .onPreferenceChange(DiscoveryPreviewBounds.self) { frames in
                // Exclude the floating dock. A peek of a nature card does not
                // start a request until at least half of its cover is exposed.
                // This also avoids LazyVStack/LazyHStack prefetch fan-out: on a
                // 390pt phone the first screen starts only ~2–4 public searches.
                let viewport = CGRect(x: 0, y: 0, width: geometry.size.width,
                                      height: max(0, geometry.size.height - 110))
                visibleTopics = Set(frames.compactMap { topic, frame in
                    let intersection = frame.intersection(viewport)
                    guard !intersection.isNull, frame.width > 0,
                          intersection.width >= frame.width * 0.5,
                          intersection.height >= min(44, frame.height * 0.2) else { return nil }
                    return topic
                })
            }
            .task(id: visibleTopics) {
                let topics = visibleTopics
                await withTaskGroup(of: Void.self) { group in
                    for topic in DiscoveryTopic.allCases where topics.contains(topic) {
                        group.addTask { @MainActor in
                            guard !Task.isCancelled else { return }
                            await discovery.loadIfNeeded(topic)
                        }
                    }
                }
            }
            .refreshable {
                imageRetryEpoch &+= 1
                await discovery.refresh(visibleTopics: visibleTopics)
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.qibiImageRetryEpoch, imageRetryEpoch)
    }

    private func sectionHeader(_ topic: DiscoveryTopic?, metrics: CardMetrics) -> some View {
        let title = topic == .cityscape ? "城市风光" : (topic?.title ?? DiscoverySection.nature.title)
        return HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(metrics.isWide ? .title3.weight(.semibold) : .headline)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let topic {
                QibiGlassControls {
                    NavigationLink {
                        WallpaperCollectionView(title: title, query: topic.query)
                    } label: {
                        HStack(spacing: 5) {
                            Text("查看全部")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .frame(minHeight: 31)
                        .qibiGlass(cornerRadius: 20, interactive: true)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看全部\(title)壁纸")
                    .accessibilityHint("打开主题合集，预览为公开 SFW 内容")
                    .accessibilityIdentifier("discover.seeAll.\(topic.id)")
                }
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, metrics.inset)
    }

    private func wallpaperRow(_ topic: DiscoveryTopic, metrics: CardMetrics) -> some View {
        let preview = discovery.preview(for: topic)
        let wallpapers = preview.wallpapers.filter { $0.isSFW && access.snapshot.canView($0) && !blocked.contains($0.id) }
        return VStack(alignment: .leading, spacing: 10) {
            if !wallpapers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(wallpapers) { wallpaper in
                            wallpaperLink(wallpaper, topic: topic, metrics: metrics)
                        }
                        if preview.hasMore {
                            Button {
                                Task { await discovery.retry(topic) }
                            } label: {
                                VStack(spacing: 8) {
                                    if preview.isLoading { ProgressView() }
                                    Text(preview.isLoading ? "正在加载…" : preview.errorMessage == nil ? "加载更多" : "重试加载")
                                        .font(.footnote)
                                }
                                .frame(width: metrics.wallpaper.width, height: metrics.wallpaper.height)
                            }
                            .buttonStyle(.plain)
                            .disabled(preview.isLoading)
                            .accessibilityIdentifier("discover.more.\(topic.id)")
                            .id(preview.pageRevision)
                            .onAppear {
                                // The footer is inside LazyHStack: only reaching the
                                // row's trailing edge may request another page.
                                guard visibleTopics.contains(topic), !preview.isLoading,
                                      preview.errorMessage == nil else { return }
                                Task { await discovery.loadMore(topic) }
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(topic.title)主题预览")
                .accessibilityValue("\(wallpapers.count)")
                .accessibilityIdentifier("discover.row.\(topic.id)")
                .contentMargins(.horizontal, metrics.inset, for: .scrollContent)
                .frame(height: metrics.wallpaper.height)
                if preview.isLoading {
                    ProgressView("正在更新…")
                        .font(.caption)
                        .padding(.horizontal, metrics.inset)
                }
                if let error = preview.errorMessage {
                    rowMessage(topic, message: error, isError: true, inset: metrics.inset)
                }
            } else if preview.phase == .idle || preview.isLoading {
                wallpaperPlaceholders(topic, metrics: metrics)
            } else {
                rowMessage(topic, message: preview.errorMessage ?? "暂时没有找到这个主题的公开壁纸。",
                           isError: preview.errorMessage != nil, inset: metrics.inset)
                    .frame(minHeight: metrics.wallpaper.height, alignment: .center)
            }
        }
        .background { previewBounds(topic) }
    }

    private func wallpaperPlaceholders(_ topic: DiscoveryTopic, metrics: CardMetrics) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(0..<5) { _ in
                    RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemBackground))
                        .frame(width: metrics.wallpaper.width, height: metrics.wallpaper.height)
                }
            }
        }
        .contentMargins(.horizontal, metrics.inset, for: .scrollContent)
        .scrollDisabled(true)
        .overlay { ProgressView().allowsHitTesting(false) }
        .frame(height: metrics.wallpaper.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载\(topic.title)主题，公开 SFW 壁纸")
    }

    private func wallpaperLink(_ wallpaper: Wallpaper, topic: DiscoveryTopic, metrics: CardMetrics) -> some View {
        NavigationLink {
            // Recheck at the destination as well as before creating the link.
            if wallpaper.isSFW && access.snapshot.canView(wallpaper) && !blocked.contains(wallpaper.id) {
                WallpaperDetailView(wallpaper: wallpaper)
            } else {
                ContentUnavailableView("当前无法查看这张壁纸", systemImage: "lock.shield")
            }
        } label: {
            RemoteImage(url: wallpaper.thumbs.large, maxPixel: 700)
                .frame(width: metrics.wallpaper.width, height: metrics.wallpaper.height)
                .clipShape(RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if favorites.contains(wallpaper) {
                        Image(systemName: "heart.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(.black.opacity(0.45), in: Circle())
                            .padding(8)
                            .accessibilityHidden(true)
                    }
                }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                guard wallpaper.isSFW, access.snapshot.canView(wallpaper), !blocked.contains(wallpaper.id) else { return }
                favorites.toggle(wallpaper, access: access.snapshot)
            } label: {
                Label(favorites.contains(wallpaper) ? "取消收藏" : "加入收藏",
                      systemImage: favorites.contains(wallpaper) ? "heart.slash" : "heart")
            }
            ShareLink(item: wallpaper.url) {
                Label("分享原站链接", systemImage: "square.and.arrow.up")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(topic.title)壁纸，\(wallpaper.resolution)，公开 SFW\(favorites.contains(wallpaper) ? "，已收藏" : "")")
        .accessibilityHint("查看壁纸详情；长按可收藏或分享")
        .accessibilityIdentifier("discover.wallpaper.\(topic.id).\(wallpaper.id)")
    }

    private func natureRow(metrics: CardMetrics) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Four fixed topic cards do not need a lazy horizontal container.
            // HStack gives the enclosing vertical scroll an intrinsic height,
            // including multiline error/retry captions at large Dynamic Type.
            // Actual preview requests are still gated by viewport geometry.
            HStack(alignment: .top, spacing: metrics.isWide ? 10 : 12) {
                ForEach(DiscoveryTopic.natureTopics) { topic in
                    natureCard(topic, metrics: metrics)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, metrics.inset, for: .scrollContent)
    }

    private func natureCard(_ topic: DiscoveryTopic, metrics: CardMetrics) -> some View {
        let size = metrics.nature
        let preview = discovery.preview(for: topic)
        let cover = preview.wallpapers.first { $0.isSFW && access.snapshot.canView($0) && !blocked.contains($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            NavigationLink {
                WallpaperCollectionView(title: topic.title, query: topic.query)
            } label: {
                ZStack {
                    Color(uiColor: .secondarySystemBackground)
                    if let cover {
                        RemoteImage(url: cover.thumbs.large, maxPixel: 1000)
                            .id(cover.id) // Never reuse a blocked cover's @State image for its replacement.
                    }
                    // Contrast is part of the photograph, not a glass sheet.
                    Color.black.opacity(cover == nil ? 0.58 : 0.28)
                    Text(topic.title)
                        .font(metrics.isWide ? .title2.weight(.semibold) : .title.bold())
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                        .padding(20)
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if preview.isLoading {
                        ProgressView().tint(.white).padding(14)
                            .accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(topic.title)，公开 SFW 主题合集")
            .accessibilityHint("查看全部\(topic.title)壁纸")
            .accessibilityIdentifier("discover.nature.\(topic.id)")
            .background { previewBounds(topic) }

            if let error = preview.errorMessage {
                natureCoverMessage(topic, message: error)
            } else if preview.phase == .loaded && cover == nil {
                natureCoverMessage(topic, message: "暂无公开封面，仍可打开主题合集。")
            }
        }
        .frame(width: size.width, alignment: .leading)
    }

    private func natureCoverMessage(_ topic: DiscoveryTopic, message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("重试封面") { Task { await discovery.retry(topic) } }
                .font(.caption.weight(.semibold))
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityLabel("重新加载\(topic.title)的公开封面")
                .accessibilityIdentifier("discover.retry.\(topic.id)")
        }
    }

    private func rowMessage(_ topic: DiscoveryTopic, message: String, isError: Bool, inset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(isError ? "这个主题暂时无法加载" : "暂无公开壁纸",
                  systemImage: isError ? "exclamationmark.circle" : "photo")
                .font(.subheadline.weight(.medium))
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await discovery.retry(topic) }
            } label: {
                Label("重试", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .qibiGlass(cornerRadius: 22, interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重新加载\(topic.title)主题")
            .accessibilityIdentifier("discover.retry.\(topic.id)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, inset)
    }

    private func previewBounds(_ topic: DiscoveryTopic) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: DiscoveryPreviewBounds.self,
                                   value: [topic: proxy.frame(in: .named(DiscoveryPreviewBounds.spaceName))])
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct CardMetrics {
        let isWide: Bool
        let wallpaper: CGSize
        let nature: CGSize

        var inset: CGFloat { isWide ? 16 : 14 }
        var cornerRadius: CGFloat { isWide ? 12 : 16 }
    }

    private func cardMetrics(width: CGFloat) -> CardMetrics {
        if UIDevice.current.userInterfaceIdiom == .pad && width >= 700 {
            // Reserve one leading inset, two gaps and a peek of the next card.
            let contentWidth = width - 36
            let wallpaperWidth = contentWidth / 2.15
            let natureWidth = contentWidth / 2.75
            let natureHeight = natureWidth / 2.08
            return CardMetrics(
                isWide: true,
                wallpaper: CGSize(width: wallpaperWidth, height: wallpaperWidth * 9 / 16),
                nature: CGSize(width: natureWidth,
                               height: dynamicTypeSize.isAccessibilitySize ? max(220, natureHeight) : natureHeight)
            )
        }

        // Preserve the existing compact layout without extrapolating the iPad rows.
        let regular = sizeClass == .regular
        let wallpaperWidth = regular
            ? min(154, max(124, (width - 28) / 5.2))
            : min(128, max(96, (width - 28) / 3.23))
        let natureWidth = regular ? max(360, width * 0.68) : min(320, max(232, width * 0.66))
        return CardMetrics(
            isWide: false,
            wallpaper: CGSize(width: wallpaperWidth, height: min(280, wallpaperWidth * 216 / 112)),
            nature: CGSize(width: natureWidth,
                           height: dynamicTypeSize.isAccessibilitySize ? 220 : (regular ? 210 : 148))
        )
    }
}

private struct DiscoveryPreviewBounds: PreferenceKey {
    static let spaceName = "qibi.discover.viewport"
    static var defaultValue: [DiscoveryTopic: CGRect] { [:] }

    static func reduce(value: inout [DiscoveryTopic: CGRect],
                       nextValue: () -> [DiscoveryTopic: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}
