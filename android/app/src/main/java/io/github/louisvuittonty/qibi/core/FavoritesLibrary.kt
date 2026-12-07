package io.github.louisvuittonty.qibi.core

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

internal interface ByteStore {
    fun read(): ByteArray?
    fun write(bytes: ByteArray)
}

/** A corrupt/unreadable/externally changed archive is never silently replaced with an empty library. */
internal class FavoritesLibrary(private val store: ByteStore) {
    private val mutable = MutableStateFlow<List<Wallpaper>>(emptyList())
    val state: StateFlow<List<Wallpaper>> = mutable.asStateFlow()
    private var expected: ByteArray? = null
    private var loaded = false
    private var blocked = false
    @Synchronized fun restore(): ActionResult {
        if (loaded) return ActionResult(!blocked, if (blocked) "收藏原文件已保留，当前禁止修改。" else "收藏已载入。")
        loaded = true
        return try {
            val bytes = store.read()
            val list = bytes?.let { JsonCodec.favorites(it) } ?: emptyList()
            expected = bytes?.copyOf()
            mutable.value = list
            ActionResult(true, "收藏已载入。")
        } catch (_: Exception) {
            blocked = true
            ActionResult(false, "收藏无法读取或已损坏，原文件已保留；为避免覆盖，暂时禁止修改。")
        }
    }
    @Synchronized fun toggle(item: Wallpaper, access: AccessState): ActionResult {
        if (!loaded) restore()
        if (blocked) return ActionResult(false, "收藏文件处于保护状态，未作修改；请恢复文件后重新打开应用。")
        val old = mutable.value
        val existing = old.any { it.id == item.id }
        if (!existing && !Rules.visible(item, access)) return ActionResult(false, failure(ErrorKind.ACCESS_REQUIRED).message!!)
        return try {
            val actual = store.read()
            val unchanged = if (actual == null) expected == null else expected?.contentEquals(actual) == true
            if (!unchanged) {
                blocked = true
                return ActionResult(false, "收藏文件已在其他位置改变，已阻止覆盖，请重新打开应用。")
            }
            val candidate = if (existing) old.filterNot { it.id == item.id } else listOf(item) + old
            val bytes = JsonCodec.favorites(candidate)
            store.write(bytes)
            expected = bytes.copyOf()
            mutable.value = candidate
            ActionResult(true, if (existing) "已取消收藏。" else "已收藏。")
        } catch (_: Exception) {
            ActionResult(false, "收藏未能保存，原有列表与文件未更改，请检查本机存储后重试。")
        }
    }
}
