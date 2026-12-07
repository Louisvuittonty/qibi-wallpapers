package io.github.louisvuittonty.qibi.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import okhttp3.Request
import okhttp3.Response
import okhttp3.Protocol
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.ResponseBody.Companion.toResponseBody
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.TimeUnit

class NetworkTests {
    private fun response(request: Request, code: Int = 200, text: String = pageJson(), mime: String = "application/json", retry: String? = null) =
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("test")
            .body(text.toResponseBody(mime.toMediaType())).apply { if (retry != null) header("Retry-After", retry) }.build()
    private fun api(handler: (Request) -> Response): WallhavenClient = WallhavenClient(HttpTransport(standardClient().newBuilder()
        .addInterceptor { handler(it.request()) }.build()))

    @Test fun standardClientsDisableAllRedirectsAndAutomaticRetries() {
        val client = standardClient()
        assertFalse(client.followRedirects); assertFalse(client.followSslRedirects); assertFalse(client.retryOnConnectionFailure)
        assertNull(client.cache); assertTrue(client.interceptors.isEmpty()); assertEquals(1, client.networkInterceptors.size)
    }
    @Test fun publicOnlyNeverAttachesStoredKey() = runTest {
        var seen: Request? = null
        val api = api { seen = it; response(it) }
        api.search(SearchRequest(), testKey, granted, true)
        assertNull(seen!!.header("X-API-Key")); assertNull(seen!!.header("Authorization"))
        assertEquals("https", seen!!.url.scheme); assertEquals("wallhaven.cc", seen!!.url.host)
    }
    @Test fun normalAuthenticatedSearchUsesHeaderNotUrlAndParsesStringPerPage() = runTest {
        var seen: Request? = null
        val api = api { seen = it; response(it, text = pageJson(per = "24")) }
        val page = api.search(SearchRequest(), testKey, granted, false)
        assertEquals(testKey, seen!!.header("X-API-Key")); assertFalse(seen!!.url.toString().contains(testKey))
        assertEquals(24, page.perPage); assertEquals(listOf(wallpaper()), page.items)
    }
    @Test fun sensitiveSearchRequiresVerifiedExplicitConsentBeforeNetwork() = runTest {
        var count = 0
        val api = api { count++; response(it) }
        val request = SearchRequest(filters = Filters(purity = Purity.NSFW))
        expectSuspending(ErrorKind.ACCESS_REQUIRED) { api.search(request, testKey, AccessState(hasKey = true), false) }
        expectSuspending(ErrorKind.ACCESS_REQUIRED) { api.search(request, testKey, granted, true) }
        assertEquals(0, count)
    }
    @Test fun responsePurityIsCheckedEvenForAuthenticatedRequests() = runTest {
        val api = api { response(it, text = pageJson(listOf(wallpaper(purity = "nsfw")))) }
        expectSuspending(ErrorKind.UNSAFE_CONTENT) { api.search(SearchRequest(), testKey, granted, false) }
        expectSuspending(ErrorKind.UNSAFE_CONTENT) { api.search(SearchRequest(), null, AccessState(), true) }
    }
    @Test fun responseCannotLeakAdditionalAccountFieldsIntoPublicState() = runTest {
        val text = JsonCodec.root(pageJson()).put("account", JSONObject().put("apikey", testKey)).toString()
        val result = api { response(it, text = text) }.search(SearchRequest(), null, AccessState(), true)
        assertFalse(result.toString().contains(testKey)); assertEquals(wallpaper(), result.items.single())
    }
    @Test fun responsePageMustMatchRequestedPage() = runTest {
        val api = api { response(it, text = pageJson(page = 2)) }
        expectSuspending(ErrorKind.INVALID_DATA) { api.search(SearchRequest(), null, AccessState(), true) }
    }
    @Test fun httpErrorsAreTypedAndNeverExposeRawBodies() = runTest {
        for ((code, kind) in listOf(401 to ErrorKind.UNAUTHORIZED, 403 to ErrorKind.FORBIDDEN, 404 to ErrorKind.NOT_FOUND,
            500 to ErrorKind.NETWORK, 302 to ErrorKind.INVALID_DATA)) {
            val api = api { response(it, code, "private body $testKey") }
            val error = expectSuspending(kind) { api.search(SearchRequest(), testKey, granted, false) }
            assertFalse(error.toString().contains(testKey)); assertFalse(error.message!!.contains("private body"))
        }
    }
    @Test fun server429CreatesSharedCooldownWithoutRetrying() = runTest {
        var calls = 0
        val api = api { calls++; response(it, 429, retry = "120") }
        val first = expectSuspending(ErrorKind.RATE_LIMITED) { api.search(SearchRequest(), null, AccessState(), true) }
        assertEquals(120, first.retryAfterSeconds)
        expectSuspending(ErrorKind.RATE_LIMITED) { api.verify(testKey) }
        assertEquals(1, calls)
    }
    @Test fun invalidMimeAndOversizedJsonAreRejected() = runTest {
        expectSuspending(ErrorKind.INVALID_DATA) {
            api { response(it, mime = "text/html") }.search(SearchRequest(), null, AccessState(), true)
        }
        expectSuspending(ErrorKind.INVALID_DATA) {
            api { response(it, text = "x".repeat(4 * 1024 * 1024 + 1)) }.search(SearchRequest(), null, AccessState(), true)
        }
    }
    @Test fun detailIdAndAuthorizationAreCheckedBeforeReturningMetadata() = runTest {
        val api = api { response(it, text = JSONObject().put("data", itemJson(wallpaper("aa0002"))).toString()) }
        expectSuspending(ErrorKind.INVALID_DATA) { api.detail("aa0001", null, AccessState()) }
        val restricted = api { response(it, text = JSONObject().put("data", itemJson(wallpaper(purity = "nsfw"))).toString()) }
        expectSuspending(ErrorKind.UNSAFE_CONTENT) { restricted.detail("aa0001", null, AccessState()) }
    }
    @Test fun settingsValidationDoesNotReturnAccountDefaultsOrImages() = runTest {
        var seen: Request? = null
        val api = api { seen = it; response(it, text = """{"data":{"thumb_size":"large","per_page":"24","purity":["sfw"],"categories":["general"]}}""") }
        api.verify(testKey)
        assertEquals("/api/v1/settings", seen!!.url.encodedPath); assertEquals(testKey, seen!!.header("X-API-Key"))
    }
    @Test fun transportSanitizesIoExceptionWithoutKeepingCause() = runTest {
        val api = api { throw IOException("private $testKey") }
        val error = expectSuspending(ErrorKind.NETWORK) { api.search(SearchRequest(), null, AccessState(), true) }
        assertNull(error.cause); assertFalse(error.toString().contains(testKey))
    }
    @Test fun mockServer503ZeroRetryAfterIsNotRetried() = runTest {
        val server = MockWebServer()
        try {
            server.start()
            server.enqueue(MockResponse().setResponseCode(503).addHeader("Retry-After", "0"))
            server.enqueue(MockResponse().setResponseCode(200).setBody("must not be consumed"))
            val code = HttpTransport().perform(Request.Builder().url(server.url("/busy")).build()) { it.code }
            assertEquals(503, code); assertEquals(1, server.requestCount)
        } finally { server.shutdown() }
    }
    @Test fun mockServerRedirectIsNotFollowed() = runTest {
        val server = MockWebServer()
        val other = MockWebServer()
        try {
            server.start(); other.start()
            server.enqueue(MockResponse().setResponseCode(302).addHeader("Location", other.url("/escaped")))
            val code = HttpTransport().perform(Request.Builder().url(server.url("/first")).build()) { it.code }
            assertEquals(302, code); assertEquals(1, server.requestCount); assertEquals(0, other.requestCount)
        } finally { server.shutdown(); other.shutdown() }
    }
    @Test fun mockServerCancellationPropagatesInsteadOfBecomingNetworkError() = runTest {
        val server = MockWebServer()
        try {
            server.start(); server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
            val task = async { HttpTransport().perform(Request.Builder().url(server.url("/wait")).build()) { it.code } }
            testScheduler.runCurrent()
            val recorded = withContext(Dispatchers.IO) { server.takeRequest(5, TimeUnit.SECONDS) }
            assertNotNull(recorded)
            task.cancelAndJoin()
            assertTrue(task.isCancelled)
            try { task.await(); fail("Cancellation expected") } catch (_: CancellationException) { }
        } finally { server.shutdown() }
    }
    @Test fun mockServerImageStyleRequestHasNoCredentialHeaders() = runTest {
        val server = MockWebServer()
        try {
            server.start(); server.enqueue(MockResponse().setBody("test bytes"))
            val count = HttpTransport().perform(Request.Builder().url(server.url("/image")).header("Accept", "image/*").build()) {
                it.body!!.bytes().size
            }
            assertEquals(10, count)
            val recorded = server.takeRequest(5, TimeUnit.SECONDS)!!
            assertNull(recorded.getHeader("X-API-Key")); assertNull(recorded.getHeader("Authorization"))
        } finally { server.shutdown() }
    }
}
