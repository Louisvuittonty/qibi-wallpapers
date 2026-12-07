import SwiftUI

/// Screenshot-inspired floating dock: four destinations in one glass capsule,
/// and a separate search button. No artwork from the reference app is bundled.
struct FloatingNavigationBar: View {
    @Binding var selection: Int
    let search: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 60

    private let tabs: [(title: String, symbol: String)] = [
        ("首页", "house.fill"), ("发现", "sparkles"),
        ("收藏", "heart.fill"), ("设置", "gearshape.fill")
    ]

    var body: some View {
        QibiGlassControls(spacing: 12) {
            HStack(spacing: 9) {
                HStack(spacing: 0) {
                    ForEach(tabs.indices, id: \.self) { index in
                        Button { selection = index } label: {
                            VStack(spacing: 3) {
                                Image(systemName: tabs[index].symbol)
                                    .font(.system(size: 23, weight: .semibold))
                                Text(tabs[index].title)
                                    .font(.system(.caption2).weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(54, height - 8))
                            .background {
                                if selection == index {
                                    Capsule().fill(Color.primary.opacity(0.12))
                                        .padding(.horizontal, 3)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tabs[index].title)
                        .accessibilityAddTraits(selection == index ? .isSelected : [])
                        .accessibilityIdentifier("navigation.tab.\(index)")
                    }
                }
                .padding(4)
                .qibiGlass(cornerRadius: max(32, height / 2), interactive: true)
                Button(action: search) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: max(60, height), height: max(60, height))
                        .qibiGlass(cornerRadius: max(32, height / 2), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索壁纸")
                .accessibilityIdentifier("navigation.search")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selection)
        .accessibilityElement(children: .contain)
    }
}
