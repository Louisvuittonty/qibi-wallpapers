import SwiftUI
import UIKit

struct FiltersView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private var opaqueControls: Bool { reduceTransparency || contrast == .increased }
    @EnvironmentObject private var access: AccessStore
    @State private var draft: SearchFilters
    @State private var showsAdvanced: Bool
    @State private var showsAccessSettings = false
    enum Entry: Equatable {
        case home, collection
    }

    private let apply: (SearchFilters) -> Void
    private let entry: Entry
    private let categories: [WallpaperCategory] = [.general, .anime, .people]

    init(filters: SearchFilters, entry: Entry = .collection, apply: @escaping (SearchFilters) -> Void) {
        _draft = State(initialValue: filters)
        _showsAdvanced = State(initialValue: filters.minimum != .any
                               || filters.ratio == .square || filters.ratio == .ultrawide)
        self.apply = apply
        self.entry = entry
    }

    // Display the effective authorization without destroying the user's remembered intent.
    private var displayedPurity: PurityFilter {
        access.snapshot.canAccessSensitive ? draft.purity : .sfw
    }

    private var availablePurities: [PurityFilter] {
        PurityFilter.allCases.filter { !$0.requiresSensitiveAccess || access.snapshot.canAccessSensitive }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    orientationSection
                    categorySection
                    puritySection
                    advancedSection
                    resetSection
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
        .sheet(isPresented: $showsAccessSettings) {
            NavigationStack {
                APIKeySettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showsAccessSettings = false }
                        }
                    }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(entry == .home ? .hidden : .visible)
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

            if !FilterDirectionRail.options.contains(where: { $0.ratio == draft.ratio }) {
                Text("已选：\(draft.ratio.title)，可在高级筛选中调整。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("filters.ratio.custom")
            }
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

    private var puritySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("内容分级")
            grouped {
                ForEach(availablePurities) { purity in
                    Button { draft.purity = purity } label: {
                        HStack(spacing: 12) {
                            Text(purity.title)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Image(systemName: displayedPurity == purity ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(displayedPurity == purity ? Color.blue : Color.secondary)
                                .font(.title3)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(displayedPurity == purity ? .isSelected : [])
                    .accessibilityIdentifier("filters.purity.\(purity.rawValue)")
                    if purity != availablePurities.last { Divider().padding(.horizontal, 16) }
                }
            }

            if !access.snapshot.canAccessSensitive {
                Label("当前仅允许 SFW", systemImage: "lock.shield")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if draft.purity.requiresSensitiveAccess {
                    Text("已记住：\(draft.purity.title)。授权恢复前不会请求或展示这一分级；仅调整其他筛选不会清除记忆。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("filters.pendingPurity")
                }
                Button { showsAccessSettings = true } label: {
                    HStack(spacing: 8) {
                        Label("API Key 与内容设置", systemImage: "key")
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("保存并验证密钥后，仍需主动确认内容授权")
                .accessibilityIdentifier("filters.apiKey")
            }
            Text(purityFooter)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var advancedSection: some View {
        DisclosureGroup(isExpanded: $showsAdvanced) {
            VStack(alignment: .leading, spacing: 16) {
                Divider()
                Picker("最低分辨率", selection: $draft.minimum) {
                    ForEach(MinimumResolution.allCases) { resolution in
                        Text(resolution.title).tag(resolution)
                    }
                }
                .accessibilityIdentifier("filters.minimum")
                Picker("比例与其他格式", selection: $draft.ratio) {
                    ForEach(AspectRatioFilter.allCases) { ratio in
                        Text(ratio.title).tag(ratio)
                    }
                }
                .accessibilityIdentifier("filters.ratio.advanced")
                Text("比例与最低分辨率同时生效。最低分辨率按宽 × 高匹配；竖向壁纸建议搭配手机分辨率，或选择不限分辨率。方形、超宽等额外比例仍可在这里选择。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline)
            .pickerStyle(.menu)
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text("高级筛选").font(.headline).foregroundStyle(.primary)
                Text("分辨率与更多比例")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .qibiGlass(cornerRadius: 20)
        .accessibilityIdentifier("filters.advanced")
    }

    private var resetSection: some View {
        VStack(spacing: 8) {
            Button("恢复默认筛选") {
                let defaults = SearchFilters()
                // Reset ONLY filter fields. Home's topRange/order remain untouched.
                draft.category = defaults.category
                draft.minimum = defaults.minimum
                draft.ratio = defaults.ratio
                draft.purity = defaults.purity
                showsAdvanced = false
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 16)
            .qibiGlass(cornerRadius: 22, interactive: true)
            .accessibilityIdentifier("filters.reset")
            Text("应用后自动记住筛选；恢复默认不会更改首页排序。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private func grouped<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .qibiGlass(cornerRadius: 22)
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var purityFooter: String {
        access.snapshot.canAccessSensitive
            ? "内容分级每次只能选择安全、敏感或成人其中一项；由 Wallhaven 提供，应用后记住选择。"
            : "内容分级每次只能选择安全、敏感或成人其中一项。敏感内容须验证自己的密钥并主动确认授权；授权不可用时始终仅展示 SFW。"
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
