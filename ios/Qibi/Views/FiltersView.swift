import SwiftUI
import UIKit

struct FiltersView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private var opaqueControls: Bool { reduceTransparency || contrast == .increased }
    @State private var draft: SearchFilters
    enum Entry: Equatable {
        case home, collection
    }

    private let apply: (SearchFilters) -> Void
    private let entry: Entry
    private let categories: [WallpaperCategory] = [.general, .anime, .people]

    init(filters: SearchFilters, entry: Entry = .collection, apply: @escaping (SearchFilters) -> Void) {
        // Removed controls must not leave an invisible resolution/format filter.
        // Only applying this draft changes preferences; cancellation is read-only.
        var visibleFilters = filters
        visibleFilters.minimum = .any
        if ![AspectRatioFilter.any, .landscape, .portrait].contains(visibleFilters.ratio) {
            visibleFilters.ratio = .any
        }
        _draft = State(initialValue: visibleFilters)
        self.apply = apply
        self.entry = entry
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    orientationSection
                    categorySection
                }
                .padding(.horizontal, 20)
                .padding(.top, entry == .home ? 20 : 8)
                .padding(.bottom, 28)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .tint(.blue)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
        .modifier(FilterPresentationAppearance(opaque: opaqueControls))
    }

    private var header: some View {
        ZStack {
            Text("筛选")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .qibiGlass(cornerRadius: 23, interactive: true)
                }
                .accessibilityLabel("取消筛选")
                .accessibilityHint("关闭面板，不应用本次修改")
                .accessibilityIdentifier("filters.cancel")
                Spacer()
                Button {
                    // Only this explicit confirmation applies the local draft.
                    apply(draft)
                    dismiss()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background {
                            if opaqueControls { Circle().fill(.blue) }
                        }
                        .qibiGlass(cornerRadius: 23, tint: .blue, interactive: true)
                }
                .accessibilityLabel("应用筛选")
                .accessibilityIdentifier("filters.apply")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, entry == .home ? 18 : 12)
        .padding(.top, entry == .home ? 18 : 12)
        .padding(.bottom, entry == .home ? 16 : 10)
    }

    private var orientationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("方向")
            FilterDirectionRail(selection: $draft.ratio)

        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("类型")
            grouped {
                ForEach(categories) { category in
                    Toggle(category.title, isOn: Binding(
                        get: { draft.category.includes(category) },
                        set: { selected in
                            if selected != draft.category.includes(category) {
                                // The model refuses to turn off the last enabled category.
                                draft.category = draft.category.toggling(category)
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .tint(.green)
                    .padding(.horizontal, 16)
                    .padding(.vertical, entry == .home ? 9 : 11)
                    .frame(minHeight: entry == .home ? 50 : 52)
                    .accessibilityHint("可组合选择，至少保留一种类型")
                    .accessibilityIdentifier("filters.category.\(category.rawValue)")
                    if category != .people { Divider().padding(.horizontal, 16) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("filters.category")
        }
    }

    private func grouped<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .qibiGlass(cornerRadius: 22)
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

}

/// The native control owns both the track and its press/drag selection. The captions
/// are visual labels for its three equally wide segments, not separate AX targets.
@MainActor
private struct FilterDirectionRail: UIViewRepresentable {
    static let options: [(ratio: AspectRatioFilter, title: String, symbol: String)] = [
        (.any, "全部", "ipad.and.iphone"),
        (.landscape, "横向", "rectangle"),
        (.portrait, "纵向", "rectangle.portrait")
    ]

    @Binding private var selection: AspectRatioFilter
    @ScaledMetric(relativeTo: .subheadline) private var labelPointSize: CGFloat = 15

    init(selection: Binding<AspectRatioFilter>) { _selection = selection }

    private var labelFont: UIFont { .systemFont(ofSize: labelPointSize, weight: .semibold) }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> RailScrollView {
        let view = RailScrollView(font: labelFont)
        view.segments.addTarget(context.coordinator, action: #selector(Coordinator.selectionDidChange(_:)), for: .valueChanged)
        return view
    }

    func updateUIView(_ view: RailScrollView, context: Context) {
        context.coordinator.selection = $selection
        view.updateLabelFont(labelFont)
        let index = Self.options.firstIndex { $0.ratio == selection } ?? UISegmentedControl.noSegment
        if view.segments.selectedSegmentIndex != index {
            view.segments.selectedSegmentIndex = index
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RailScrollView, context: Context) -> CGSize? {
        let font = labelFont
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? RailScrollView.minimumWidth(for: font)
        return CGSize(width: width, height: RailScrollView.height(for: font))
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<AspectRatioFilter>

        init(selection: Binding<AspectRatioFilter>) { self.selection = selection }

        @objc func selectionDidChange(_ control: UISegmentedControl) {
            let options = FilterDirectionRail.options
            let index = control.selectedSegmentIndex
            guard options.indices.contains(index) else { return }
            let ratio = options[index].ratio
            if selection.wrappedValue != ratio { selection.wrappedValue = ratio }
        }
    }

    final class RailScrollView: UIScrollView {
        private static let trackHeight: CGFloat = 44
        private static let verticalInset: CGFloat = 8
        private static let horizontalInset: CGFloat = 6
        private static let captionSpacing: CGFloat = 6
        let segments: UISegmentedControl
        private let captions: [UILabel]
        private let captionsRow: UIStackView
        private let minimumContentWidth: NSLayoutConstraint

        init(font: UIFont) {
            let options = FilterDirectionRail.options
            let configuration = UIImage.SymbolConfiguration(pointSize: 24, weight: .regular)
            let actions = options.map { option in
                let image = UIImage(systemName: option.symbol, withConfiguration: configuration)
                image?.accessibilityLabel = option.title
                // UIKit draws the action's image in preference to its title.
                return UIAction(title: option.title, image: image) { _ in }
            }
            let control = UISegmentedControl(frame: .zero, actions: actions)
            let captions = options.map { option in
                let label = UILabel()
                label.text = option.title
                label.font = font
                label.textColor = .label
                label.textAlignment = .center
                return label
            }
            let row = UIStackView(arrangedSubviews: captions)
            let stack = UIStackView(arrangedSubviews: [control, row])
            segments = control
            self.captions = captions
            captionsRow = row
            minimumContentWidth = stack.widthAnchor.constraint(
                greaterThanOrEqualToConstant: RailScrollView.minimumStackWidth(for: font)
            )
            super.init(frame: .zero)

            accessibilityIdentifier = "filters.ratio"
            contentInsetAdjustmentBehavior = .never
            canCancelContentTouches = true
            showsVerticalScrollIndicator = false
            isDirectionalLockEnabled = true
            segments.accessibilityIdentifier = "filters.ratio.segments"
            segments.apportionsSegmentWidthsByContent = false
            row.distribution = .fillEqually
            row.accessibilityElementsHidden = true
            row.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapCaption(_:))))
            stack.axis = .vertical
            stack.spacing = Self.captionSpacing
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)

            let fitViewport = stack.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor, constant: -2 * Self.horizontalInset)
            fitViewport.priority = .defaultHigh
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor, constant: Self.horizontalInset),
                stack.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor, constant: -Self.horizontalInset),
                stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor, constant: Self.verticalInset),
                stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor, constant: -Self.verticalInset),
                contentLayoutGuide.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor),
                control.heightAnchor.constraint(equalToConstant: Self.trackHeight),
                fitViewport, minimumContentWidth
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        static func minimumWidth(for font: UIFont) -> CGFloat { minimumStackWidth(for: font) + 2 * horizontalInset }

        static func height(for font: UIFont) -> CGFloat {
            let labelHeight = max(font.lineHeight, captionBounds(for: font).height)
            return trackHeight + captionSpacing + ceil(labelHeight) + 4 + 2 * verticalInset
        }

        private static func minimumStackWidth(for font: UIFont) -> CGFloat {
            let cellWidth = max(96, ceil(captionBounds(for: font).width) + 24)
            return cellWidth * CGFloat(FilterDirectionRail.options.count)
        }

        private static func captionBounds(for font: UIFont) -> CGSize {
            FilterDirectionRail.options.reduce(.zero) { bounds, option in
                let size = (option.title as NSString).size(withAttributes: [.font: font])
                return CGSize(width: max(bounds.width, size.width), height: max(bounds.height, size.height))
            }
        }

        func updateLabelFont(_ font: UIFont) {
            guard captions.first?.font != font else { return }
            captions.forEach { $0.font = font }
            minimumContentWidth.constant = Self.minimumStackWidth(for: font)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let overflows = minimumContentWidth.constant + 2 * Self.horizontalInset > bounds.width + 0.5
            // No competing horizontal pan when all segments fit.
            if panGestureRecognizer.isEnabled != overflows { panGestureRecognizer.isEnabled = overflows }
            delaysContentTouches = overflows
        }

        override func touchesShouldCancel(in view: UIView) -> Bool {
            // With overflow, allow a quick scroll or a swipe on the captions, but
            // don't take over a press already being tracked by the native control.
            if view === segments || view.isDescendant(of: segments) { return false }
            return super.touchesShouldCancel(in: view)
        }

        @objc private func tapCaption(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: captionsRow)
            guard let index = captions.firstIndex(where: { $0.frame.contains(point) }),
                  index != segments.selectedSegmentIndex else { return }
            segments.selectedSegmentIndex = index
            segments.sendActions(for: .valueChanged)
        }
    }
}

private struct FilterPresentationAppearance: ViewModifier {
    let opaque: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !opaque {
            // Leave the system half-sheet's Liquid Glass presentation intact.
            // An explicit presentation material replaces that system surface.
            content
        } else {
            content
                .presentationCornerRadius(32)
                .presentationBackground(opaque
                    ? AnyShapeStyle(QibiTheme.canvas) : AnyShapeStyle(.ultraThinMaterial))
        }
    }
}
