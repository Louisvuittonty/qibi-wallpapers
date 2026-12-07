package io.github.louisvuittonty.qibi.core

import android.content.Context
import android.net.Uri
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import java.io.File

class QibiRepository(context: Context) {
    private val app = context.applicationContext
    private val api = WallhavenClient()
    private val accessController = AccessController(AndroidSecretVault(app)) { api.verify(it) }
    private val library = FavoritesLibrary(AtomicByteStore(File(app.noBackupFilesDir, "favorites-v1.json")))
    private val savedPreferences = app.getSharedPreferences("qibi.preferences", Context.MODE_PRIVATE)
    private val mutablePreferences = MutableStateFlow(Preferences())
    private val storageLock = Any()
    private var dataRestored = false
    private var preferencesBlocked = false
    val access: StateFlow<AccessState> = accessController.state
    val preferences: StateFlow<Preferences> = mutablePreferences.asStateFlow()
    val favorites: StateFlow<List<Wallpaper>> = library.state

    suspend fun restore() {
        currentCoroutineContext().ensureActive()
        withContext(Dispatchers.IO) {
            synchronized(storageLock) {
                if (!dataRestored) {
                    try {
                        val text = savedPreferences.getString("value", null)
                        if (text != null) mutablePreferences.value = JsonCodec.preferences(text)
                    } catch (_: Exception) { preferencesBlocked = true }
                    library.restore()
                    dataRestored = true
                }
            }
        }
        accessController.restore()
    }
    suspend fun saveApiKey(input: String): ActionResult = accessController.save(input)
    suspend fun verifyApiKey(): ActionResult = accessController.verify()
    suspend fun setSensitiveEnabled(enabled: Boolean): ActionResult = accessController.sensitive(enabled)
    suspend fun removeApiKey(): ActionResult = accessController.remove()

    fun updatePreferences(value: Preferences): ActionResult = synchronized(storageLock) {
        // Read first even if UI changes a setting before the root restore coroutine completes.
        if (!dataRestored) {
            try {
                savedPreferences.getString("value", null)?.let { JsonCodec.preferences(it) }
            } catch (_: Exception) { preferencesBlocked = true }
        }
        if (preferencesBlocked) return@synchronized ActionResult(false, "设置记录无法读取，已阻止覆盖；请恢复记录后重新打开应用。")
        try {
            if (value.searchHistory.size > 20 || value.searchHistory.any { it.length > 200 || it.any(Char::isISOControl) })
                throw failure(ErrorKind.INVALID_PARAMETERS)
            val stable = value.copy(searchHistory = value.searchHistory.toList())
            val json = JsonCodec.preferences(stable)
            if (!savedPreferences.edit().putString("value", json).commit()) throw failure(ErrorKind.STORAGE)
            mutablePreferences.value = stable
            ActionResult(true, "设置已保存。")
        } catch (_: Exception) { ActionResult(false, "设置未能保存，请检查筛选或本机存储。") }
    }
    fun addSearchHistory(query: String): ActionResult {
        val text = query.trim()
        if (text.isEmpty()) return ActionResult(true, "未添加空白搜索。")
        if (text.length > 200 || text.any(Char::isISOControl)) return ActionResult(false, "搜索文字过长或含无效字符。")
        val current = mutablePreferences.value
        return updatePreferences(current.copy(searchHistory = (listOf(text) + current.searchHistory.filterNot { it == text }).take(20)))
    }
    fun clearSearchHistory(): ActionResult = updatePreferences(mutablePreferences.value.copy(searchHistory = emptyList()))
    fun canView(item: Wallpaper): Boolean = Rules.visible(item, access.value) && try { UrlPolicy.wallpaper(item); true } catch (_: Exception) { false }
    fun toggleFavorite(item: Wallpaper): ActionResult = library.toggle(item, access.value)

    suspend fun search(request: SearchRequest, publicOnly: Boolean = false): SearchPage {
        val ticket = accessController.ticket()
        try {
            val page = api.search(request, ticket.key, ticket.state, publicOnly)
            currentCoroutineContext().ensureActive()
            Rules.selection(request, access.value, publicOnly)
            Rules.response(page, request, access.value, publicOnly)
            if (request.filters.purity.sensitive && ticket.state.revision != access.value.revision)
                throw failure(ErrorKind.ACCESS_REQUIRED)
            return page
        } catch (e: QibiException) {
            if (!publicOnly) accessController.rejected(e, ticket)
            throw e
        }
    }
    suspend fun detail(id: String): Wallpaper {
        val known = favorites.value.firstOrNull { it.id == id }
        if (known != null && !canView(known)) throw failure(ErrorKind.ACCESS_REQUIRED)
        val ticket = accessController.ticket()
        try {
            val item = api.detail(id, ticket.key, ticket.state) { access.value }
            currentCoroutineContext().ensureActive()
            if (!canView(item) || (!item.isSfw && ticket.state.revision != access.value.revision))
                throw failure(ErrorKind.ACCESS_REQUIRED)
            return item
        } catch (e: QibiException) { accessController.rejected(e, ticket); throw e }
    }
    suspend fun saveImage(item: Wallpaper, destination: Uri? = null): ActionResult {
        val initial = access.value
        return try {
            ImageExporter(app).save(item, destination) {
                if (!canView(item) || (!item.isSfw && access.value.revision != initial.revision)) throw failure(ErrorKind.ACCESS_REQUIRED)
            }
            ActionResult(true, "原图已保存。")
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { ActionResult(false, safeMessage(e)) }
    }
    suspend fun diagnostics(): String {
        val checks = listOf("最新" to SearchRequest(), "热门" to SearchRequest(kind = FeedKind.HOT),
            "七日排行" to SearchRequest(kind = FeedKind.TOPLIST, filters = Filters(range = TopRange.WEEK)))
        val results = mutableListOf("官方 HTTPS 接口检查（仅安全内容，不携带密钥）")
        for ((label, request) in checks) {
            currentCoroutineContext().ensureActive()
            try {
                val page = search(request, publicOnly = true)
                results.add("$label：可用，返回 ${page.items.size} 条安全记录。")
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                results.add("$label：${safeMessage(e)}")
                if ((e as? QibiException)?.kind == ErrorKind.RATE_LIMITED) break
            }
        }
        return results.joinToString("\n")
    }
}
