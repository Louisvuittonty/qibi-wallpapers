package io.github.louisvuittonty.qibi.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.louisvuittonty.qibi.core.*
import kotlinx.coroutines.launch

internal val LocalMessage = staticCompositionLocalOf<(String) -> Unit> { {} }
internal data class FeedBinding(val session: FeedSession, val state: FeedState)
private data class FeedIdentity(val request: SearchRequest?, val publicOnly: Boolean, val revision: Long)

@Composable
internal fun rememberFeed(repository: QibiRepository, request: SearchRequest?, publicOnly: Boolean,
                          revision: Long): FeedBinding {
    val session = remember(repository) { FeedSession { req, isPublic -> repository.search(req, isPublic) } }
    val raw by session.state.collectAsStateWithLifecycle()
    val identity = FeedIdentity(request, publicOnly, revision)
    var applied by remember(session) { mutableStateOf<FeedIdentity?>(null) }
    LaunchedEffect(identity) {
        applied = identity
        if (request == null) session.clear() else session.reload(request, publicOnly)
    }
    DisposableEffect(session) { onDispose { session.clear() } }
    val shown = if (applied == identity) raw else FeedState(isLoading = request != null)
    return FeedBinding(session, shown)
}

/** All navigation is local. No API credentials enter this composition or its saved state. */
@Composable
fun QibiApp(repository: QibiRepository) {
    val preferences by repository.preferences.collectAsStateWithLifecycle()
    val access by repository.access.collectAsStateWithLifecycle()
    val favorites by repository.favorites.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val imageLoader = remember(context.applicationContext) { publicImageLoader(context.applicationContext) }
    DisposableEffect(imageLoader) { onDispose { imageLoader.shutdown() } }
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    val savedScreens = rememberSaveableStateHolder()
    val message: (String) -> Unit = { text -> scope.launch { snackbar.showSnackbar(text) }; Unit }
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var searching by rememberSaveable { mutableStateOf(false) }
    var collectionQuery by rememberSaveable { mutableStateOf<String?>(null) }
    var collectionTitle by rememberSaveable { mutableStateOf("") }
    var collectionPublic by rememberSaveable { mutableStateOf(true) }
    var collectionFilters by rememberSaveable(stateSaver = FiltersSaver) { mutableStateOf(Filters()) }
    var collectionKind by rememberSaveable { mutableStateOf(FeedKind.LATEST) }
    var filterTarget by rememberSaveable { mutableStateOf<String?>(null) }
    var detailId by rememberSaveable { mutableStateOf<String?>(null) }
    var detailSeed by remember { mutableStateOf<Wallpaper?>(null) }
    val discovery = remember(repository) { DiscoveryCache(repository) }
    DisposableEffect(discovery) { onDispose { discovery.close() } }
    val homeFilters = if (access.canAccessSensitive) preferences.filters else preferences.filters.copy(purity = Purity.SFW)
    val homeRequest = SearchRequest(kind = preferences.homeKind, filters = homeFilters)
    val home = rememberFeed(repository, homeRequest, !homeFilters.purity.sensitive, access.revision)
    val effectiveCollection = if (access.canAccessSensitive && !collectionPublic) collectionFilters
        else collectionFilters.copy(purity = Purity.SFW)
    val collectionRequest = collectionQuery?.let {
        SearchRequest(query = it, kind = collectionKind, filters = effectiveCollection)
    }
    val publicCollectionRequest = collectionPublic || !effectiveCollection.purity.sensitive
    val collection = rememberFeed(repository, collectionRequest, publicCollectionRequest, access.revision)
    val openItem: (Wallpaper) -> Unit = { item ->
        if (repository.canView(item)) { detailSeed = item; detailId = item.id }
        else message("访问授权已变更，此壁纸已隐藏")
    }
    val openCollection: (String, String, Boolean) -> Unit = { title, query, isPublic ->
        collectionFilters = Filters(); collectionKind = FeedKind.LATEST
        collectionPublic = isPublic; collectionTitle = title; collectionQuery = query
    }
    val goBack: () -> Unit = {
        when {
            filterTarget != null -> filterTarget = null
            detailId != null -> { detailId = null; detailSeed = null }
            collectionQuery != null -> collectionQuery = null
            searching -> searching = false
            else -> tab = 0
        }
    }
    BackHandler(filterTarget != null || detailId != null || collectionQuery != null || searching || tab != 0, goBack)
    // Removing authorization hides pixels and metadata synchronously, not after an effect.
    val showSensitive = access.canAccessSensitive && filterTarget == null
    QibiTheme(preferences.appearance) {
        CompositionLocalProvider(LocalQibiImages provides imageLoader, LocalSensitiveImages provides showSensitive,
            LocalMessage provides message) {
            Scaffold(snackbarHost = { SnackbarHost(snackbar) },
                contentWindowInsets = WindowInsets.safeDrawing,
                bottomBar = {
                    if (detailId == null && collectionQuery == null && !searching)
                        NavigationDock(tab, { tab = it }, { searching = true })
                }) { insets ->
                Box(Modifier.fillMaxSize().padding(insets).consumeWindowInsets(insets).imePadding()) {
                    when {
                        detailId != null -> DetailScreen(repository, detailId!!,
                            detailSeed?.takeIf { it.id == detailId }, access, favorites, goBack)
                        collectionQuery != null -> savedScreens.SaveableStateProvider("collection:$collectionQuery") {
                            CollectionScreen(collectionTitle, collectionRequest!!, collection,
                                repository, access, favorites, publicCollectionRequest, goBack, { filterTarget = "collection" },
                                { collectionKind = it }, openItem)
                        }
                        searching -> savedScreens.SaveableStateProvider("search") {
                            SearchScreen(repository, preferences.searchHistory, goBack) { query -> openCollection(query, query, false) }
                        }
                        tab == 0 -> savedScreens.SaveableStateProvider("home") {
                            HomeScreen(repository, preferences, access, home, favorites, openItem,
                                { filterTarget = "home" }, { tab = 3 })
                        }
                        tab == 1 -> savedScreens.SaveableStateProvider("discover") {
                            DiscoverScreen(discovery, favorites, openItem) { title, query -> openCollection(title, query, true) }
                        }
                        tab == 2 -> savedScreens.SaveableStateProvider("favorites") {
                            FavoritesScreen(repository, favorites, access, openItem)
                        }
                        else -> SettingsScreen(repository, preferences, access)
                    }
                    if (filterTarget != null) {
                        FiltersSheet(if (filterTarget == "home") preferences.filters else collectionFilters,
                            access.canAccessSensitive, publicOnly = filterTarget == "collection" && collectionPublic,
                            onDismiss = { filterTarget = null }, onApply = { value ->
                                if (filterTarget == "home") {
                                    val result = repository.updatePreferences(preferences.copy(filters = value))
                                    if (!result.success) message(result.message)
                                } else collectionFilters = value
                                filterTarget = null
                            }, onAccess = { filterTarget = null; collectionQuery = null; searching = false; tab = 3 })
                    }
                }
            }
        }
    }
}

