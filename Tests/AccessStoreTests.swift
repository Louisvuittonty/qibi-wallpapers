import XCTest
import Foundation
@testable import Qibi

private let dummyKeyA = "DUMMYTESTKEY00000000000000000001"
private let dummyKeyB = "DUMMYTESTKEY00000000000000000002"

final class AccessStoreTests: XCTestCase {
    func testFormatTrimsOnlyOutsideAndAcceptsOpaqueLengths() throws {
        XCTAssertEqual(try APIKeyFormat.normalize(" \n\t\(dummyKeyA)\r\n "), dummyKeyA)
        for count in [16, 31, 32, 64, 256] {
            let key = String(repeating: "A", count: count)
            XCTAssertEqual(try APIKeyFormat.normalize(key), key)
        }
        for invalid in ["", String(repeating: "A", count: 15), String(repeating: "A", count: 257),
                        "DUMMYKEY\r\nXInjectedHeader", "DUMMYKEY\nINJECTION", "DUMMYKEY\tINVALID",
                        "DUMMYKEY INVALID", "DUMMYKEY_INVALID", "DUMMYKEY-INVALID", "DUMMYKEY/INVALID",
                        "DUMMYKEY中文INVALID", "DUMMYKEYＡINVALID", "DUMMYKEY\u{200B}INVALID"] {
            XCTAssertThrowsError(try APIKeyFormat.normalize(invalid)) { error in
                XCTAssertEqual(error as? APIKeyFormat.ValidationError, .invalid)
                XCTAssertFalse(error.localizedDescription.contains(dummyKeyA))
            }
        }
    }

    func testAccessRequiresKeyAndExplicitConsentAndRedactsDescriptions() {
        let accesses = [APIAccess.publicOnly, APIAccess(apiKey: dummyKeyA),
                        APIAccess(allowsSensitive: true), APIAccess(apiKey: "", allowsSensitive: true),
                        APIAccess(apiKey: dummyKeyA, allowsSensitive: true)]
        for (index, access) in accesses.enumerated() {
            XCTAssertTrue(access.canView(fixture(purity: "SfW")))
            XCTAssertEqual(access.canView(fixture(purity: "SKETCHY")), index == 4)
            XCTAssertEqual(access.canView(fixture(purity: "nsfw")), index == 4)
            XCTAssertFalse(access.canView(fixture(purity: "unknown")))
            XCTAssertFalse(access.canView(fixture(purity: "")))
            for description in [access.description, access.debugDescription, String(reflecting: access)] {
                XCTAssertFalse(description.contains(dummyKeyA))
                XCTAssertFalse(description.contains(String(dummyKeyA.suffix(8))))
                XCTAssertTrue(description.contains("<redacted>"))
            }
        }
        XCTAssertEqual(APIAccess(), .publicOnly)
        XCTAssertFalse(APIAccess(apiKey: "").hasAPIKey)
    }

    @MainActor
    func testColdLaunchRestoresVerifiedConsentBeforeRevalidationFinishes() async {
        let storage = MemoryKeyStore(key: dummyKeyA)
        let preferences = MemoryAccessPreferences()
        let first = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
        XCTAssertTrue(first.hasAPIKey)
        XCTAssertFalse(first.sensitiveEnabled)
        XCTAssertEqual(first.snapshot.apiKey, dummyKeyA)
        XCTAssertFalse(first.isKeyVerified)
        first.setSensitiveEnabled(true)
        XCTAssertFalse(first.sensitiveEnabled)
        await first.validateSavedKey()
        XCTAssertTrue(first.isKeyVerified)
        XCTAssertEqual(preferences.rememberedAccess?.sensitiveConsent, false)
        first.setSensitiveEnabled(true)
        XCTAssertTrue(first.snapshot.canAccessSensitive)
        XCTAssertEqual(preferences.rememberedAccess?.sensitiveConsent, true)

        let validator = ControlledKeyValidator()
        let second = AccessStore(secureStore: storage, preferences: preferences,
                                 validator: { try await validator.validate($0) })
        XCTAssertTrue(second.hasAPIKey)
        XCTAssertFalse(second.isKeyVerified) // Init alone never opens the gate or calls the network.
        XCTAssertFalse(second.sensitiveEnabled)
        let before = second.revision
        let task = Task { await second.restoreSavedAccessIfNeeded() }
        await validator.waitForRequests(1)
        XCTAssertTrue(second.isKeyVerified)
        XCTAssertTrue(second.sensitiveEnabled)
        XCTAssertTrue(second.snapshot.canAccessSensitive)
        XCTAssertTrue(second.isValidating)
        XCTAssertNotEqual(second.revision, before)
        let restoredRevision = second.revision
        await validator.finish(0)
        await task.value
        XCTAssertFalse(second.isValidating)
        XCTAssertEqual(second.revision, restoredRevision)
        XCTAssertTrue(second.sensitiveEnabled)
        XCTAssertEqual(storage.saveCount, 0)
        XCTAssertEqual(storage.deleteCount, 0)
    }

