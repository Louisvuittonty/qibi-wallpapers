@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
package io.github.louisvuittonty.qibi.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.staggeredgrid.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.unit.dp
import io.github.louisvuittonty.qibi.core.*

/** Known, bounded aspect ratios are fixed before loading: image completion never replans lanes.
 * Stable source keys and source order preserve the greedy left-first assignment on append. */
@Composable
internal fun WallpaperGrid(items: List<Wallpaper>, favorites: List<Wallpaper>, state: FeedState? = null,
                           config: Any = "local", modifier: Modifier = Modifier,
                           reload: (() -> Unit)? = null, more: (() -> Unit)? = null,
                           onOpen: (Wallpaper) -> Unit) {
    val grid = rememberLazyStaggeredGridState()
    var attemptedCount by remember(config) { mutableIntStateOf(-1) }
    val nearEnd by remember(items.size, grid) { derivedStateOf {
        items.isNotEmpty() && (grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1) >= items.size - 6
    } }
    LaunchedEffect(nearEnd, items.size, state?.isLoading, state?.error, state?.hasMore, config) {
        if (nearEnd && state?.hasMore == true && !state.isLoading && state.error == null && attemptedCount != items.size) {
            attemptedCount = items.size
            more?.invoke()
        }
    }
    BoxWithConstraints(modifier) {
        val columns = if (maxWidth < 600.dp) 2 else ((maxWidth.value + 6) / 220).toInt().coerceIn(3, 5)
        LazyVerticalStaggeredGrid(columns = StaggeredGridCells.Fixed(columns), state = grid,
            modifier = Modifier.fillMaxSize(), contentPadding = PaddingValues(6.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalItemSpacing = 6.dp) {
            itemsIndexed(items, key = { _, item -> item.id }, contentType = { _, _ -> "wallpaper" }) { index, item ->
                val ratio = item.aspectRatio.takeIf { it.isFinite() && it > 0 }?.coerceIn(.45f, 2f) ?: 1f
                Box(Modifier.fillMaxWidth().aspectRatio(ratio).clip(RoundedCornerShape(13.dp))
                    .clickable(onClickLabel = "查看壁纸详情") { onOpen(item) }
                    .semantics { traversalIndex = index.toFloat() }) {
                    WallpaperImage(item, Modifier.fillMaxSize())
                    if (favorites.any { it.id == item.id }) Surface(Modifier.align(Alignment.TopEnd).padding(7.dp),
                        shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.scrim.copy(alpha = .5f)) {
                        Icon(Icons.Outlined.Favorite, "已收藏", Modifier.padding(6.dp).size(15.dp), tint = androidx.compose.ui.graphics.Color.White)
                    }
                }
            }
            item(key = "feed.status", span = StaggeredGridItemSpan.FullLine) {
                when {
                    state?.isLoading == true -> Box(Modifier.fillMaxWidth().padding(28.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(Modifier.size(28.dp))
                    }
                    state?.error != null -> MessageCard("暂时无法加载", state.error, retry = {
                        // Only this explicit action retries an error, including HTTP 429.
                        attemptedCount = items.size
                        if (items.isEmpty()) reload?.invoke() else more?.invoke()
                    })
                    items.isEmpty() -> MessageCard("没有壁纸", "试试其他关键词或放宽筛选条件。", retry = reload)
                    state?.hasMore == true -> TextButton(onClick = {
                        attemptedCount = items.size; more?.invoke()
                    }, modifier = Modifier.fillMaxWidth()) { Text("加载更多") }
                    state != null -> Text("已经到底了", Modifier.fillMaxWidth().padding(20.dp), style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
}
