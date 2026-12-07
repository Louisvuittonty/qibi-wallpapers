package io.github.louisvuittonty.qibi.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.louisvuittonty.qibi.core.Wallpaper

@Composable
internal fun DiscoverScreen(cache: DiscoveryCache, favorites: List<Wallpaper>, open: (Wallpaper) -> Unit,
                            collection: (String, String) -> Unit) {
    val previews by cache.previews.collectAsStateWithLifecycle()
    val list = rememberLazyListState()
    val scrolled by remember { derivedStateOf { list.firstVisibleItemIndex > 0 || list.firstVisibleItemScrollOffset > 12 } }
    var viewport by remember { mutableStateOf(Rect.Zero) }
    LazyColumn(state = list, verticalArrangement = Arrangement.spacedBy(24.dp),
        contentPadding = PaddingValues(top = 12.dp, bottom = 24.dp),
        modifier = Modifier.fillMaxSize().testTag("discover.screen").onGloballyPositioned { viewport = it.boundsInRoot() }) {
        listOf(Topic("space", "太空"), Topic("photography", "摄影")).forEach { topic ->
            item(key = topic.query) {
                DiscoveryHeader(topic.title) { collection(topic.title, topic.query) }
                PortraitPreview(topic, previews[topic.query], cache, viewport, scrolled, favorites, open)
            }
        }
        item(key = "nature") {
            DiscoveryHeader("自然") { collection("自然", "nature") }
            val horizontal = rememberLazyListState()
            val moved by remember { derivedStateOf { horizontal.firstVisibleItemIndex > 0 || horizontal.firstVisibleItemScrollOffset > 12 } }
            LazyRow(state = horizontal, horizontalArrangement = Arrangement.spacedBy(12.dp), contentPadding = PaddingValues(horizontal = 14.dp)) {
                items(listOf(Topic("mountain", "山峦"), Topic("ocean", "海洋"), Topic("forest", "森林"), Topic("underwater", "水下世界")),
                    key = { it.query }) { topic ->
                    val preview = previews[topic.query]
                    Column(Modifier.width(255.dp).then(visiblePreview(topic, cache, viewport, scrolled || moved))) {
                        Box(Modifier.fillMaxWidth().height(158.dp).clip(RoundedCornerShape(18.dp))
                            .clickable(onClickLabel = "查看全部${topic.title}壁纸") { collection(topic.title, topic.query) }) {
                            val cover = preview?.items?.firstOrNull { it.isSfw }
                            if (cover != null) WallpaperImage(cover, Modifier.fillMaxSize())
                            Surface(Modifier.fillMaxSize(), color = androidx.compose.ui.graphics.Color.Black.copy(alpha = .32f)) {}
                            Text(topic.title, Modifier.align(Alignment.Center), color = androidx.compose.ui.graphics.Color.White,
                                style = MaterialTheme.typography.headlineMedium)
                            if (preview?.loading == true) CircularProgressIndicator(Modifier.align(Alignment.TopEnd).padding(12.dp).size(22.dp),
                                color = androidx.compose.ui.graphics.Color.White, strokeWidth = 2.dp)
                        }
                        if (preview?.error != null) Text(preview.error, style = MaterialTheme.typography.bodySmall)
                        if (preview == null || preview.error != null || (preview.finished && preview.items.isEmpty()))
                            TextButton(onClick = { cache.ensure(topic, retry = true) }) { Text(if (preview?.error != null) "重试封面" else "加载封面") }
                    }
                }
            }
        }
        item(key = "abstract") {
            val topic = Topic("abstract", "抽象")
            DiscoveryHeader(topic.title) { collection(topic.title, topic.query) }
            PortraitPreview(topic, previews[topic.query], cache, viewport, scrolled, favorites, open)
        }
        item(key = "notice") { Text("主题预览与合集默认仅显示公开 SFW，不继承首页偏好。", Modifier.padding(horizontal = 16.dp),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

@Composable
private fun DiscoveryHeader(title: String, seeAll: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = MaterialTheme.typography.headlineSmall)
        Spacer(Modifier.weight(1f))
        TextButton(onClick = seeAll) { Text("查看全部"); Icon(Icons.Outlined.ChevronRight, null, Modifier.size(18.dp)) }
    }
}

@Composable
private fun visiblePreview(topic: Topic, cache: DiscoveryCache, viewport: Rect, scrolled: Boolean): Modifier {
    var bounds by remember(topic) { mutableStateOf(Rect.Zero) }
    val intersection = bounds.intersect(viewport)
    val visible = bounds.width > 0 && bounds.height > 0 && intersection.width >= bounds.width * .5f &&
        intersection.height >= bounds.height * .3f
    LaunchedEffect(visible, scrolled) { if (visible) cache.ensure(topic, scrolled) }
    return Modifier.onGloballyPositioned { bounds = it.boundsInRoot() }
}

@Composable
private fun PortraitPreview(topic: Topic, preview: Preview?, cache: DiscoveryCache, viewport: Rect,
                            scrolled: Boolean, favorites: List<Wallpaper>, open: (Wallpaper) -> Unit) {
    Box(Modifier.fillMaxWidth().height(218.dp).then(visiblePreview(topic, cache, viewport, scrolled))) {
        if (!preview?.items.isNullOrEmpty()) {
            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(horizontal = 14.dp)) {
                items(preview!!.items.take(10), key = { it.id }) { item ->
                    Box(Modifier.width(114.dp).fillMaxHeight().clip(RoundedCornerShape(16.dp)).clickable { if (item.isSfw) open(item) }) {
                        WallpaperImage(item, Modifier.fillMaxSize())
                        if (favorites.any { it.id == item.id }) Icon(Icons.Outlined.Favorite, "已收藏",
                            Modifier.align(Alignment.TopEnd).padding(8.dp).size(18.dp), tint = androidx.compose.ui.graphics.Color.White)
                    }
                }
            }
        } else if (preview?.loading == true) {
            CircularProgressIndicator(Modifier.align(Alignment.Center).size(28.dp))
        } else Column(Modifier.align(Alignment.Center).padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(preview?.error ?: if (preview?.finished == true) "暂无公开壁纸" else "公开 SFW 主题预览",
                style = MaterialTheme.typography.bodyMedium)
            TextButton(onClick = { cache.ensure(topic, retry = true) }) { Text(if (preview?.error != null) "重试" else "加载预览") }
        }
    }
}
