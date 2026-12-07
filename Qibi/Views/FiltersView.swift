import SwiftUI

struct FiltersView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var access: AccessStore
    @State private var draft: SearchFilters
    private let apply: (SearchFilters) -> Void

    init(filters: SearchFilters, apply: @escaping (SearchFilters) -> Void) {
        _draft = State(initialValue: filters)
        self.apply = apply
    }

    private var displayedPurity: PurityFilter {
        access.snapshot.canAccessSensitive ? draft.purity : .sfw
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    QibiGlassSection("内容分类") {
                        Picker("分类", selection: $draft.category) {
                            ForEach(WallpaperCategory.allCases) { category in
                                Text(category.title).tag(category)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("filters.category")
                    }
                    QibiGlassSection("适合你的屏幕", footer: "比例和分辨率会同时生效。最低分辨率按宽 × 高匹配；查找竖屏壁纸时，建议选择竖屏比例与手机分辨率，或不限分辨率。") {
                        Picker("画面比例", selection: $draft.ratio) {
                            ForEach(AspectRatioFilter.allCases) { ratio in
                                Text(ratio.title).tag(ratio)
                            }
                        }
                        .accessibilityIdentifier("filters.ratio")
                        Divider()
                        Picker("最低分辨率", selection: $draft.minimum) {
                            ForEach(MinimumResolution.allCases) { resolution in
                                Text(resolution.title).tag(resolution)
                            }
                        }
                        .accessibilityIdentifier("filters.minimum")
                    }
                    QibiGlassSection("内容级别", footer: purityFooter) {
                        ForEach(PurityFilter.allCases.filter {
                            !$0.requiresSensitiveAccess || access.snapshot.canAccessSensitive
                        }) { purity in
                            Button {
                                // Only an explicit selection (or reset) changes remembered intent.
                                draft.purity = purity
                            } label: {
                                HStack(spacing: 12) {
                                    Text(purity.title)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    Image(systemName: displayedPurity == purity ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(displayedPurity == purity ? QibiTheme.accent : .secondary)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(displayedPurity == purity ? .isSelected : [])
                            .accessibilityIdentifier("filters.purity.\(purity.rawValue)")
                        }
                        if !access.snapshot.canAccessSensitive {
                            Divider()
                            Label("当前仅允许 SFW", systemImage: "lock.shield")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if draft.purity.requiresSensitiveAccess {
                                Text("已记住：\(draft.purity.title)。授权恢复前不会请求或展示这一分级；仅调整其他筛选不会清除记忆。")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("filters.pendingPurity")
                            }
                        }
                    }
                    QibiGlassSection("本机筛选记忆", footer: "热门排序展示最近一个月的排行榜。原站权限、内容分级与请求限制仍然适用。") {
                        Label("自动记住上次应用的筛选", systemImage: "checkmark.circle")
                            .font(.subheadline)
                        Text("重新打开应用无需重复选择。这里保存的只是筛选偏好，不是 API key，也不能替代内容授权。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Divider()
                        Button("恢复默认筛选") { draft = SearchFilters() }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .accessibilityIdentifier("filters.reset")
                    }
                }
                .padding(18)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .background { QibiCanvas() }
            .pickerStyle(.menu)
            .navigationTitle("筛选壁纸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("filters.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        // Authorization is enforced by DiscoverView's effective filter and
                        // APIAccess snapshot, not by destroying the saved preference here.
                        apply(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("filters.apply")
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var purityFooter: String {
        access.snapshot.canAccessSensitive
            ? "内容分级由 Wallhaven 提供；应用后将记住选择，不使用账号默认分级。"
            : "首次使用请到“设置 → API Key 与内容”保存并验证自己的密钥，再确认允许敏感内容。已确认的本机选择会自动恢复并复核；授权不可用时仍只显示 SFW。"
    }
}