    @MainActor
    func testMissingKeyCannotEnableOrValidate() async {
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: MemoryKeyStore(), validator: { try await validator.validate($0) })
        store.setSensitiveEnabled(true)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertEqual(store.snapshot, .publicOnly)
        await store.validateSavedKey()
        XCTAssertFalse(store.isValidating)
        XCTAssertTrue(store.message?.contains("先保存") == true)
        let calls = await validator.recordedKeys()
        XCTAssertTrue(calls.isEmpty)
    }

    @MainActor
    func testSavingReplacingAndResavingAlwaysResetConsentAndRevision() async {
        let storage = MemoryKeyStore()
        let store = AccessStore(secureStore: storage, validator: { _ in })
        var revision = store.revision
        XCTAssertTrue(store.saveKey(" \n\(dummyKeyA) "))
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertEqual(storage.key, dummyKeyA)
        XCTAssertNotEqual(store.revision, revision)
        for key in [dummyKeyB, dummyKeyB] {
            await store.validateSavedKey()
            store.setSensitiveEnabled(true)
            XCTAssertTrue(store.sensitiveEnabled)
            revision = store.revision
            XCTAssertTrue(store.saveKey(key))
            XCTAssertEqual(storage.key, key)
            XCTAssertEqual(store.snapshot.apiKey, key)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertNotEqual(store.revision, revision)
            XCTAssertTrue(store.message?.contains("尚未验证") == true)
        }
        XCTAssertEqual(storage.saveCount, 3)
        XCTAssertEqual(storage.deleteCount, 0)
    }

    @MainActor
    func testInvalidAndFailedSavePreserveKeyButRevokeConsent() async {
        let storage = MemoryKeyStore(key: dummyKeyA)
        let store = AccessStore(secureStore: storage, validator: { _ in })
        await store.validateSavedKey()
        store.setSensitiveEnabled(true)
        XCTAssertTrue(store.sensitiveEnabled)
        var revision = store.revision
        XCTAssertFalse(store.saveKey("DUMMYKEY\nINJECTED"))
        XCTAssertEqual(storage.saveCount, 0)
        XCTAssertEqual(store.snapshot.apiKey, dummyKeyA)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertNotEqual(store.revision, revision)
        storage.failSave = true
        await store.validateSavedKey()
        store.setSensitiveEnabled(true)
        XCTAssertTrue(store.sensitiveEnabled)
        revision = store.revision
        XCTAssertFalse(store.saveKey(dummyKeyB))
        XCTAssertEqual(storage.key, dummyKeyA)
        XCTAssertEqual(store.snapshot.apiKey, dummyKeyA)
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertNotEqual(store.revision, revision)
        XCTAssertTrue(store.message?.contains("保存失败") == true)
        XCTAssertFalse(store.message?.contains(dummyKeyA) == true)
        XCTAssertFalse(store.message?.contains(dummyKeyB) == true)
        XCTAssertEqual(storage.deleteCount, 0)
    }

    @MainActor
    func testDisableRevokesAccessImmediatelyWithoutPersistingConsent() async {
        let storage = MemoryKeyStore(key: dummyKeyA)
        let store = AccessStore(secureStore: storage, validator: { _ in })
        await store.validateSavedKey()
        store.setSensitiveEnabled(true)
        XCTAssertTrue(store.sensitiveEnabled)
        let revision = store.revision
        store.setSensitiveEnabled(false)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertFalse(store.snapshot.canAccessSensitive)
        XCTAssertNotEqual(store.revision, revision)
        XCTAssertEqual(storage.saveCount, 0)
        XCTAssertEqual(storage.deleteCount, 0)
    }

    @MainActor
    func testFailedInitialSaveDoesNotClaimKeyExists() {
        let storage = MemoryKeyStore()
        storage.failSave = true
        let store = AccessStore(secureStore: storage, validator: { _ in })
        XCTAssertFalse(store.saveKey(dummyKeyA))
        XCTAssertFalse(store.hasAPIKey)
        XCTAssertEqual(store.snapshot, .publicOnly)
        XCTAssertNil(storage.key)
        XCTAssertTrue(store.message?.contains("保存失败") == true)
    }

    @MainActor
    func testRemovalAndFailedDeletionTruthfullyUpdateState() async {
        let storage = MemoryKeyStore(key: dummyKeyA)
        let store = AccessStore(secureStore: storage, validator: { _ in })
        await store.validateSavedKey()
        store.setSensitiveEnabled(true)
        XCTAssertTrue(store.sensitiveEnabled)
        var revision = store.revision
        storage.failDelete = true
        XCTAssertFalse(store.removeKey())
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertEqual(storage.key, dummyKeyA)
        XCTAssertEqual(store.snapshot.apiKey, dummyKeyA)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertNotEqual(store.revision, revision)
        XCTAssertTrue(store.message?.contains("删除失败") == true)
        XCTAssertFalse(store.message?.contains(dummyKeyA) == true)
        storage.failDelete = false
        await store.validateSavedKey()
        store.setSensitiveEnabled(true)
        XCTAssertTrue(store.sensitiveEnabled)
        revision = store.revision
        XCTAssertTrue(store.removeKey())
        XCTAssertNil(storage.key)
        XCTAssertFalse(store.hasAPIKey)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertEqual(store.snapshot, .publicOnly)
        XCTAssertNotEqual(store.revision, revision)
        XCTAssertTrue(store.removeKey()) // Missing item is an idempotent success.
    }

    @MainActor
    func testUnreadableOrMalformedStorageFailsClosedAndCanBeDeleted() {
        for invalid in [false, true] {
            let storage = MemoryKeyStore(key: invalid ? "INVALID" : dummyKeyA)
            storage.failRead = !invalid
            let store = AccessStore(secureStore: storage, validator: { _ in })
            XCTAssertFalse(store.hasAPIKey)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertEqual(store.snapshot, .publicOnly)
            XCTAssertNotNil(store.message)
            XCTAssertFalse(store.message?.contains(dummyKeyA) == true)
            XCTAssertEqual(storage.saveCount, 0)
            XCTAssertEqual(storage.deleteCount, 0)
            XCTAssertTrue(store.removeKey())
            XCTAssertNil(storage.key)
        }
    }

    @MainActor
    func testValidationSuccessDoesNotEnableConsentOrWriteStorage() async {
        let storage = MemoryKeyStore(key: dummyKeyA)
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: storage, validator: { try await validator.validate($0) })
        let task = Task { await store.validateSavedKey() }
        await validator.waitForRequests(1)
        XCTAssertTrue(store.isValidating)
        await store.validateSavedKey() // Duplicate taps cannot launch a second request.
        let calls = await validator.recordedKeys()
        XCTAssertEqual(calls, [dummyKeyA])
        await validator.finish(0)
        await task.value
        XCTAssertFalse(store.isValidating)
        XCTAssertTrue(store.message?.contains("验证成功") == true)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertEqual(storage.saveCount, 0)
        XCTAssertEqual(storage.deleteCount, 0)
    }

    @MainActor
    func testUnauthorizedRevokesConsentButPreservesSavedCredential() async {
        let storage = MemoryKeyStore(key: dummyKeyA)
        let store = AccessStore(secureStore: storage, validator: { _ in throw WallhavenAPIError.unauthorized })
        store.setSensitiveEnabled(true)
        let revision = store.revision
        await store.validateSavedKey()
        XCTAssertFalse(store.isValidating)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertNotEqual(store.revision, revision)
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertEqual(storage.key, dummyKeyA)
        XCTAssertTrue(store.message?.contains("401") == true)
        XCTAssertFalse(store.message?.contains(dummyKeyA) == true)
    }

    @MainActor
    func testRateLimitAndNetworkErrorsNeverPretendValidationSucceeded() async {
        for error in [WallhavenAPIError.rateLimited(retryAfter: 73), .offline, .timedOut, .invalidResponse] {
            let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), validator: { _ in throw error })
            store.setSensitiveEnabled(true)
            let revision = store.revision
            await store.validateSavedKey()
            XCTAssertFalse(store.isValidating)
            XCTAssertTrue(store.hasAPIKey)
            XCTAssertFalse(store.isKeyVerified)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertEqual(store.revision, revision)
            XCTAssertNotNil(store.message)
            XCTAssertFalse(store.message?.contains("验证成功") == true)
            if case .rateLimited = error {
                XCTAssertTrue(store.message?.contains("429") == true)
                XCTAssertTrue(store.message?.contains("73") == true)
            }
        }
    }

    @MainActor
    func testArbitraryValidationErrorCannotEchoCredentials() async {
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), validator: { _ in
            throw SecretBearingTestError()
        })
        await store.validateSavedKey()
        XCTAssertFalse(store.isValidating)
        XCTAssertFalse(store.message?.contains(dummyKeyA) == true)
        XCTAssertFalse(store.message?.contains(dummyKeyB) == true)
        XCTAssertTrue(store.message?.contains("验证未成功") == true)
    }

    @MainActor
    func testStaleValidationCannotMutateReplacementOrNewValidation() async {
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), validator: {
            try await validator.validate($0)
        })
        let old = Task { await store.validateSavedKey() }
        await validator.waitForRequests(1)
        XCTAssertTrue(store.saveKey(dummyKeyB))
        XCTAssertFalse(store.isValidating)
        store.setSensitiveEnabled(true)
        let fresh = Task { await store.validateSavedKey() }
        await validator.waitForRequests(2)
        let revision = store.revision
        await validator.finish(0, error: .unauthorized)
        await old.value
        XCTAssertTrue(store.isValidating)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertEqual(store.revision, revision)
        XCTAssertNil(store.message)
        XCTAssertEqual(store.snapshot.apiKey, dummyKeyB)
        await validator.finish(1)
        await fresh.value
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertFalse(store.isValidating)
        XCTAssertTrue(store.message?.contains("验证成功") == true)
    }

    @MainActor
    func testStaleSuccessAfterSuccessfulOrFailedRemovalIsIgnored() async {
        for fails in [false, true] {
            let storage = MemoryKeyStore(key: dummyKeyA)
            let validator = ControlledKeyValidator()
            let store = AccessStore(secureStore: storage, validator: { try await validator.validate($0) })
            store.setSensitiveEnabled(true)
            let task = Task { await store.validateSavedKey() }
            await validator.waitForRequests(1)
            storage.failDelete = fails
            XCTAssertEqual(store.removeKey(), !fails)
            let message = store.message
            let revision = store.revision
            await validator.finish(0)
            await task.value
            XCTAssertEqual(store.message, message)
            XCTAssertEqual(store.revision, revision)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertFalse(store.isValidating)
            XCTAssertEqual(store.hasAPIKey, fails)
        }
    }

    @MainActor
    func testResavingSameKeyInvalidatesOldValidationGeneration() async {
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), validator: {
            try await validator.validate($0)
        })
        let task = Task { await store.validateSavedKey() }
        await validator.waitForRequests(1)
        XCTAssertTrue(store.saveKey(dummyKeyA))
        store.setSensitiveEnabled(true)
        let message = store.message
        let revision = store.revision
        await validator.finish(0, error: .unauthorized)
        await task.value
        XCTAssertEqual(store.message, message)
        XCTAssertEqual(store.revision, revision)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertFalse(store.isValidating)
    }

    @MainActor
    func testCancellationNeverReportsSuccessEvenIfValidatorIgnoresIt() async {
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), validator: {
            try await validator.validate($0)
        })
        let task = Task { await store.validateSavedKey() }
        await validator.waitForRequests(1)
        task.cancel()
        await validator.finish(0)
        await task.value
        XCTAssertFalse(store.isValidating)
        XCTAssertTrue(store.message?.contains("已取消") == true)
        XCTAssertFalse(store.sensitiveEnabled)
    }

    @MainActor
    func testRejectionRevokesCurrentAccessButDoesNotAffectNewerSession() async {
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), validator: { _ in })
        await store.validateSavedKey()
        store.setSensitiveEnabled(true)
        let oldRevision = store.revision
        store.setSensitiveEnabled(false)
        store.setSensitiveEnabled(true)
        let current = store.revision
        store.reportAuthorizationFailure(.unauthorized, for: oldRevision)
        store.reportAuthorizationFailure(.rateLimited(retryAfter: 60), for: current)
        XCTAssertTrue(store.sensitiveEnabled)
        XCTAssertTrue(store.isKeyVerified)
        store.reportAuthorizationFailure(.unauthorized, for: current)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertFalse(store.snapshot.canAccessSensitive)
        XCTAssertNotEqual(store.revision, current)
        XCTAssertTrue(store.authorizationNotice?.contains("401") == true)
    }

    @MainActor
    func testLegacyKeyAutoValidatesWithoutConsentAndRestoreIsIdempotent() async {
        let preferences = MemoryAccessPreferences()
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                validator: { try await validator.validate($0) })
        let task = Task { await store.restoreSavedAccessIfNeeded() }
        await validator.waitForRequests(1)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        await store.restoreSavedAccessIfNeeded()
        await store.validateSavedKey()
        var calls = await validator.recordedKeys()
        XCTAssertEqual(calls, [dummyKeyA])
        await validator.finish(0)
        await task.value
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertEqual(preferences.rememberedAccess?.isKeyVerified, true)
        XCTAssertEqual(preferences.rememberedAccess?.sensitiveConsent, false)
        await store.restoreSavedAccessIfNeeded()
        calls = await validator.recordedKeys()
        XCTAssertEqual(calls, [dummyKeyA])
    }

    @MainActor
    func testGuestRestoreDoesNotValidateAndDiscardsOrphanedConsent() async {
        let preferences = rememberedPreferences()
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: MemoryKeyStore(), preferences: preferences,
                                validator: { try await validator.validate($0) })
        await store.restoreSavedAccessIfNeeded()
        await store.restoreSavedAccessIfNeeded()
        XCTAssertEqual(store.snapshot, .publicOnly)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertNil(preferences.rememberedAccess)
        let calls = await validator.recordedKeys()
        XCTAssertTrue(calls.isEmpty)
    }

    @MainActor
    func testFingerprintMismatchNeverRestoresOrResurrectsPreviousKeyConsent() async {
        let preferences = rememberedPreferences()
        let storage = MemoryKeyStore(key: dummyKeyB)
        let store = AccessStore(secureStore: storage, preferences: preferences,
                                validator: { _ in throw WallhavenAPIError.offline })
        await store.restoreSavedAccessIfNeeded()
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertNil(preferences.rememberedAccess)
        storage.key = dummyKeyA
        let oldKeyAgain = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
        await oldKeyAgain.restoreSavedAccessIfNeeded()
        XCTAssertTrue(oldKeyAgain.isKeyVerified)
        XCTAssertFalse(oldKeyAgain.sensitiveEnabled)
        XCTAssertEqual(preferences.rememberedAccess?.sensitiveConsent, false)
    }

    @MainActor
    func testMalformedOrUnknownVersionGrantCannotOpenAccess() async {
        let fingerprint = APIKeyFingerprint.make(for: dummyKeyA)
        let records = [
            RememberedAccess(keyFingerprint: fingerprint, isKeyVerified: false, sensitiveConsent: true),
            RememberedAccess(version: 2, keyFingerprint: fingerprint, isKeyVerified: true, sensitiveConsent: true),
            RememberedAccess(keyFingerprint: "invalid", isKeyVerified: true, sensitiveConsent: true)
        ]
        for record in records {
            let preferences = MemoryAccessPreferences(rememberedAccess: record)
            let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                    validator: { _ in throw WallhavenAPIError.offline })
            await store.restoreSavedAccessIfNeeded()
            XCTAssertFalse(store.isKeyVerified)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertNil(preferences.rememberedAccess)
        }
    }

    @MainActor
    func testExplicitDisablePersistsAcrossInstancesWithoutLosingVerification() async {
        let storage = MemoryKeyStore(key: dummyKeyA)
        let preferences = rememberedPreferences()
        let first = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
        await first.restoreSavedAccessIfNeeded()
        first.setSensitiveEnabled(false)
        XCTAssertTrue(first.isKeyVerified)
        XCTAssertFalse(first.sensitiveEnabled)
        XCTAssertEqual(preferences.rememberedAccess?.sensitiveConsent, false)
        let second = AccessStore(secureStore: storage, preferences: preferences,
                                 validator: { _ in throw WallhavenAPIError.offline })
        await second.restoreSavedAccessIfNeeded()
        XCTAssertTrue(second.isKeyVerified)
        XCTAssertFalse(second.sensitiveEnabled)
        XCTAssertEqual(preferences.rememberedAccess?.sensitiveConsent, false)
    }

    @MainActor
    func testExplicitDisableBeforeRestoreOverridesRememberedConsent() async {
        let preferences = rememberedPreferences()
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                validator: { _ in throw WallhavenAPIError.offline })
        store.setSensitiveEnabled(false)
        await store.restoreSavedAccessIfNeeded()
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertEqual(preferences.rememberedAccess?.sensitiveConsent, false)
    }

    @MainActor
    func testTemporaryRevalidationErrorsPreserveRememberedGrantAcrossAnotherLaunch() async {
        let errors: [WallhavenAPIError] = [.offline, .timedOut, .networkFailure,
                                         .rateLimited(retryAfter: 73), .invalidData, .httpStatus(503)]
        for error in errors {
            let preferences = rememberedPreferences()
            let original = preferences.rememberedAccess
            let storage = MemoryKeyStore(key: dummyKeyA)
            let store = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in throw error })
            await store.restoreSavedAccessIfNeeded()
            XCTAssertTrue(store.isKeyVerified)
            XCTAssertTrue(store.sensitiveEnabled)
            XCTAssertEqual(preferences.rememberedAccess, original)
            XCTAssertFalse(store.isValidating)
            XCTAssertNil(store.authorizationNotice)
            XCTAssertFalse(store.message?.contains("验证成功") == true)
            let next = AccessStore(secureStore: storage, preferences: preferences,
                                   validator: { _ in throw WallhavenAPIError.offline })
            await next.restoreSavedAccessIfNeeded()
            XCTAssertTrue(next.snapshot.canAccessSensitive)
            XCTAssertEqual(preferences.rememberedAccess, original)
        }
    }

    @MainActor
    func testLegacyKeyTemporaryErrorsNeverPersistFalseVerificationOrConsent() async {
        for error in [WallhavenAPIError.offline, .timedOut, .rateLimited(retryAfter: 3)] {
            let preferences = MemoryAccessPreferences()
            let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                    validator: { _ in throw error })
            await store.restoreSavedAccessIfNeeded()
            XCTAssertFalse(store.isKeyVerified)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertNil(preferences.rememberedAccess)
            XCTAssertFalse(store.message?.contains("验证成功") == true)
        }
    }

    @MainActor
    func testDefiniteRevalidationRejectionRevokesPersistedGrantButKeepsKey() async {
        for error in [WallhavenAPIError.unauthorized, .httpStatus(401)] {
            let preferences = rememberedPreferences()
            let storage = MemoryKeyStore(key: dummyKeyA)
            let store = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in throw error })
            await store.restoreSavedAccessIfNeeded()
            XCTAssertFalse(store.isKeyVerified)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertFalse(store.isValidating)
            XCTAssertTrue(store.hasAPIKey)
            XCTAssertEqual(storage.key, dummyKeyA)
            XCTAssertNil(preferences.rememberedAccess)
            XCTAssertNotNil(store.authorizationNotice)
            XCTAssertFalse(store.authorizationNotice?.contains(dummyKeyA) == true)
            let next = AccessStore(secureStore: storage, preferences: preferences,
                                   validator: { _ in throw WallhavenAPIError.offline })
            await next.restoreSavedAccessIfNeeded()
            XCTAssertFalse(next.isKeyVerified)
            XCTAssertFalse(next.sensitiveEnabled)
        }
    }

    @MainActor
    func testForbiddenRevalidationRetainsPriorGrantButCannotVerifyNewKey() async {
        for error in [WallhavenAPIError.forbidden, .httpStatus(403)] {
            for remembered in [false, true] {
                let preferences = remembered ? rememberedPreferences() : MemoryAccessPreferences()
                let original = preferences.rememberedAccess
                let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                        validator: { _ in throw error })
                await store.restoreSavedAccessIfNeeded()
                XCTAssertEqual(store.isKeyVerified, remembered)
                XCTAssertEqual(store.sensitiveEnabled, remembered)
                XCTAssertEqual(preferences.rememberedAccess, original)
                XCTAssertTrue(store.message?.contains("403") == true)
                XCTAssertFalse(store.message?.contains("验证成功") == true)
                XCTAssertFalse(store.message?.contains("访问已关闭") == true)
            }
        }
    }

    @MainActor
    func testForbiddenContentRequestPreservesChoiceAndIgnoresStaleRevision() async {
        for error in [WallhavenAPIError.forbidden, .httpStatus(403)] {
            let preferences = rememberedPreferences()
            let original = preferences.rememberedAccess
            let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                    validator: { _ in })
            await store.restoreSavedAccessIfNeeded()
            let revision = store.revision
            let message = store.message
            store.reportAuthorizationFailure(error, for: UUID())
            XCTAssertEqual(store.message, message)
            store.reportAuthorizationFailure(error, for: revision)
            XCTAssertTrue(store.isKeyVerified)
            XCTAssertTrue(store.sensitiveEnabled)
            XCTAssertEqual(preferences.rememberedAccess, original)
            XCTAssertEqual(store.revision, revision)
            XCTAssertTrue(store.authorizationNotice?.contains("403") == true)
        }
    }

    @MainActor
    func testRejectionFromAuthenticatedSFWRequestAlsoRevokesRememberedVerification() async {
        let preferences = rememberedPreferences(consent: false)
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                validator: { _ in })
        await store.restoreSavedAccessIfNeeded()
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        let revision = store.revision
        store.reportAuthorizationFailure(.unauthorized, for: revision)
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertNotEqual(store.revision, revision)
        XCTAssertNil(preferences.rememberedAccess)
    }

    @MainActor
    func testCurrentRequestRejectionInvalidatesInFlightRevalidationSuccess() async {
        let preferences = rememberedPreferences()
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                validator: { try await validator.validate($0) })
        let task = Task { await store.restoreSavedAccessIfNeeded() }
        await validator.waitForRequests(1)
        store.reportAuthorizationFailure(.unauthorized, for: store.revision)
        let revision = store.revision
        await validator.finish(0)
        await task.value
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertEqual(store.revision, revision)
        XCTAssertNil(preferences.rememberedAccess)
        XCTAssertTrue(store.authorizationNotice?.contains("401") == true)
    }

    @MainActor
    func testDisableDuringRevalidationCannotBeOverwrittenBySuccess() async {
        let preferences = rememberedPreferences()
        let validator = ControlledKeyValidator()
        let storage = MemoryKeyStore(key: dummyKeyA)
        let store = AccessStore(secureStore: storage, preferences: preferences,
                                validator: { try await validator.validate($0) })
        let task = Task { await store.restoreSavedAccessIfNeeded() }
        await validator.waitForRequests(1)
        store.setSensitiveEnabled(false)
        let revision = store.revision
        await validator.finish(0)
        await task.value
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertEqual(store.revision, revision)
        XCTAssertEqual(preferences.rememberedAccess?.sensitiveConsent, false)
        let next = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
        await next.restoreSavedAccessIfNeeded()
        XCTAssertFalse(next.sensitiveEnabled)
    }

    @MainActor
    func testCancelledRevalidationRetainsGrantWithoutClaimingFreshSuccess() async {
        let preferences = rememberedPreferences()
        let original = preferences.rememberedAccess
        let validator = ControlledKeyValidator()
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                validator: { try await validator.validate($0) })
        let task = Task { await store.restoreSavedAccessIfNeeded() }
        await validator.waitForRequests(1)
        task.cancel()
        await validator.finish(0)
        await task.value
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertTrue(store.sensitiveEnabled)
        XCTAssertFalse(store.isValidating)
        XCTAssertEqual(preferences.rememberedAccess, original)
        XCTAssertTrue(store.message?.contains("已取消") == true)
        XCTAssertFalse(store.message?.contains("验证成功") == true)
    }

    @MainActor
    func testEverySaveAttemptClearsRememberedGrantEvenWhenWriteFails() async {
        for mode in ["invalid", "failure", "replacement", "same-key"] {
            let storage = MemoryKeyStore(key: dummyKeyA)
            let preferences = rememberedPreferences()
            let store = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
            await store.restoreSavedAccessIfNeeded()
            storage.failSave = mode == "failure"
            let input = mode == "invalid" ? "INVALID" : (mode == "same-key" ? dummyKeyA : dummyKeyB)
            XCTAssertEqual(store.saveKey(input), mode == "replacement" || mode == "same-key")
            XCTAssertFalse(store.isKeyVerified)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertNil(preferences.rememberedAccess)
            XCTAssertEqual(storage.key, mode == "replacement" ? dummyKeyB : dummyKeyA)
            XCTAssertEqual(store.snapshot.apiKey, storage.key)
            await store.restoreSavedAccessIfNeeded() // Cannot undo a user action with a delayed startup task.
            XCTAssertFalse(store.isKeyVerified)
            XCTAssertNil(preferences.rememberedAccess)
            let next = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
            await next.restoreSavedAccessIfNeeded()
            XCTAssertTrue(next.isKeyVerified)
            XCTAssertFalse(next.sensitiveEnabled)
        }
    }

    @MainActor
    func testSuccessfulAndFailedDeletionBothPreventNextLaunchConsent() async {
        for fails in [false, true] {
            let storage = MemoryKeyStore(key: dummyKeyA)
            let preferences = rememberedPreferences()
            let store = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
            await store.restoreSavedAccessIfNeeded()
            storage.failDelete = fails
            XCTAssertEqual(store.removeKey(), !fails)
            XCTAssertFalse(store.isKeyVerified)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertEqual(store.hasAPIKey, fails)
            XCTAssertNil(preferences.rememberedAccess)
            let next = AccessStore(secureStore: storage, preferences: preferences,
                                   validator: { _ in throw WallhavenAPIError.offline })
            await next.restoreSavedAccessIfNeeded()
            XCTAssertFalse(next.isKeyVerified)
            XCTAssertFalse(next.sensitiveEnabled)
            XCTAssertEqual(next.hasAPIKey, fails)
            XCTAssertNil(preferences.rememberedAccess)
        }
    }

    @MainActor
    func testStaleRestoreResultAndRequestRejectionCannotPolluteNewKeyGrant() async {
        let oldResults: [WallhavenAPIError?] = [nil, .unauthorized, .offline]
        for oldResult in oldResults {
            let preferences = rememberedPreferences()
            let validator = ControlledKeyValidator()
            let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                    validator: { try await validator.validate($0) })
            let old = Task { await store.restoreSavedAccessIfNeeded() }
            await validator.waitForRequests(1)
            let oldRevision = store.revision
            XCTAssertTrue(store.saveKey(dummyKeyB))
            XCTAssertNil(preferences.rememberedAccess)
            let fresh = Task { await store.validateSavedKey() }
            await validator.waitForRequests(2)
            await validator.finish(1)
            await fresh.value
            store.setSensitiveEnabled(true)
            let newGrant = preferences.rememberedAccess
            let revision = store.revision
            let message = store.message
            XCTAssertEqual(newGrant?.keyFingerprint, APIKeyFingerprint.make(for: dummyKeyB))
            store.reportAuthorizationFailure(.unauthorized, for: oldRevision)
            await validator.finish(0, error: oldResult)
            await old.value
            XCTAssertTrue(store.isKeyVerified)
            XCTAssertTrue(store.sensitiveEnabled)
            XCTAssertEqual(store.snapshot.apiKey, dummyKeyB)
            XCTAssertEqual(store.revision, revision)
            XCTAssertEqual(store.message, message)
            XCTAssertEqual(preferences.rememberedAccess, newGrant)
        }
    }

    @MainActor
    func testStaleRestoreSuccessCannotUndoFailedSaveOrDeletion() async {
        for deletion in [false, true] {
            let storage = MemoryKeyStore(key: dummyKeyA)
            let preferences = rememberedPreferences()
            let validator = ControlledKeyValidator()
            let store = AccessStore(secureStore: storage, preferences: preferences,
                                    validator: { try await validator.validate($0) })
            let task = Task { await store.restoreSavedAccessIfNeeded() }
            await validator.waitForRequests(1)
            if deletion {
                storage.failDelete = true
                XCTAssertFalse(store.removeKey())
            } else {
                storage.failSave = true
                XCTAssertFalse(store.saveKey(dummyKeyB))
            }
            let revision = store.revision
            let message = store.message
            await validator.finish(0)
            await task.value
            XCTAssertFalse(store.isKeyVerified)
            XCTAssertFalse(store.sensitiveEnabled)
            XCTAssertFalse(store.isValidating)
            XCTAssertEqual(store.snapshot.apiKey, dummyKeyA)
            XCTAssertEqual(store.revision, revision)
            XCTAssertEqual(store.message, message)
            XCTAssertNil(preferences.rememberedAccess)
        }
    }

    @MainActor
    func testLockedKeychainPreservesPreferencesAndCanRestoreAfterUnlock() async {
        let preferences = rememberedPreferences()
        let original = preferences.rememberedAccess
        let storage = MemoryKeyStore(key: dummyKeyA)
        storage.failRead = true
        let store = AccessStore(secureStore: storage, preferences: preferences, validator: { _ in })
        XCTAssertFalse(store.hasAPIKey)
        XCTAssertEqual(preferences.rememberedAccess, original)
        await store.restoreSavedAccessIfNeeded()
        XCTAssertEqual(store.snapshot, .publicOnly)
        XCTAssertEqual(preferences.rememberedAccess, original)
        XCTAssertFalse(store.message?.contains(dummyKeyA) == true)
        storage.failRead = false
        await store.restoreSavedAccessIfNeeded()
        XCTAssertTrue(store.hasAPIKey)
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertTrue(store.sensitiveEnabled)
        XCTAssertEqual(preferences.rememberedAccess, original)
    }

    @MainActor
    func testRestorationFingerprintsNormalizedLegacyKey() async {
        let preferences = rememberedPreferences()
        let storage = MemoryKeyStore(key: " \n\t\(dummyKeyA)\r\n ")
        let store = AccessStore(secureStore: storage, preferences: preferences,
                                validator: { _ in throw WallhavenAPIError.offline })
        await store.restoreSavedAccessIfNeeded()
        XCTAssertEqual(store.snapshot.apiKey, dummyKeyA)
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertTrue(store.sensitiveEnabled)
        XCTAssertEqual(storage.saveCount, 0)
    }

    @MainActor
    func testInjectedSecureStoreDefaultsToIsolatedMemoryPreferences() async {
        let storage = MemoryKeyStore(key: dummyKeyA)
        let first = AccessStore(secureStore: storage, validator: { _ in })
        await first.validateSavedKey()
        first.setSensitiveEnabled(true)
        let second = AccessStore(secureStore: storage, validator: { _ in throw WallhavenAPIError.offline })
        await second.restoreSavedAccessIfNeeded()
        XCTAssertFalse(second.isKeyVerified)
        XCTAssertFalse(second.sensitiveEnabled)
        XCTAssertTrue(first.sensitiveEnabled)
    }

    @MainActor
    func testArbitraryRevalidationErrorPreservesGrantAndNeverEchoesDescription() async {
        let preferences = rememberedPreferences()
        let original = preferences.rememberedAccess
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                validator: { _ in throw SecretBearingTestError() })
        await store.restoreSavedAccessIfNeeded()
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertTrue(store.sensitiveEnabled)
        XCTAssertEqual(preferences.rememberedAccess, original)
        XCTAssertFalse(store.message?.contains(dummyKeyA) == true)
        XCTAssertFalse(store.message?.contains(dummyKeyB) == true)
        XCTAssertFalse(store.message?.contains("Simulated untrusted error") == true)
        XCTAssertNil(store.authorizationNotice)
    }

    @MainActor
    func testDisableBeforeRestoreCannotUpgradeUnknownVersionGrant() async {
        let preferences = MemoryAccessPreferences(rememberedAccess: RememberedAccess(
            version: 99, keyFingerprint: APIKeyFingerprint.make(for: dummyKeyA),
            isKeyVerified: true, sensitiveConsent: true))
        let store = AccessStore(secureStore: MemoryKeyStore(key: dummyKeyA), preferences: preferences,
                                validator: { _ in throw WallhavenAPIError.offline })
        store.setSensitiveEnabled(false)
        await store.restoreSavedAccessIfNeeded()
        XCTAssertFalse(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertNil(preferences.rememberedAccess)
    }

    @MainActor
    func testUnlockWithConsentOffStillChangesCredentialRevision() async {
        let preferences = rememberedPreferences(consent: false)
        let storage = MemoryKeyStore(key: dummyKeyA)
        storage.failRead = true
        let store = AccessStore(secureStore: storage, preferences: preferences,
                                validator: { _ in throw WallhavenAPIError.offline })
        let revision = store.revision
        storage.failRead = false
        await store.restoreSavedAccessIfNeeded()
        XCTAssertTrue(store.isKeyVerified)
        XCTAssertFalse(store.sensitiveEnabled)
        XCTAssertEqual(store.snapshot.apiKey, dummyKeyA)
        XCTAssertNotEqual(store.revision, revision)
    }

    @MainActor
    private func rememberedPreferences(for key: String = dummyKeyA, consent: Bool = true) -> MemoryAccessPreferences {
        MemoryAccessPreferences(rememberedAccess: RememberedAccess(
            keyFingerprint: APIKeyFingerprint.make(for: key), isKeyVerified: true, sensitiveConsent: consent))
    }

    private func fixture(purity: String) -> Wallpaper {
        // Metadata only, reserved invalid domain. No network or adult-image fixtures.
        let url = URL(string: "https://example.invalid/never-downloaded.png")!
        return Wallpaper(id: "aaaaaa", url: url, path: url,
                         thumbs: WallpaperThumbs(large: url, original: url, small: url), purity: purity)
    }
}

