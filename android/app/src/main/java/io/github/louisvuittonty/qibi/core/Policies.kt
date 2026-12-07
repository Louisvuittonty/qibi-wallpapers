package io.github.louisvuittonty.qibi.core

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import java.net.URI
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.ArrayDeque
import kotlin.math.ceil

internal object Rules {
    private val identifier = Regex("[A-Za-z0-9]{6}")
    private val minimums = setOf(null, "1080x1920", "1920x1080", "2560x1440", "3840x2160")
    fun id(value: String): Boolean = identifier.matches(value)
    fun key(raw: String): String {
        val text = raw.trim()
        if (!Regex("[A-Za-z0-9]{16,256}").matches(text)) throw failure(ErrorKind.INVALID_PARAMETERS)
        return text
    }
    fun filters(value: Filters) {
        if (value.categories !in 1..7 || value.minimum !in minimums) throw failure(ErrorKind.INVALID_PARAMETERS)
    }
    fun visible(item: Wallpaper, access: AccessState): Boolean = when (item.purity) {
        "sfw" -> true
        "sketchy", "nsfw" -> access.canAccessSensitive
        else -> false
    }
    fun selection(request: SearchRequest, access: AccessState, publicOnly: Boolean) {
        filters(request.filters)
        if (request.page < 1 || request.query.length > 1000 || request.query.any { it.isISOControl() })
            throw failure(ErrorKind.INVALID_PARAMETERS)
        if (request.seed != null && (!id(request.seed) || request.kind != FeedKind.RANDOM))
            throw failure(ErrorKind.INVALID_PARAMETERS)
        if (request.filters.purity.sensitive && (publicOnly || !access.canAccessSensitive))
            throw failure(ErrorKind.ACCESS_REQUIRED)
    }
    fun response(page: SearchPage, request: SearchRequest, access: AccessState, publicOnly: Boolean) {
        val validEmpty = page.currentPage == 1 && page.lastPage == 0 && page.total == 0 && page.items.isEmpty()
        if (page.currentPage != request.page || (page.lastPage < page.currentPage && !validEmpty) || page.perPage < 1 ||
            page.total < 0 || page.items.size > page.perPage || (page.seed != null && !id(page.seed)))
            throw failure(ErrorKind.INVALID_DATA)
        if (page.items.any { !request.filters.purity.includes(it.purity) || !visible(it, access) || (publicOnly && !it.isSfw) })
            throw failure(ErrorKind.UNSAFE_CONTENT)
    }
}

