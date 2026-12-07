package io.github.louisvuittonty.qibi.core

import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

internal object JsonCodec {
    private fun invalid(): Nothing = throw failure(ErrorKind.INVALID_DATA)
    fun root(text: String): JSONObject = try {
        val parser = JSONTokener(text)
        val value = parser.nextValue()
        if (value !is JSONObject || parser.nextClean() != '\u0000') invalid()
        value
    } catch (e: QibiException) { throw e } catch (_: Exception) { invalid() }
    fun integer(value: Any?, min: Int = 0, max: Int = Int.MAX_VALUE, digitString: Boolean = false): Int {
        val number = when (value) {
            is Int -> value.toLong()
            is Long -> value
            is String -> if (digitString && Regex("[0-9]+").matches(value)) value.toLongOrNull() else null
            else -> null
        } ?: invalid()
        if (number < min || number > max) invalid()
        return number.toInt()
    }
    private fun string(obj: JSONObject, name: String): String = obj.opt(name) as? String ?: invalid()
    private fun array(obj: JSONObject, name: String): JSONArray = obj.opt(name) as? JSONArray ?: invalid()
    private fun objectAt(array: JSONArray, index: Int): JSONObject = array.opt(index) as? JSONObject ?: invalid()
    fun wallpaper(obj: JSONObject): Wallpaper {
        val thumbs = obj.opt("thumbs") as? JSONObject ?: invalid()
        val id = string(obj, "id")
        val tags = obj.optJSONArray("tags")?.let { array ->
            if (array.length() > 200) invalid()
            (0 until array.length()).map { string(objectAt(array, it), "name").take(200) }
        } ?: emptyList()
        val item = Wallpaper(id = id,
            width = if (obj.has("dimension_x")) integer(obj.opt("dimension_x")) else 0,
            height = if (obj.has("dimension_y")) integer(obj.opt("dimension_y")) else 0,
            path = string(obj, "path"), thumb = string(thumbs, "large"),
            pageUrl = if (obj.has("url")) string(obj, "url") else "https://wallhaven.cc/w/$id",
            purity = string(obj, "purity"), category = string(obj, "category"),
            source = UrlPolicy.source(obj.opt("source") as? String), tags = tags)
        UrlPolicy.wallpaper(item)
        return item
    }
    fun search(text: String): SearchPage = decode {
        val root = root(text)
        val data = array(root, "data")
        val meta = root.opt("meta") as? JSONObject ?: invalid()
        val perPage = integer(meta.opt("per_page"), 1, digitString = true)
        if (data.length() > perPage) invalid()
        val current = integer(meta.opt("current_page"), 1)
        val last = integer(meta.opt("last_page"))
        val total = integer(meta.opt("total"))
        if (last < current && !(last == 0 && current == 1 && total == 0 && data.length() == 0)) invalid()
        val seed = if (!meta.has("seed") || meta.isNull("seed")) null else string(meta, "seed")
        if (seed != null && !Rules.id(seed)) invalid()
        SearchPage((0 until data.length()).map { wallpaper(objectAt(data, it)) }, current, last, perPage,
            total, seed)
    }
    fun detail(text: String): Wallpaper = decode { wallpaper(root(text).opt("data") as? JSONObject ?: invalid()) }
    fun settings(text: String) = decode {
        val data = root(text).opt("data") as? JSONObject ?: invalid()
        if (string(data, "thumb_size") !in setOf("large", "orig", "original", "small")) invalid()
        integer(data.opt("per_page"), 1, 1000, digitString = true)
        val purity = array(data, "purity")
        val categories = array(data, "categories")
        for (index in 0 until purity.length()) if (!Purity.ALL.includes(purity.opt(index) as? String ?: invalid())) invalid()
        for (index in 0 until categories.length()) if (categories.opt(index) !in setOf("general", "anime", "people")) invalid()
    }
    private inline fun <T> decode(block: () -> T): T = try { block() }
        catch (e: QibiException) { throw e } catch (_: Exception) { invalid() }
    private fun encodeItem(item: Wallpaper): JSONObject = JSONObject().apply {
        UrlPolicy.wallpaper(item)
        put("id", item.id); put("dimension_x", item.width); put("dimension_y", item.height)
        put("path", item.path); put("thumbs", JSONObject().put("large", item.thumb)); put("url", item.pageUrl)
        put("purity", item.purity); put("category", item.category)
        put("source", UrlPolicy.source(item.source) ?: JSONObject.NULL)
        put("tags", JSONArray().apply { item.tags.forEach { put(JSONObject().put("name", it.take(200))) } })
    }
    fun favorites(bytes: ByteArray): List<Wallpaper> = decode {
        if (bytes.size > 4 * 1024 * 1024) invalid()
        val obj = root(bytes.toString(Charsets.UTF_8))
        if (integer(obj.opt("version"), 1, 1) != 1) invalid()
        val list = array(obj, "wallpapers")
        if (list.length() > 10000) invalid()
        (0 until list.length()).map { wallpaper(objectAt(list, it)) }.distinctBy { it.id }
    }
    fun favorites(items: List<Wallpaper>): ByteArray {
        val bytes = JSONObject().put("version", 1).put("wallpapers", JSONArray().apply {
            items.forEach { put(encodeItem(it)) }
        }).toString().toByteArray(Charsets.UTF_8)
        if (bytes.size > 4 * 1024 * 1024) throw failure(ErrorKind.STORAGE)
        return bytes
    }
    fun preferences(value: Preferences): String {
        Rules.filters(value.filters)
        return JSONObject().apply {
            put("version", 1); put("home", value.homeKind.name); put("appearance", value.appearance.name)
            put("categories", value.filters.categories); put("ratio", value.filters.ratio.name)
            put("minimum", value.filters.minimum ?: JSONObject.NULL); put("purity", value.filters.purity.name)
            put("range", value.filters.range.name); put("order", value.filters.order.name)
            put("history", JSONArray(value.searchHistory))
        }.toString()
    }
    fun preferences(text: String): Preferences = decode {
        val obj = root(text)
        integer(obj.opt("version"), 1, 1)
        val filters = Filters(integer(obj.opt("categories"), 1, 7), Ratio.valueOf(string(obj, "ratio")),
            if (obj.isNull("minimum")) null else string(obj, "minimum"), Purity.valueOf(string(obj, "purity")),
            TopRange.valueOf(string(obj, "range")), SortOrder.valueOf(string(obj, "order")))
        Rules.filters(filters)
        val history = array(obj, "history")
        if (history.length() > 20) invalid()
        Preferences(FeedKind.valueOf(string(obj, "home")), filters, Appearance.valueOf(string(obj, "appearance")),
            (0 until history.length()).map { history.opt(it) as? String ?: invalid() }.also { values ->
                if (values.any { it.length > 200 || it.any { char -> char.isISOControl() } }) invalid()
            })
    }
}
