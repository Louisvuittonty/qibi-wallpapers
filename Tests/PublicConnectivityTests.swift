import XCTest
import UIKit
@testable import Qibi

/// Intentionally online integration check: no credential and only public SFW content.
/// A network outage may fail this test; its name keeps it distinct from offline unit tests.
final class PublicConnectivityTests: XCTestCase {
    func testLivePublicListDetailAndThumbnailDecode() async throws {
        let api = WallhavenAPI()
        let page = try await api.search(query: "", kind: .latest, filters: SearchFilters(),
                                        page: 1, seed: nil, access: .publicOnly)
        let wallpaper = try XCTUnwrap(page.data.first)
        XCTAssertTrue(page.data.allSatisfy(\.isSFW))
        let detail = try await api.detail(id: wallpaper.id, access: .publicOnly)
        XCTAssertEqual(detail.id, wallpaper.id)
        XCTAssertTrue(detail.isSFW)
        let image = try await ImagePipeline.shared.image(for: wallpaper.thumbs.small, maxPixel: 160)
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 160)
    }
}
