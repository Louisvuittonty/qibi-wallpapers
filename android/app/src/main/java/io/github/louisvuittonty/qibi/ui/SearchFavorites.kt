@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package io.github.louisvuittonty.qibi.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import io.github.louisvuittonty.qibi.core.*

@Composable
internal fun SearchScreen(repository: QibiRepository, history: List<String>, back: () -> Unit, search: (String) -> Unit) {
    var input by rememberSaveable { mutableStateOf("") }
    val keyboard = LocalSoftwareKeyboardController.current
    val message = LocalMessage.current
    val submit: (String) -> Unit = { value ->
        val query = value.trim()
        if (query.isNotEmpty()) {
            if (query.length > 500) message("关键词过长，请缩短后再试")
            else {
                keyboard?.hide()
                val result = repository.addSearchHistory(query)
                if (!result.success) message(result.message)
                search(query)
            }
        }
    }
    Column(Modifier.fillMaxSize().testTag("search.screen")) {
        ScreenBar("搜索", back)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(18.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(value = input, onValueChange = { input = it }, singleLine = true,
                    label = { Text("搜索壁纸，如 nature") }, leadingIcon = { Icon(Icons.Outlined.Search, null) },
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { submit(input) }),
                    modifier = Modifier.weight(1f).testTag("search.input"))
                TextButton(onClick = { submit(input) }, enabled = input.isNotBlank(), modifier = Modifier.testTag("search.submit")) { Text("搜索") }
            }
            if (history.isNotEmpty()) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("最近搜索", style = MaterialTheme.typography.titleLarge)
                    Spacer(Modifier.weight(1f))
                    TextButton(onClick = { val result = repository.clearSearchHistory(); if (!result.success) message(result.message) }) { Text("清除") }
                }
                history.take(12).forEach { query ->
                    TextButton(onClick = { input = query; submit(query) }, modifier = Modifier.fillMaxWidth()) {
                        Icon(Icons.Outlined.History, null); Spacer(Modifier.width(12.dp))
                        Text(query, Modifier.weight(1f), maxLines = 1)
                        Icon(Icons.Outlined.NorthWest, null)
                    }
                }
            }
            Text("探索主题", style = MaterialTheme.typography.titleLarge)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                listOf("自然" to "nature", "太空" to "space", "极简" to "minimalism", "动漫" to "anime", "城市" to "cityscape", "海洋" to "ocean").forEach { (title, query) ->
                    SuggestionChip(onClick = { input = query; submit(query) }, label = { Text(title) })
                }
            }
            Text("原站主要使用英文标签。支持 +nature -people、tag:123 等原站查询语法；关键词会原样交给官方 API。搜索默认安全内容，可在结果页独立筛选，不改变首页。",
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
internal fun FavoritesScreen(repository: QibiRepository, favorites: List<Wallpaper>, access: AccessState,
                             open: (Wallpaper) -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var category by rememberSaveable { mutableStateOf("all") }
    val sensitivePixels = LocalSensitiveImages.current
    val allowed = favorites.filter { repository.canView(it) && (it.isSfw || sensitivePixels) }
    val visible = allowed.filter { item ->
        (category == "all" || item.category == category) && (query.isBlank() ||
            listOf(item.id, item.category, item.resolution).plus(item.tags).any { it.contains(query.trim(), ignoreCase = true) })
    }
    Column(Modifier.fillMaxSize().testTag("favorites.screen")) {
        ScreenBar("收藏 · ${allowed.size}")
        OutlinedTextField(value = query, onValueChange = { query = it }, singleLine = true,
            label = { Text("搜索本机收藏的标签、编号或分辨率") }, leadingIcon = { Icon(Icons.Outlined.Search, null) },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp).testTag("favorites.search"))
        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("all" to "全部", "general" to "综合", "anime" to "动漫", "people" to "人物").forEach { (value, title) ->
                FilterChip(category == value, { category = value }, label = { Text(title) })
            }
        }
        if (!access.canAccessSensitive && favorites.any { !it.isSfw }) Text("未授权的敏感收藏已隐藏，记录仍保留在本机。",
            Modifier.padding(horizontal = 16.dp, vertical = 8.dp), style = MaterialTheme.typography.bodySmall)
        if (visible.isEmpty()) MessageCard(if (favorites.isEmpty()) "还没有收藏" else "没有符合条件的收藏",
            "在壁纸详情中轻点收藏。记录保存在本机，图片不保证离线可用。")
        else WallpaperGrid(visible, favorites, config = query to category, modifier = Modifier.weight(1f), onOpen = open)
    }
}
