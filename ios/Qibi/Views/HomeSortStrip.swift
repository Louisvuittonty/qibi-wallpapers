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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .footnote) private var trackHeight: CGFloat = 44

    var body: some View {
        HomeSortScrollRail(selected: selected, motion: motion,
                          metrics: .init(period: period, height: max(44, trackHeight), scheme: colorScheme,
                                         typeSize: dynamicTypeSize,
                                         solid: reduceTransparency || contrast == .increased,
                                         reduceMotion: reduceMotion),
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
    let reduceMotion: Bool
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
    // One live native surface moves below the six stable controls. It never
    // owns their hit testing, scroll extent, or per-frame SwiftUI layout.
    private let capsule = UIVisualEffectView(effect: nil)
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
        container.backgroundColor = .clear
        scroll.backgroundColor = .clear
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.automaticallyAdjustsScrollIndicatorInsets = false
        scroll.isDirectionalLockEnabled = true
        scroll.accessibilityIdentifier = "home.sortMenu"
        capsule.isUserInteractionEnabled = false
        capsule.accessibilityElementsHidden = true
        capsule.layer.cornerCurve = .continuous
        if #available(iOS 26.0, *) {
            capsule.cornerConfiguration = .capsule()
        } else {
            capsule.clipsToBounds = true
        }
        capsule.isHidden = true
        scroll.addSubview(capsule)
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

    // Restore b20's regular Liquid Glass and accent tint without putting a
    // separate sampler on each label. Configure only on metrics changes;
    // show(progress:) moves this persistent view, never rebuilds the effect.
    private func updateMaterial(_ metrics: HomeRailMetrics) {
        let traits = UITraitCollection(userInterfaceStyle: metrics.scheme == .dark ? .dark : .light)
        let accent = (UIColor(named: "AccentColor") ?? UIColor.systemMint).resolvedColor(with: traits)
        capsule.overrideUserInterfaceStyle = metrics.scheme == .dark ? .dark : .light
        capsule.backgroundColor = .clear
        capsule.layer.borderWidth = 0
        capsule.layer.borderColor = nil
        if metrics.solid {
            capsule.effect = nil
            capsule.backgroundColor = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
            capsule.layer.borderWidth = 1
            capsule.layer.borderColor = UIColor.label.withAlphaComponent(0.18)
                .resolvedColor(with: traits).cgColor
        } else if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.tintColor = accent.withAlphaComponent(0.20)
            glass.isInteractive = !metrics.reduceMotion
            capsule.effect = glass
        } else {
            // iOS 17-18 use a real system material, not a painted glass look.
            capsule.effect = UIBlurEffect(style: .systemUltraThinMaterial)
            capsule.layer.borderWidth = 0.5
            capsule.layer.borderColor = accent.withAlphaComponent(0.12).cgColor
        }
        #if DEBUG && targetEnvironment(simulator)
        if PresentationFixture.exercisesHomeMotion {
            // Read back the installed provider, not the intended branch. Tests
            // inspect home.sortMenu.value; no observed state is published and
            // this proof is never recomputed by show(progress:).
            let provider = capsule.effect.map { String(describing: type(of: $0)) } ?? "none"
            let viewType = String(describing: type(of: capsule))
            let surfaces = scroll.subviews.filter { $0 is UIVisualEffectView }.count
            var native = false
            var corners = "legacy-radius"
            if #available(iOS 26.0, *) {
                native = capsule.effect is UIGlassEffect
                corners = capsule.cornerConfiguration == .capsule() ? "capsule" : "other"
            }
            scroll.accessibilityValue = "view=\(viewType);provider=\(provider);native=\(native ? 1 : 0);corners=\(corners);surfaces=\(surfaces);solid=\(metrics.solid ? 1 : 0)"
        }
        #endif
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
        UIView.performWithoutAnimation {
            capsule.bounds = CGRect(x: 0, y: 0, width: width, height: a.height)
            if #unavailable(iOS 26.0) { capsule.layer.cornerRadius = a.height / 2 }
            capsule.center = CGPoint(x: center, y: a.midY)
            capsule.isHidden = false
        }
        if abs(scroll.contentOffset.x - offset) > 0.15 {
            scroll.setContentOffset(CGPoint(x: offset, y: 0), animated: false)
        }
        for (index, host) in hosts.enumerated() {
            host.view.alpha = 0.47 + 0.53 * max(0, 1 - abs(CGFloat(index) - p))
        }
        CATransaction.commit()
        #if DEBUG && targetEnvironment(simulator)
        let x = capsule.center.x - scroll.contentOffset.x
        if PresentationFixture.exercisesHomeMotion {
            motion?.observeRail(previousX: lastCapsuleX, currentX: x)
        }
        lastCapsuleX = x
        #endif
    }
}
