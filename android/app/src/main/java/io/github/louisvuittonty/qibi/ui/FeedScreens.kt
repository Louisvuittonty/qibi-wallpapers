package io.github.louisvuittonty.qibi.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import io.github.louisvuittonty.qibi.core.*
import kotlinx.coroutines.launch

@Composable
internal fun HomeScreen(repository: QibiRepository, preferences: Preferences, access: AccessState,
                        feed: FeedBinding, favorites: List<Wallpaper>, onOpen: (Wallpaper) -> Unit,
                        filters: () -> Unit, accessSettings: () -> Unit) {
    val scope = rememberCoroutineScope()
    val message = LocalMessage.current
    var ranges by remember { mutableStateOf(false) }
    var sorting by remember { mutableStateOf(false) }
    val actualFilters = if (access.canAccessSensitive) preferences.filters else preferences.filters.copy(purity = Purity.SFW)
    val request = SearchRequest(kind = preferences.homeKind, filters = actualFilters)
    val rememberPreferences: (Preferences) -> Unit = { value ->
        val result = repository.updatePreferences(value)
        if (!result.success) message(result.message)
    }
    val sensitivePixels = LocalSensitiveImages.current
    val visible = feed.state.items.filter { repository.canView(it) && (it.isSfw || sensitivePixels) && actualFilters.purity.includes(it.purity) }
    Column(Modifier.fillMaxSize().testTag("home.screen")) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                listOf(FeedKind.RANDOM, FeedKind.LATEST, FeedKind.HOT).forEach { kind ->
                    FilterChip(preferences.homeKind == kind, { rememberPreferences(preferences.copy(homeKind = kind)) },
                        label = { Text(kind.title) }, modifier = Modifier.testTag("home.sort.${kind.wire}"))
                }
                Box {
                    FilterChip(preferences.homeKind == FeedKind.TOPLIST, { ranges = true },
                        label = { Column { Text("排行榜"); if (preferences.homeKind == FeedKind.TOPLIST)
                            Text(preferences.filters.range.title, style = MaterialTheme.typography.labelSmall) } },
                        trailingIcon = { Icon(Icons.Outlined.ExpandMore, null, Modifier.size(16.dp)) },
                        modifier = Modifier.testTag("home.toplist"))
                    DropdownMenu(expanded = ranges, onDismissRequest = { ranges = false }) {
                        TopRange.entries.forEach { range ->
                            DropdownMenuItem(text = { Text(range.title) }, onClick = {
                                ranges = false
                                rememberPreferences(preferences.copy(homeKind = FeedKind.TOPLIST,
                                    filters = preferences.filters.copy(range = range)))
                            }, modifier = Modifier.testTag("home.range.${range.wire}"))
                        }
                    }
                }
            }
            Box {
                IconButton(onClick = { sorting = true }, modifier = Modifier.testTag("home.sortOptions")) {
                    Icon(Icons.Outlined.SwapVert, "排序与显示选项")
                }
                DropdownMenu(expanded = sorting, onDismissRequest = { sorting = false }) {
                    SortOrder.entries.forEach { order ->
                        DropdownMenuItem(text = { Text(order.title) }, enabled = preferences.homeKind != FeedKind.RANDOM,
                            onClick = { sorting = false; rememberPreferences(preferences.copy(filters = preferences.filters.copy(order = order))) })
                    }
                    DropdownMenuItem(text = { Text("刷新壁纸") }, onClick = {
                        sorting = false; scope.launch { feed.session.reload(request, !actualFilters.purity.sensitive) }
                    })
                    DropdownMenuItem(text = { Text("打开筛选") }, onClick = { sorting = false; filters() })
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Spacer(Modifier.weight(1f))
            listOf(Triple("安全", Purity.SFW, "sfw"), Triple("敏感", Purity.SKETCHY, "sketchy"), Triple("成人", Purity.NSFW, "nsfw")).forEach { (title, purity, wire) ->
                FilterChip(actualFilters.purity.includes(wire), {
                    if (purity.sensitive && !access.canAccessSensitive) accessSettings()
                    else rememberPreferences(preferences.copy(filters = preferences.filters.copy(purity = purity)))
                }, label = { Text(title) }, modifier = Modifier.testTag("home.purity.$wire"))
            }
            IconButton(onClick = filters, modifier = Modifier.testTag("home.filters")) {
                Icon(Icons.Outlined.Tune, "筛选方向、类型及分辨率")
            }
        }
        if (actualFilters.purity.sensitive) Text("已授权内容 · 请尊重当地法律与图片权利", Modifier.padding(horizontal = 16.dp),
            style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        key(request, access.revision) {
            CompositionLocalProvider(LocalSensitiveImages provides (sensitivePixels && !ranges && !sorting)) {
                WallpaperGrid(visible, favorites, feed.state, request, Modifier.weight(1f).testTag("home.feed"),
                    reload = { scope.launch { feed.session.reload(request, !actualFilters.purity.sensitive) } },
                    more = { scope.launch { feed.session.loadMore() } }, onOpen = onOpen)
            }
        }
    }
}

@Composable
internal fun CollectionScreen(title: String, request: SearchRequest, feed: FeedBinding,
                              repository: QibiRepository, access: AccessState, favorites: List<Wallpaper>, publicOnly: Boolean,
                              back: () -> Unit, filters: () -> Unit, setKind: (FeedKind) -> Unit, onOpen: (Wallpaper) -> Unit) {
    val scope = rememberCoroutineScope()
    val sensitivePixels = LocalSensitiveImages.current
    val visible = feed.state.items.filter { repository.canView(it) && (it.isSfw || sensitivePixels) && request.filters.purity.includes(it.purity) }
    Column(Modifier.fillMaxSize().testTag("collection.screen")) {
        ScreenBar(title, back) {
            IconButton(onClick = filters) { Icon(Icons.Outlined.Tune, "筛选合集") }
        }
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FeedKind.entries.forEach { kind -> FilterChip(request.kind == kind, { setKind(kind) }, label = { Text(kind.title) }) }
        }
        key(request, access.revision) {
            WallpaperGrid(visible, favorites, feed.state, request, Modifier.weight(1f),
                reload = { scope.launch { feed.session.reload(request, publicOnly) } },
                more = { scope.launch { feed.session.loadMore() } }, onOpen = onOpen)
        }
    }
}
