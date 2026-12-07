package io.github.louisvuittonty.qibi.ui

import android.content.Intent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import io.github.louisvuittonty.qibi.core.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
internal fun SettingsScreen(repository: QibiRepository, preferences: Preferences, access: AccessState) {
    // Deliberately not rememberSaveable: plaintext is never stored in a Bundle or preferences.
    var keyDraft by remember { mutableStateOf("") }
    var confirmConsent by remember { mutableStateOf(false) }
    var consentRevision by remember { mutableStateOf<Long?>(null) }
    var confirmDelete by remember { mutableStateOf(false) }
    var diagnostics by remember { mutableStateOf<String?>(null) }
    var diagnosing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val message = LocalMessage.current
    val action: (suspend () -> ActionResult) -> Unit = { operation ->
        scope.launch {
            try { message(operation().message) }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) { message(safeError(failure)) }
        }
    }
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) { keyDraft = ""; confirmConsent = false; consentRevision = null }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer); keyDraft = ""; consentRevision = null }
    }
    LaunchedEffect(access.revision) { keyDraft = ""; confirmConsent = false; consentRevision = null }
    Column(Modifier.fillMaxSize().testTag("settings.screen")) {
        ScreenBar("设置")
        Column(Modifier.verticalScroll(rememberScrollState()).padding(18.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(Icons.Outlined.Landscape, null, Modifier.size(40.dp), tint = MaterialTheme.colorScheme.primary)
                Column { Text("栖壁 Qibi", style = MaterialTheme.typography.headlineSmall)
                    Text("为屏幕寻找一处风景", style = MaterialTheme.typography.bodyMedium) }
            }
            SettingsSection("外观", "使用 Android 原生 Material 3 半透明色调表面，跟随系统或选择固定主题。") {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    listOf(Triple(Appearance.SYSTEM, "跟随系统", "system"), Triple(Appearance.LIGHT, "浅色", "light"),
                        Triple(Appearance.DARK, "深色", "dark")).forEach { (appearance, title, tag) ->
                        FilterChip(preferences.appearance == appearance, {
                            val result = repository.updatePreferences(preferences.copy(appearance = appearance))
                            if (!result.success) message(result.message)
                        }, label = { Text(title) }, modifier = Modifier.testTag("settings.$tag"))
                    }
                }
            }
            SettingsSection("API key 与内容（可选）", "输入框不回显已有密钥，保存后立即清空。密钥由 AndroidKeyStore 保护的 AES/GCM 加密存储，仅用于官方 HTTPS API 请求头。访客 SFW、发现预览和图片请求不携带密钥。") {
                Text(when {
                    access.busy -> "正在连接 Wallhaven…"
                    access.verified -> "已验证 · 保存在本机"
                    access.hasKey -> "已保存，等待验证"
                    else -> "尚未保存密钥 · 访客 SFW 模式"
                }, style = MaterialTheme.typography.bodyMedium)
                OutlinedTextField(value = keyDraft, onValueChange = { keyDraft = it }, singleLine = true,
                    label = { Text("粘贴新的 Wallhaven API key") }, visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
                    modifier = Modifier.fillMaxWidth().testTag("settings.key"))
                Button(onClick = {
                    val submitted = keyDraft
                    keyDraft = ""
                    action { repository.saveApiKey(submitted) }
                }, enabled = keyDraft.isNotBlank() && !access.busy, modifier = Modifier.testTag("settings.key.save")) {
                    Text(if (access.hasKey) "替换并验证密钥" else "保存并验证密钥")
                }
                TextButton(onClick = { keyDraft = ""; action { repository.verifyApiKey() } }, enabled = access.hasKey && !access.busy,
                    modifier = Modifier.testTag("settings.key.verify")) { Icon(Icons.Outlined.VerifiedUser, null); Text("测试连接并验证密钥") }
                TextButton(onClick = { keyDraft = ""; confirmDelete = true }, enabled = access.hasKey && !access.busy,
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                    modifier = Modifier.testTag("settings.key.delete")) { Text("删除本机 API key") }
                if (access.message != null) Text(access.message, style = MaterialTheme.typography.bodySmall)
                HorizontalDivider()
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("允许敏感内容", style = MaterialTheme.typography.titleSmall)
                        Text("Sketchy / NSFW · 需主动确认", style = MaterialTheme.typography.bodySmall)
                    }
                    Switch(checked = access.sensitiveEnabled, enabled = !access.busy && (access.verified || access.sensitiveEnabled),
                        onCheckedChange = { enabled ->
                            if (enabled) { consentRevision = access.revision; confirmConsent = true }
                            else action { repository.setSensitiveEnabled(false) }
                        }, modifier = Modifier.testTag("settings.consent"))
                }
                Text("保存或验证密钥不会自动开启敏感访问。关闭授权会立即隐藏敏感图片和详情内容，相关收藏记录保留。更换密钥需要重新确认。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                TextButton(onClick = { openWeb(context, "https://wallhaven.cc/settings/api")?.let(message) }) { Text("前往官方 API key 设置") }
            }
            SettingsSection("连接诊断", "仅检查公开 SFW 端点，报告不含密钥、账户数据、图片链接或原始响应。遇到 429 限流请等待后手动重试。") {
                Button(onClick = {
                    diagnosing = true
                    scope.launch {
                        try { diagnostics = repository.diagnostics() }
                        catch (cancelled: CancellationException) { throw cancelled }
                        catch (failure: Exception) { diagnostics = safeError(failure) }
                        finally { diagnosing = false }
                    }
                }, enabled = !diagnosing, modifier = Modifier.testTag("settings.diagnostics")) {
                    if (diagnosing) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    else Icon(Icons.Outlined.NetworkCheck, null)
                    Spacer(Modifier.width(8.dp)); Text(if (diagnosing) "正在诊断…" else "运行连接诊断")
                }
                diagnostics?.let { report ->
                    SelectionContainer { Text(report, style = MaterialTheme.typography.bodySmall) }
                    TextButton(onClick = {
                        runCatching {
                            context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"; putExtra(Intent.EXTRA_TEXT, report)
                            }, "分享安全诊断报告"))
                        }.onFailure { message("没有可用的分享应用") }
                    }) { Icon(Icons.Outlined.Share, null); Text("分享诊断报告") }
                }
            }
            SettingsSection("使用与隐私") {
                Text("栖壁是独立实现的 Wallhaven 浏览工具，不是官方应用。无内购、广告、统计或账户登录，不向开发者服务器上传个人数据。搜索与图片请求直接发往 Wallhaven 及其官方图片域名，对方会收到网络连接所需信息。")
                Text("收藏、搜索历史、外观和筛选偏好只保存在本机。图片使用缩小预览；保存操作下载原图（最多 50 MiB）。Android 10 及以上写入系统相册，Android 8–9 由你选择文件位置，不申请读取图库或所有文件权限。")
                Text("图片版权归各自权利人。公开可浏览不表示可自由商用，请在使用或转载前确认授权。原站服务与网络可能受地区、账户权限和限流影响，本应用不会绕过限制。")
                TextButton(onClick = { openWeb(context, "https://wallhaven.cc/privacy-policy")?.let(message) }) { Text("Wallhaven 隐私政策") }
                TextButton(onClick = { openWeb(context, "https://wallhaven.cc/terms")?.let(message) }) { Text("Wallhaven 使用条款") }
            }
            Spacer(Modifier.height(12.dp))
        }
    }
    if (confirmConsent) AlertDialog(onDismissRequest = { confirmConsent = false; consentRevision = null },
        title = { Text("确认成年人及当地合法性") },
        text = { Text("仅当你已满 18 岁、已达到所在地法定成年年龄，且当地法律允许访问此类内容时开启。这是本机自我确认，不是真正的年龄验证，也不会绕过 Wallhaven 账户权限。授权会在本机记住，可随时撤销。") },
        confirmButton = { TextButton(onClick = {
            val valid = consentRevision == access.revision && access.hasKey && access.verified
            confirmConsent = false; consentRevision = null
            if (valid) action { repository.setSensitiveEnabled(true) }
            else message("授权状态已改变，请重新确认")
        }) { Text("我已满 18 岁，且当地允许") } },
        dismissButton = { TextButton(onClick = { confirmConsent = false; consentRevision = null }) { Text("取消") } })
    if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false },
        title = { Text("删除本机 API key？") },
        text = { Text("将关闭敏感访问并隐藏相关图片，但保留全部收藏记录。这不会撤销 Wallhaven 账户中的密钥；如有泄露风险，请到官方设置重新生成。") },
        confirmButton = { TextButton(onClick = { confirmDelete = false; action { repository.removeApiKey() } }) {
            Text("删除密钥", color = MaterialTheme.colorScheme.error)
        } }, dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("取消") } })
}
