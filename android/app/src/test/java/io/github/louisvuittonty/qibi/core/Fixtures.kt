package io.github.louisvuittonty.qibi.core

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.fail

internal val granted = AccessState(hasKey = true, verified = true, sensitiveEnabled = true)
internal val testKey = "TestOnlyNotARealCredential00000000"
internal fun wallpaper(id: String = "aa0001", purity: String = "sfw"): Wallpaper = Wallpaper(
    id = id, width = 1920, height = 1080,
    path = "https://w.wallhaven.cc/full/${id.take(2)}/wallhaven-$id.jpg",
    thumb = "https://th.wallhaven.cc/small/${id.take(2)}/$id.jpg", pageUrl = "https://wallhaven.cc/w/$id", purity = purity)
internal fun itemJson(item: Wallpaper = wallpaper()): JSONObject = JsonCodec.root(JsonCodec.favorites(listOf(item)).toString(Charsets.UTF_8))
    .getJSONArray("wallpapers").getJSONObject(0)
internal fun pageJson(items: List<Wallpaper> = listOf(wallpaper()), page: Int = 1, last: Int = 2, per: Any = 24, seed: String? = null): String =
    JSONObject().put("data", JSONArray().apply { items.forEach { put(itemJson(it)) } }).put("meta", JSONObject()
        .put("current_page", page).put("last_page", last).put("per_page", per).put("total", 48).apply {
            if (seed != null) put("seed", seed)
        }).toString()
internal fun page(items: List<Wallpaper> = listOf(wallpaper()), number: Int = 1, last: Int = 2, seed: String? = null) =
    SearchPage(items, number, last, 24, 48, seed)
internal fun expect(kind: ErrorKind, block: () -> Unit): QibiException {
    try { block(); fail("Expected $kind") } catch (e: QibiException) { assertEquals(kind, e.kind); return e }
    throw AssertionError("Unreachable")
}
internal suspend fun expectSuspending(kind: ErrorKind, block: suspend () -> Unit): QibiException {
    try { block(); fail("Expected $kind") } catch (e: QibiException) { assertEquals(kind, e.kind); return e }
    throw AssertionError("Unreachable")
}
internal class MemoryBytes(var bytes: ByteArray? = null) : ByteStore {
    var writes = 0
    var readFailure = false
    var writeFailure = false
    override fun read(): ByteArray? { if (readFailure) throw java.io.IOException("private path"); return bytes?.copyOf() }
    override fun write(bytes: ByteArray) { if (writeFailure) throw java.io.IOException("private path"); this.bytes = bytes.copyOf(); writes++ }
}
internal class MemoryVault(var grant: SavedGrant? = null) : SecretVault {
    var readFailure = false
    var writeFailure = false
    var deleteFailure = false
    var blocked = false
    var writes = 0
    var deletes = 0
    override fun read(): SavedGrant? {
        if (readFailure) throw java.io.IOException("secret")
        return grant?.let { SavedGrant(it.key, it.verified && !blocked, it.consent && !blocked) }
    }
    override fun write(grant: SavedGrant) {
        if (writeFailure) throw java.io.IOException("secret")
        this.grant = grant; blocked = false; writes++
    }
    override fun blockConsent() { blocked = true }
    override fun delete() { if (deleteFailure) throw java.io.IOException("secret"); grant = null; deletes++ }
}
