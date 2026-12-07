package io.github.louisvuittonty.qibi.core

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AccessTests {
    @Test fun freshInstallStartsGuestAndDoesNotValidate() = runTest {
        var calls = 0
        val controller = AccessController(MemoryVault()) { calls++ }
        controller.restore()
        assertEquals(0, calls); assertFalse(controller.state.value.hasKey); assertFalse(controller.state.value.canAccessSensitive)
    }
    @Test fun savingAutomaticallyVerifiesButNeverAutomaticallyConsents() = runTest {
        val vault = MemoryVault(); var calls = 0
        val controller = AccessController(vault) { calls++ }
        assertTrue(controller.save("  $testKey  ").success)
        assertEquals(1, calls); assertEquals(testKey, vault.grant!!.key)
        assertTrue(controller.state.value.verified); assertFalse(controller.state.value.sensitiveEnabled)
        assertFalse(controller.state.value.toString().contains(testKey))
    }
    @Test fun sensitiveEnablingRequiresVerifiedKeyAndPersistsExplicitChoice() = runTest {
        val vault = MemoryVault(); val controller = AccessController(vault) { }
        assertFalse(controller.sensitive(true).success)
        controller.save(testKey)
        assertTrue(controller.sensitive(true).success); assertTrue(controller.state.value.canAccessSensitive)
        assertTrue(vault.grant!!.consent)
        assertTrue(controller.sensitive(false).success); assertFalse(vault.grant!!.consent)
    }
    @Test fun restorePublishesRememberedGrantBeforeNetworkCompletes() = runTest {
        val entered = CompletableDeferred<Unit>(); val release = CompletableDeferred<Unit>()
        val vault = MemoryVault(SavedGrant(testKey, true, true))
        val controller = AccessController(vault) { entered.complete(Unit); release.await() }
        val work = launch { controller.restore() }; entered.await()
        assertTrue(controller.state.value.canAccessSensitive); assertTrue(controller.state.value.busy)
        release.complete(Unit); work.join(); assertTrue(controller.state.value.canAccessSensitive)
    }
    @Test fun transientRevalidationPreservesRememberedConsentAndKey() = runTest {
        val vault = MemoryVault(SavedGrant(testKey, true, true))
        val controller = AccessController(vault) { throw failure(ErrorKind.NETWORK) }
        controller.restore()
        assertTrue(controller.state.value.canAccessSensitive); assertEquals(testKey, vault.grant!!.key)
        assertEquals(0, vault.writes); assertFalse(controller.state.value.busy)
    }
    @Test fun forbiddenDoesNotRevokeExistingVerificationOrConsent() = runTest {
        val vault = MemoryVault(SavedGrant(testKey, true, true))
        val controller = AccessController(vault) { throw failure(ErrorKind.FORBIDDEN) }
        controller.restore()
        assertTrue(controller.state.value.verified); assertTrue(controller.state.value.sensitiveEnabled)
        assertTrue(vault.grant!!.consent); assertTrue(controller.state.value.message!!.contains("403"))
    }
    @Test fun definitive401RevokesConsentButRetainsSavedKey() = runTest {
        val vault = MemoryVault(SavedGrant(testKey, true, true))
        val controller = AccessController(vault) { throw failure(ErrorKind.UNAUTHORIZED) }
        controller.restore()
        assertTrue(controller.state.value.hasKey); assertFalse(controller.state.value.verified)
        assertFalse(controller.state.value.sensitiveEnabled); assertEquals(testKey, vault.grant!!.key)
        assertFalse(vault.grant!!.verified); assertFalse(vault.grant!!.consent)
    }
    @Test fun unreadableInitialRestoreRetainsCiphertextAndCanRetry() = runTest {
        val saved = SavedGrant(testKey, true, true)
        val vault = MemoryVault(saved).apply { readFailure = true }
        val controller = AccessController(vault) { }
        controller.restore()
        assertFalse(controller.state.value.canAccessSensitive); assertNotNull(controller.state.value.message)
        assertSame(saved, vault.grant); assertEquals(0, vault.writes); assertEquals(0, vault.deletes); assertFalse(vault.blocked)
        vault.readFailure = false; controller.restore()
        assertTrue(controller.state.value.canAccessSensitive)
    }
    @Test fun restoreIsIdempotentAfterSuccessfulRead() = runTest {
        var calls = 0
        val controller = AccessController(MemoryVault(SavedGrant(testKey, true, true))) { calls++ }
        controller.restore(); controller.restore()
        assertEquals(1, calls)
    }
    @Test fun cancellationPropagatesWithoutLosingPriorConsentOrBusySticking() = runTest {
        var calls = 0; val entered = CompletableDeferred<Unit>()
        val controller = AccessController(MemoryVault(SavedGrant(testKey, true, true))) {
            calls++; if (calls > 1) { entered.complete(Unit); awaitCancellation() }
        }
        controller.restore()
        val task = async { controller.verify() }; entered.await(); task.cancelAndJoin()
        assertTrue(task.isCancelled); assertTrue(controller.state.value.canAccessSensitive); assertFalse(controller.state.value.busy)
    }
    @Test fun disablingDuringRevalidationCannotBeUndoneByLateSuccess() = runTest {
        val entered = CompletableDeferred<Unit>(); val release = CompletableDeferred<Unit>()
        val vault = MemoryVault(SavedGrant(testKey, true, true))
        val controller = AccessController(vault) { entered.complete(Unit); release.await() }
        val task = launch { controller.restore() }; entered.await()
        controller.sensitive(false); release.complete(Unit); task.join()
        assertTrue(controller.state.value.verified); assertFalse(controller.state.value.sensitiveEnabled)
        assertFalse(vault.grant!!.consent)
    }
    @Test fun disablingBeforeStartupRestoreIsDurable() = runTest {
        val vault = MemoryVault(SavedGrant(testKey, true, true))
        val controller = AccessController(vault) { }
        controller.sensitive(false); controller.restore()
        assertTrue(controller.state.value.hasKey); assertFalse(controller.state.value.sensitiveEnabled)
    }
    @Test fun failedReplacementPreservesOldKeyButPreventsConsentResurrection() = runTest {
        val vault = MemoryVault(SavedGrant(testKey, true, true))
        val controller = AccessController(vault) { }
        controller.restore(); vault.writeFailure = true
        assertFalse(controller.save("AnotherFakeKeyNotReal000000000000").success)
        assertEquals(testKey, vault.grant!!.key); assertTrue(vault.blocked); assertFalse(controller.state.value.canAccessSensitive)
        vault.writeFailure = false
        val reopened = AccessController(vault) { }; reopened.restore()
        assertFalse(reopened.state.value.sensitiveEnabled)
    }
    @Test fun invalidKeySaveClosesGateWithoutSurfacingRawInput() = runTest {
        val vault = MemoryVault(SavedGrant(testKey, true, true)); val controller = AccessController(vault) { }
        controller.restore()
        val result = controller.save("sensitive pasted text with spaces")
        assertFalse(result.success); assertFalse(controller.state.value.canAccessSensitive)
        assertEquals(testKey, vault.grant!!.key); assertFalse(result.message.contains("pasted"))
    }
    @Test fun failedRemovalStillClosesGateAndPersistsOffBarrier() = runTest {
        val vault = MemoryVault(SavedGrant(testKey, true, true)); val controller = AccessController(vault) { }
        controller.restore(); vault.deleteFailure = true
        assertFalse(controller.remove().success)
        assertFalse(controller.state.value.canAccessSensitive); assertTrue(controller.state.value.hasKey); assertTrue(vault.blocked)
    }
    @Test fun stale401FromPreviousCredentialCannotRevokeNewCredential() = runTest {
        val controller = AccessController(MemoryVault()) { }
        controller.save(testKey); controller.sensitive(true)
        val old = controller.ticket()
        controller.save("AnotherFakeKeyNotReal000000000000"); controller.sensitive(true)
        controller.rejected(failure(ErrorKind.UNAUTHORIZED), old)
        assertTrue(controller.state.value.canAccessSensitive)
    }
    @Test fun authenticatedSfw401RevokesEvenWhenConsentAlreadyOff() = runTest {
        val controller = AccessController(MemoryVault()) { }
        controller.save(testKey)
        val ticket = controller.ticket()
        assertTrue(ticket.state.verified); assertFalse(ticket.state.sensitiveEnabled)
        controller.rejected(failure(ErrorKind.UNAUTHORIZED), ticket)
        assertFalse(controller.state.value.verified); assertTrue(controller.state.value.hasKey)
    }
    @Test fun replacementValidationCannotAdoptOldKeysLateSuccess() = runTest {
        val entered = CompletableDeferred<Unit>(); val release = CompletableDeferred<Unit>()
        val newKey = "AnotherFakeKeyNotReal000000000000"
        val vault = MemoryVault()
        val controller = AccessController(vault) { if (it == testKey) { entered.complete(Unit); release.await() } }
        val old = launch { controller.save(testKey) }; entered.await()
        controller.save(newKey); release.complete(Unit); old.join()
        assertEquals(newKey, vault.grant!!.key); assertTrue(controller.state.value.verified)
        assertFalse(controller.state.value.sensitiveEnabled); assertFalse(controller.state.value.busy)
    }
}
