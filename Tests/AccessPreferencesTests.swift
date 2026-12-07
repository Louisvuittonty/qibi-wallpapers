import XCTest
import Foundation
@testable import Qibi

final class AccessPreferencesTests: XCTestCase {
    private let dummyKey = "DUMMYTESTKEY00000000000000000001"

    func testFingerprintUsesStableSHA256WithoutRawCredential() {
        let fingerprint = APIKeyFingerprint.make(for: dummyKey)
        XCTAssertEqual(fingerprint, "37a16f5ea83d45609cbf4972bcf3d98e37ca5398334a25ab2d9693998524448d")
        XCTAssertEqual(fingerprint.utf8.count, 64)
        XCTAssertNotEqual(fingerprint, APIKeyFingerprint.make(for: "DUMMYTESTKEY00000000000000000002"))
        XCTAssertFalse(fingerprint.contains(dummyKey))
    }

    func testEncodedPreferencesContainOnlyVersionFingerprintAndChoices() throws {
        let record = RememberedAccess(keyFingerprint: APIKeyFingerprint.make(for: dummyKey),
                                      isKeyVerified: true, sensitiveConsent: true)
        let data = try JSONEncoder().encode(record)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(["version", "keyFingerprint", "isKeyVerified", "sensitiveConsent"]))
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual(object["keyFingerprint"] as? String, record.keyFingerprint)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(text.contains(dummyKey))
        XCTAssertEqual(RememberedAccess.decode(data), record)
    }

    func testUnknownVersionsInvalidFingerprintsAndUnverifiedConsentAreRejected() throws {
        let fingerprint = APIKeyFingerprint.make(for: dummyKey)
        let records = [
            RememberedAccess(version: 0, keyFingerprint: fingerprint, isKeyVerified: true, sensitiveConsent: true),
            RememberedAccess(version: 2, keyFingerprint: fingerprint, isKeyVerified: true, sensitiveConsent: false),
            RememberedAccess(keyFingerprint: dummyKey, isKeyVerified: true, sensitiveConsent: true),
            RememberedAccess(keyFingerprint: String(repeating: "G", count: 64), isKeyVerified: true, sensitiveConsent: true),
            RememberedAccess(keyFingerprint: fingerprint, isKeyVerified: false, sensitiveConsent: true)
        ]
        for record in records {
            XCTAssertFalse(record.isValid)
            XCTAssertNil(RememberedAccess.decode(try JSONEncoder().encode(record)))
        }
    }

    func testMalformedOrIncompleteDataCannotDecodeGrant() {
        for text in ["", "garbage", "null", "{}", "[]", "{\"sensitiveConsent\":true}",
                     "{\"version\":1,\"keyFingerprint\":false,\"isKeyVerified\":true,\"sensitiveConsent\":true}"] {
            XCTAssertNil(RememberedAccess.decode(Data(text.utf8)))
        }
    }

    func testVerifiedWithoutConsentAndUnverifiedRecordsRoundTripSafely() throws {
        for verified in [false, true] {
            let record = RememberedAccess(keyFingerprint: APIKeyFingerprint.make(for: dummyKey),
                                          isKeyVerified: verified, sensitiveConsent: false)
            XCTAssertTrue(record.isValid)
            XCTAssertEqual(RememberedAccess.decode(try JSONEncoder().encode(record)), record)
        }
    }

    @MainActor
    func testMemoryPreferencesAreIsolatedAndCanBeClearedWithoutUserDefaults() {
        let first = MemoryAccessPreferences()
        let second = MemoryAccessPreferences()
        XCTAssertNil(first.rememberedAccess)
        first.rememberedAccess = RememberedAccess(keyFingerprint: APIKeyFingerprint.make(for: dummyKey),
                                                  isKeyVerified: true, sensitiveConsent: true)
        XCTAssertNotNil(first.rememberedAccess)
        XCTAssertNil(second.rememberedAccess)
        first.rememberedAccess = nil
        XCTAssertNil(first.rememberedAccess)
    }
}
