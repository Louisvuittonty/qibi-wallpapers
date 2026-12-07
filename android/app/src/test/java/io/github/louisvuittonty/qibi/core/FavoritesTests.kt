package io.github.louisvuittonty.qibi.core

import org.junit.Assert.*
import org.junit.Test

class FavoritesTests {
    @Test fun missingArchiveCanBeCreatedAndReadBack() {
        val bytes = MemoryBytes(); val library = FavoritesLibrary(bytes)
        assertTrue(library.restore().success); assertTrue(library.state.value.isEmpty())
        assertTrue(library.toggle(wallpaper(), AccessState()).success)
        assertEquals(listOf(wallpaper()), JsonCodec.favorites(bytes.bytes!!)); assertEquals(1, bytes.writes)
    }
    @Test fun corruptArchiveIsRetainedAndCannotBeOverwritten() {
        val original = "corrupt saved content".toByteArray()
        val bytes = MemoryBytes(original); val library = FavoritesLibrary(bytes)
        assertFalse(library.restore().success); assertFalse(library.toggle(wallpaper(), granted).success)
        assertArrayEquals(original, bytes.bytes); assertEquals(0, bytes.writes)
    }
    @Test fun unreadableArchiveIsNotTreatedAsEmpty() {
        val bytes = MemoryBytes(JsonCodec.favorites(listOf(wallpaper()))).apply { readFailure = true }
        val library = FavoritesLibrary(bytes)
        assertFalse(library.restore().success); bytes.readFailure = false
        assertFalse(library.toggle(wallpaper("aa0002"), granted).success); assertEquals(0, bytes.writes)
    }
    @Test fun externalModificationPreventsLostUpdate() {
        val bytes = MemoryBytes(); val library = FavoritesLibrary(bytes); library.restore()
        val externallyWritten = JsonCodec.favorites(listOf(wallpaper("aa0002"))); bytes.bytes = externallyWritten
        assertFalse(library.toggle(wallpaper(), granted).success)
        assertArrayEquals(externallyWritten, bytes.bytes); assertEquals(0, bytes.writes)
    }
    @Test fun writeFailureLeavesVisibleListAndArchiveIntactButCanRetry() {
        val original = JsonCodec.favorites(listOf(wallpaper()))
        val bytes = MemoryBytes(original); val library = FavoritesLibrary(bytes); library.restore(); bytes.writeFailure = true
        assertFalse(library.toggle(wallpaper("aa0002"), granted).success)
        assertEquals(listOf(wallpaper()), library.state.value); assertArrayEquals(original, bytes.bytes)
        bytes.writeFailure = false; assertTrue(library.toggle(wallpaper("aa0002"), granted).success)
        assertEquals(listOf("aa0002", "aa0001"), library.state.value.map { it.id })
    }
    @Test fun revokedAccessRetainsSensitiveRecordsButAllowsExplicitRemoval() {
        val sensitive = wallpaper(purity = "nsfw")
        val bytes = MemoryBytes(JsonCodec.favorites(listOf(sensitive, wallpaper("aa0002"))))
        val library = FavoritesLibrary(bytes); library.restore()
        assertEquals(2, library.state.value.size); assertFalse(Rules.visible(library.state.value.first(), AccessState()))
        assertTrue(library.toggle(sensitive, AccessState()).success)
        assertEquals(listOf("aa0002"), library.state.value.map { it.id })
    }
    @Test fun unauthorizedSensitiveAddAndUnsafeUrlsAreNeverPersisted() {
        val bytes = MemoryBytes(); val library = FavoritesLibrary(bytes)
        assertFalse(library.toggle(wallpaper(purity = "nsfw"), AccessState()).success)
        assertFalse(library.toggle(wallpaper().copy(thumb = "https://evil.test/image.jpg"), granted).success)
        assertEquals(0, bytes.writes); assertTrue(library.state.value.isEmpty())
    }
    @Test fun duplicateSavedIdsAreDeduplicatedInStableOrder() {
        val first = wallpaper(); val second = wallpaper("aa0002")
        val bytes = MemoryBytes(JsonCodec.favorites(listOf(first, second, first)))
        val library = FavoritesLibrary(bytes); assertTrue(library.restore().success)
        assertEquals(listOf(first, second), library.state.value)
    }
    @Test fun unknownSavedPurityBlocksEntireArchiveInsteadOfDiscardingRecord() {
        val root = JsonCodec.root(JsonCodec.favorites(listOf(wallpaper())).toString(Charsets.UTF_8))
        root.getJSONArray("wallpapers").getJSONObject(0).put("purity", "unknown")
        val original = root.toString().toByteArray(); val bytes = MemoryBytes(original)
        val library = FavoritesLibrary(bytes); assertFalse(library.restore().success)
        assertFalse(library.toggle(wallpaper("aa0002"), granted).success)
        assertArrayEquals(original, bytes.bytes); assertEquals(0, bytes.writes)
    }
}
