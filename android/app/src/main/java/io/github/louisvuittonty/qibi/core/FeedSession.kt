package io.github.louisvuittonty.qibi.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.supervisorScope
import java.util.UUID

internal fun randomSeed(): String = UUID.randomUUID().toString().replace("-", "").take(6)

class FeedSession(private val loader: suspend (SearchRequest, Boolean) -> SearchPage) {
    private val lock = Any()
    private val mutable = MutableStateFlow(FeedState())
    val state: StateFlow<FeedState> = mutable.asStateFlow()
    private var config: Config? = null
    private var generation = 0L
    private var nextPage = 1
    private var replacing = true
    private var pending: Deferred<SearchPage>? = null
    private data class Config(val request: SearchRequest, val publicOnly: Boolean)
    private data class Work(val token: Long, val request: SearchRequest, val publicOnly: Boolean,
                            val replacing: Boolean, val task: Deferred<SearchPage>)

    suspend fun reload(request: SearchRequest, publicOnly: Boolean = false) = supervisorScope {
        currentCoroutineContext().ensureActive()
        val work = synchronized(lock) {
            val normalized = request.copy(query = request.query.trim(), page = 1)
            val previous = config
            val changed = previous == null || previous.publicOnly != publicOnly ||
                previous.request.copy(seed = null) != normalized.copy(seed = null)
            pending?.cancel()
            generation++
            val seeded = normalized.copy(seed = if (request.kind == FeedKind.RANDOM) request.seed ?: randomSeed() else request.seed)
            config = Config(seeded, publicOnly)
            nextPage = 1
            replacing = true
            mutable.value = FeedState(if (changed) emptyList() else mutable.value.items, true, true)
            work(this, seeded, publicOnly)
        }
        run(work)
    }

    suspend fun loadMore() = supervisorScope {
        currentCoroutineContext().ensureActive()
        val work = synchronized(lock) {
            val selected = config
            if (selected == null || mutable.value.isLoading || !mutable.value.hasMore) null
            else {
                mutable.value = mutable.value.copy(isLoading = true, error = null)
                work(this, selected.request.copy(page = nextPage), selected.publicOnly)
            }
        }
        if (work != null) run(work)
    }
    fun clear() = synchronized(lock) {
        pending?.cancel()
        pending = null
        generation++
        config = null
        nextPage = 1
        replacing = true
        mutable.value = FeedState()
    }
    private fun work(scope: CoroutineScope, request: SearchRequest, publicOnly: Boolean): Work {
        val task = scope.async(start = CoroutineStart.LAZY) {
            // Real access is enforced by the repository loader; session enforces public-only and shape.
            Rules.selection(request, AccessState(true, true, true), publicOnly)
            loader(request, publicOnly)
        }
        pending = task
        return Work(generation, request, publicOnly, replacing, task)
    }
    private suspend fun run(work: Work) {
        try {
            val page = work.task.await()
            currentCoroutineContext().ensureActive()
            synchronized(lock) {
                if (work.token != generation || pending !== work.task) return@synchronized
                Rules.response(page, work.request, AccessState(true, true, true), work.publicOnly)
                if (work.request.kind == FeedKind.RANDOM && page.seed != null) {
                    if (!work.replacing && page.seed != work.request.seed) throw failure(ErrorKind.INVALID_DATA)
                    config = config?.copy(request = config!!.request.copy(seed = page.seed))
                }
                val combined = (if (work.replacing) emptyList() else mutable.value.items).toMutableList()
                val ids = combined.mapTo(HashSet()) { it.id }
                page.items.forEach { if (ids.add(it.id)) combined.add(it) }
                nextPage = if (page.currentPage < Int.MAX_VALUE) page.currentPage + 1 else Int.MAX_VALUE
                replacing = false
                mutable.value = FeedState(combined.toList(), true,
                    page.currentPage < page.lastPage && page.items.isNotEmpty() && page.currentPage < Int.MAX_VALUE)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            synchronized(lock) {
                if (work.token == generation && pending === work.task)
                    mutable.value = mutable.value.copy(error = safeMessage(e))
            }
        } finally {
            synchronized(lock) {
                if (work.token == generation && pending === work.task) {
                    pending = null
                    mutable.value = mutable.value.copy(isLoading = false)
                }
            }
        }
    }
}
