import SwiftUI
import UIKit

/// A stable row of controls with one shared selection capsule. Changing the
/// swipe progress neither replaces a control nor recomputes its fitted size.
@MainActor
struct HomeSortStrip: View {
    let selected: FeedKind
    let period: TopRange
    let motion: HomeSwipeMotion
    let select: (FeedKind) -> Void
    let selectPeriod: (TopRange) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .footnote) private var trackHeight: CGFloat = 44

    var body: some View {
        HomeSortScrollRail(selected: selected, motion: motion,
                          metrics: .init(period: period, height: max(44, trackHeight), scheme: colorScheme,
                                         typeSize: dynamicTypeSize,
                                         solid: reduceTransparency || contrast == .increased),
                          control: { item in
            AnyView(sortControl(item)
                .fixedSize(horizontal: true, vertical: false)
                .environment(\.colorScheme, colorScheme)
                .dynamicTypeSize(dynamicTypeSize))
        })
        .frame(height: max(44, trackHeight))
    }

    @ViewBuilder private func sortControl(_ item: FeedKind) -> some View {
        if item == .toplist && selected == item {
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
            } label: { sortLabel(item) }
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

    private func sortLabel(_ item: FeedKind) -> some View {
        HStack(spacing: 4) {
            Text(item == .toplist ? "排行榜 · \(period.title)" : item.title)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            if item == .toplist {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold)).accessibilityHidden(true)
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 9)
        .frame(minWidth: 56, minHeight: trackHeight)
        .contentShape(Rectangle())
    }
}

struct HomeRailMetrics: Equatable {
    let period: TopRange
    let height: CGFloat
    let scheme: ColorScheme
    let typeSize: DynamicTypeSize
    let solid: Bool
}

@MainActor
private struct HomeSortScrollRail: UIViewControllerRepresentable {
    let selected: FeedKind
    let motion: HomeSwipeMotion
    let metrics: HomeRailMetrics
    let control: (FeedKind) -> AnyView

    func makeUIViewController(context: Context) -> HomeSortRailController { HomeSortRailController() }
    func updateUIViewController(_ controller: HomeSortRailController, context: Context) {
        controller.update(selected: selected, metrics: metrics, motion: motion, control: control)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: HomeSortRailController,
                      context: Context) -> CGSize? {
        CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 260, height: metrics.height)
    }
}

@MainActor
final class HomeSortRailController: UIViewController {
    private let scroll = UIScrollView()
    private let capsule = CALayer()
    private let sorts = FeedKind.allCases
    private weak var motion: HomeSwipeMotion?
    private var hosts: [UIHostingController<AnyView>] = []
    private var geometry: [CGRect] = []
    private var selected: FeedKind?
    private var metrics: HomeRailMetrics?
    private var lastWidth: CGFloat = 0
    private var needsSizing = true
    private var lastProgress: CGFloat = 0
    private var lastDrawnProgress: CGFloat?
    private var lastCapsuleX: CGFloat?

    override func loadView() {
        let container = UIView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.automaticallyAdjustsScrollIndicatorInsets = false
        scroll.isDirectionalLockEnabled = true
        scroll.accessibilityIdentifier = "home.sortMenu"
        capsule.cornerCurve = .continuous
        capsule.borderWidth = 0.5
        capsule.isHidden = true
        scroll.layer.addSublayer(capsule)
        container.addSubview(scroll)
        view = container
    }

    func update(selected: FeedKind, metrics: HomeRailMetrics, motion: HomeSwipeMotion,
                control: (FeedKind) -> AnyView) {
        loadViewIfNeeded()
        let previous = self.selected
        let oldMetrics = self.metrics
        self.selected = selected
        self.metrics = metrics
        motion.connect(self)
        self.motion = motion
        lastProgress = motion.currentPosition(fallback: sorts.firstIndex(of: selected) ?? 0)
        if hosts.isEmpty {
            hosts = sorts.map { item in
                let host = UIHostingController(rootView: control(item))
                host.safeAreaRegions = []
                host.view.backgroundColor = .clear
                addChild(host)
                scroll.addSubview(host.view)
                host.didMove(toParent: self)
                return host
            }
        } else {
            for (index, sort) in sorts.enumerated() where oldMetrics != metrics ||
                (previous != selected && (sort == previous || sort == selected)) {
                hosts[index].rootView = control(sort)
            }
        }
        if oldMetrics != metrics {
            updateMaterial(metrics)
            needsSizing = true
            view.setNeedsLayout()
        }
    }

