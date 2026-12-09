import SwiftUI

/// Bottom dock for iOS 17–18 and iPad. iOS 26 iPhone uses the system tab bar instead.
struct FloatingNavigationBar: View {
    @Binding var selection: QibiRootTab
    let searchSelected: Bool
    let search: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 60
    @ScaledMetric(relativeTo: .caption2) private var slotWidth: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = 23

    init(selection: Binding<QibiRootTab>, searchSelected: Bool = false, search: @escaping () -> Void) {
        _selection = selection
        self.searchSelected = searchSelected
        self.search = search
    }

    private var opaqueControls: Bool { reduceTransparency || contrast == .increased }
    private var searchSide: CGFloat { max(60, min(72, height)) }

    var body: some View {
        HStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(QibiRootTab.allCases, id: \.self) { tab in
                        destination(tab)
                    }
                }
                .padding(4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: slotWidth * CGFloat(QibiRootTab.allCases.count) + 8)
            .background { surface(Capsule()) }
            .accessibilityIdentifier("navigation.menuRail")

            Button(action: search) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: min(30, symbolSize + 2), weight: .semibold))
                    .foregroundStyle(searchSelected ? QibiTheme.accent : Color.primary)
                    .frame(width: searchSide, height: searchSide)
                    .background { surface(Circle()) }
                    .contentShape(Circle())
            }
            .buttonStyle(DockPressStyle(reduceMotion: reduceMotion))
            .accessibilityLabel("搜索壁纸")
            .accessibilityAddTraits(searchSelected ? .isSelected : [])
            .accessibilityIdentifier("navigation.search")
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    private func destination(_ tab: QibiRootTab) -> some View {
        Button { selection = tab } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol)
                    .font(.system(size: symbolSize, weight: .semibold))
                Text(tab.title)
                    .font(.caption2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.primary)
            .padding(.vertical, 6)
            .frame(width: slotWidth)
            .frame(minHeight: max(52, height - 8))
            .background {
                if !searchSelected && selection == tab {
                    Capsule()
                        .fill(opaqueControls ? QibiTheme.canvas : QibiTheme.accent.opacity(0.16))
                        .overlay {
                            if opaqueControls {
                                Capsule().strokeBorder(Color.primary, lineWidth: 2)
                            }
                        }
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(DockPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(Text(tab.title))
        .accessibilityAddTraits(!searchSelected && selection == tab ? .isSelected : [])
        .accessibilityIdentifier("navigation.tab.\(tab.rawValue)")
    }

    private func surface<S: InsettableShape>(_ shape: S) -> some View {
        shape.fill(.regularMaterial)
            .overlay {
                if opaqueControls { shape.fill(QibiTheme.surface) }
            }
            .overlay {
                shape.strokeBorder(Color.primary.opacity(opaqueControls ? 1 : 0.18),
                                   lineWidth: opaqueControls ? 1 : 0.5)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct DockPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
