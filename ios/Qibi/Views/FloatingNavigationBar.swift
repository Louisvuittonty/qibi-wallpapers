import SwiftUI

/// Four destinations in one floating dock, with an optically separate search control.
struct FloatingNavigationBar: View {
    @Binding var selection: Int
    let search: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 60
    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = 23
    @Namespace private var indicatorNamespace
    @State private var indicatedSelection: Int
    @State private var request = 0

    private let tabs: [(title: String, symbol: String)] = [
        ("首页", "house.fill"), ("发现", "sparkles"),
        ("收藏", "heart.fill"), ("设置", "gearshape.fill")
    ]

    init(selection: Binding<Int>, search: @escaping () -> Void) {
        _selection = selection
        self.search = search
        _indicatedSelection = State(initialValue: selection.wrappedValue)
    }

    private var opaqueControls: Bool { reduceTransparency || contrast == .increased }
    // Keep room for four readable destinations even at accessibility text sizes.
    private var searchSide: CGFloat { max(60, min(72, height)) }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                dockSurface
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if #available(iOS 26.0, *), !opaqueControls {
                    // The shell must not join this container: overlapping effects
                    // would union into one capsule and swallow the selection lens.
                    GlassEffectContainer(spacing: 0) { destinations }
                } else {
                    destinations
                }
            }
            searchButton
        }
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { indicatedSelection = selection }
        .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
        .onChange(of: selection) { _, value in
            request += 1
            indicatedSelection = value
        }
        .onDisappear { request += 1 }
        .accessibilityElement(children: .contain)
    }

    private var destinations: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(tabs.indices, id: \.self) { index in
                    Button { select(index) } label: {
                        destinationLabel(index)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(DockPressStyle(reduceMotion: reduceMotion))
                    .accessibilityLabel(tabs[index].title)
                    .accessibilityAddTraits(selection == index ? .isSelected : [])
                    .accessibilityIdentifier("navigation.tab.\(index)")
                }
            }
            .padding(4)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("navigation.menuRail")
    }

    @ViewBuilder private var dockSurface: some View {
        if opaqueControls {
            Capsule().fill(QibiTheme.surface)
                .overlay { Capsule().strokeBorder(Color.primary, lineWidth: 1) }
        } else if #available(iOS 26.0, *) {
            // A passive shell, not one giant interactive button around four actions.
            Color.clear.glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(.regularMaterial)
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5) }
        }
    }

    @ViewBuilder private func destinationLabel(_ index: Int) -> some View {
        let label = VStack(spacing: 3) {
            Image(systemName: tabs[index].symbol)
                .font(.system(size: symbolSize, weight: .semibold))
            Text(tabs[index].title)
                .font(.caption2.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.primary)
        .padding(.vertical, 6)
        .frame(width: 64)
        .frame(minHeight: max(52, height - 8))

        let selected = indicatedSelection == index
        if #available(iOS 26.0, *), !opaqueControls {
            // Glass wraps the actual label so its effect never samples and
            // blurs the symbol/text that should be rendered on its surface.
            label
                .glassEffect(.regular
                    .tint(selected ? QibiTheme.accent.opacity(0.22) : nil)
                    .interactive(!reduceMotion), in: Capsule())
                .glassEffectID(selected ? "selection" : nil, in: indicatorNamespace)
                .glassEffectTransition(.matchedGeometry)
        } else if selected {
            label.background {
                fallbackSelectionLens.padding(.horizontal, 2)
            }
        } else if opaqueControls {
            label
                .background(QibiTheme.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.primary, lineWidth: 1) }
        } else {
            label
                .background(.ultraThinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
        }
    }

    @ViewBuilder private var fallbackSelectionLens: some View {
        if opaqueControls {
            Capsule().fill(QibiTheme.canvas)
                .overlay { Capsule().strokeBorder(Color.primary, lineWidth: 2) }
                .matchedGeometryEffect(id: "selection", in: indicatorNamespace)
        } else {
            Capsule().fill(.thinMaterial)
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.4), lineWidth: 1) }
                .matchedGeometryEffect(id: "selection", in: indicatorNamespace)
        }
    }

    @ViewBuilder private var searchButton: some View {
        if #available(iOS 26.0, *), !opaqueControls {
            // A native glass button, outside the dock's effect container so the
            // 12-point gap remains a real boundary, rather than a glass bridge.
            Button(action: openSearch) {
                searchSymbol.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .buttonSizing(.flexible)
            .frame(width: searchSide, height: searchSide)
            .accessibilityLabel("搜索壁纸")
            .accessibilityIdentifier("navigation.search")
        } else {
            Button(action: openSearch) {
                searchSymbol
                    .frame(width: searchSide, height: searchSide)
                    .background {
                        if opaqueControls {
                            Circle().fill(QibiTheme.surface)
                                .overlay { Circle().strokeBorder(Color.primary, lineWidth: 1) }
                        } else {
                            Circle().fill(.regularMaterial)
                                .overlay { Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5) }
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(DockPressStyle(reduceMotion: reduceMotion))
            .accessibilityLabel("搜索壁纸")
            .accessibilityIdentifier("navigation.search")
        }
    }

    private var searchSymbol: some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: min(30, symbolSize + 2), weight: .semibold))
            .foregroundStyle(.primary)
    }

    private func select(_ index: Int) {
        guard index != indicatedSelection else { return }
        request += 1
        let currentRequest = request
        if reduceMotion {
            indicatedSelection = index
            selection = index
        } else {
            // Each root owns a dock. Finish the short lens slide before changing
            // the tab binding, otherwise TabView replaces it mid-transition.
            withAnimation(.smooth(duration: 0.2), completionCriteria: .logicallyComplete) {
                indicatedSelection = index
            } completion: {
                guard request == currentRequest else { return }
                selection = index
            }
        }
    }

    private func openSearch() {
        // Cancel an in-flight tab request; never switch tabs behind the search sheet.
        request += 1
        indicatedSelection = selection
        search()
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
