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

    var body: some View {
        NavigationStack {
            Form {
                Section("内容分类") {
                    Picker("分类", selection: $draft.category) {
                        ForEach(WallpaperCategory.allCases) { category in
                            Text(category.title).tag(category)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    Picker("画面比例", selection: $draft.ratio) {
                        ForEach(AspectRatioFilter.allCases) { ratio in
                            Text(ratio.title).tag(ratio)
                        }
                    }
                    Picker("最低分辨率", selection: $draft.minimum) {
                        ForEach(MinimumResolution.allCases) { resolution in
                            Text(resolution.title).tag(resolution)
                        }
                    }
                } header: {
                    Text("适合你的屏幕")
                } footer: {
                    Text("比例和分辨率会同时生效。最低分辨率按宽 × 高匹配；查找竖屏壁纸时，建议选择竖屏比例与手机分辨率，或不限分辨率。")
                }
                Section {
                    Picker("内容级别", selection: $draft.purity) {
                        ForEach(PurityFilter.allCases.filter {
                            !$0.requiresSensitiveAccess || access.snapshot.canAccessSensitive
                        }) { purity in
                            Text(purity.title).tag(purity)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if !access.snapshot.canAccessSensitive {
                        Label("敏感内容筛选尚未开启", systemImage: "lock.shield")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("内容级别")
                } footer: {
                    Text(access.snapshot.canAccessSensitive
                         ? "内容分级由 Wallhaven 提供。仅按此处选择请求，不会采用账号中的默认分级。"
                         : "默认仅显示 SFW。请到“设置 → API Key 与内容”保存并验证自己的密钥，再确认允许敏感内容。")
                }
                Section {
                    Text("热门排序展示最近一个月的排行榜。原站的访问权限、内容分级与每分钟请求限制仍然适用。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Button("恢复默认筛选") { draft = SearchFilters() }
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("筛选壁纸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        var selection = draft
                        if !access.snapshot.canAccessSensitive { selection.purity = .sfw }
                        apply(selection)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
