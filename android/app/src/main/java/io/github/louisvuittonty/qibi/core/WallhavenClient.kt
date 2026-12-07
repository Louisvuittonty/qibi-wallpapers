package io.github.louisvuittonty.qibi.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

internal fun standardClient(): OkHttpClient = OkHttpClient.Builder()
    .followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
    .connectTimeout(20, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).callTimeout(60, TimeUnit.SECONDS)
    .cache(null)
    .addNetworkInterceptor { chain ->
        val response = chain.proceed(chain.request())
        // OkHttp 4.12 can follow a 503 + Retry-After: 0 even with connection retries OFF.
        // Remove only this retry signal; keep the original status/body for typed handling.
        if (response.code == 503 && response.headers.values("Retry-After").any { it.trim().toLongOrNull() == 0L })
            response.newBuilder().removeHeader("Retry-After").build() else response
    }.build()

/** No cookies, credential authenticators, shared header injection or retry loops. */
internal class HttpTransport(private val client: OkHttpClient = standardClient()) {
    suspend fun <T> perform(request: Request, consume: (Response) -> T): T = suspendCancellableCoroutine { continuation ->
        val call = client.newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) continuation.resumeWithException(failure(ErrorKind.NETWORK))
            }
            override fun onResponse(call: Call, response: Response) {
                try {
                    val result = response.use {
                        if (!continuation.isActive) throw CancellationException()
                        consume(it)
                    }
                    if (continuation.isActive) continuation.resume(result)
                } catch (e: CancellationException) {
                    continuation.cancel(e)
                } catch (e: Exception) {
                    if (continuation.isActive) continuation.resumeWithException(
                        if (e is QibiException) e else failure(ErrorKind.NETWORK))
                }
            }
        })
    }
}

internal const val MAX_IMAGE_BYTES = 50L * 1024 * 1024
internal fun copyBounded(input: InputStream, output: OutputStream, maximum: Long, checkAccess: () -> Unit = {}): Long {
    val buffer = ByteArray(32 * 1024)
    var total = 0L
    while (true) {
        checkAccess()
        val count = input.read(buffer)
        if (count < 0) break
        if (count == 0) continue
        if (total > maximum - count) throw failure(ErrorKind.TOO_LARGE)
        output.write(buffer, 0, count)
        total += count
    }
    checkAccess()
    if (total == 0L) throw failure(ErrorKind.INVALID_DATA)
    return total
}

internal class WallhavenClient(
    private val transport: HttpTransport = HttpTransport(), private val limiter: RequestLimiter = RequestLimiter(),
    private val wallClock: () -> Long = { System.currentTimeMillis() }
) {
    private suspend fun fetch(url: okhttp3.HttpUrl, key: String?): String {
        val request = UrlPolicy.apiRequest(url, key)
        limiter.reserve()
        return transport.perform(request) { response ->
            if (response.request.url != request.url) throw failure(ErrorKind.INVALID_DATA)
            when (response.code) {
                in 200..299 -> Unit
                401 -> throw failure(ErrorKind.UNAUTHORIZED)
                403 -> throw failure(ErrorKind.FORBIDDEN)
                404 -> throw failure(ErrorKind.NOT_FOUND)
                429 -> {
                    val seconds = retryAfter(response.header("Retry-After"), wallClock())
                    limiter.coolDown(seconds)
                    throw failure(ErrorKind.RATE_LIMITED, seconds)
                }
                else -> throw failure(if (response.code in 300..399) ErrorKind.INVALID_DATA else ErrorKind.NETWORK)
            }
            val body = response.body ?: throw failure(ErrorKind.INVALID_DATA)
            val type = body.contentType()
            if (type?.type != "application" || (type.subtype != "json" && !type.subtype.endsWith("+json")))
                throw failure(ErrorKind.INVALID_DATA)
            if (body.contentLength() > 4L * 1024 * 1024) throw failure(ErrorKind.INVALID_DATA)
            val bytes = ByteArrayOutputStream()
            try { copyBounded(body.byteStream(), bytes, 4L * 1024 * 1024) }
            catch (e: QibiException) { throw failure(ErrorKind.INVALID_DATA) }
            bytes.toString(Charsets.UTF_8.name())
        }
    }
    suspend fun search(request: SearchRequest, key: String?, access: AccessState, publicOnly: Boolean): SearchPage {
        Rules.selection(request, access, publicOnly)
        val page = JsonCodec.search(fetch(UrlPolicy.search(request), if (publicOnly) null else key))
        Rules.response(page, request, access, publicOnly)
        return page
    }
    suspend fun detail(id: String, key: String?, access: AccessState, currentAccess: () -> AccessState = { access }): Wallpaper {
        if (!Rules.id(id)) throw failure(ErrorKind.INVALID_PARAMETERS)
        val url = UrlPolicy.api("https://wallhaven.cc/api/v1/w/$id")
        fun privateAllowed(): Boolean {
            val live = currentAccess()
            return key != null && access.canAccessSensitive && live.canAccessSensitive && live.revision == access.revision
        }
        suspend fun load(credential: String?): Wallpaper {
            val item = JsonCodec.detail(fetch(url, credential))
            if (item.id != id) throw failure(ErrorKind.INVALID_DATA)
            return item
        }
        // Public SFW details must not disclose a saved key, even with an active sensitive grant.
        val publicItem = try { load(null) } catch (e: QibiException) {
            if (e.kind !in setOf(ErrorKind.UNAUTHORIZED, ErrorKind.FORBIDDEN, ErrorKind.NOT_FOUND)) throw e
            if (!privateAllowed()) {
                // An anonymous 401 is not proof that a stored credential has been revoked.
                if (e.kind == ErrorKind.UNAUTHORIZED) throw failure(ErrorKind.ACCESS_REQUIRED)
                throw e
            }
            null
        }
        if (publicItem?.isSfw == true) return publicItem
        if (!privateAllowed()) throw failure(ErrorKind.UNSAFE_CONTENT)
        // Restricted metadata is only returned after a separate explicitly authorized request.
        val item = load(key)
        if (!Rules.visible(item, access)) throw failure(ErrorKind.UNSAFE_CONTENT)
        return item
    }
    suspend fun verify(key: String) { JsonCodec.settings(fetch(UrlPolicy.api("https://wallhaven.cc/api/v1/settings"), key)) }
}
