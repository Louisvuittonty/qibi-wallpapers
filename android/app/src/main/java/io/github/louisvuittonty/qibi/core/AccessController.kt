package io.github.louisvuittonty.qibi.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** Deliberately not a data class: neither a secret nor a fingerprint gets a generated toString. */
internal class SavedGrant(val key: String, val verified: Boolean, val consent: Boolean)
internal interface SecretVault {
    fun read(): SavedGrant?
    fun write(grant: SavedGrant)
    fun delete()
    /** Durable OFF tombstone also protects a failed replacement/deletion from resurrecting consent. */
    fun blockConsent()
}
internal class AccessTicket(val key: String?, val state: AccessState, val epoch: Long)

internal class AccessController(private val vault: SecretVault, private val validator: suspend (String) -> Unit) {
    private val mutex = Mutex()
    private val mutable = MutableStateFlow(AccessState())
    val state: StateFlow<AccessState> = mutable.asStateFlow()
    @Volatile private var key: String? = null
    @Volatile private var epoch = 0L
    private var restored = false
    private var validation = false
    fun ticket(): AccessTicket = synchronized(this) { AccessTicket(key, mutable.value, epoch) }
    private fun publish(value: AccessState, changed: Boolean = false) {
        mutable.value = value.copy(revision = mutable.value.revision + if (changed) 1 else 0)
    }
    private fun reset() {
        synchronized(this) {
            epoch++
            validation = false
            publish(mutable.value.copy(verified = false, sensitiveEnabled = false, busy = false), true)
        }
    }
    private suspend fun persist() {
        val current = mutable.value
        val saved = key ?: return
        withContext(Dispatchers.IO) { vault.write(SavedGrant(saved, current.verified, current.canAccessSensitive)) }
    }
    suspend fun restore() {
        val shouldVerify = mutex.withLock {
            currentCoroutineContext().ensureActive()
            if (restored) return@withLock false
            try {
                val saved = withContext(Dispatchers.IO) { vault.read() }
                if (saved == null) {
                    restored = true
                    return@withLock false
                }
                val normalized = Rules.key(saved.key)
                synchronized(this) {
                    key = normalized
                    epoch++
                    publish(AccessState(true, saved.verified, saved.verified && saved.consent), true)
                }
                restored = true
                true
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) {
                // Do not delete, replace, or invalidate an unreadable ciphertext/Keystore key.
                publish(mutable.value.copy(message = "无法读取本机加密密钥；原记录已保留，访问保持关闭。解锁设备后可重试。"))
                false
            }
        }
        if (shouldVerify) verify()
    }
    suspend fun save(input: String): ActionResult {
        val saved = mutex.withLock {
            currentCoroutineContext().ensureActive()
            reset()
            restored = true
            try {
                withContext(Dispatchers.IO) { vault.blockConsent() }
                val normalized = Rules.key(input)
                withContext(Dispatchers.IO) { vault.write(SavedGrant(normalized, false, false)) }
                synchronized(this) { key = normalized; publish(mutable.value.copy(hasKey = true, message = "密钥已加密保存，正在验证。"), true) }
                true
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) {
                publish(mutable.value.copy(message = "密钥未更新。请检查 16–256 位英文字母数字格式或本机存储；敏感访问已关闭。"))
                false
            }
        }
        return if (saved) verify() else ActionResult(false, mutable.value.message!!)
    }
    suspend fun verify(): ActionResult {
        val ticket = mutex.withLock {
            currentCoroutineContext().ensureActive()
            if (key == null) return ActionResult(false, "请先保存 API Key。")
            if (validation) return ActionResult(false, "密钥正在验证，请稍候。")
            validation = true
            publish(mutable.value.copy(busy = true, message = null))
            ticket()
        }
        try {
            validator(ticket.key!!)
            currentCoroutineContext().ensureActive()
            return mutex.withLock {
                if (ticket.epoch != epoch) return@withLock ActionResult(false, "访问配置已改变，本次验证结果已忽略。")
                val previous = mutable.value
                publish(previous.copy(verified = true), !previous.verified)
                try { persist() }
                catch (e: CancellationException) { throw e }
                catch (_: Exception) {
                    publish(mutable.value.copy(message = "验证成功，但授权选择未能写入本机；请重试。"))
                    return@withLock ActionResult(false, mutable.value.message!!)
                }
                val message = if (mutable.value.sensitiveEnabled) "验证成功，已保留此前明确确认的授权。" else "验证成功；敏感访问仍关闭，开启前请明确确认。"
                publish(mutable.value.copy(message = message))
                ActionResult(true, message)
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            return mutex.withLock {
                if (ticket.epoch != epoch) return@withLock ActionResult(false, "访问配置已改变，本次验证结果已忽略。")
                if ((e as? QibiException)?.kind == ErrorKind.UNAUTHORIZED) revoke()
                val message = safeMessage(e)
                publish(mutable.value.copy(message = message))
                ActionResult(false, message)
            }
        } finally {
            // Use the same mutation lock even when the validating caller has been cancelled.
            withContext(NonCancellable) {
                mutex.withLock {
                    if (ticket.epoch == epoch) {
                        validation = false
                        publish(mutable.value.copy(busy = false))
                    }
                }
            }
        }
    }
    suspend fun sensitive(enabled: Boolean): ActionResult = mutex.withLock {
        currentCoroutineContext().ensureActive()
        val before = mutable.value
        if (enabled && (!before.hasKey || !before.verified)) return@withLock ActionResult(false, failure(ErrorKind.ACCESS_REQUIRED).message!!)
        try {
            publish(before.copy(sensitiveEnabled = enabled), before.sensitiveEnabled != enabled)
            if (!enabled) withContext(Dispatchers.IO) { vault.blockConsent() }
            persist()
            val message = if (enabled) "已记住此密钥的明确授权，请遵守年龄、当地法律与原站权限要求。" else "敏感访问已关闭并记住此选择。"
            publish(mutable.value.copy(message = message))
            ActionResult(true, message)
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) {
            publish(mutable.value.copy(sensitiveEnabled = false, message = "授权选择无法保存，敏感访问保持关闭。"), true)
            ActionResult(false, mutable.value.message!!)
        }
    }
    suspend fun remove(): ActionResult = mutex.withLock {
        currentCoroutineContext().ensureActive()
        reset()
        restored = true
        try {
            withContext(Dispatchers.IO) { vault.blockConsent(); vault.delete() }
            synchronized(this) { key = null; publish(AccessState(message = "本机密钥已删除；不会在原站撤销密钥。"), true) }
            ActionResult(true, mutable.value.message!!)
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) {
            publish(mutable.value.copy(message = "本机密钥删除未完成，敏感访问已关闭；请解锁后重试。"))
            ActionResult(false, mutable.value.message!!)
        }
    }
    private suspend fun revoke() {
        reset()
        try { withContext(Dispatchers.IO) { vault.blockConsent() }; persist() }
        catch (e: CancellationException) { throw e } catch (_: Exception) { /* Memory remains revoked. */ }
    }
    suspend fun rejected(error: QibiException, ticket: AccessTicket) {
        if (error.kind != ErrorKind.UNAUTHORIZED || ticket.key == null) return
        mutex.withLock {
            if (ticket.epoch == epoch && ticket.state.revision == mutable.value.revision) {
                revoke()
                publish(mutable.value.copy(message = failure(ErrorKind.UNAUTHORIZED).message))
            }
        }
    }
}
