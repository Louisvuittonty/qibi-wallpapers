@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package io.github.louisvuittonty.qibi.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import coil.ImageLoader
import coil.compose.SubcomposeAsyncImage
import coil.request.ImageRequest
import io.github.louisvuittonty.qibi.core.*
import okhttp3.OkHttpClient
import java.io.IOException
import java.net.URI

internal val LocalQibiImages = staticCompositionLocalOf<ImageLoader> { error("ImageLoader missing") }
internal val LocalSensitiveImages = compositionLocalOf { false }

@Composable
internal fun QibiTheme(appearance: Appearance, content: @Composable () -> Unit) {
    val dark = when (appearance) {
        Appearance.SYSTEM -> isSystemInDarkTheme()
        Appearance.LIGHT -> false
        Appearance.DARK -> true
    }
    val scheme = if (dark) darkColorScheme(
        primary = Color(0xFF91D6AB), onPrimary = Color(0xFF00391D),
        secondary = Color(0xFFB6CDBB), background = Color(0xFF101511), surface = Color(0xFF101511)
    ) else lightColorScheme(
        primary = Color(0xFF287447), onPrimary = Color.White,
        secondary = Color(0xFF526453), background = Color(0xFFF8FAF6), surface = Color(0xFFF8FAF6)
    )
    MaterialTheme(colorScheme = scheme, content = content)
}

/** No headers, cookies, credentials, cleartext, or redirects on any image request. */
internal fun publicImageLoader(context: Context): ImageLoader = ImageLoader.Builder(context.applicationContext)
    .okHttpClient(OkHttpClient.Builder().followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
        .addInterceptor { chain ->
            if (!isImageUrl(chain.request().url.toString())) throw IOException("图片地址未通过安全检查")
            chain.proceed(chain.request().newBuilder().removeHeader("Authorization")
                .removeHeader("X-API-Key").removeHeader("Cookie").build())
        }.build())
    .crossfade(true).build()

internal fun isImageUrl(value: String): Boolean = runCatching {
    val uri = URI(value)
    uri.scheme.equals("https", true) && uri.host?.lowercase() in setOf("w.wallhaven.cc", "th.wallhaven.cc") &&
        uri.rawUserInfo == null && uri.port in listOf(-1, 443) && uri.rawQuery == null && uri.rawFragment == null &&
        !value.any { it.isWhitespace() || it.isISOControl() } && '\\' !in value &&
        Regex("/(full|small|lg|orig)/[A-Za-z0-9]{2}/(?:wallhaven-)?[A-Za-z0-9]{6}\\.(jpg|jpeg|png|webp)").matches(uri.rawPath ?: "")
}.getOrDefault(false)

internal fun safeWebUri(value: String): Uri? = runCatching {
    val uri = URI(value)
    if (uri.scheme?.lowercase() !in setOf("https", "http") || uri.host.isNullOrBlank() || uri.rawUserInfo != null)
        null else Uri.parse(value)
}.getOrNull()

internal fun sharePage(context: Context, item: Wallpaper, repository: QibiRepository): String? {
    if (!repository.canView(item)) return "访问授权已变更，无法分享这张壁纸"
    val uri = safeWebUri(item.pageUrl) ?: return "原站链接未通过安全检查"
    return runCatching {
        context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"; putExtra(Intent.EXTRA_TEXT, uri.toString())
        }, "分享原站链接")); null
    }.getOrElse { "没有可用的分享应用" }
}

internal fun openWeb(context: Context, value: String): String? {
    val uri = safeWebUri(value) ?: return "链接未通过安全检查"
    return runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri)); null }
        .getOrElse { "没有可打开链接的应用" }
}

@Composable
internal fun WallpaperImage(item: Wallpaper, modifier: Modifier = Modifier, original: Boolean = false,
                            scale: ContentScale = ContentScale.Crop) {
    val context = LocalContext.current
    val permitted = item.isSfw || LocalSensitiveImages.current
    val url = if (original) item.path else item.thumb
    if (permitted && isImageUrl(url)) {
        SubcomposeAsyncImage(
            model = ImageRequest.Builder(context).data(url).size(if (original) 2400 else 900).build(),
            imageLoader = LocalQibiImages.current,
            contentDescription = "壁纸 ${item.resolution}", contentScale = scale, modifier = modifier,
            loading = { Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainerHigh),
                contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) } },
            error = { Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainerHigh),
                contentAlignment = Alignment.Center) { Icon(Icons.Outlined.BrokenImage, "图片暂时不可用") } }
        )
    } else Box(modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
        Icon(Icons.Outlined.Lock, "图片已隐藏")
    }
}

@Composable
internal fun ScreenBar(title: String, onBack: (() -> Unit)? = null, actions: @Composable RowScope.() -> Unit = {}) {
    TopAppBar(title = { Text(title, maxLines = 1) }, navigationIcon = {
        if (onBack != null) IconButton(onClick = onBack) { Icon(Icons.Outlined.ArrowBack, "返回") }
    }, actions = actions, windowInsets = WindowInsets(0, 0, 0, 0))
}

@Composable
internal fun MessageCard(title: String, message: String, modifier: Modifier = Modifier,
                         retry: (() -> Unit)? = null) {
    Column(modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(Icons.Outlined.Landscape, null, Modifier.size(34.dp), tint = MaterialTheme.colorScheme.primary)
        Text(title, style = MaterialTheme.typography.titleMedium)
        Text(message, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (retry != null) OutlinedButton(onClick = retry) { Text("重试") }
    }
}

@Composable
internal fun SettingsSection(title: String, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
        Surface(shape = RoundedCornerShape(22.dp), color = MaterialTheme.colorScheme.surfaceContainer.copy(alpha = .88f)) {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
        }
        if (footer != null) Text(footer, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

internal fun safeError(error: Throwable): String = when (error) {
    is QibiException -> error.message ?: "操作暂时无法完成"
    else -> "操作失败，请检查网络或稍后重试"
}
