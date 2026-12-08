import SwiftUI

/// Keep the entire status/toolbar region in the scroll view's native edge effect.
/// A pinned Section header only covered its own bounds, leaving the status bar on
/// a different canvas. safeAreaBar adjusts both the inset and the edge effect.
private struct BrowseTopBarModifier<Bar: View>: ViewModifier {
    let bar: Bar
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .safeAreaBar(edge: .top, spacing: 0) {
                    bar.frame(maxWidth: 1400).frame(maxWidth: .infinity)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    bar.frame(maxWidth: 1400).frame(maxWidth: .infinity)
                        .background {
                            // Older systems lack the native progressive edge effect.
                            // One material spans the bar AND status area; no seam.
                            if reduceTransparency || contrast == .increased {
                                Color(uiColor: .systemBackground)
                                    .ignoresSafeArea(.container, edges: .top)
                            } else {
                                Rectangle().fill(.ultraThinMaterial)
                                    .mask {
                                        LinearGradient(colors: [.black, .black, .clear],
                                                       startPoint: .top, endPoint: .bottom)
                                    }
                                    .ignoresSafeArea(.container, edges: .top)
                            }
                        }
                }
        }
    }
}

extension View {
    func qibiBrowseTopBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        modifier(BrowseTopBarModifier(bar: bar()))
    }
}

/// Two opposing arrows meet the line when content controls are expanded.
struct BrowseFoldMark: Shape {
    var expanded: Bool

    func path(in rect: CGRect) -> Path {
        let x = rect.midX
        let y = rect.midY
        let arm = min(rect.width * 0.22, 4.5)
        let span = rect.height * 0.36
        let tip = rect.height * 0.10
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + 0.8, y: y))
        p.addLine(to: CGPoint(x: rect.maxX - 0.8, y: y))
        for direction in [CGFloat(-1), CGFloat(1)] {
            let outer = y + direction * span
            let inner = y + direction * tip
            let head = expanded ? inner : outer
            let base = head + (expanded ? direction : -direction) * arm
            p.move(to: CGPoint(x: x, y: outer))
            p.addLine(to: CGPoint(x: x, y: inner))
            p.move(to: CGPoint(x: x - arm, y: base))
            p.addLine(to: CGPoint(x: x, y: head))
            p.addLine(to: CGPoint(x: x + arm, y: base))
        }
        return p
    }
}

/// Only layout and selection indicators live here; callers own all access policy.
struct BrowsePurityRail: View {
    let effective: PurityFilter
    let canAccessSensitive: Bool
    let id: String
    let select: (PurityFilter) -> Void
    let filter: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 36

    var body: some View {
        GeometryReader { viewport in
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    purityButton(.sfw, title: "安全")
                    purityButton(.sketchyOnly, title: "敏感")
                    purityButton(.nsfw, title: "成人")
                    Button(action: filter) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: max(36, min(52, height)), height: height)
                            .qibiGlass(cornerRadius: height / 2, interactive: true)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("筛选方向和类型")
                    .accessibilityIdentifier("\(id).filters")
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: viewport.size.width, alignment: .trailing)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollClipDisabled(false)
            .accessibilityIdentifier("\(id).purityMenu")
        }
        .frame(height: height)
    }

    private func purityButton(_ value: PurityFilter, title: String) -> some View {
        let selected = effective.includes(value)
        let locked = value.requiresSensitiveAccess && !canAccessSensitive
        return Button { select(value) } label: {
            HStack(spacing: 3) {
                if locked {
                    Image(systemName: "lock.fill").font(.system(size: 8, weight: .medium))
                        .accessibilityHidden(true)
                }
                Text(title).lineLimit(1).fixedSize()
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(selected ? .primary : .secondary)
            .padding(.horizontal, 9)
            .frame(minWidth: 52, minHeight: height)
            .qibiGlass(cornerRadius: height / 2,
                       tint: selected ? QibiTheme.accent.opacity(0.26) : nil, interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? "\(title)，需要授权" : title)
        .accessibilityValue(selected ? "已选择" : "未选择")
        .accessibilityHint(locked ? "需在设置中验证密钥并确认内容授权" : "可组合选择，至少保留一种内容分级")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("\(id).purity.\(value.rawValue)")
    }
}
