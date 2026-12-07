package io.github.louisvuittonty.qibi.core

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PagingTests {
    @Test fun successivePagesDeduplicateInStableOrder() = runTest {
        val session = FeedSession { req, _ ->
            if (req.page == 1) page(listOf(wallpaper(), wallpaper(), wallpaper("aa0002")))
            else page(listOf(wallpaper("aa0002"), wallpaper("aa0003")), 2)
        }
        session.reload(SearchRequest()); session.loadMore()
        assertEquals(listOf("aa0001", "aa0002", "aa0003"), session.state.value.items.map { it.id })
        assertFalse(session.state.value.hasMore); assertFalse(session.state.value.isLoading)
    }
    @Test fun allConfigurationFieldsAndPublicOnlyArePreservedAcrossPages() = runTest {
        val seen = mutableListOf<Pair<SearchRequest, Boolean>>()
        val request = SearchRequest(" city ", FeedKind.TOPLIST,
            Filters(5, Ratio.PORTRAIT, "1080x1920", Purity.SFW, TopRange.WEEK, SortOrder.ASC))
        val session = FeedSession { req, public -> seen.add(req to public); page(number = req.page) }
        session.reload(request, true); session.loadMore()
        assertEquals(listOf(1, 2), seen.map { it.first.page }); assertTrue(seen.all { it.second })
        assertTrue(seen.all { it.first.copy(page = 1) == request.copy(query = "city", page = 1) })
    }
    @Test fun changedConfigurationClearsBeforeLoaderSuspends() = runTest {
        val gate = CompletableDeferred<Unit>()
        val session = FeedSession { req, _ -> if (req.query == "new") gate.await(); page() }
        session.reload(SearchRequest())
        val work = launch { session.reload(SearchRequest(query = "new")) }
        testScheduler.runCurrent()
        assertTrue(session.state.value.items.isEmpty()); assertTrue(session.state.value.isLoading)
        gate.complete(Unit); work.join()
    }
    @Test fun sameConfigurationRetainsItemsUntilReplacementSucceeds() = runTest {
        var calls = 0
        val gate = CompletableDeferred<Unit>()
        val session = FeedSession { _, _ -> calls++; if (calls == 2) gate.await(); page(listOf(wallpaper(if (calls == 1) "aa0001" else "aa0002"))) }
        session.reload(SearchRequest())
        val work = launch { session.reload(SearchRequest()) }; testScheduler.runCurrent()
        assertEquals("aa0001", session.state.value.items.single().id)
        gate.complete(Unit); work.join()
        assertEquals("aa0002", session.state.value.items.single().id)
    }
    @Test fun concurrentLoadMoreIsSingleFlight() = runTest {
        val gate = CompletableDeferred<Unit>(); var calls = 0
        val session = FeedSession { req, _ -> calls++; if (req.page == 2) gate.await(); page(number = req.page) }
        session.reload(SearchRequest())
        val jobs = List(30) { launch { session.loadMore() } }; testScheduler.runCurrent()
        assertEquals(2, calls)
        gate.complete(Unit); jobs.joinAll(); assertFalse(session.state.value.hasMore)
    }
    @Test fun errorDoesNotAutoRetryOrAdvanceAndManualRetryWorks() = runTest {
        var fail = true; val seen = mutableListOf<Int>()
        val session = FeedSession { req, _ ->
            seen.add(req.page)
            if (req.page == 2 && fail) throw failure(ErrorKind.NETWORK)
            page(listOf(wallpaper(if (req.page == 1) "aa0001" else "aa0002")), req.page)
        }
        session.reload(SearchRequest()); session.loadMore(); testScheduler.advanceUntilIdle()
        assertEquals(listOf(1, 2), seen); assertNotNull(session.state.value.error)
        assertEquals(listOf("aa0001"), session.state.value.items.map { it.id })
        fail = false; session.loadMore()
        assertEquals(listOf(1, 2, 2), seen); assertNull(session.state.value.error)
        assertEquals(listOf("aa0001", "aa0002"), session.state.value.items.map { it.id })
    }
    @Test fun failedSameConfigReloadRetriesPageOneAsReplacement() = runTest {
        var call = 0
        val session = FeedSession { req, _ ->
            call++; if (call == 2) throw failure(ErrorKind.NETWORK)
            page(listOf(wallpaper(if (call == 1) "aa0001" else "aa0002")), req.page)
        }
        session.reload(SearchRequest()); session.reload(SearchRequest())
        assertEquals("aa0001", session.state.value.items.single().id)
        session.loadMore(); assertEquals("aa0002", session.state.value.items.single().id)
    }
    @Test fun cancellationPropagatesAndClearsLoadingWithoutError() = runTest {
        val session = FeedSession { _, _ -> awaitCancellation() }
        val work = async { session.reload(SearchRequest()) }; testScheduler.runCurrent()
        assertTrue(session.state.value.isLoading)
        work.cancelAndJoin()
        assertTrue(work.isCancelled); assertFalse(session.state.value.isLoading); assertNull(session.state.value.error)
    }
    @Test fun lateNonCooperativeResponseCannotReplaceNewConfig() = runTest {
        val oldGate = CompletableDeferred<Unit>()
        val session = FeedSession { req, _ ->
            if (req.query == "old") withContext(NonCancellable) { oldGate.await() }
            page(listOf(wallpaper(if (req.query == "old") "aa0001" else "aa0002")))
        }
        val old = launch { session.reload(SearchRequest(query = "old")) }; testScheduler.runCurrent()
        session.reload(SearchRequest(query = "new")); oldGate.complete(Unit); old.join()
        assertEquals("aa0002", session.state.value.items.single().id); assertNull(session.state.value.error)
    }
    @Test fun clearInvalidatesLateResponsesImmediately() = runTest {
        val gate = CompletableDeferred<Unit>()
        val session = FeedSession { _, _ -> withContext(NonCancellable) { gate.await() }; page() }
        val old = launch { session.reload(SearchRequest()) }; testScheduler.runCurrent()
        session.clear(); assertEquals(FeedState(), session.state.value)
        gate.complete(Unit); old.join(); assertEquals(FeedState(), session.state.value)
    }
    @Test fun randomSeedExistsOnFirstPageAndStaysStableWhenOmittedByServer() = runTest {
        val seen = mutableListOf<SearchRequest>()
        val session = FeedSession { req, _ -> seen.add(req); page(number = req.page) }
        session.reload(SearchRequest(kind = FeedKind.RANDOM)); session.loadMore()
        assertTrue(Rules.id(seen.first().seed!!)); assertEquals(seen.first().seed, seen.last().seed)
    }
    @Test fun randomUsesServerSeedThenRejectsSeedChangesOnLaterPage() = runTest {
        val seen = mutableListOf<SearchRequest>()
        val session = FeedSession { req, _ ->
            seen.add(req); page(listOf(wallpaper(if (req.page == 1) "aa0001" else "aa0002")), req.page,
                seed = if (req.page == 1) "zzz999" else "bad999")
        }
        session.reload(SearchRequest(kind = FeedKind.RANDOM)); session.loadMore()
        assertEquals("zzz999", seen[1].seed); assertNotNull(session.state.value.error)
        assertEquals(listOf("aa0001"), session.state.value.items.map { it.id })
    }
    @Test fun explicitRandomSeedIsRetainedAcrossPages() = runTest {
        val seeds = mutableListOf<String?>()
        val session = FeedSession { req, _ -> seeds.add(req.seed); page(number = req.page) }
        session.reload(SearchRequest(kind = FeedKind.RANDOM, seed = "xyz123")); session.loadMore()
        assertEquals(listOf("xyz123", "xyz123"), seeds)
    }
    @Test fun pageMismatchAndUnexpectedPurityNeverPublish() = runTest {
        val wrongPage = FeedSession { _, _ -> page(number = 2) }
        wrongPage.reload(SearchRequest()); assertTrue(wrongPage.state.value.items.isEmpty()); assertNotNull(wrongPage.state.value.error)
        val wrongPurity = FeedSession { _, _ -> page(listOf(wallpaper(purity = "nsfw"))) }
        wrongPurity.reload(SearchRequest(), true)
        assertTrue(wrongPurity.state.value.items.isEmpty()); assertNotNull(wrongPurity.state.value.error)
    }
    @Test fun emptyPageStopsPagingWithoutAutomaticLoops() = runTest {
        var calls = 0
        val session = FeedSession { req, _ -> calls++; page(emptyList(), req.page, last = 9) }
        session.reload(SearchRequest()); session.loadMore()
        assertEquals(1, calls); assertFalse(session.state.value.hasMore); assertNull(session.state.value.error)
    }
}
