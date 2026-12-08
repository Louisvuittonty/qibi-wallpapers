import SwiftUI

struct FiltersView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private var opaqueControls: Bool { reduceTransparency || contrast == .increased }
    @EnvironmentObject private var access: AccessStore
    @State private var draft: SearchFilters
    @State private var showsAdvanced: Bool
    @State private var showsAccessSettings = false
    @ScaledMetric(relativeTo: .subheadline) private var directionMinWidth: CGFloat = 96
    @ScaledMetric(relativeTo: .subheadline) private var directionIconHeight: CGFloat = 46
    @ScaledMetric(relativeTo: .subheadline) private var directionLabelHeight: CGFloat = 24
    private let apply: (SearchFilters) -> Void
    private let categories: [WallpaperCategory] = [.general, .anime, .people]
    private let orientations: [AspectRatioFilter] = [.any, .landscape, .portrait]

    init(filters: SearchFilters, apply: @escaping (SearchFilters) -> Void) {
        _draft = State(initialValue: filters)
        _showsAdvanced = State(initialValue: filters.minimum != .any
                               || filters.ratio == .square || filters.ratio == .ultrawide)
        self.apply = apply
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
                .padding(.top, 8)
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
        .presentationDragIndicator(.visible)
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
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var orientationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("方向")
            GeometryReader { geometry in
                let cellWidth = max(directionMinWidth, (geometry.size.width - 12) / 3)
                ScrollView(.horizontal, showsIndicators: false) {
                    QibiGlassControls(spacing: 12) {
                        HStack(spacing: 4) {
                            ForEach(orientations) { ratio in
                                let selected = draft.ratio == ratio
                                Button { draft.ratio = ratio } label: {
                                    VStack(spacing: 8) {
                                        Image(systemName: orientationSymbol(ratio))
                                            .font(.system(size: 26, weight: .regular))
                                            .frame(width: cellWidth, height: directionIconHeight)
                                            .qibiGlass(cornerRadius: 26,
                                                       tint: selected ? QibiTheme.accent.opacity(0.24) : nil,
                                                       interactive: true)
                                            .overlay {
                                                if selected && opaqueControls {
                                                    Capsule().strokeBorder(Color.primary, lineWidth: 2)
                                                }
                                            }
                                        Text(orientationTitle(ratio))
                                            .font(.subheadline.weight(.semibold))
                                            .frame(width: cellWidth)
                                            .frame(minHeight: directionLabelHeight)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .foregroundStyle(.primary)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(orientationTitle(ratio))
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityIdentifier("filters.ratio.\(ratio.rawValue)")
                            }
                        }
                        .padding(2)
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("filters.ratio")
            }
            .frame(height: directionIconHeight + directionLabelHeight + 20)

            if !orientations.contains(draft.ratio) {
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
                    .padding(.vertical, 11)
                    .frame(minHeight: 52)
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

    private func orientationTitle(_ ratio: AspectRatioFilter) -> String {
        switch ratio {
        case .landscape: return "横向"
        case .portrait: return "纵向"
        default: return "全部"
        }
    }

    private func orientationSymbol(_ ratio: AspectRatioFilter) -> String {
        switch ratio {
        case .landscape: return "rectangle"
        case .portrait: return "rectangle.portrait"
        default: return "ipad.and.iphone"
        }
    }

    private var purityFooter: String {
        access.snapshot.canAccessSensitive
            ? "内容分级由 Wallhaven 提供。保留所有分级组合偏好；应用后记住选择，不使用账号默认分级。"
            : "敏感内容须验证自己的密钥并主动确认授权。进入设置或验证密钥不会自动开启授权；授权不可用时始终仅展示 SFW。"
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
