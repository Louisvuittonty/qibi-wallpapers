import SwiftUI

@MainActor
struct FavoritesView: View {
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @ObservedObject private var blocked = BlockedWallpaperStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var photoSaver = PhotoSaver()
    @State private var search = ""
    @State private var searchDraft = ""
    @State private var showsSearch = false
    @State private var showsLocalInfo = false
    private struct BatchSaveRequest {
        let wallpapers: [Wallpaper]
        let accessRevision: UUID
    }

    @State private var confirmsBatchSave = false
    @State private var batchSaveRequest: BatchSaveRequest?
    @State private var batchTask: Task<Void, Never>?
    @State private var batchStatus: String?

    private var visible: [Wallpaper] {
        let policy = access.snapshot
        return favorites.wallpapers.filter { policy.canView($0) && !blocked.contains($0.id) }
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
        return ScrollView {
            LazyVStack(spacing: 0) {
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
            }
            .frame(maxWidth: 1400)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 100)
        }
        .scrollClipDisabled()
        .qibiBrowseTopBar { header(count: available.count, canSave: !available.isEmpty) }
        .background { QibiCanvas() }
        .navigationTitle("收藏")
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showsLocalInfo) {
            localInfoSheet
        }
        .alert("收藏内搜索", isPresented: $showsSearch) {
            TextField("编号、分辨率或标签", text: $searchDraft)
            Button("搜索") { search = searchDraft }
            Button("清除筛选") { search = "" }
            Button("取消", role: .cancel) { }
        }
        .alert("保存到相册", isPresented: $confirmsBatchSave, presenting: batchSaveRequest) { request in
            Button("取消", role: .cancel) { batchSaveRequest = nil }
            Button("保存") {
                batchSaveRequest = nil
                saveBatch(request)
            }
        } message: { request in
            Text("你有 \(request.wallpapers.count) 张收藏壁纸，要保存到相册吗？")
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
        .onChange(of: access.revision) { _, _ in
            confirmsBatchSave = false
            batchSaveRequest = nil
            batchTask?.cancel()
        }
        .onChange(of: blocked.ids) { previous, current in
            guard batchTask != nil else { return }
            let added = current.subtracting(previous)
            if favorites.wallpapers.contains(where: { added.contains($0.id.lowercased()) }) {
                batchTask?.cancel()
            }
        }
        .accessibilityIdentifier("favorites.screen")
    }

    private var localInfoSheet: some View {
        NavigationStack {
            List {
                Section {
                    Text("收藏仅保存在此设备上。栖壁不会将收藏上传或同步到 iCloud。")
                }
                Section {
                    if blocked.ids.isEmpty {
                        Text("暂无屏蔽的壁纸").foregroundStyle(.secondary)
                    } else {
                        ForEach(blocked.ids.sorted(), id: \.self) { id in
                            HStack {
                                Text(verbatim: id).font(.body.monospaced())
                                Spacer()
                                Button("恢复显示") { blocked.restore(id) }
                                    .buttonStyle(.borderless)
                                    .frame(minHeight: 44)
                                    .accessibilityLabel("恢复显示壁纸 \(id)")
                                    .accessibilityIdentifier("favorites.restore.\(id)")
                            }
                        }
                    }
                } header: {
                    Text("本机屏蔽（\(blocked.ids.count)）")
                } footer: {
                    Text("这里只记录壁纸编号，不删除收藏。恢复后，壁纸仍按当前的内容授权和筛选显示。")
                }
            }
            .navigationTitle("本机收藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showsLocalInfo = false }
                }
            }
        }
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
                    .accessibilityHint("查看本机说明，或恢复已屏蔽的壁纸")
                    .accessibilityIdentifier("favorites.localInfo")
                Spacer()
                Button { confirmBatchSave() } label: { headerIcon("square.and.arrow.down.on.square") }
                    .disabled(!canSave || batchTask != nil)
                    .accessibilityLabel("保存收藏到相册")
                    .accessibilityIdentifier("favorites.saveAll")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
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
                 ? "收藏记录仍在；本机屏蔽或内容授权可能隐藏了这些壁纸。" : "试试壁纸编号、分辨率或已有标签。")
        }
    }

    private func confirmBatchSave() {
        let wallpapers = visible
        guard batchTask == nil, !wallpapers.isEmpty else { return }
        batchSaveRequest = BatchSaveRequest(wallpapers: wallpapers, accessRevision: access.revision)
        confirmsBatchSave = true
    }

    private func maySave(_ wallpaper: Wallpaper, revision: UUID) -> Bool {
        !Task.isCancelled && access.revision == revision && access.snapshot.canView(wallpaper) &&
            !blocked.contains(wallpaper.id)
    }

    private func saveBatch(_ request: BatchSaveRequest) {
        guard batchTask == nil, access.revision == request.accessRevision, !request.wallpapers.isEmpty else { return }
        batchTask = Task { @MainActor in
            defer { batchTask = nil }
            var saved = 0
            var failure: String?
            let count = request.wallpapers.count
            for item in request.wallpapers {
                guard maySave(item, revision: request.accessRevision) else { break }
                batchStatus = "正在保存 \(saved + 1) / \(count)"
                let original: Wallpaper
                do {
                    // As with single-image viewing, verify a restricted favorite with
                    // the current account before downloading its original.
                    original = item.isSFW ? item : try await WallhavenAPI.shared.detail(id: item.id, access: access.snapshot)
                } catch {
                    guard !Task.isCancelled, access.revision == request.accessRevision else { break }
                    let apiError = error as? WallhavenAPIError
                    failure = apiError?.errorDescription ?? "暂时无法验证这张壁纸的访问权限。"
                    access.reportAuthorizationFailure(apiError, for: request.accessRevision)
                    break
                }
                guard await photoSaver.save(original, whileAllowed: { maySave(original, revision: request.accessRevision) }) else {
                    failure = photoSaver.message
                    break
                }
                saved += 1
            }
            if saved == count {
                batchStatus = "已保存 \(saved) 张到相册。"
            } else if Task.isCancelled {
                batchStatus = "已取消，\(saved) 张已保存。"
            } else {
                batchStatus = "已保存 \(saved) 张。\(failure ?? "未完成全部保存。")"
            }
        }
    }
}
