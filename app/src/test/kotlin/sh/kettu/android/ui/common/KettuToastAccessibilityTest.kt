package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.io.File

class KettuToastAccessibilityTest {

    @Test
    fun `resolveToastDurationMs preserves default timings when screen reader is off and no longer system timeout is set`() {
        assertEquals(
            TOAST_DEFAULT_DURATION_MS,
            resolveToastDurationMs(hasAction = false, screenReaderEnabled = false, recommendedTimeoutMs = null),
        )
        assertEquals(
            TOAST_ACTION_DURATION_MS,
            resolveToastDurationMs(hasAction = true, screenReaderEnabled = false, recommendedTimeoutMs = null),
        )
        assertEquals(
            TOAST_DEFAULT_DURATION_MS,
            resolveToastDurationMs(hasAction = false, screenReaderEnabled = false, recommendedTimeoutMs = 2_600),
        )
        assertEquals(
            TOAST_ACTION_DURATION_MS,
            resolveToastDurationMs(hasAction = true, screenReaderEnabled = false, recommendedTimeoutMs = 4_500),
        )
        // Smaller or invalid system recommendation must never shrink below the app default.
        assertEquals(
            TOAST_ACTION_DURATION_MS,
            resolveToastDurationMs(hasAction = true, screenReaderEnabled = false, recommendedTimeoutMs = 1_000),
        )
        assertEquals(
            TOAST_DEFAULT_DURATION_MS,
            resolveToastDurationMs(hasAction = false, screenReaderEnabled = false, recommendedTimeoutMs = 0),
        )
    }

    @Test
    fun `resolveToastDurationMs honors longer AccessibilityManager timeout even without screen reader`() {
        assertEquals(
            10_000L,
            resolveToastDurationMs(hasAction = false, screenReaderEnabled = false, recommendedTimeoutMs = 10_000),
        )
        assertEquals(
            30_000L,
            resolveToastDurationMs(hasAction = true, screenReaderEnabled = false, recommendedTimeoutMs = 30_000),
        )
        assertEquals(
            60_000L,
            resolveToastDurationMs(hasAction = true, screenReaderEnabled = false, recommendedTimeoutMs = 60_000),
        )
    }

    @Test
    fun `resolveToastDurationMs guarantees at least 30s for actionable toasts when screen reader is on, including API under 29 fallback`() {
        // Android 10+ where AccessibilityManager still returns the original 4.5s timeout.
        assertEquals(
            TOAST_SCREEN_READER_ACTION_MIN_DURATION_MS,
            resolveToastDurationMs(hasAction = true, screenReaderEnabled = true, recommendedTimeoutMs = 4_500),
        )
        // Android 10+ where user chose an even longer accessibility timeout (60s).
        assertEquals(
            60_000L,
            resolveToastDurationMs(hasAction = true, screenReaderEnabled = true, recommendedTimeoutMs = 60_000),
        )
        // Android 8-9 fallback where getRecommendedTimeoutMillis is unavailable (null).
        assertEquals(
            TOAST_SCREEN_READER_ACTION_MIN_DURATION_MS,
            resolveToastDurationMs(hasAction = true, screenReaderEnabled = true, recommendedTimeoutMs = null),
        )
        assertEquals(
            TOAST_SCREEN_READER_TEXT_MIN_DURATION_MS,
            resolveToastDurationMs(hasAction = false, screenReaderEnabled = true, recommendedTimeoutMs = null),
        )
        assertEquals(
            15_000L,
            resolveToastDurationMs(hasAction = false, screenReaderEnabled = true, recommendedTimeoutMs = 15_000),
        )
    }

    @Test
    fun `KettuToastBar sets polite liveRegion, separates text and action nodes, and gives action 48dp target with Button role`() {
        val controlsFile = locateSourceFile("app/src/main/kotlin/sh/kettu/android/ui/common/KettuControls.kt")
        val source = controlsFile.readText(Charsets.UTF_8)
        val start = source.indexOf("fun KettuToastBar(")
        assertTrue(start >= 0, "Could not find KettuToastBar")
        val end = source.indexOf("\n/** External link confirmation dialog", startIndex = start)
            .takeIf { it > start } ?: source.length
        val fnSource = source.substring(start, end)

        assertTrue(
            fnSource.contains("LiveRegionMode.Polite"),
            "KettuToastBar must announce messages via LiveRegionMode.Polite",
        )
        assertTrue(
            fnSource.contains("contentDescription = toast.message"),
            "KettuToastBar liveRegion node must expose toast.message directly so SelectionContainer never blocks announcement",
        )
        assertTrue(
            fnSource.contains("contentDescription = actionLabel") && fnSource.contains("Role.Button"),
            "KettuToastBar action control must expose its label and Role.Button on a single button node",
        )
        assertTrue(
            fnSource.contains("minWidth = 48.dp, minHeight = 48.dp"),
            "KettuToastBar action control must provide at least a 48.dp touch target",
        )
        assertTrue(
            fnSource.contains(".padding(horizontal = 6.dp, vertical = 2.dp)"),
            "KettuToastBar action visual chip must keep its compact visual sizing",
        )
        val surfaceBlockEnd = fnSource.indexOf("shape = shape,")
        assertTrue(surfaceBlockEnd > 0, "Expected Surface modifier block")
        val surfaceModifiers = fnSource.substring(0, surfaceBlockEnd)
        assertFalse(
            surfaceModifiers.contains(".clickable("),
            "Outer toast Surface must not merge text and action into one outer clickable node",
        )
    }

    @Test
    fun `resolveToastTimeoutMillis queries AccessibilityManager with content flags gated on API 29 and KettuAppRoot uses it`() {
        val controlsSource = locateSourceFile("app/src/main/kotlin/sh/kettu/android/ui/common/KettuControls.kt")
            .readText(Charsets.UTF_8)
        assertTrue(controlsSource.contains("Build.VERSION_CODES.Q"))
        assertTrue(controlsSource.contains("getRecommendedTimeoutMillis"))
        assertTrue(controlsSource.contains("AccessibilityManager.FLAG_CONTENT_CONTROLS"))
        assertTrue(controlsSource.contains("AccessibilityManager.FLAG_CONTENT_TEXT"))

        val rootSource = locateSourceFile("app/src/main/kotlin/sh/kettu/android/ui/main/KettuAppRoot.kt")
            .readText(Charsets.UTF_8)
        assertTrue(
            rootSource.contains("resolveToastTimeoutMillis("),
            "KettuAppRoot must resolve toast auto-dismiss duration via resolveToastTimeoutMillis",
        )
    }

    private fun locateSourceFile(relativeFromRepoRoot: String): File {
        val direct = File(relativeFromRepoRoot)
        if (direct.exists()) return direct
        val fromAppModule = File("..", relativeFromRepoRoot)
        if (fromAppModule.exists()) return fromAppModule
        error("Could not locate $relativeFromRepoRoot from ${File(".").absolutePath}")
    }
}
