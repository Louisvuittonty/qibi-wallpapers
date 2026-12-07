@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package io.github.louisvuittonty.qibi.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import io.github.louisvuittonty.qibi.core.*

internal val FiltersSaver = listSaver<Filters, String>(
    save = { listOf(it.categories.toString(), it.ratio.name, it.minimum.orEmpty(), it.purity.name, it.range.name, it.order.name) },
    restore = { values -> runCatching { Filters(values[0].toInt(), Ratio.valueOf(values[1]), values[2].ifEmpty { null },
        Purity.valueOf(values[3]), TopRange.valueOf(values[4]), SortOrder.valueOf(values[5])) }.getOrDefault(Filters()) }
)

@Composable
internal fun FiltersSheet(initial: Filters, sensitive: Boolean, publicOnly: Boolean,
                          onDismiss: () -> Unit, onApply: (Filters) -> Unit, onAccess: () -> Unit) {
    var draft by rememberSaveable(initial, stateSaver = FiltersSaver) { mutableStateOf(initial) }
    var advanced by rememberSaveable { mutableStateOf(initial.minimum != null || initial.ratio == Ratio.SQUARE || initial.ratio == Ratio.ULTRAWIDE) }
    val displayedPurity = if (sensitive && !publicOnly) draft.purity else Purity.SFW
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().heightIn(max = 780.dp)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton(onClick = onDismiss, modifier = Modifier.testTag("filters.cancel")) { Text("取消") }
                Text("筛选", style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(top = 10.dp))
                TextButton(onClick = {
                    // Preserve remembered intent while the effective request remains SFW.
                    onApply(if (publicOnly) draft.copy(purity = Purity.SFW) else draft)
                }, modifier = Modifier.testTag("filters.apply")) { Text("应用") }
            }
            Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
                FilterGroup("方向") {
                    Ratio.entries.take(3).forEach { ratio ->
                        FilterChip(draft.ratio == ratio, { draft = draft.copy(ratio = ratio) }, label = { Text(ratio.title) })
                    }
                }
                FilterGroup("类型 · 可组合，至少选择一项") {
                    listOf(4 to "综合", 2 to "动漫", 1 to "人物").forEach { (bit, name) ->
                        FilterChip(draft.categories and bit != 0, { draft = draft.toggling(bit) }, label = { Text(name) })
                    }
                }
                FilterGroup("内容分级") {
                    Purity.entries.forEach { purity ->
                        val locked = purity.sensitive && (!sensitive || publicOnly)
                        FilterChip(displayedPurity == purity, {
                            if (!locked) draft = draft.copy(purity = purity)
                            else if (!publicOnly) onAccess()
                        }, label = { Text(purity.title + if (locked) " · 需授权" else "") }, enabled = !publicOnly || !purity.sensitive)
                    }
                }
                Text(if (publicOnly) "发现主题始终使用公开 SFW 请求，不使用密钥，也不继承首页偏好。"
                    else "敏感分级需自己的已验证 API key，并主动确认已满 18 岁、达到当地成年年龄且法律允许。关闭授权后立即隐藏相关图片，收藏记录保留。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                TextButton(onClick = { advanced = !advanced }) { Text(if (advanced) "收起高级筛选" else "展开高级筛选") }
                if (advanced) {
                    FilterGroup("其他比例") {
                        listOf(Ratio.SQUARE, Ratio.ULTRAWIDE).forEach { ratio ->
                            FilterChip(draft.ratio == ratio, { draft = draft.copy(ratio = ratio) }, label = { Text(ratio.title) })
                        }
                    }
                    FilterGroup("最低分辨率") {
                        listOf(null, "1080x1920", "1920x1080", "2560x1440", "3840x2160").forEach { minimum ->
                            FilterChip(draft.minimum == minimum, { draft = draft.copy(minimum = minimum) },
                                label = { Text(minimum?.replace("x", " × ") ?: "不限") })
                        }
                    }
                    FilterGroup("排行榜时间范围") {
                        TopRange.entries.forEach { range -> FilterChip(draft.range == range,
                            { draft = draft.copy(range = range) }, label = { Text(range.title) }) }
                    }
                    FilterGroup("显示顺序") {
                        SortOrder.entries.forEach { order -> FilterChip(draft.order == order,
                            { draft = draft.copy(order = order) }, label = { Text(order.title) }) }
                    }
                }
                TextButton(onClick = {
                    draft = Filters(range = draft.range, order = draft.order)
                    advanced = false
                }) { Text("恢复默认筛选") }
                Spacer(Modifier.height(16.dp))
            }
        }
    }
}

@Composable
private fun FilterGroup(title: String, content: @Composable FlowRowScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), content = content)
    }
}
