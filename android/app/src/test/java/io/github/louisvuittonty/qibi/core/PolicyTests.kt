package io.github.louisvuittonty.qibi.core

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream

class PolicyTests {
    @Test fun allSevenRankingRangesArePreserved() {
        assertEquals(listOf("1d", "3d", "1w", "1M", "3M", "6M", "1y"), TopRange.entries.map { it.wire })
        TopRange.entries.forEach { range ->
            val url = UrlPolicy.search(SearchRequest(kind = FeedKind.TOPLIST, filters = Filters(range = range)))
            assertEquals(range.wire, url.queryParameter("topRange"))
            assertTrue(range.title.startsWith("最近"))
        }
    }
    @Test fun allSevenCategoryCombinationsHaveBinaryWires() {
        (1..7).forEach { mask ->
            val filters = Filters(categories = mask)
            assertEquals(mask.toString(2).padStart(3, '0'), filters.categoriesWire)
            assertEquals(filters.categoriesWire, UrlPolicy.search(SearchRequest(filters = filters)).queryParameter("categories"))
        }
    }
    @Test fun categoryTogglingRefusesLastAndInvalidBits() {
        assertEquals(Filters(categories = 1), Filters(categories = 1).toggling(1))
        assertEquals(5, Filters().toggling(2).categories)
        listOf(-1, 0, 3, 8).forEach { assertEquals(Filters(), Filters().toggling(it)) }
    }
    @Test fun invalidMasksAndMinimumsFailBeforeRequest() {
        listOf(0, -1, 8).forEach { expect(ErrorKind.INVALID_PARAMETERS) { UrlPolicy.search(SearchRequest(filters = Filters(categories = it))) } }
        expect(ErrorKind.INVALID_PARAMETERS) { UrlPolicy.search(SearchRequest(filters = Filters(minimum = "999x999"))) }
    }
    @Test fun supportedMinimumAndRatiosRoundTrip() {
        listOf(null, "1080x1920", "1920x1080", "2560x1440", "3840x2160").forEach { minimum ->
            Ratio.entries.forEach { ratio ->
                val url = UrlPolicy.search(SearchRequest(filters = Filters(minimum = minimum, ratio = ratio)))
                assertEquals(minimum, url.queryParameter("atleast")); assertEquals(ratio.wire, url.queryParameter("ratios"))
            }
        }
    }
    @Test fun publicFeedsAndRandomOrderUseOfficialWires() {
        FeedKind.entries.forEach { kind ->
            val url = UrlPolicy.search(SearchRequest(kind = kind, filters = Filters(order = SortOrder.ASC)))
            assertEquals(kind.wire, url.queryParameter("sorting"))
            assertEquals(if (kind == FeedKind.RANDOM) "desc" else "asc", url.queryParameter("order"))
            assertEquals(kind == FeedKind.TOPLIST, url.queryParameter("topRange") != null)
        }
    }
    @Test fun plusAndUnicodeSearchAreEncodedNotQueryInjected() {
        val query = "+landscape 城市 &apikey=not-a-key"
        val url = UrlPolicy.search(SearchRequest(query = "  $query  "))
        assertEquals(query, url.queryParameter("q")); assertNull(url.queryParameter("apikey")); assertTrue(url.toString().contains("%2B"))
    }
    @Test fun seedsAndPagesRejectInvalidInput() {
        expect(ErrorKind.INVALID_PARAMETERS) { UrlPolicy.search(SearchRequest(page = 0)) }
        expect(ErrorKind.INVALID_PARAMETERS) { UrlPolicy.search(SearchRequest(seed = "abcdef")) }
        expect(ErrorKind.INVALID_PARAMETERS) { UrlPolicy.search(SearchRequest(kind = FeedKind.RANDOM, seed = "bad!")) }
        repeat(100) { assertTrue(Rules.id(randomSeed())) }
    }
    @Test fun authHeaderIsOnlyBuiltForExactHttpsApiOrigin() {
        val request = UrlPolicy.apiRequest(UrlPolicy.api("https://wallhaven.cc/api/v1/search"), testKey)
        assertEquals(testKey, request.header("X-API-Key")); assertNull(request.url.queryParameter("apikey"))
        listOf("http://wallhaven.cc/api/v1/search", "https://wallhaven.cc.evil.test/api/v1/search",
            "https://wallhaven.cc:444/api/v1/search", "https://user@wallhaven.cc/api/v1/search",
            "https://wallhaven.cc/api/v1/search#bad", "https://w.wallhaven.cc/api/v1/search").forEach { raw ->
            try { UrlPolicy.api(raw); fail(raw) } catch (_: QibiException) { }
        }
    }
    @Test fun encodedTraversalAndCredentialQueriesAreRejected() {
        listOf("https://wallhaven.cc/api/v1/../v1/search", "https://wallhaven.cc/api/v1/%2e%2e/search",
            "https://wallhaven.cc/api/v1/search?API_KEY=test", "https://wallhaven.cc/api/v1/search?x-api-key=test",
            "https://wallhaven.cc/api/v1/search?%61pikey=test", "https://wallhaven.cc/api/v1/search\\evil").forEach { raw ->
            try { UrlPolicy.api(raw); fail(raw) } catch (_: QibiException) { }
        }
    }
    @Test fun imageRequestsNeverCarryApiHeaders() {
        val request = UrlPolicy.imageRequest(wallpaper().path)
        assertNull(request.header("X-API-Key")); assertNull(request.header("Authorization")); assertNull(request.url.query)
    }
    @Test fun imagesRejectForeignHostQueriesAndCredentials() {
        val path = wallpaper().path
        listOf(path.replace("w.wallhaven.cc", "evil.test"), "$path?apikey=test", path.replace("https://", "http://"),
            path.replace("https://", "https://user@"), "$path#token").forEach { raw ->
            expect(ErrorKind.INVALID_DATA) { UrlPolicy.image(raw) }
        }
    }
    @Test fun wallpaperUrlAndIdentityMustMatch() {
        expect(ErrorKind.INVALID_DATA) { UrlPolicy.wallpaper(wallpaper().copy(pageUrl = "https://wallhaven.cc/w/aa0002")) }
        expect(ErrorKind.INVALID_DATA) { UrlPolicy.wallpaper(wallpaper().copy(path = wallpaper("aa0002").path)) }
        expect(ErrorKind.INVALID_DATA) { UrlPolicy.wallpaper(wallpaper().copy(purity = "unknown")) }
    }
    @Test fun sensitiveAccessRequiresAllThreeConditions() {
        for (has in listOf(false, true)) for (verified in listOf(false, true)) for (consent in listOf(false, true)) {
            val access = AccessState(has, verified, consent)
            assertEquals(has && verified && consent, access.canAccessSensitive)
            assertTrue(Rules.visible(wallpaper(), access))
            assertEquals(access.canAccessSensitive, Rules.visible(wallpaper(purity = "sketchy"), access))
            assertEquals(access.canAccessSensitive, Rules.visible(wallpaper(purity = "nsfw"), access))
            assertFalse(Rules.visible(wallpaper(purity = "unknown"), access))
        }
    }
    @Test fun purityMasksAreExactAndUnknownNeverSafe() {
        assertEquals(listOf("100", "010", "110", "001", "111"), Purity.entries.map { it.wire })
        Purity.entries.forEach { p ->
            assertEquals(p.wire[0] == '1', p.includes("sfw")); assertEquals(p.wire[1] == '1', p.includes("sketchy"))
            assertEquals(p.wire[2] == '1', p.includes("nsfw")); assertFalse(p.includes("SFW")); assertFalse(p.includes(""))
        }
    }
    @Test fun savedSensitiveSelectionSurvivesButRequestFailsClosed() {
        val request = SearchRequest(filters = Filters(purity = Purity.NSFW))
        expect(ErrorKind.ACCESS_REQUIRED) { Rules.selection(request, AccessState(), false) }
        expect(ErrorKind.ACCESS_REQUIRED) { Rules.selection(request, granted, true) }
        assertEquals(Purity.NSFW, request.filters.purity)
    }
    @Test fun responsePurityAndPageMustMatch() {
        expect(ErrorKind.UNSAFE_CONTENT) { Rules.response(page(listOf(wallpaper(purity = "nsfw"))), SearchRequest(), granted, false) }
        expect(ErrorKind.INVALID_DATA) { Rules.response(page(number = 2), SearchRequest(), granted, false) }
    }
    @Test fun rateLimitAllows45ThenManualCooldown() {
        var now = 100_000L
        val limiter = RequestLimiter { now }
        repeat(45) { limiter.reserve() }
        assertEquals(60, expect(ErrorKind.RATE_LIMITED) { limiter.reserve() }.retryAfterSeconds)
        now += 59_001
        assertEquals(1, expect(ErrorKind.RATE_LIMITED) { limiter.reserve() }.retryAfterSeconds)
        now += 999
        limiter.reserve()
    }
    @Test fun serverCooldownCannotBeShortened() {
        var now = 0L
        val limiter = RequestLimiter { now }
        limiter.coolDown(90); limiter.coolDown(10)
        assertEquals(90, expect(ErrorKind.RATE_LIMITED) { limiter.reserve() }.retryAfterSeconds)
        now = 90_000; limiter.reserve()
    }
    @Test fun retryAfterSupportsSecondsDateAndSanitizedFallback() {
        assertEquals(1, retryAfter("0", 0)); assertEquals(45, retryAfter("45", 0))
        assertEquals(60, retryAfter("garbage", 0)); assertEquals(60, retryAfter("-3", 0))
        assertEquals(60, retryAfter("Thu, 01 Jan 1970 00:01:00 GMT", 0))
        assertEquals(1, retryAfter("Thu, 01 Jan 1970 00:00:00 GMT", 1000))
    }
    @Test fun errorMessagesNeverAdoptArbitraryExceptionText() {
        val privateText = "https://evil.test/?apikey=$testKey"
        assertFalse(safeMessage(IllegalStateException(privateText)).contains(testKey))
        val message = safeMessage(QibiException(ErrorKind.NETWORK, privateText))
        assertFalse(message.contains("https")); assertFalse(message.contains(testKey))
    }
    @Test fun copyIsBoundedEvenWithoutContentLength() {
        val output = ByteArrayOutputStream()
        expect(ErrorKind.TOO_LARGE) { copyBounded(ByteArrayInputStream(ByteArray(11)), output, 10) }
        assertTrue(output.size() <= 10)
        val exact = ByteArrayOutputStream()
        assertEquals(10L, copyBounded(ByteArrayInputStream(ByteArray(10)), exact, 10))
        assertEquals(10, exact.size())
    }
    @Test fun copyRechecksAclAndRejectsEmptyBody() {
        var checks = 0
        expect(ErrorKind.ACCESS_REQUIRED) {
            copyBounded(ByteArrayInputStream(ByteArray(40000)), ByteArrayOutputStream(), MAX_IMAGE_BYTES) {
                checks++; if (checks == 2) throw failure(ErrorKind.ACCESS_REQUIRED)
            }
        }
        assertEquals(2, checks)
        expect(ErrorKind.INVALID_DATA) { copyBounded(ByteArrayInputStream(ByteArray(0)), ByteArrayOutputStream(), MAX_IMAGE_BYTES) }
    }
    @Test fun encodedImageSignaturesAreValidated() {
        assertEquals("image/jpeg", imageMime(byteArrayOf(-1, -40, -1)))
        assertEquals("image/png", imageMime(byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10)))
        assertEquals("image/webp", imageMime("RIFFxxxxWEBP".toByteArray()))
        expect(ErrorKind.INVALID_DATA) { imageMime("<html>".toByteArray()) }
    }
    @Test fun aspectRatioAlwaysHasFiniteClampedFallback() {
        assertEquals(1f, wallpaper().copy(width = 0).aspectRatio)
        assertEquals(.45f, wallpaper().copy(width = 1, height = Int.MAX_VALUE).aspectRatio)
        assertEquals(2f, wallpaper().copy(width = Int.MAX_VALUE, height = 1).aspectRatio)
    }
}