@Composable
private fun NavigationDock(selected: Int, select: (Int) -> Unit, search: () -> Unit) {
    val icons = listOf(Icons.Outlined.Home, Icons.Outlined.AutoAwesome, Icons.Outlined.FavoriteBorder, Icons.Outlined.Settings)
    val titles = listOf("首页", "发现", "收藏", "设置")
    val tags = listOf("home", "discover", "favorites", "settings")
    Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 14.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Surface(Modifier.weight(1f), shape = CircleShape, tonalElevation = 5.dp,
            color = MaterialTheme.colorScheme.surfaceContainer.copy(alpha = .96f)) {
            Row(Modifier.padding(4.dp)) {
                titles.forEachIndexed { index, title ->
                    Surface(onClick = { select(index) }, modifier = Modifier.weight(1f).testTag("nav.${tags[index]}"),
                        shape = CircleShape, color = if (selected == index) MaterialTheme.colorScheme.secondaryContainer
                        else MaterialTheme.colorScheme.surfaceContainer.copy(alpha = 0f)) {
                        Column(Modifier.heightIn(min = 56.dp).padding(vertical = 7.dp),
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                            Icon(icons[index], title, Modifier.size(23.dp))
                            Text(title, style = MaterialTheme.typography.labelSmall)
                        }
                    }
                }
            }
        }
        FilledTonalIconButton(onClick = search, modifier = Modifier.size(60.dp).testTag("nav.search")) {
            Icon(Icons.Outlined.Search, "搜索壁纸", Modifier.size(26.dp))
        }
    }
}
