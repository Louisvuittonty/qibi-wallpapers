import Foundation
import Combine

@MainActor
final class FavoritesStore: ObservableObject {
    @Published private(set) var wallpapers: [Wallpaper] = []
    @Published private(set) var errorMessage: String?

    private struct Archive: Codable {
        let version: Int
        let wallpapers: [Wallpaper]
    }
    private enum StorageError: Error { case unsupportedArchive, unsafeContent, changedOnDisk }

    private let fileManager: FileManager
    private let writeData: (Data, URL) throws -> Void
    private var fileURL: URL?
    private var expectedData: Data?
    private var writeBlocked = false

    /// Injection leaves FavoritesStore() unchanged for SwiftUI; tests use isolated temporary URLs.
    init(fileURL: URL? = nil, fileManager: FileManager = .default,
         writeData: @escaping (Data, URL) throws -> Void = { data, url in
             try data.write(to: url, options: .atomic)
         }) {
        self.fileManager = fileManager
        self.writeData = writeData
        do {
            if let fileURL {
                guard fileURL.isFileURL else { throw StorageError.unsupportedArchive }
                self.fileURL = fileURL
            } else {
                let support = try fileManager.url(for: .applicationSupportDirectory,
                                                  in: .userDomainMask, appropriateFor: nil, create: true)
                self.fileURL = support.appendingPathComponent("Qibi", isDirectory: true)
                    .appendingPathComponent("favorites.json", isDirectory: false)
            }
            try load()
        } catch {
            writeBlocked = true
            errorMessage = "收藏文件无法读取、格式不受支持或已损坏。原文件已保留，为避免覆盖，暂时禁用收藏更改；请恢复文件后重新打开应用。"
        }
    }

    func contains(_ wallpaper: Wallpaper) -> Bool {
        wallpapers.contains { $0.id == wallpaper.id }
    }

    func toggle(_ wallpaper: Wallpaper, access: APIAccess = .publicOnly) {
        guard canWrite else { return }
        var candidate = wallpapers
        if let index = candidate.firstIndex(where: { $0.id == wallpaper.id }) {
            // Revoking access hides sensitive favorites, but must never prevent removal.
            candidate.remove(at: index)
        } else {
            guard access.canView(wallpaper) else {
                errorMessage = "当前内容授权不允许添加此收藏；敏感内容需要 API Key 并明确开启访问。"
                return
            }
            candidate.insert(wallpaper, at: 0)
        }
        persist(candidate)
    }

    func removeAll() {
        guard canWrite else { return }
        persist([])
    }

    private var canWrite: Bool {
        guard !writeBlocked, fileURL != nil else {
            errorMessage = "收藏文件处于保护状态，未作任何修改。请恢复可读的收藏文件并重新打开应用后再试。"
            return false
        }
        return true
    }

    private func load() throws {
        guard let fileURL else { throw StorageError.unsupportedArchive }
        guard let data = try readExisting(fileURL) else { return }
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.version == 1 else { throw StorageError.unsupportedArchive }
        // Keep known sensitive metadata when access is revoked; visibility belongs to the UI.
        guard archive.wallpapers.allSatisfy({ PurityFilter.all.includes($0.purity) }) else {
            throw StorageError.unsafeContent
        }
        var ids = Set<String>()
        wallpapers = archive.wallpapers.filter { ids.insert($0.id).inserted }
        expectedData = data
    }

    private func readExisting(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
                return nil
            }
            throw error
        }
    }

    private func persist(_ candidate: [Wallpaper]) {
        guard let fileURL else { return }
        do {
            // Also protect against a file changed/corrupted by another store since initialization.
            guard try readExisting(fileURL) == expectedData else { throw StorageError.changedOnDisk }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(Archive(version: 1, wallpapers: candidate))
            // Reject invalid trusted-initializer URLs too, instead of saving a future corrupt library.
            _ = try JSONDecoder().decode(Archive.self, from: data)
            try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            try writeData(data, fileURL)
            expectedData = data
            wallpapers = candidate
            errorMessage = nil
        } catch StorageError.changedOnDisk {
            writeBlocked = true
            errorMessage = "收藏文件已在其他位置更改。为避免覆盖，已保留磁盘文件；请重新打开应用后重试。"
        } catch {
            // Transactional UI: a failed write leaves both the visible list and old file intact.
            // A later explicit toggle/removeAll can retry after storage becomes available.
            errorMessage = "收藏未能保存，现有收藏未更改。请检查可用存储空间与文件权限后重试。"
        }
    }
}