@MainActor
private final class MemoryKeyStore: APIKeySecureStore {
    var key: String?
    var failRead = false
    var failSave = false
    var failDelete = false
    private(set) var saveCount = 0
    private(set) var deleteCount = 0

    init(key: String? = nil) { self.key = key }
    func readKey() throws -> String? {
        if failRead { throw SecretBearingTestError() }
        return key
    }
    func saveKey(_ key: String) throws {
        saveCount += 1
        if failSave { throw SecretBearingTestError() }
        self.key = key
    }
    func deleteKey() throws {
        deleteCount += 1
        if failDelete { throw SecretBearingTestError() }
        key = nil
    }
}

private struct SecretBearingTestError: LocalizedError {
    var errorDescription: String? { "Simulated untrusted error: \(dummyKeyA) / \(dummyKeyB)" }
}

private actor ControlledKeyValidator {
    private var keys: [String] = []
    private var pending: [Int: CheckedContinuation<Void, Error>] = [:]
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func validate(_ key: String) async throws {
        let index = keys.count
        keys.append(key)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pending[index] = continuation
            let ready = waiters.filter { $0.0 <= keys.count }
            waiters.removeAll { $0.0 <= keys.count }
            for (_, waiter) in ready { waiter.resume(returning: ()) }
        }
    }

    func waitForRequests(_ count: Int) async {
        if keys.count >= count { return }
        await withCheckedContinuation { continuation in waiters.append((count, continuation)) }
    }

    func finish(_ index: Int, error: WallhavenAPIError? = nil) {
        guard let continuation = pending.removeValue(forKey: index) else { return }
        if let error { continuation.resume(throwing: error) }
        else { continuation.resume(returning: ()) }
    }

    func recordedKeys() -> [String] { keys }
}
