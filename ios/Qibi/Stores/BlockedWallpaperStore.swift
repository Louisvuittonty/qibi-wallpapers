import Foundation
import Combine

/// A device-local display preference. No image, favorite or access record is modified.
@MainActor
final class BlockedWallpaperStore: ObservableObject {
    static let shared = BlockedWallpaperStore(defaults: .standard)
    static let defaultsKey = "wallpapers.blockedIDs.v1"

    @Published private(set) var ids: Set<String>
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        // Keep valid entries in a partially malformed list; a wrong top-level type is empty.
        let saved = defaults.array(forKey: Self.defaultsKey) ?? []
        ids = Set(saved.compactMap { ($0 as? String).flatMap(Self.normalizedID) })
    }

    func contains(_ id: String) -> Bool { ids.contains(id.lowercased()) }

    func block(_ id: String) {
        guard let id = Self.normalizedID(id), !ids.contains(id) else { return }
        ids.insert(id)
        persist()
    }

    func restore(_ id: String) {
        guard let id = Self.normalizedID(id), ids.contains(id) else { return }
        ids.remove(id)
        persist()
    }

    private static func normalizedID(_ id: String) -> String? {
        guard id.utf8.count == 6, Wallpaper.isValidID(id) else { return nil }
        return id.lowercased()
    }

    private func persist() {
        defaults.set(ids.sorted(), forKey: Self.defaultsKey)
    }
}
