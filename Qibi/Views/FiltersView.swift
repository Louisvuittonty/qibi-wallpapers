import SwiftUI

struct FiltersView: View {
    @Environment(\.dismiss) private var dismiss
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
                    Label("仅展示原站标记为 SFW 的公开壁纸", systemImage: "checkmark.shield")
                        .font(.subheadline)
                    Text("热门排序展示最近一个月的排行榜。无需账号或 API 密钥，原站的访问限制仍然适用。")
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
                        apply(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
