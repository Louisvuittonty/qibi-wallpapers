import SwiftUI
import UIKit

/// The reference leaves inactive sorts bare, with one glass capsule on the
/// selected sort. In ranking mode the very same slot also opens its period menu.
@MainActor
struct HomeSortStrip: View {
    let selected: FeedKind
    let period: TopRange
    let select: (FeedKind) -> Void
    let selectPeriod: (TopRange) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var trackHeight: CGFloat = 44

    var body: some View {
        HomeSortScrollRail(selected: selected, height: max(44, trackHeight), reduceMotion: reduceMotion,
                           controls: FeedKind.allCases.map { item in
            AnyView(sortControl(item)
                .fixedSize(horizontal: true, vertical: false)
                .environment(\.colorScheme, colorScheme)
                .dynamicTypeSize(dynamicTypeSize))
        })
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
            // There is only ONE glass surface in this rail. A combining container
            // and glassEffectID are unnecessary, and must not own its scroll extent.
            label.qibiGlass(cornerRadius: 22, tint: QibiTheme.accent.opacity(0.20), interactive: true)
        } else {
            label
        }
    }
}

/// Layout runs against the actual nonzero UIKit viewport, not the transient
/// width proposed to the safe-area bar's nested SwiftUI scroll views on launch.
@MainActor
private struct HomeSortScrollRail: UIViewControllerRepresentable {
    let selected: FeedKind
    let height: CGFloat
    let reduceMotion: Bool
    let controls: [AnyView]

    func makeUIViewController(context: Context) -> HomeSortRailController {
        let controller = HomeSortRailController()
        controller.update(controls: controls, selected: selected, height: height, reduceMotion: reduceMotion)
        return controller
    }

    func updateUIViewController(_ controller: HomeSortRailController, context: Context) {
        controller.update(controls: controls, selected: selected, height: height, reduceMotion: reduceMotion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: HomeSortRailController,
                      context: Context) -> CGSize? {
        CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 260, height: height)
    }
}

@MainActor
private final class HomeSortRailController: UIViewController {
    private let scroll = UIScrollView()
    private var hosts: [UIHostingController<AnyView>] = []
    private var selected: FeedKind?
    private var height: CGFloat = 44
    private var lastWidth: CGFloat = 0
    private var needsSizing = true
    private var needsCenter = true
    private var animatesCenter = false

    override func loadView() {
        let container = UIView()
        container.backgroundColor = .clear
        scroll.backgroundColor = .clear
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.automaticallyAdjustsScrollIndicatorInsets = false
        scroll.isDirectionalLockEnabled = true
        scroll.accessibilityIdentifier = "home.sortMenu"
        container.addSubview(scroll)
        view = container
    }

    func update(controls: [AnyView], selected: FeedKind, height: CGFloat, reduceMotion: Bool) {
        loadViewIfNeeded()
        if hosts.isEmpty {
            hosts = controls.map { root in
                let host = UIHostingController(rootView: root)
                host.safeAreaRegions = []
                host.view.backgroundColor = .clear
                addChild(host)
                scroll.addSubview(host.view)
                host.didMove(toParent: self)
                return host
            }
        } else {
            for (host, root) in zip(hosts, controls) { host.rootView = root }
        }
        if self.selected != selected || self.height != height {
            needsCenter = true
            animatesCenter = !reduceMotion && lastWidth > 0 && self.selected != selected
        }
        self.selected = selected
        self.height = height
        needsSizing = true
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.bounds
        let width = scroll.bounds.width
        guard width.isFinite, width > 0, scroll.bounds.height > 0 else { return }
        if needsSizing {
            needsSizing = false
            var x: CGFloat = 0
            for host in hosts {
                let width = host.sizeThatFits(in: CGSize(width: 2048, height: height)).width
                let cellWidth = width.isFinite && width > 0 ? ceil(max(56, width)) : 140
                host.view.frame = CGRect(x: x, y: 0, width: cellWidth, height: height)
                x += cellWidth + 15
            }
            scroll.contentSize = CGSize(width: max(0, x - 15), height: scroll.bounds.height)
            scroll.bounces = scroll.contentSize.width > width
        }
        let limit = max(0, scroll.contentSize.width - width)
        if needsCenter || width != lastWidth {
            let index = FeedKind.allCases.firstIndex(where: { $0 == selected }) ?? 0
            if hosts.indices.contains(index) {
                let offset = min(limit, max(0, hosts[index].view.frame.midX - width / 2))
                scroll.setContentOffset(CGPoint(x: offset, y: 0), animated: animatesCenter && width == lastWidth)
            }
            needsCenter = false
            animatesCenter = false
        } else if !scroll.isTracking && !scroll.isDecelerating && scroll.contentOffset.x > limit {
            scroll.setContentOffset(CGPoint(x: limit, y: 0), animated: false)
        }
        lastWidth = width
    }
}
