import SwiftUI

/// A barely visible dark fade helps the status text. It is not a blurred toolbar
/// or a card: wall art remains sharp and continuous behind both control rows.
struct BrowseHeaderBackdrop: View {
    var body: some View {
        Rectangle()
            .fill(Color.black.opacity(0.20))
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black.opacity(0.60), location: 0.42),
                                       .init(color: .black.opacity(0.18), location: 0.74),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea(.container, edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                    .accessibilityLabel("筛选方向、类型及分辨率")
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
        let selected = effective.singleChoice == value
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
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("\(id).purity.\(value.rawValue)")
    }
}
