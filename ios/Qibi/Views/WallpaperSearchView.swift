import SwiftUI

@MainActor
struct WallpaperSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("search.history") private var historyJSON = "[]"
    @State private var draft = ""
    @State private var submitted = ""
    @State private var showsResults = false
    @FocusState private var focused: Bool

    private let suggestions = [("自然", "nature"), ("太空", "space"), ("极简", "minimalism"),
                               ("动漫", "anime"), ("城市", "cityscape"), ("海洋", "ocean")]
    private var history: [String] {
        guard let data = historyJSON.data(using: .utf8),
              let values = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Array(values.prefix(12))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索壁纸，如 nature", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($focused)
                        .onSubmit { submit(draft) }
                        .accessibilityIdentifier("search.field")
                    if !draft.isEmpty {
                        Button { draft = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("清除关键词")
                    }
                    Button("搜索") { submit(draft) }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("search.submit")
                }
                .padding(.horizontal, 16)
                .qibiGlass(cornerRadius: 24, interactive: true)
                if !history.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("最近搜索").font(.title3.bold())
                            Spacer()
                            Button("清除") { historyJSON = "[]" }
                                .font(.footnote).foregroundStyle(.secondary)
                                .accessibilityIdentifier("search.clearHistory")
                        }
                        ForEach(history, id: \.self) { value in
                            Button { draft = value; submit(value) } label: {
                                HStack {
                                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                                    Text(value).foregroundStyle(.primary).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.left").foregroundStyle(.secondary)
                                }
                                .font(.subheadline)
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text("探索主题").font(.title3.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                        ForEach(suggestions.indices, id: \.self) { index in
                            Button {
                                draft = suggestions[index].1
                                submit(suggestions[index].1)
                            } label: {
                                Text(suggestions[index].0)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .qibiGlass(cornerRadius: 24, interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("原站主要使用英文标签。也支持 +nature -people 等搜索语法。搜索结果默认显示安全内容，可在结果页另行筛选。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
        }
        .navigationDestination(isPresented: $showsResults) {
            WallpaperCollectionView(title: submitted, query: submitted)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("search.screen")
    }

    private func submit(_ value: String) {
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        focused = false
        submitted = query
        let updated = [query] + history.filter { $0 != query }
        if let data = try? JSONEncoder().encode(Array(updated.prefix(12))),
           let text = String(data: data, encoding: .utf8) { historyJSON = text }
        showsResults = true
    }
}
