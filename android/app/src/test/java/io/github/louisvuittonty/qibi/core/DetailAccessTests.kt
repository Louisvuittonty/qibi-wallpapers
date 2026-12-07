package io.github.louisvuittonty.qibi.core

import kotlinx.coroutines.test.runTest
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

/** Synthetic metadata only: never contacts the API or downloads any image. */
class DetailAccessTests {
    private fun client(handler: (Request) -> Pair<Int, Wallpaper?>): WallhavenClient = WallhavenClient(HttpTransport(
        standardClient().newBuilder().addInterceptor { chain ->
            val request = chain.request()
            val (code, item) = handler(request)
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("test")
                .body(JSONObject().apply { if (item != null) put("data", itemJson(item)) }.toString()
                    .toResponseBody("application/json".toMediaType())).build()
        }.build()))

    @Test fun sfwDetailsNeverAttachStoredKeyEvenWhenSensitiveAccessIsEnabled() = runTest {
        for (access in listOf(AccessState(hasKey = true), granted)) {
            val seen = mutableListOf<Request>()
            val result = client { seen.add(it); 200 to wallpaper() }.detail("aa0001", testKey, access)
            assertEquals(wallpaper(), result); assertEquals(1, seen.size)
            assertNull(seen.single().header("X-API-Key")); assertNull(seen.single().header("Authorization"))
        }
    }
    @Test fun unauthorizedSensitiveMetadataNeverTriggersCredentialedFallback() = runTest {
        var calls = 0
        val api = client { calls++; assertNull(it.header("X-API-Key")); 200 to wallpaper(purity = "nsfw") }
        expectSuspending(ErrorKind.UNSAFE_CONTENT) { api.detail("aa0001", testKey, AccessState(hasKey = true)) }
        assertEquals(1, calls)
    }
    @Test fun explicitlyAuthorizedSensitiveFallbackUsesKeyOnlyOnSecondRequest() = runTest {
        val seen = mutableListOf<Request>()
        val item = wallpaper(purity = "nsfw")
        assertEquals(item, client { seen.add(it); 200 to item }.detail("aa0001", testKey, granted))
        assertEquals(2, seen.size); assertNull(seen[0].header("X-API-Key")); assertEquals(testKey, seen[1].header("X-API-Key"))
    }
    @Test fun anonymous401IsNotReportedAsRevocationOfAStoredKey() = runTest {
        var calls = 0
        val api = client { calls++; assertNull(it.header("X-API-Key")); 401 to null }
        expectSuspending(ErrorKind.ACCESS_REQUIRED) { api.detail("aa0001", testKey, AccessState(hasKey = true, verified = true)) }
        assertEquals(1, calls)
    }
    @Test fun private401StillPropagatesForDefinitiveCredentialRevocation() = runTest {
        var calls = 0
        val api = client { request -> calls++; if (calls == 1) 200 to wallpaper(purity = "nsfw") else {
            assertEquals(testKey, request.header("X-API-Key")); 401 to null
        } }
        expectSuspending(ErrorKind.UNAUTHORIZED) { api.detail("aa0001", testKey, granted) }
        assertEquals(2, calls)
    }
    @Test fun accessRevokedDuringPublicRequestPreventsPrivateRequest() = runTest {
        var live = granted; var calls = 0
        val api = client { calls++; live = granted.copy(sensitiveEnabled = false, revision = 1); 200 to wallpaper(purity = "nsfw") }
        expectSuspending(ErrorKind.UNSAFE_CONTENT) { api.detail("aa0001", testKey, granted) { live } }
        assertEquals(1, calls)
    }
    @Test fun public404FallbackRequiresActiveVerifiedConsent() = runTest {
        var calls = 0
        val api = client { request -> calls++; if (calls == 1) {
            assertNull(request.header("X-API-Key")); 404 to null
        } else { assertEquals(testKey, request.header("X-API-Key")); 200 to wallpaper(purity = "nsfw") } }
        assertEquals("nsfw", api.detail("aa0001", testKey, granted).purity)
        assertEquals(2, calls)
    }
    @Test fun missingActualCredentialCannotAuthorizeSensitiveMetadata() = runTest {
        var calls = 0
        val api = client { calls++; 200 to wallpaper(purity = "nsfw") }
        expectSuspending(ErrorKind.UNSAFE_CONTENT) { api.detail("aa0001", null, granted) }
        assertEquals(1, calls)
    }
}
