package io.github.louisvuittonty.qibi.core

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class JsonTests {
    @Test fun perPageAcceptsJsonIntegerAndStrictAsciiDigitString() {
        listOf(24, "24", "00024", Int.MAX_VALUE, Int.MAX_VALUE.toString()).forEach { value ->
            assertEquals(value.toString().toInt(), JsonCodec.search(pageJson(per = value)).perPage)
        }
    }
    @Test fun perPageRejectsWhitespaceSignsUnicodeDecimalsOverflowAndNull() {
        listOf<Any>("", " 24", "24 ", "+24", "-24", "2.4e1", "24.0", "２４", "٢٤", "0", "2147483648", 0, -1, true,
            JSONObject.NULL).forEach { value -> expect(ErrorKind.INVALID_DATA) { JsonCodec.search(pageJson(per = value)) } }
    }
    @Test fun perPageRejectsNumericDecimalEvenIfIntegral() {
        val text = pageJson().replace("\"per_page\":24", "\"per_page\":24.0")
        expect(ErrorKind.INVALID_DATA) { JsonCodec.search(text) }
    }
    @Test fun emptySearchMayHaveZeroLastPage() {
        val root = JsonCodec.root(pageJson(emptyList(), last = 0))
        root.getJSONObject("meta").put("total", 0)
        val result = JsonCodec.search(root.toString())
        assertEquals(0, result.lastPage); assertTrue(result.items.isEmpty())
        Rules.response(result, SearchRequest(), AccessState(), true)
    }
    @Test fun numericStringsOutsidePerPageAreRejected() {
        listOf("current_page", "last_page", "total").forEach { name ->
            val root = JsonCodec.root(pageJson())
            root.getJSONObject("meta").put(name, "2")
            expect(ErrorKind.INVALID_DATA) { JsonCodec.search(root.toString()) }
        }
    }
    @Test fun metadataRejectsNegativeOrInconsistentPages() {
        expect(ErrorKind.INVALID_DATA) { JsonCodec.search(pageJson(page = 0)) }
        expect(ErrorKind.INVALID_DATA) { JsonCodec.search(pageJson(page = 3, last = 2)) }
        expect(ErrorKind.INVALID_DATA) { JsonCodec.search(pageJson(last = -1)) }
        val root = JsonCodec.root(pageJson()); root.getJSONObject("meta").put("total", -1)
        expect(ErrorKind.INVALID_DATA) { JsonCodec.search(root.toString()) }
    }
    @Test fun itemsCannotExceedPerPage() {
        expect(ErrorKind.INVALID_DATA) { JsonCodec.search(pageJson(listOf(wallpaper(), wallpaper("aa0002")), per = 1)) }
    }
    @Test fun metadataSeedMustBeSixAsciiAlphanumerics() {
        assertEquals("abc123", JsonCodec.search(pageJson(seed = "abc123")).seed)
        listOf("", "abc", "abcdefg", "ab+123", "中文中文中文").forEach { seed ->
            expect(ErrorKind.INVALID_DATA) { JsonCodec.search(pageJson(seed = seed)) }
        }
    }
    @Test fun missingPurityNeverDefaultsToSfw() {
        val item = itemJson(); item.remove("purity")
        expect(ErrorKind.INVALID_DATA) { JsonCodec.wallpaper(item) }
        item.put("purity", JSONObject.NULL)
        expect(ErrorKind.INVALID_DATA) { JsonCodec.wallpaper(item) }
    }
    @Test fun unknownPurityAndUntrustedThumbnailFailClosed() {
        expect(ErrorKind.INVALID_DATA) { JsonCodec.wallpaper(itemJson().put("purity", "unknown")) }
        val item = itemJson(); item.getJSONObject("thumbs").put("large", "https://evil.test/image.jpg")
        expect(ErrorKind.INVALID_DATA) { JsonCodec.wallpaper(item) }
    }
    @Test fun missingPageUrlHasOnlySafeOfficialFallback() {
        val item = itemJson(); item.remove("url")
        assertEquals(wallpaper().pageUrl, JsonCodec.wallpaper(item).pageUrl)
    }
    @Test fun sourceIsSanitizedWithoutDownloadingOrTrustingIt() {
        assertNull(JsonCodec.wallpaper(itemJson().put("source", "javascript:alert(1)")).source)
        assertNull(JsonCodec.wallpaper(itemJson().put("source", "https://user:password@site.test/x")).source)
        assertEquals("https://artist.test/work", JsonCodec.wallpaper(itemJson().put("source", "https://artist.test/work")).source)
    }
    @Test fun detailEnvelopeAndIdentityAreParsedNotRawStateLeaked() {
        val item = JsonCodec.detail(JSONObject().put("data", itemJson()).put("private", testKey).toString())
        assertEquals(wallpaper(), item); assertFalse(item.toString().contains(testKey))
        expect(ErrorKind.INVALID_DATA) { JsonCodec.detail("{\"data\":[]}") }
    }
    @Test fun malformedEnvelopeTrailingGarbageAndInvalidDimensionsAreRejected() {
        listOf("[]", "{} extra", "null", "not json").forEach { expect(ErrorKind.INVALID_DATA) { JsonCodec.search(it) } }
        expect(ErrorKind.INVALID_DATA) { JsonCodec.wallpaper(itemJson().put("dimension_x", -1)) }
        expect(ErrorKind.INVALID_DATA) { JsonCodec.wallpaper(itemJson().put("dimension_y", "1080")) }
    }
    @Test fun settingsAcceptBothPerPageRepresentationsWithoutExposingAccountData() {
        for (value in listOf(24, "24")) JsonCodec.settings(settings(value))
        expect(ErrorKind.INVALID_DATA) { JsonCodec.settings(settings(" 24")) }
        expect(ErrorKind.INVALID_DATA) { JsonCodec.settings(settings(0)) }
    }
    @Test fun settingsRequireRealAccountShapeNotGenericSuccessObject() {
        expect(ErrorKind.INVALID_DATA) { JsonCodec.settings("{\"data\":{\"success\":true}}") }
        val obj = JsonCodec.root(settings(24)); obj.getJSONObject("data").put("purity", JSONArray().put("unknown"))
        expect(ErrorKind.INVALID_DATA) { JsonCodec.settings(obj.toString()) }
    }
    @Test fun savedFiltersRetainSensitiveSelectionWithoutGrantingAccess() {
        val value = Preferences(FeedKind.TOPLIST, Filters(5, Ratio.PORTRAIT, "1080x1920", Purity.NSFW, TopRange.WEEK,
            SortOrder.ASC), Appearance.DARK, listOf("landscape", "城市"))
        assertEquals(value, JsonCodec.preferences(JsonCodec.preferences(value)))
        assertFalse(AccessState().canAccessSensitive)
    }
    @Test fun favoritesRoundTripPreservesSensitiveMetadataAndOrder() {
        val items = listOf(wallpaper(purity = "nsfw"), wallpaper("aa0002", "sketchy"), wallpaper("aa0003"))
        assertEquals(items, JsonCodec.favorites(JsonCodec.favorites(items)))
    }
    @Test fun unsupportedFavoritesVersionCannotBeInterpretedAsEmpty() {
        expect(ErrorKind.INVALID_DATA) { JsonCodec.favorites("{\"version\":2,\"wallpapers\":[]}".toByteArray()) }
        expect(ErrorKind.INVALID_DATA) { JsonCodec.favorites("broken".toByteArray()) }
    }
    private fun settings(per: Any) = JSONObject().put("data", JSONObject().put("thumb_size", "large").put("per_page", per)
        .put("purity", JSONArray().put("sfw")).put("categories", JSONArray().put("general"))).toString()
}