    // One translucent composite over the native scroll edge. No separate live
    // backdrop sampler per sort button or per intermediate capsule width.
    private func updateMaterial(_ metrics: HomeRailMetrics) {
        let traits = UITraitCollection(userInterfaceStyle: metrics.scheme == .dark ? .dark : .light)
        let accent = UIColor(named: "AccentColor") ?? UIColor.systemMint
        capsule.backgroundColor = (metrics.solid ? UIColor.secondarySystemGroupedBackground :
            accent.withAlphaComponent(metrics.scheme == .dark ? 0.23 : 0.19)).resolvedColor(with: traits).cgColor
        capsule.borderColor = UIColor.label.withAlphaComponent(metrics.solid ? 0.25 : 0.13)
            .resolvedColor(with: traits).cgColor
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.bounds
        let width = scroll.bounds.width
        guard width.isFinite, width > 0, let metrics, !hosts.isEmpty else { return }
        let layoutChanged = needsSizing || width != lastWidth
        if needsSizing {
            needsSizing = false
            var x: CGFloat = 0
            geometry = hosts.map { host in
                let fitted = host.sizeThatFits(in: CGSize(width: 2048, height: metrics.height)).width
                let width = fitted.isFinite && fitted > 0 ? ceil(max(56, fitted)) : 140
                let frame = CGRect(x: x, y: 0, width: width, height: metrics.height)
                host.view.frame = frame
                x += width + 15
                return frame
            }
            scroll.contentSize = CGSize(width: max(0, x - 15), height: scroll.bounds.height)
            scroll.bounces = scroll.contentSize.width > width
        }
        if layoutChanged {
            lastWidth = width
            lastDrawnProgress = nil
            show(progress: lastProgress)
        }
    }

    func show(progress: CGFloat) {
        lastProgress = progress
        guard geometry.count == sorts.count, lastWidth > 0 else { return }
        let p = min(CGFloat(sorts.count - 1), max(0, progress))
        guard lastDrawnProgress != p else { return }
        lastDrawnProgress = p
        let lower = Int(p), upper = min(sorts.count - 1, lower + 1)
        let fraction = p - CGFloat(lower)
        let a = geometry[lower], b = geometry[upper]
        let center = a.midX + (b.midX - a.midX) * fraction
        let width = a.width + (b.width - a.width) * fraction
        let limit = max(0, scroll.contentSize.width - lastWidth)
        // Keep the previous rail position until the interpolated capsule would
        // be clipped. Continually centering it cancels the visible movement.
        let from = min(limit, max(0, scroll.contentOffset.x))
        let minimum = max(0, center + width / 2 + 4 - lastWidth)
        let maximum = min(limit, center - width / 2 - 4)
        let offset = minimum < maximum ? min(maximum, max(minimum, from)) :
            min(limit, max(0, center - lastWidth / 2))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capsule.bounds = CGRect(x: 0, y: 0, width: width, height: a.height)
        capsule.cornerRadius = a.height / 2
        capsule.position = CGPoint(x: center, y: a.midY)
        capsule.isHidden = false
        if abs(scroll.contentOffset.x - offset) > 0.15 {
            scroll.setContentOffset(CGPoint(x: offset, y: 0), animated: false)
        }
        for (index, host) in hosts.enumerated() {
            host.view.alpha = 0.47 + 0.53 * max(0, 1 - abs(CGFloat(index) - p))
        }
        CATransaction.commit()
        #if DEBUG && targetEnvironment(simulator)
        let x = capsule.position.x - scroll.contentOffset.x
        if PresentationFixture.exercisesHomeMotion {
            motion?.observeRail(previousX: lastCapsuleX, currentX: x)
        }
        lastCapsuleX = x
        #endif
    }
}
