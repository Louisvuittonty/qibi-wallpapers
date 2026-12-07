package io.github.louisvuittonty.qibi.ui

import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import io.github.louisvuittonty.qibi.core.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
internal fun DetailScreen(repository: QibiRepository, id: String, seed: Wallpaper?, access: AccessState,
                          favorites: List<Wallpaper>, back: () -> Unit) {
    var item by remember(id) { mutableStateOf(seed) }
    var loading by remember(id) { mutableStateOf(false) }
    var error by remember(id) { mutableStateOf<String?>(null) }
    var retry by remember(id) { mutableIntStateOf(0) }
    var saving by remember { mutableStateOf(false) }
    var pendingId by rememberSaveable { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val message = LocalMessage.current
    LaunchedEffect(id, access.canAccessSensitive, retry) {
        if (item?.isSfw == false && !access.canAccessSensitive) {
            loading = false
            error = "访问授权已变更，此壁纸已隐藏"
            return@LaunchedEffect
        }
        loading = true; error = null
        try { item = repository.detail(id) }
        catch (cancelled: CancellationException) { throw cancelled }
        catch (failure: Exception) { error = safeError(failure) }
        finally { loading = false }
    }
    val createDocument = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("image/*")) { uri ->
        val target = pendingId
        pendingId = null
        if (uri == null) message("已取消保存")
        else if (target != null) scope.launch {
            saving = true
            try {
                // Fetch again after the system picker: authorization may have changed while away.
                val current = repository.detail(target)
                if (repository.canView(current)) message(repository.saveImage(current, uri).message)
                else message("访问授权已变更，未保存图片")
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) { message(safeError(failure)) }
            finally { saving = false }
        }
    }
    val current = item
    val allowed = current != null && repository.canView(current) && (current.isSfw || LocalSensitiveImages.current)
    Column(Modifier.fillMaxSize().testTag("detail.screen")) {
        ScreenBar(if (allowed) current!!.resolution else "壁纸详情", back)
        if (current != null && !allowed) {
            MessageCard("此壁纸已隐藏", "访问授权已变更。可返回继续浏览安全内容，敏感收藏记录不会删除。")
        } else if (current == null) {
            if (loading) Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            else MessageCard("无法打开壁纸", error ?: "壁纸不存在或暂时无法访问。", retry = { retry++ })
        } else {
            ZoomableWallpaper(current, Modifier.weight(1f).fillMaxWidth())
            if (error != null) Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(error!!, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                TextButton(onClick = { retry++ }) { Text("重试详情") }
            }
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                val favorite = favorites.any { it.id == current.id }
                TextButton(onClick = { message(repository.toggleFavorite(current).message) }, modifier = Modifier.testTag("detail.favorite")) {
                    Icon(if (favorite) Icons.Outlined.Favorite else Icons.Outlined.FavoriteBorder, if (favorite) "取消收藏" else "加入收藏")
                    Spacer(Modifier.width(5.dp)); Text(if (favorite) "已收藏" else "收藏")
                }
                TextButton(onClick = {
                    if (!repository.canView(current)) message("访问授权已变更，未保存图片")
                    else if (Build.VERSION.SDK_INT >= 29) scope.launch {
                        saving = true
                        try { message(repository.saveImage(current).message) }
                        catch (cancelled: CancellationException) { throw cancelled }
                        catch (failure: Exception) { message(safeError(failure)) }
                        finally { saving = false }
                    } else {
                        pendingId = current.id
                        val extension = current.path.substringAfterLast('.').lowercase().takeIf { it in setOf("png", "jpg", "jpeg", "webp") } ?: "jpg"
                        runCatching { createDocument.launch("qibi-${current.id}.$extension") }.onFailure {
                            pendingId = null
                            message("无法打开文件保存位置选择器，请检查系统文件应用")
                        }
                    }
                }, enabled = !saving, modifier = Modifier.testTag("detail.save")) {
                    if (saving) CircularProgressIndicator(Modifier.size(17.dp), strokeWidth = 2.dp)
                    else Icon(Icons.Outlined.Download, "保存原图")
                    Spacer(Modifier.width(5.dp)); Text(if (saving) "正在保存" else "保存原图")
                }
                TextButton(onClick = { sharePage(context, current, repository)?.let(message) }, modifier = Modifier.testTag("detail.share")) {
                    Icon(Icons.Outlined.Share, "分享原站链接"); Spacer(Modifier.width(5.dp)); Text("分享")
                }
                TextButton(onClick = {
                    if (repository.canView(current)) openWeb(context, current.pageUrl)?.let(message)
                }) { Icon(Icons.Outlined.OpenInNew, "打开原站"); Text("原站") }
            }
            if (current.tags.isNotEmpty() || current.source != null) Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
                .padding(horizontal = 14.dp, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                current.tags.take(12).forEach { tag -> Text("#$tag", style = MaterialTheme.typography.labelSmall) }
                if (current.source != null && safeWebUri(current.source) != null) TextButton(onClick = {
                    if (repository.canView(current)) openWeb(context, current.source)?.let(message)
                }) { Text("来源网站") }
            }
        }
    }
}

@Composable
private fun ZoomableWallpaper(item: Wallpaper, modifier: Modifier) {
    var zoom by remember(item.id) { mutableFloatStateOf(1f) }
    var offset by remember(item.id) { mutableStateOf(Offset.Zero) }
    var size by remember { mutableStateOf(IntSize.Zero) }
    fun clamp(value: Offset, scale: Float): Offset {
        val ratio = if (item.width > 0 && item.height > 0) item.width.toFloat() / item.height else 1f
        val imageWidth = minOf(size.width.toFloat(), size.height * ratio)
        val imageHeight = if (ratio > 0) imageWidth / ratio else size.height.toFloat()
        val x = ((imageWidth * scale - size.width) / 2).coerceAtLeast(0f)
        val y = ((imageHeight * scale - size.height) / 2).coerceAtLeast(0f)
        return Offset(value.x.coerceIn(-x, x), value.y.coerceIn(-y, y))
    }
    Box(modifier.background(Color.Black).onSizeChanged { size = it }
        .pointerInput(item.id) {
            detectTapGestures(onDoubleTap = { zoom = if (zoom > 1.05f) 1f else 2.5f; offset = Offset.Zero })
        }.pointerInput(item.id) {
            detectTransformGestures { _, pan, scale, _ ->
                zoom = (zoom * scale).coerceIn(1f, 6f)
                offset = clamp(offset + pan, zoom)
            }
        }, contentAlignment = Alignment.Center) {
        WallpaperImage(item, Modifier.fillMaxSize().graphicsLayer {
            scaleX = zoom; scaleY = zoom; translationX = offset.x; translationY = offset.y
        }, original = true, scale = ContentScale.Fit)
        Surface(Modifier.align(Alignment.TopStart).padding(10.dp), color = Color.Black.copy(alpha = .45f),
            contentColor = Color.White, shape = androidx.compose.foundation.shape.RoundedCornerShape(20.dp)) {
            Text("双指缩放 · 双击复位", Modifier.padding(horizontal = 10.dp, vertical = 6.dp), style = MaterialTheme.typography.labelSmall)
        }
        if (zoom > 1.05f) TextButton(onClick = { zoom = 1f; offset = Offset.Zero }, modifier = Modifier.align(Alignment.TopEnd)) {
            Text("复位", color = Color.White)
        }
    }
}
