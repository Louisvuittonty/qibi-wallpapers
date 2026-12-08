import SwiftUI

@MainActor
struct FavoritesView: View {
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var photoSaver = PhotoSaver()
    @State private var search = ""
    @State private var searchDraft = ""
    @State private var showsSearch = false
    @State private var showsLocalInfo = false
    @State private var confirmsBatchSave = false
    @State private var batchTask: Task<Void, Never>?
    @State private var batchStatus: String?

    private var visible: [Wallpaper] {
        let policy = access.snapshot
        return favorites.wallpapers.filter { policy.canView($0) }
    }

    private func filtered(_ wallpapers: [Wallpaper]) -> [Wallpaper] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return wallpapers }
        return wallpapers.filter {
            $0.id.localizedCaseInsensitiveContains(term) ||
            $0.resolution.localizedCaseInsensitiveContains(term) ||
            $0.category.localizedCaseInsensitiveContains(term) ||
            ($0.tags ?? []).contains { $0.name.localizedCaseInsensitiveContains(term) }
        }
    }

    var body: some View {
        let available = visible
        let results = filtered(available)
        let batch = available.filter(\.isSFW)
        return ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    if results.isEmpty {
                        emptyState(available: available)
                            .frame(minHeight: 330)
                    } else {
                        WallpaperGrid(wallpapers: results, showsFavoriteBadge: false)
                        Text("没有更多内容了")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 14)
                    }
                } header: {
                    header(count: available.count, canSave: !batch.isEmpty)
                }
            }
            .frame(maxWidth: 1400)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 100)
        }
        .scrollClipDisabled()
        .background { QibiCanvas() }
        .navigationTitle("收藏")
        .toolbar(.hidden, for: .navigationBar)
        .alert("本机收藏", isPresented: $showsLocalInfo) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text("收藏仅保存在此设备上。栖壁不会将收藏上传或同步到 iCloud。")
        }
        .alert("收藏内搜索", isPresented: $showsSearch) {
            TextField("编号、分辨率或标签", text: $searchDraft)
            Button("搜索") { search = searchDraft }
            Button("清除筛选") { search = "" }
            Button("取消", role: .cancel) { }
        }
        .confirmationDialog("保存到相册", isPresented: $confirmsBatchSave, titleVisibility: .visible) {
            Button("保存 \(batch.count) 张") { saveBatch(batch) }
            Button("取消", role: .cancel) { }
        } message: {
            Text("将本机收藏的 \(batch.count) 张安全壁纸逐张保存到相册。其他分级仍可逐张保存。")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let batchStatus {
                HStack(spacing: 8) {
                    Text(batchStatus).font(.footnote).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if batchTask != nil {
                        Button("取消") { batchTask?.cancel() }
                    } else {
                        Button("关闭") { self.batchStatus = nil }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .qibiGlass(cornerRadius: 18)
                .padding(.horizontal, 20).padding(.bottom, 6)
                .accessibilityIdentifier("favorites.saveStatus")
            }
        }
        .onDisappear { batchTask?.cancel() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { batchTask?.cancel() } }
        .onChange(of: access.revision) { _, _ in batchTask?.cancel() }
        .accessibilityIdentifier("favorites.screen")
    }

    private func header(count: Int, canSave: Bool) -> some View {
        ZStack {
            VStack(spacing: 1) {
                Text("收藏").font(.headline)
                Text("(\(count))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("收藏，\(count) 张")
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("favorites.title")
            .contextMenu {
                Button("收藏内搜索", systemImage: "magnifyingglass") {
                    searchDraft = search
                    showsSearch = true
                }
                if !search.isEmpty { Button("清除筛选") { search = "" } }
            }
            HStack {
                Button { showsLocalInfo = true } label: { headerIcon("icloud.slash") }
                    .accessibilityLabel("本机收藏，无云端同步")
                    .accessibilityIdentifier("favorites.localInfo")
                Spacer()
                Button { confirmsBatchSave = true } label: { headerIcon("square.and.arrow.down.on.square") }
                    .disabled(!canSave || batchTask != nil)
                    .accessibilityLabel("保存收藏到相册")
                    .accessibilityIdentifier("favorites.saveAll")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .background { BrowseHeaderBackdrop() }
    }

    private func headerIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .medium))
            .frame(width: 44, height: 44)
            .qibiGlass(cornerRadius: 22, interactive: true)
            .contentShape(Circle())
    }

    private func emptyState(available: [Wallpaper]) -> some View {
        let actualEmpty = favorites.wallpapers.isEmpty
        let text = actualEmpty ? "暂无收藏" : available.isEmpty ? "没有当前可显示的收藏" : "收藏中没有找到"
        let symbol = actualEmpty ? "heart" : available.isEmpty ? "lock.shield" : "magnifyingglass"
        return ContentUnavailableView {
            Label(text, systemImage: symbol)
        } description: {
            Text(actualEmpty ? "将喜欢的壁纸加入收藏，即可保存在这里。" : available.isEmpty
                 ? "部分收藏因内容授权而隐藏，记录没有删除。" : "试试壁纸编号、分辨率或已有标签。")
        }
    }

    private func saveBatch(_ batch: [Wallpaper]) {
        guard batchTask == nil, !batch.isEmpty else { return }
        batchTask = Task { @MainActor in
            defer { batchTask = nil }
            var saved = 0
            for item in batch {
                guard !Task.isCancelled, item.isSFW, access.snapshot.canView(item) else { break }
                batchStatus = "正在保存 \(saved + 1) / \(batch.count)"
                guard await photoSaver.save(item) else { break }
                saved += 1
            }
            if saved == batch.count {
                batchStatus = "已保存 \(saved) 张到相册。"
            } else if Task.isCancelled {
                batchStatus = "已取消，\(saved) 张已保存。"
            } else {
                batchStatus = "已保存 \(saved) 张。\(photoSaver.message ?? "未完成全部保存。")"
            }
        }
    }
}
