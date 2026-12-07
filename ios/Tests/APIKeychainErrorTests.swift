import XCTest
import Foundation
import Security
@testable import Qibi

private let signingTestKey = "DUMMYTESTKEY00000000000000000001"

final class APIKeychainErrorTests: XCTestCase {
    func testMissingEntitlementHasActionableSanitizedMessage() {
        let error = APIKeychainError.status(errSecMissingEntitlement)
        XCTAssertTrue(error.safeMessage.contains("-34018"))
        XCTAssertTrue(error.safeMessage.contains("签名缺少钥匙串访问权限"))
        XCTAssertTrue(error.safeMessage.contains("描述文件"))
        XCTAssertTrue(error.safeMessage.contains("重新签名"))
        XCTAssertEqual(error.errorDescription, error.safeMessage)
        XCTAssertFalse(error.safeMessage.contains(signingTestKey))
    }

    func testKnownAndUnknownStatusesOnlyExposeControlledCopyAndNumbers() {
        XCTAssertTrue(APIKeychainError.status(errSecInteractionNotAllowed).safeMessage.contains("解锁"))
        XCTAssertTrue(APIKeychainError.status(errSecNotAvailable).safeMessage.contains("解锁"))
        XCTAssertTrue(APIKeychainError.status(-99999).safeMessage.contains("-99999"))
        XCTAssertTrue(APIKeychainError.invalidStoredData.safeMessage.contains("重新保存或删除"))
    }

    @MainActor
    func testReadFailureExplainsMissingEntitlementWithoutErasingRememberedChoice() async {
        let storage = SigningErrorKeyStore()
        storage.readError = .status(errSecMissingEntitlement)
        let preferences = rememberedPreferences()
        let original = preferences.rememberedAccess
        let store = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
        XCTAssertFalse(store.hasAPIKey)
        XCTAssertEqual(store.snapshot, .publicOnly)
        XCTAssertEqual(preferences.rememberedAccess, original)
        XCTAssertTrue(store.message?.contains("无法读取") == true)
        assertMissingEntitlement(store.message)
        await store.restoreSavedAccessIfNeeded()
        assertMissingEntitlement(store.message)
        storage.readError = nil // Simulates access after signing/unlock issue is resolved.
        await store.restoreSavedAccessIfNeeded()
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertTrue(store.sensitiveEnabled)
    }

    @MainActor
    func testSaveFailureExplainsMissingEntitlementAndRevokesOnlyGrant() async {
        let storage = SigningErrorKeyStore()
        let preferences = rememberedPreferences()
        let store = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
        await store.restoreSavedAccessIfNeeded()
        storage.saveError = .status(errSecMissingEntitlement)
        XCTAssertFalse(store.saveKey("DUMMYTESTKEY00000000000000000002"))
        XCTAssertEqual(store.snapshot.apiKey, signingTestKey)
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertNil(preferences.rememberedAccess)
        XCTAssertTrue(store.message?.contains("保存失败") == true)
        assertMissingEntitlement(store.message)
    }

    @MainActor
    func testDeleteFailureExplainsMissingEntitlementAndDoesNotClaimKeyWasDeleted() async {
        let storage = SigningErrorKeyStore()
        let preferences = rememberedPreferences()
        let store = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
        await store.restoreSavedAccessIfNeeded()
        storage.deleteError = .status(errSecMissingEntitlement)
        XCTAssertFalse(store.removeKey())
        XCTAssertEqual(store.snapshot.apiKey, signingTestKey)
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertNil(preferences.rememberedAccess)
        XCTAssertTrue(store.message?.contains("删除失败") == true)
        assertMissingEntitlement(store.message)
    }

    private func assertMissingEntitlement(_ message: String?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(message?.contains("签名缺少钥匙串访问权限") == true, file: file, line: line)
        XCTAssertTrue(message?.contains("-34018") == true, file: file, line: line)
        XCTAssertFalse(message?.contains(signingTestKey) == true, file: file, line: line)
    }

    @MainActor
    private func rememberedPreferences() -> MemoryAccessPreferences {
        MemoryAccessPreferences(rememberedAccess: RememberedAccess(
            keyFingerprint: APIKeyFingerprint.make(for: signingTestKey),
            isKeyVerified: true, sensitiveConsent: true))
    }
}

@MainActor
private final class SigningErrorKeyStore: APIKeySecureStore {
    private var key: String? = signingTestKey
    var readError: APIKeychainError?
    var saveError: APIKeychainError?
    var deleteError: APIKeychainError?

    func readKey() throws -> String? {
        if let readError { throw readError }
        return key
    }
    func saveKey(_ key: String) throws {
        if let saveError { throw saveError }
        self.key = key
    }
    func deleteKey() throws {
        if let deleteError { throw deleteError }
        key = nil
    }
}
