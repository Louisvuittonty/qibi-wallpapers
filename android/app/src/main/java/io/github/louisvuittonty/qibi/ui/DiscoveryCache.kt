package io.github.louisvuittonty.qibi.ui

import io.github.louisvuittonty.qibi.core.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit

internal data class Topic(val query: String, val title: String)
internal data class Preview(val items: List<Wallpaper> = emptyList(), val loading: Boolean = false,
                            val finished: Boolean = false, val error: String? = null)

/** Cached failures are terminal until an explicit retry. At most two network operations run. */
internal class DiscoveryCache(private val repository: QibiRepository) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val slots = Semaphore(2)
    private val mutable = MutableStateFlow<Map<String, Preview>>(emptyMap())
    val previews = mutable.asStateFlow()
    private val jobs = mutableMapOf<String, Job>()
    private var initialRequests = 0

    fun ensure(topic: Topic, scrolled: Boolean = false, retry: Boolean = false) {
        if (jobs[topic.query]?.isActive == true) return
        val old = mutable.value[topic.query]
        if (!retry && old != null) return
        // A large tablet viewport must not fan out nine searches on first appearance.
        if (!retry && !scrolled && initialRequests >= 3) return
        if (!retry && !scrolled) initialRequests++
        mutable.value = mutable.value + (topic.query to (old ?: Preview()).copy(loading = true, error = null))
        jobs[topic.query] = scope.launch {
            try {
                val page = slots.withPermit {
                    repository.search(SearchRequest(query = topic.query, kind = FeedKind.HOT,
                        filters = Filters(purity = Purity.SFW)), publicOnly = true)
                }
                mutable.value = mutable.value + (topic.query to Preview(items = page.items.filter { it.isSfw }, finished = true))
            } catch (cancelled: CancellationException) { throw cancelled
            } catch (error: Exception) {
                mutable.value = mutable.value + (topic.query to Preview(items = old?.items.orEmpty(), finished = true, error = safeError(error)))
            } finally { jobs.remove(topic.query) }
        }
    }
    fun close() { scope.cancel(); jobs.clear() }
}