internal object UrlPolicy {
    private fun parse(raw: String): HttpUrl {
        if (raw.length > 4096 || raw.any { it.isWhitespace() || it.isISOControl() } || '\\' in raw)
            throw failure(ErrorKind.INVALID_DATA)
        val uri = try { URI(raw) } catch (_: Exception) { throw failure(ErrorKind.INVALID_DATA) }
        val rawPath = uri.rawPath ?: ""
        if (Regex("(?i)%2e|%2f|%5c").containsMatchIn(rawPath) || rawPath.split('/').any { it == "." || it == ".." })
            throw failure(ErrorKind.INVALID_DATA)
        val url = raw.toHttpUrlOrNull() ?: throw failure(ErrorKind.INVALID_DATA)
        if (url.scheme != "https" || url.port != 443 || url.username.isNotEmpty() || url.password.isNotEmpty() ||
            uri.rawUserInfo != null || url.fragment != null) throw failure(ErrorKind.INVALID_DATA)
        if (url.queryParameterNames.any { it.lowercase().replace("-", "").replace("_", "") in setOf("apikey", "xapikey") })
            throw failure(ErrorKind.INVALID_DATA)
        return url
    }
    fun api(raw: String): HttpUrl {
        val url = parse(raw)
        if (url.host != "wallhaven.cc" || !(url.encodedPath == "/api/v1/search" ||
                url.encodedPath == "/api/v1/settings" || Regex("/api/v1/w/[A-Za-z0-9]{6}").matches(url.encodedPath)))
            throw failure(ErrorKind.INVALID_PARAMETERS)
        return url
    }
    fun image(raw: String): HttpUrl {
        val url = parse(raw)
        if (url.host !in setOf("w.wallhaven.cc", "th.wallhaven.cc") || url.query != null ||
            !Regex("/(full|small|lg|orig)/[A-Za-z0-9]{2}/(?:wallhaven-)?[A-Za-z0-9]{6}\\.(jpg|jpeg|png|webp)").matches(url.encodedPath))
            throw failure(ErrorKind.INVALID_DATA)
        return url
    }
    fun wallpaper(item: Wallpaper) {
        if (!Rules.id(item.id) || item.width < 0 || item.height < 0 || !Purity.ALL.includes(item.purity) ||
            item.category !in setOf("general", "anime", "people")) throw failure(ErrorKind.INVALID_DATA)
        val original = image(item.path)
        val thumbnail = image(item.thumb)
        if (original.host != "w.wallhaven.cc" || !original.encodedPath.startsWith("/full/") ||
            !original.encodedPath.substringAfterLast('/').substringBeforeLast('.').equals("wallhaven-${item.id}") ||
            thumbnail.host != "th.wallhaven.cc" || thumbnail.encodedPath.substringAfterLast('/').substringBeforeLast('.') != item.id)
            throw failure(ErrorKind.INVALID_DATA)
        val page = parse(item.pageUrl)
        if (page.host != "wallhaven.cc" || page.encodedPath != "/w/${item.id}" || page.query != null)
            throw failure(ErrorKind.INVALID_DATA)
    }
    fun source(raw: String?): String? {
        if (raw.isNullOrBlank()) return null
        return try { parse(raw).toString() } catch (_: Exception) { null }
    }
    fun search(request: SearchRequest): HttpUrl {
        Rules.filters(request.filters)
        if (request.page < 1 || request.query.length > 1000 || request.query.any { it.isISOControl() } ||
            (request.seed != null && (request.kind != FeedKind.RANDOM || !Rules.id(request.seed))))
            throw failure(ErrorKind.INVALID_PARAMETERS)
        return "https://wallhaven.cc/api/v1/search".toHttpUrlOrNull()!!.newBuilder().apply {
            addQueryParameter("categories", request.filters.categoriesWire)
            addQueryParameter("purity", request.filters.purity.wire)
            addQueryParameter("sorting", request.kind.wire)
            addQueryParameter("order", if (request.kind == FeedKind.RANDOM) "desc" else request.filters.order.wire)
            addQueryParameter("page", request.page.toString())
            request.query.trim().takeIf { it.isNotEmpty() }?.let { addQueryParameter("q", it) }
            if (request.kind == FeedKind.TOPLIST) addQueryParameter("topRange", request.filters.range.wire)
            request.filters.minimum?.let { addQueryParameter("atleast", it) }
            request.filters.ratio.wire?.let { addQueryParameter("ratios", it) }
            request.seed?.let { addQueryParameter("seed", it) }
        }.build()
    }
    fun apiRequest(url: HttpUrl, key: String?): Request {
        api(url.toString())
        return Request.Builder().url(url).header("Accept", "application/json")
            .header("User-Agent", "Qibi/1.0 (Unofficial Wallhaven client)").apply {
                if (key != null) header("X-API-Key", Rules.key(key))
            }.build()
    }
    fun imageRequest(raw: String): Request = Request.Builder().url(image(raw)).header("Accept", "image/*").build()
}

internal fun retryAfter(value: String?, nowMillis: Long): Int {
    val text = value?.trim() ?: return 60
    if (Regex("[0-9]+").matches(text)) return text.toLongOrNull()?.coerceIn(1, Int.MAX_VALUE.toLong())?.toInt() ?: 60
    return try {
        val target = ZonedDateTime.parse(text, DateTimeFormatter.RFC_1123_DATE_TIME).toInstant().toEpochMilli()
        ceil((target.toDouble() - nowMillis) / 1000).coerceIn(1.0, Int.MAX_VALUE.toDouble()).toInt()
    } catch (_: Exception) { 60 }
}

/** Per repository/client, shared across settings, search, detail and diagnostics. No waiting/retries. */
internal class RequestLimiter(private val now: () -> Long = { System.nanoTime() / 1_000_000 }) {
    private val starts = ArrayDeque<Long>()
    private var blockedUntil = 0L
    @Synchronized fun reserve() {
        val instant = now()
        if (instant < blockedUntil) throw failure(ErrorKind.RATE_LIMITED, seconds(blockedUntil - instant))
        while (starts.isNotEmpty() && instant - starts.first >= 60_000) starts.removeFirst()
        if (starts.size >= 45) throw failure(ErrorKind.RATE_LIMITED, seconds(60_000 - (instant - starts.first)))
        starts.addLast(instant)
    }
    @Synchronized fun coolDown(seconds: Int) {
        blockedUntil = maxOf(blockedUntil, now() + seconds.coerceAtLeast(1).toLong() * 1000)
    }
    private fun seconds(ms: Long): Int = ceil(ms / 1000.0).coerceIn(1.0, Int.MAX_VALUE.toDouble()).toInt()
}
