import Foundation
import XCTest
@testable import Qibi

final class ImageDownloadProgressTests: XCTestCase {
    func testFloorsFractionsAndReportsOnlyForwardIntegerChanges() {
        var progress = ImageDownloadProgress()
        XCTAssertEqual(progress.advance(written: 1, expected: 300, contentLength: 300), 0)
        XCTAssertNil(progress.advance(written: 2, expected: 300, contentLength: 300))
        XCTAssertEqual(progress.advance(written: 100, expected: 300, contentLength: 300), 33)
        XCTAssertNil(progress.advance(written: 100, expected: 300, contentLength: 300))
        XCTAssertNil(progress.advance(written: 40, expected: 300, contentLength: 300))
        XCTAssertEqual(progress.advance(written: 299, expected: 300, contentLength: 300), 99)
        XCTAssertEqual(progress.advance(written: 300, expected: 300, contentLength: 300), 100)
        XCTAssertNil(progress.advance(written: 300, expected: 300, contentLength: 300))
    }

    func testIgnoresUnknownInvalidAndMismatchedLengths() {
        var progress = ImageDownloadProgress()
        XCTAssertNil(progress.advance(written: 1, expected: -1, contentLength: -1))
        XCTAssertNil(progress.advance(written: 0, expected: 0, contentLength: 0))
        XCTAssertNil(progress.advance(written: 1, expected: 10, contentLength: nil))
        XCTAssertNil(progress.advance(written: 1, expected: 10, contentLength: 8))
        XCTAssertNil(progress.advance(written: -1, expected: 10, contentLength: 10))
        XCTAssertNil(progress.advance(written: 11, expected: 10, contentLength: 10))
        XCTAssertEqual(progress.advance(written: 1, expected: 10, contentLength: 10), 10)
        XCTAssertNil(progress.advance(written: 4, expected: 8, contentLength: 8))
        XCTAssertEqual(progress.advance(written: 4, expected: 10, contentLength: 10), 40)
    }

    func testBoundedInt64ArithmeticNearSizeLimit() {
        var progress = ImageDownloadProgress()
        let limit = ImagePipeline.maximumDownloadBytes
        XCTAssertNil(progress.advance(written: limit + 1, expected: limit + 1, contentLength: limit + 1))
        XCTAssertNil(progress.advance(written: Int64.max, expected: Int64.max, contentLength: Int64.max))
        XCTAssertNil(progress.advance(written: Int64.min, expected: limit, contentLength: limit))
        XCTAssertEqual(progress.advance(written: limit / 2, expected: limit, contentLength: limit), 50)
        XCTAssertEqual(progress.advance(written: limit - 1, expected: limit, contentLength: limit), 99)
        XCTAssertEqual(progress.advance(written: limit, expected: limit, contentLength: limit), 100)
    }

    func testRequiresUnambiguousIdentityContentLength() throws {
        func length(_ headers: [String: String]) throws -> Int64? {
            let response = try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://qibi-test.invalid/image.jpg")!,
                                                        statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers))
            return ImageDownloadProgress.contentLength(for: response)
        }
        XCTAssertEqual(try length(["Content-Length": "100"]), 100)
        XCTAssertEqual(try length(["Content-Length": "100", "Content-Encoding": "Identity"]), 100)
        XCTAssertNil(try length([:]))
        XCTAssertNil(try length(["Content-Length": "100, 90"]))
        XCTAssertNil(try length(["Content-Length": "100", "Content-Encoding": "gzip"]))
        XCTAssertNil(try length(["Content-Length": "100", "Transfer-Encoding": "chunked"]))
        XCTAssertNil(try length(["Content-Length": "100", "Content-Range": "bytes 0-99/200"]))
    }
}
