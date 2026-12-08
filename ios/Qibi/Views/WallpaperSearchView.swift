import SwiftUI
import UIKit

struct WallpaperSearchRoute: Hashable {
    let query: String
}

enum WallpaperSearchHistory {
    private static let limit = 12

    static func visible(in json: String) -> [String] {
        // Old installations already use this JSON string. Do not rewrite it on read.
        var seen = Set<String>()
        return Array((decode(json) ?? []).filter { seen.insert($0).inserted }.prefix(limit))
    }

    static func remove(_ query: String, from json: String) -> String? {
        guard let existing = decode(json) else { return nil }
        return encode(existing.filter { $0 != query })
    }

    static func record(_ query: String, in json: String) -> String? {
        guard let existing = decode(json) else { return nil }
        var seen: Set<String> = [query]
        let updated = [query] + existing.filter { seen.insert($0).inserted }
        return encode(Array(updated.prefix(limit)))
    }

    private static func decode(_ json: String) -> [String]? {
        try? JSONDecoder().decode([String].self, from: Data(json.utf8))
    }

    private static func encode(_ queries: [String]) -> String? {
        guard let data = try? JSONEncoder().encode(queries) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
struct WallpaperSearchView: View {
    @Binding var draft: String
    @Binding var historyJSON: String
    let usesNativeField: Bool
    let isNativeFieldActive: Bool
    let isNativeFieldEditing: Bool
    let submit: (String) -> Void
    let close: () -> Void
    @FocusState private var fallbackFocused: Bool

    // The supplied reference's visible terms, not a live ranking or an API response.
    private static let suggestions = [
        "video games", "black holes", "fantasy art", "illustration", "futuristic", "abstract",
        "cosplay", "pixel art", "sunset", "nature", "WLOP", "cyber", "earth", "linux", "dark"
    ]
    private var history: [String] { WallpaperSearchHistory.visible(in: historyJSON) }
    private var hasQuery: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !history.isEmpty { recentSearches }
                popularSearches
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
            if !usesNativeField {
                fallbackField
            } else if isNativeFieldEditing && hasQuery {
                // SwiftUI does not expose an AX identifier for the keyboard key.
                submitButton.padding(.trailing, 16)
            }
        }
        .background {
            QibiTheme.canvas.ignoresSafeArea()
            if #available(iOS 26.0, *), usesNativeField && isNativeFieldActive {
                NativeSearchFieldIdentifier().frame(width: 0, height: 0).allowsHitTesting(false)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("search.screen")
    }

    private var recentSearches: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                heading("最近搜索")
                Spacer()
                Button("全部清除") { historyJSON = "[]" }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("search.clearHistory")
            }
            ForEach(history, id: \.self) { value in
                HStack(spacing: 4) {
                    Button { submitQuery(value) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text(verbatim: value)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search.history.\(value)")

                    Button {
                        if let updated = WallpaperSearchHistory.remove(value, from: historyJSON) {
                            historyJSON = updated
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除搜索记录：\(value)")
                    .accessibilityIdentifier("search.history.delete.\(value)")
                }
            }
        }
    }

    private var popularSearches: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading("热门搜索")
                Spacer()
                Text("参考词")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("固定参考词，不是实时排行")
            }
            SearchChipFlow(spacing: 8) {
                ForEach(Self.suggestions, id: \.self) { word in
                    Button { submitQuery(word) } label: {
                        Text(verbatim: word)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .padding(.horizontal, 13)
                            .frame(minHeight: 32)
                            .background(QibiTheme.surface, in: Capsule())
                            .frame(minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search.suggestion.\(word)")
                }
            }
        }
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
    }

    private var submitButton: some View {
        Button("搜索") { submitQuery(draft) }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .disabled(!hasQuery)
            .accessibilityIdentifier("search.submit")
    }

    private var fallbackField: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("搜索", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($fallbackFocused)
                    .onSubmit { submitQuery(draft) }
                    .accessibilityIdentifier("search.field")
                if !draft.isEmpty {
                    Button { draft = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除关键词")
                    .accessibilityIdentifier("search.clearQuery")
                }
                if hasQuery { submitButton }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .qibiGlass(cornerRadius: 24, interactive: true)

            Button {
                fallbackFocused = false
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 46, height: 46)
                    .qibiGlass(cornerRadius: 24, interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出搜索，返回原标签")
            .accessibilityIdentifier("search.close")
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func submitQuery(_ value: String) {
        fallbackFocused = false
        submit(value)
    }
}

private struct SearchChipFlow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(of: subviews, within: proposal.width).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrangement(of: subviews, within: bounds.width).frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrangement(of subviews: Subviews, within width: CGFloat?) -> (size: CGSize, frames: [CGRect]) {
        let limit = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? .greatestFiniteMagnitude
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, contentWidth: CGFloat = 0
        var frames: [CGRect] = []
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let itemWidth = min(ideal.width, limit)
            let item = subview.sizeThatFits(ProposedViewSize(width: itemWidth, height: nil))
            if x > 0 && x + itemWidth > limit {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: itemWidth, height: item.height))
            contentWidth = max(contentWidth, x + itemWidth)
            rowHeight = max(rowHeight, item.height)
            x += itemWidth + spacing
        }
        return (CGSize(width: contentWidth, height: y + rowHeight), frames)
    }
}

/// SwiftUI exposes no identifier for its synthesized field. Bridge only AX,
/// without replacing the system control, its delegate, focus, or tab behavior.
@available(iOS 26.0, *)
private struct NativeSearchFieldIdentifier: UIViewRepresentable {
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ uiView: Marker, context: Context) { uiView.refreshIdentifier() }

    final class Marker: UIView {
        private var retry: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            refreshIdentifier()
        }

        func refreshIdentifier() {
            retry?.cancel()
            guard window != nil else { return }
            // Tab and navigation transitions can install the native field after
            // this view has moved into its window; retry for just that transition.
            retry = Task { @MainActor [weak self] in
                for _ in 0..<6 {
                    guard let self, !Task.isCancelled, let window = self.window else { return }
                    if let field = Self.searchField(in: window) {
                        field.accessibilityIdentifier = "search.field"
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }

        private static func searchField(in view: UIView) -> UISearchTextField? {
            guard !view.isHidden, view.alpha > 0.01 else { return nil }
            if let field = view as? UISearchTextField, !field.bounds.isEmpty { return field }
            for subview in view.subviews.reversed() {
                if let field = searchField(in: subview) { return field }
            }
            return nil
        }
    }
}
