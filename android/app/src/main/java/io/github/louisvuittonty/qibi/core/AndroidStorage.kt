package io.github.louisvuittonty.qibi.core

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class AtomicByteStore(file: File, private val limit: Int = 4 * 1024 * 1024) : ByteStore {
    private val atomic = AtomicFile(file)
    @Synchronized override fun read(): ByteArray? {
        if (!atomic.baseFile.exists() && !File(atomic.baseFile.path + ".bak").exists()) return null
        return atomic.openRead().use { stream ->
            val output = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            var total = 0
            while (true) {
                val count = stream.read(buffer)
                if (count < 0) break
                total += count
                if (total > limit) throw failure(ErrorKind.STORAGE)
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        }
    }
    @Synchronized fun deleteChecked() {
        atomic.delete()
        if (atomic.baseFile.exists() || File(atomic.baseFile.path + ".bak").exists()) throw failure(ErrorKind.STORAGE)
    }
    @Synchronized override fun write(bytes: ByteArray) {
        if (bytes.size > limit) throw failure(ErrorKind.STORAGE)
        atomic.baseFile.parentFile?.let { if (!it.exists() && !it.mkdirs()) throw failure(ErrorKind.STORAGE) }
        val stream = atomic.startWrite()
        try { stream.write(bytes); atomic.finishWrite(stream) }
        catch (e: Exception) { atomic.failWrite(stream); throw e }
    }
}

/** The key AND remembered verification/explicit consent are one authenticated encrypted record. */
internal class AndroidSecretVault(context: Context) : SecretVault {
    private val store = AtomicByteStore(File(context.noBackupFilesDir, "wallhaven-access.gcm"), 8192)
    private val barrier = context.getSharedPreferences("qibi.access-barrier", Context.MODE_PRIVATE)
    private val aad = "${context.packageName}:wallhaven-access:1".toByteArray(Charsets.UTF_8)
    private val alias = "qibi.wallhaven.aes.v1"
    private fun secret(create: Boolean): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (keys.containsAlias(alias)) return keys.getKey(alias, null) as? SecretKey ?: throw failure(ErrorKind.STORAGE)
        if (!create) throw failure(ErrorKind.STORAGE)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).setRandomizedEncryptionRequired(true).build())
        return generator.generateKey()
    }
    @Synchronized override fun read(): SavedGrant? {
        val bytes = store.read() ?: return null
        if (bytes.size < 30 || bytes[0] != 1.toByte()) throw failure(ErrorKind.STORAGE)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secret(false), GCMParameterSpec(128, bytes.copyOfRange(1, 13)))
        cipher.updateAAD(aad)
        val plaintext = cipher.doFinal(bytes.copyOfRange(13, bytes.size))
        try {
            val obj = JsonCodec.root(plaintext.toString(Charsets.UTF_8))
            if (JsonCodec.integer(obj.opt("version"), 1, 1) != 1 || obj.opt("verified") !is Boolean || obj.opt("consent") !is Boolean)
                throw failure(ErrorKind.STORAGE)
            val key = Rules.key(obj.opt("key") as? String ?: throw failure(ErrorKind.STORAGE))
            val blocked = barrier.getBoolean("blocked", true)
            return SavedGrant(key, !blocked && obj.getBoolean("verified"), !blocked && obj.getBoolean("verified") && obj.getBoolean("consent"))
        } finally { plaintext.fill(0) }
    }
    @Synchronized override fun write(grant: SavedGrant) {
        val normalized = Rules.key(grant.key)
        val plaintext = JSONObject().put("version", 1).put("key", normalized).put("verified", grant.verified)
            .put("consent", grant.verified && grant.consent).toString().toByteArray(Charsets.UTF_8)
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, secret(true))
            cipher.updateAAD(aad)
            if (cipher.iv.size != 12) throw failure(ErrorKind.STORAGE)
            store.write(byteArrayOf(1) + cipher.iv + cipher.doFinal(plaintext))
            if (!barrier.edit().putBoolean("blocked", false).commit()) throw failure(ErrorKind.STORAGE)
        } finally { plaintext.fill(0) }
    }
    @Synchronized override fun blockConsent() {
        if (!barrier.edit().putBoolean("blocked", true).commit()) throw failure(ErrorKind.STORAGE)
    }
    @Synchronized override fun delete() {
        blockConsent()
        // Leave the non-exportable wrapping key in place; only the credential record is removed.
        store.deleteChecked()
    }
}
