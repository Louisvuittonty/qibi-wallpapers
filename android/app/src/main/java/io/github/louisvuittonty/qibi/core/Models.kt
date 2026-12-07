package io.github.louisvuittonty.qibi.core

enum class FeedKind(val wire: String, val title: String) {
    RANDOM("random", "随机"), LATEST("date_added", "最新"), HOT("hot", "热门"), TOPLIST("toplist", "排行")
}
enum class TopRange(val wire: String, val title: String) {
    DAY("1d", "最近一天"), THREE_DAYS("3d", "最近三天"), WEEK("1w", "最近一周"),
    MONTH("1M", "最近一月"), THREE_MONTHS("3M", "最近三月"), SIX_MONTHS("6M", "最近半年"), YEAR("1y", "最近一年")
}
enum class SortOrder(val wire: String, val title: String) { DESC("desc", "降序"), ASC("asc", "升序") }
enum class Ratio(val wire: String?, val title: String) {
    ANY(null, "不限比例"), LANDSCAPE("landscape", "横屏"), PORTRAIT("portrait", "竖屏"),
    SQUARE("1x1", "方形"), ULTRAWIDE("21x9", "超宽屏")
}
enum class Purity(val wire: String, val title: String, val sensitive: Boolean) {
    SFW("100", "安全", false), SKETCHY("010", "轻敏感", true), SFW_SKETCHY("110", "安全与轻敏感", true),
    NSFW("001", "敏感", true), ALL("111", "全部", true);
    fun includes(value: String): Boolean = when (value) {
        "sfw" -> wire[0] == '1'
        "sketchy" -> wire[1] == '1'
        "nsfw" -> wire[2] == '1'
        else -> false
    }
}
enum class Appearance { SYSTEM, LIGHT, DARK }
data class Filters(
    val categories: Int = 7, val ratio: Ratio = Ratio.ANY, val minimum: String? = null,
    val purity: Purity = Purity.SFW, val range: TopRange = TopRange.MONTH, val order: SortOrder = SortOrder.DESC
) {
    val categoriesWire: String get() = categories.toString(2).padStart(3, '0')
    fun toggling(bit: Int): Filters {
        if (bit != 1 && bit != 2 && bit != 4) return this
        val next = categories xor bit
        return if (next in 1..7) copy(categories = next) else this
    }
}
data class Wallpaper(
    val id: String, val width: Int = 0, val height: Int = 0, val path: String, val thumb: String,
    val pageUrl: String, val purity: String = "sfw", val category: String = "general",
    val source: String? = null, val tags: List<String> = emptyList()
) {
    val aspectRatio: Float get() = if (width > 0 && height > 0) (width.toFloat() / height).coerceIn(.45f, 2f) else 1f
    val resolution: String get() = if (width > 0 && height > 0) "${width}×${height}" else "未知分辨率"
    val isSfw: Boolean get() = purity == "sfw"
}
data class SearchRequest(
    val query: String = "", val kind: FeedKind = FeedKind.LATEST, val filters: Filters = Filters(),
    val page: Int = 1, val seed: String? = null
)
data class SearchPage(
    val items: List<Wallpaper>, val currentPage: Int, val lastPage: Int, val perPage: Int,
    val total: Int, val seed: String? = null
)
enum class ErrorKind {
    INVALID_PARAMETERS, INVALID_DATA, UNAUTHORIZED, FORBIDDEN, RATE_LIMITED, NETWORK, NOT_FOUND,
    UNSAFE_CONTENT, STORAGE, TOO_LARGE, ACCESS_REQUIRED
}
class QibiException(val kind: ErrorKind, message: String, val retryAfterSeconds: Int? = null) : Exception(message)
data class ActionResult(val success: Boolean, val message: String)
data class AccessState(
    val hasKey: Boolean = false, val verified: Boolean = false, val sensitiveEnabled: Boolean = false,
    val busy: Boolean = false, val message: String? = null, val revision: Long = 0
) {
    val canAccessSensitive: Boolean get() = hasKey && verified && sensitiveEnabled
}
data class Preferences(
    val homeKind: FeedKind = FeedKind.LATEST, val filters: Filters = Filters(),
    val appearance: Appearance = Appearance.SYSTEM, val searchHistory: List<String> = emptyList()
)
data class FeedState(
    val items: List<Wallpaper> = emptyList(), val isLoading: Boolean = false,
    val hasMore: Boolean = false, val error: String? = null
)

internal fun failure(kind: ErrorKind, retry: Int? = null): QibiException = QibiException(kind, when (kind) {
    ErrorKind.INVALID_PARAMETERS -> "参数无效，请检查筛选或输入。"
    ErrorKind.INVALID_DATA -> "服务器数据格式异常，请稍后重试。"
    ErrorKind.UNAUTHORIZED -> "密钥验证失败（401），敏感访问已关闭，请检查或更换密钥。"
    ErrorKind.FORBIDDEN -> "服务器拒绝请求（403）；这不代表密钥无效，请稍后重试。"
    ErrorKind.RATE_LIMITED -> "请求过于频繁，请在 ${retry ?: 60} 秒后手动重试。"
    ErrorKind.NETWORK -> "暂时无法连接服务，请检查网络后重试。"
    ErrorKind.NOT_FOUND -> "该壁纸已被移除或不存在。"
    ErrorKind.UNSAFE_CONTENT -> "返回内容与筛选或当前授权不符，已阻止展示。"
    ErrorKind.STORAGE -> "本机存储不可读或写入失败，原有数据未被覆盖。"
    ErrorKind.TOO_LARGE -> "图片超过 50 MiB 上限，已停止保存。"
    ErrorKind.ACCESS_REQUIRED -> "请先保存并验证密钥，再明确确认开启敏感内容访问。"
}, retry)

internal fun safeMessage(error: Exception): String = (error as? QibiException)?.let { failure(it.kind, it.retryAfterSeconds).message }
    ?: "操作未成功，请稍后重试。"
