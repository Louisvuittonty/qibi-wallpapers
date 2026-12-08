import Foundation
import XCTest
@testable import Qibi

final class BlockedWallpaperStoreTests: XCTestCase {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "BlockedWallpaperStoreTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("无测试存储") }
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults)
    }

    @MainActor
    func testReportPageUsesOnlyTheOfficialWallpaperIDRoute() {
        XCTAssertEqual(WallpaperDetailView.reportPage(for: "AbC123")?.absoluteString,
                       "https://wallhaven.cc/w/abc123")
        for invalid in ["../abc", "q?x=12", "abc123\n", "https://example.com"] {
            XCTAssertNil(WallpaperDetailView.reportPage(for: invalid))
        }
    }

    @MainActor
    func testBlockingIsIdempotentAndRejectsInvalidIDs() {
        withDefaults { defaults in
            let store = BlockedWallpaperStore(defaults: defaults)
            for id in ["ABC123", "abc123", "x/y", "abc123\n", ""] { store.block(id) }
            XCTAssertTrue(store.contains("ABC123"))
            XCTAssertEqual(store.ids, ["abc123"])
        }
    }

    @MainActor
    func testRelaunchLoadsDistinctIDsFromLocalDefaults() {
        withDefaults { defaults in
            let first = BlockedWallpaperStore(defaults: defaults)
            first.block("abc123")
            first.block("xyz987")
            XCTAssertEqual(BlockedWallpaperStore(defaults: defaults).ids, ["abc123", "xyz987"])
            XCTAssertEqual(defaults.stringArray(forKey: BlockedWallpaperStore.defaultsKey), ["abc123", "xyz987"])
        }
    }

    @MainActor
    func testRestorePersistsWithoutAffectingOtherIDs() {
        withDefaults { defaults in
            let store = BlockedWallpaperStore(defaults: defaults)
            store.block("abc123")
            store.block("xyz987")
            store.restore("ABC123")
            store.restore("abc123")
            XCTAssertFalse(store.contains("abc123"))
            XCTAssertEqual(BlockedWallpaperStore(defaults: defaults).ids, ["xyz987"])
        }
    }

    @MainActor
    func testMalformedPreferencesPreserveValidEntriesAndCanRecover() {
        withDefaults { defaults in
            let key = BlockedWallpaperStore.defaultsKey
            defaults.set(["xyz987", "broken/id", 42, "XYZ987"] as [Any], forKey: key)
            XCTAssertEqual(BlockedWallpaperStore(defaults: defaults).ids, ["xyz987"])
            defaults.set("not an array", forKey: key)
            let repaired = BlockedWallpaperStore(defaults: defaults)
            XCTAssertTrue(repaired.ids.isEmpty)
            repaired.block("abc123")
            XCTAssertEqual(BlockedWallpaperStore(defaults: defaults).ids, ["abc123"])
        }
    }
}
