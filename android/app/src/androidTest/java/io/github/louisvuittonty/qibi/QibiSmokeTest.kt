package io.github.louisvuittonty.qibi

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.view.inputmethod.InputMethodManager
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.text.AnnotatedString
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import java.io.File

/**
 * Runs the actual debug Activity, repository, Compose UI and public SFW HTTP client.
 * No injected content, mock server, generated screenshots or API credentials.
 * Each test establishes its own preferences through the UI; disk state may persist.
 * A credential-bearing emulator is deliberately rejected before any screenshots.
 */
@RunWith(AndroidJUnit4::class)
class QibiSmokeTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val device get() = UiDevice.getInstance(instrumentation)

    @Before
    fun establishGuestLightLatestDefaults() {
        assertEquals("Run the debug variant on a disposable emulator",
            "io.github.louisvuittonty.qibi.debug", instrumentation.targetContext.packageName)
        awaitTag("nav.home")
        setTheme("light")
        // Never enter, save, verify, delete or expose any real or dummy API key.
        assertBlankMaskedKey()
        compose.onNodeWithTag("settings.key.save").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithTag("settings.key.verify").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithTag("settings.key.delete").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithTag("settings.consent").performScrollTo().assertIsOff().assertIsNotEnabled()
        compose.onNodeWithText("尚未保存密钥 · 访客 SFW 模式").assertExists()
        navigate("home")
        compose.onNodeWithTag("home.sort.date_added").performScrollTo().performClick().assertIsSelected()
        compose.onNodeWithTag("home.purity.sfw").performClick().assertIsSelected()
        openFilters()
        compose.onNodeWithText("恢复默认筛选").performScrollTo().performClick()
        compose.onNodeWithTag("filters.apply").performClick()
        compose.onNodeWithTag("filters.apply").assertDoesNotExist()
        assertHome()
    }

    @Test
    fun homeLightAndDarkThemesKeepTheRealFeedUsable() {
        assertHome()
        compose.onNodeWithTag("home.sort.date_added").assertIsSelected()
        capture("home-light", allowPublicImages = true)

        setTheme("dark")
        compose.onNodeWithTag("settings.dark").assertIsSelected()
        compose.onNodeWithTag("settings.light").assertIsNotSelected()
        navigate("home")
        assertHome()
        compose.onNodeWithTag("home.sort.date_added").assertIsSelected()
        capture("home-dark", allowPublicImages = true)
    }

    @Test
    fun toplistOffersAndAppliesAllSevenWireRanges() {
        // Explicit UI contract, rather than iterating production data and missing a removed option.
        val ranges = listOf(
            "1d" to "最近一天", "3d" to "最近三天", "1w" to "最近一周",
            "1M" to "最近一月", "3M" to "最近三月", "6M" to "最近半年", "1y" to "最近一年"
        )
        for ((wire, title) in ranges) {
            compose.onNodeWithTag("home.toplist").performScrollTo().performClick()
            ranges.forEach { (option, _) -> compose.onNodeWithTag("home.range.$option").assertExists() }
            compose.onNodeWithTag("home.range.$wire").performScrollTo().assertIsDisplayed().performClick()
            compose.onNodeWithTag("home.range.$wire").assertDoesNotExist()
            compose.onNodeWithTag("home.toplist").assertIsSelected().assert(hasText(title, substring = true))
            compose.onNodeWithTag("home.sort.date_added").assertIsNotSelected()
            assertHome()
        }
        capture("home-toplist", allowPublicImages = true)
        // Leaving and returning must not silently change the selected ranking range.
        navigate("favorites")
        navigate("home")
        compose.onNodeWithTag("home.toplist").assertIsSelected().assert(hasText("最近一年", substring = true))
    }

    @Test
    fun discoverHasPublicTopicsInBothThemes() {
        navigate("discover")
        assertDiscovery()
        capture("discover-light", allowPublicImages = true)

        setTheme("dark")
        navigate("discover")
        assertDiscovery()
        capture("discover-dark", allowPublicImages = true)
        navigate("home")
        assertHome()
    }

    @Test
    fun filtersCancelDiscardsDraftAndApplyPersistsIt() {
        openFilters()
        compose.onNodeWithText("不限比例").assertIsSelected()
        compose.onNodeWithText("动漫").assertIsSelected()
        compose.onNodeWithText("横屏").performScrollTo().performClick().assertIsSelected()
        compose.onNodeWithText("动漫").performScrollTo().performClick().assertIsNotSelected()
        compose.onNodeWithTag("filters.cancel").performClick()
        compose.onNodeWithTag("filters.apply").assertDoesNotExist()
        assertHome()

        openFilters()
        compose.onNodeWithText("不限比例").assertIsSelected()
        compose.onNodeWithText("横屏").assertIsNotSelected()
        compose.onNodeWithText("动漫").assertIsSelected()
        compose.onNodeWithText("竖屏").performScrollTo().performClick().assertIsSelected()
        compose.onNodeWithText("动漫").performScrollTo().performClick().assertIsNotSelected()
        compose.onNodeWithText("综合").performScrollTo().performClick().assertIsNotSelected()
        // The last selected category cannot be removed.
        compose.onNodeWithText("人物").performScrollTo().performClick().assertIsSelected()
        compose.onNodeWithTag("filters.cancel").assertIsDisplayed()
        compose.onNodeWithTag("filters.apply").assertIsDisplayed()
        capture("filters")
        compose.onNodeWithTag("filters.apply").performClick()
        assertHome()

        // Check the applied state after a complete navigation away, not just the old sheet.
        navigate("favorites")
        navigate("home")
        openFilters()
        compose.onNodeWithText("竖屏").assertIsSelected()
        compose.onNodeWithText("不限比例").assertIsNotSelected()
        compose.onNodeWithText("动漫").assertIsNotSelected()
        compose.onNodeWithText("综合").assertIsNotSelected()
        compose.onNodeWithText("人物").assertIsSelected()
        compose.onNodeWithTag("filters.cancel").performClick()
        assertHome()
    }

    @Test
    fun searchSubmitsTextAndAllowsResultsEmptyErrorOrBoundedLoading() {
        compose.onNodeWithTag("nav.search").performClick()
        awaitTag("search.input")
        compose.onNodeWithTag("search.screen").assertIsDisplayed()
        compose.onNodeWithTag("search.input").performTextReplacement("")
        compose.onNodeWithTag("search.submit").assertIsNotEnabled()
        compose.onNodeWithTag("search.input").performTextReplacement("nature")
        assertEditableText("search.input", "nature")
        compose.onNodeWithTag("search.submit").assertIsEnabled()
        capture("search")

        compose.onNodeWithTag("search.submit").performClick()
        awaitTag("collection.screen")
        compose.onNodeWithTag("collection.screen").assertIsDisplayed()
        compose.onNodeWithText("nature").assertIsDisplayed()
        compose.onNodeWithTag("search.input").assertDoesNotExist()
        compose.onNodeWithTag("nav.home").assertDoesNotExist()
        capture("search-results", allowPublicImages = true)
        // A real public request is allowed, but live Wallhaven availability is NOT a test oracle.
        // Eight seconds is an image opportunity, not an unbounded await of a network response.
        val validFeedState = hasText("暂时无法加载") or hasText("没有壁纸") or
            hasText("已经到底了") or hasContentDescription("壁纸 ", substring = true) or
            hasContentDescription("图片暂时不可用") or
            SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)
        compose.waitUntil(timeoutMillis = 2_000) {
            compose.onAllNodes(validFeedState).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithContentDescription("返回").performClick()
        awaitTag("search.input")
        assertEditableText("search.input", "nature")
        compose.onNodeWithContentDescription("返回").performClick()
        assertHome()
    }

    @Test
    fun favoritesAndSettingsRemainGuestSafeAndNavigable() {
        navigate("favorites")
        compose.onNodeWithTag("favorites.screen").assertIsDisplayed()
        compose.onNodeWithTag("favorites.search").performTextReplacement("qibi-smoke-no-such-favorite")
        assertEditableText("favorites.search", "qibi-smoke-no-such-favorite")
        compose.onNode(hasText("还没有收藏") or hasText("没有符合条件的收藏")).assertIsDisplayed()
        compose.onNodeWithTag("favorites.search").performTextReplacement("")
        hideKeyboard()

        navigate("settings")
        compose.onNodeWithTag("settings.screen").assertIsDisplayed()
        compose.onNodeWithTag("settings.light").performScrollTo().assertIsSelected()
        assertBlankMaskedKey()
        compose.onNodeWithTag("settings.key.save").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithTag("settings.key.verify").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithTag("settings.key.delete").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithTag("settings.consent").performScrollTo().assertIsOff().assertIsNotEnabled()
        // Surface the real scrollable diagnostic control without starting three network checks.
        compose.onNodeWithTag("settings.diagnostics").performScrollTo()
            .assertIsDisplayed().assertIsEnabled().assertHasClickAction()
        assertBlankMaskedKey()
        capture("settings")
        navigate("home")
        assertHome()
    }

    private fun awaitTag(tag: String) {
        compose.waitUntil(timeoutMillis = 10_000) {
            compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()
        }
    }

    private fun navigate(destination: String) {
        // Bottom navigation is used only from base screens. Search/collections use their Back UI.
        compose.onNodeWithTag("nav.$destination").assertIsDisplayed().performClick()
        val screen = when (destination) {
            "home" -> "home.feed"
            "discover" -> "discover.screen"
            "favorites" -> "favorites.screen"
            "settings" -> "settings.screen"
            else -> error("Unknown base destination")
        }
        awaitTag(screen)
        compose.onNodeWithTag(screen).assertIsDisplayed()
    }

    private fun setTheme(theme: String) {
        require(theme == "light" || theme == "dark")
        navigate("settings")
        compose.onNodeWithTag("settings.$theme").performScrollTo().assertIsDisplayed()
            .performClick().assertIsSelected()
    }

    private fun assertHome() {
        awaitTag("home.feed")
        compose.onNodeWithTag("home.screen").assertIsDisplayed()
        compose.onNodeWithTag("home.feed").assertIsDisplayed()
        compose.onNodeWithTag("home.filters").assertHasClickAction()
        compose.onNodeWithTag("home.purity.sfw").assertIsSelected()
        listOf("home", "discover", "favorites", "settings", "search").forEach {
            compose.onNodeWithTag("nav.$it").assertIsDisplayed().assertHasClickAction()
        }
    }

    private fun assertDiscovery() {
        compose.onNodeWithTag("discover.screen").assertIsDisplayed()
        // The first topic is structural and remains present when requests fail/offline/429.
        compose.onNodeWithText("太空").assertIsDisplayed()
        compose.onAllNodesWithText("查看全部").onFirst().assertHasClickAction()
    }

    private fun openFilters() {
        compose.onNodeWithTag("home.filters").performClick()
        awaitTag("filters.apply")
        compose.onNodeWithTag("filters.cancel").assertIsDisplayed()
        compose.onNodeWithTag("filters.apply").assertIsDisplayed()
    }

    private fun assertEditableText(tag: String, expected: String) {
        compose.onNodeWithTag(tag).assert(
            SemanticsMatcher.expectValue(SemanticsProperties.EditableText, AnnotatedString(expected)))
    }

    private fun assertBlankMaskedKey() {
        // This node is composed inside verticalScroll; scroll TO it, not to an absent lazy item.
        compose.onNodeWithTag("settings.key").performScrollTo().assertIsDisplayed()
            .assert(SemanticsMatcher.keyIsDefined(SemanticsProperties.Password))
        assertEditableText("settings.key", "")
    }

    private fun hideKeyboard() {
        // Do not issue an unconditional Back: on an emulator without a visible IME it navigates away.
        val activity = compose.activity
        compose.runOnIdle {
            val input = activity.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            input.hideSoftInputFromWindow(activity.window.decorView.windowToken, 0)
        }
        compose.waitForIdle()
    }

    private fun capture(name: String, allowPublicImages: Boolean = false) {
        require(name.matches(Regex("[a-z0-9-]+")))
        hideKeyboard()
        if (allowPublicImages) {
            // Instrumentation thread only: never block the main thread or wait on network forever.
            SystemClock.sleep(8_000)
        }
        compose.waitForIdle()
        device.waitForIdle(1_000)
        val external = requireNotNull(instrumentation.targetContext.getExternalFilesDir(null)) {
            "Target app external files directory is unavailable"
        }
        val directory = File(external, "screenshots")
        assertTrue("Cannot create the target app screenshot directory", directory.isDirectory || directory.mkdirs())
        val output = File(directory, "$name.png")
        assertTrue("UiDevice failed to capture $name", device.takeScreenshot(output))
        assertTrue("Screenshot file is missing or empty: $name", output.isFile && output.length() > 8)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = instrumentation.targetContext.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, "qibi-smoke-$name.png")
                put(MediaStore.MediaColumns.MIME_TYPE, "image/png")
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/QibiSmoke")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = requireNotNull(resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)) {
                "Cannot publish emulator screenshot $name"
            }
            try {
                resolver.openOutputStream(uri, "w").use { target ->
                    requireNotNull(target) { "Cannot open screenshot destination $name" }.use { sink ->
                        output.inputStream().use { source -> source.copyTo(sink) }
                    }
                }
                val ready = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                check(resolver.update(uri, ready, null, null) == 1) { "Cannot publish screenshot $name" }
            } catch (error: Throwable) {
                resolver.delete(uri, null, null)
                throw error
            }
        }
    }
}
