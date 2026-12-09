import SwiftUI

/// The reference leaves inactive sorts bare, with one glass capsule on the
/// selected sort. In ranking mode the very same slot also opens its period menu.
struct HomeSortStrip: View {
    let selected: FeedKind
    let period: TopRange
    let select: (FeedKind) -> Void
    let selectPeriod: (TopRange) -> Void
    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .footnote) private var trackHeight: CGFloat = 44

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    QibiGlassControls(spacing: 0) {
                        HStack(spacing: 15) {
                            ForEach(FeedKind.allCases) { item in sortControl(item).id(item) }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(height: trackHeight)
                    }
                    .frame(height: trackHeight)
                }
                .frame(width: viewport.size.width, height: trackHeight)
                .scrollBounceBehavior(.basedOnSize)
                .scrollClipDisabled(false)
                .accessibilityIdentifier("home.sortMenu")
                // safeAreaBar can initially propose a zero-width viewport. Do not
                // scroll an unresolved glass container and leave every item clipped.
                .onChange(of: viewport.size.width, initial: true) { _, width in
                    if width > 0 { proxy.scrollTo(selected, anchor: .center) }
                }
                .onChange(of: selected) { _, value in
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) {
                        proxy.scrollTo(value, anchor: .center)
                    }
                }
            }
        }
        .frame(height: max(44, trackHeight))
    }

    @ViewBuilder private func sortControl(_ item: FeedKind) -> some View {
        if item == .toplist, selected == item {
            Menu {
                Section("排行榜") {
                    ForEach(TopRange.allCases) { value in
                        Button { selectPeriod(value) } label: {
                            if value == period { Label(value.title, systemImage: "checkmark") }
                            else { Text(value.title) }
                        }
                        .accessibilityIdentifier("home.topRange.\(value.rawValue)")
                    }
                }
            } label: {
                sortLabel(item)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("排行榜，\(period.title)")
            .accessibilityAddTraits(.isSelected)
            .accessibilityIdentifier("home.sort.toplist")
        } else {
            Button { select(item) } label: { sortLabel(item) }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selected == item ? .isSelected : [])
                .accessibilityIdentifier("home.sort.\(item.rawValue)")
        }
    }

    @ViewBuilder private func sortLabel(_ item: FeedKind) -> some View {
        let active = item == selected
        let label = HStack(spacing: 4) {
            Text(item == .toplist ? "排行榜 · \(period.title)" : item.title)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            if item == .toplist {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(active ? Color.primary : Color.secondary)
        .padding(.horizontal, 9)
        .frame(minWidth: 56, minHeight: trackHeight)
        .contentShape(Rectangle())

        if active {
            if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
                label
                    .qibiGlass(cornerRadius: 22, tint: QibiTheme.accent.opacity(0.20), interactive: true)
                    .glassEffectID("home.sort.selected", in: glassNamespace)
            } else {
                label.qibiGlass(cornerRadius: 22, tint: QibiTheme.accent.opacity(0.20), interactive: true)
            }
        } else {
            label
        }
    }
}
