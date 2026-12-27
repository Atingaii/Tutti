package cn.sparkon.tutti.ui.common

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.MutableContextWrapper
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color as AndroidColor
import android.view.View
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.core.graphics.createBitmap
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.LocalFileLink
import java.lang.ref.WeakReference
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** Kind of offline-rendered content produced by `assets/render/render.html`. */
internal enum class RichRenderKind {
    INLINE_MATH,
    DISPLAY_MATH,
    MERMAID,
    SVG,
    ;

    val isMath: Boolean
        get() = this == INLINE_MATH || this == DISPLAY_MATH
}

/** Cache key identifying one rendered formula, Mermaid diagram, or SVG graphic. */
internal data class RichRenderKey(
    val kind: RichRenderKind,
    val source: String,
    val dark: Boolean,
    val colorHex: String = "",
    val fontSizeCss: Int = 16,
    val densityBucket: Int = 200,
)

/** Outcome of rendering a [RichRenderKey] in the shared off-screen WebView. */
internal sealed interface RichRenderResult {
    data class Drawn(
        val bitmap: ImageBitmap,
        val widthDp: Float,
        val heightDp: Float,
        val baselineDp: Float,
        val title: String? = null,
    ) : RichRenderResult

    data class Failed(
        val message: String,
        val errorStart: Int = 0,
        val isSyntaxError: Boolean = true,
        val transient: Boolean = false,
    ) : RichRenderResult
}

/** Returns false for transient capture/timeout failures so they fall back to raw source without poisoning the cache. */
internal fun shouldCacheRichRenderResult(result: RichRenderResult): Boolean = when (result) {
    is RichRenderResult.Drawn -> true
    is RichRenderResult.Failed -> !result.transient
}

/**
 * Returns true when a render key already has a durable result (in cache or in a live Compose slot).
 * Transient failures stay unresolved so subsequent acquisitions retry rendering cleanly.
 */
internal fun isRichRenderResultResolved(cached: Boolean, slotValue: RichRenderResult?): Boolean =
    cached || (slotValue != null && shouldCacheRichRenderResult(slotValue))

/** Returns the lowercase hex prefix of the SHA-256 digest of [text] for collision-free slot IDs. */
internal fun sha256HexPrefix(text: String, byteCount: Int = 16): String {
    val digest = MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))
    val count = byteCount.coerceIn(1, digest.size)
    val hex = CharArray(count * 2)
    val digits = "0123456789abcdef"
    for (i in 0 until count) {
        val v = digest[i].toInt() and 0xFF
        hex[i * 2] = digits[v ushr 4]
        hex[i * 2 + 1] = digits[v and 0x0F]
    }
    return String(hex)
}

/** Pixel dimensions and draw scale computed for an off-screen bitmap snapshot. */
internal data class RenderBitmapGeometry(
    val widthDp: Float,
    val heightDp: Float,
    val layoutWidthPx: Int,
    val layoutHeightPx: Int,
    val bitmapWidthPx: Int,
    val bitmapHeightPx: Int,
    val canvasScale: Float,
)

/** Maximum CSS bounding box for a single shelf-packed math batch sheet. */
internal data class MathBatchSheetLimits(
    val maxCssWidth: Int,
    val maxCssHeight: Int,
)

/** Exact physical crop rectangle and dp metrics for one formula on a batch sheet bitmap. */
internal data class MathBatchCropPlan(
    val srcX: Int,
    val srcY: Int,
    val widthPx: Int,
    val heightPx: Int,
    val widthDp: Float,
    val heightDp: Float,
    val baselineDp: Float,
)

internal const val MAX_RENDER_CSS_SIDE = 4096f
internal const val MAX_RENDER_BITMAP_SIDE_PX = 4096
internal const val MAX_RENDER_BITMAP_PIXELS = 4_000_000L
internal const val DEFAULT_VIEWPORT_CSS_SIDE = 800f
internal const val SHRINK_VIEWPORT_THRESHOLD_CSS_SIDE = 1280f

internal const val MAX_MATH_BATCH_ITEMS = 24
internal const val MAX_MATH_BATCH_SIDE_PX = 2400
internal const val MAX_MATH_BATCH_BITMAP_PIXELS = 2_500_000L
internal const val MAX_MATH_BATCH_CSS_WIDTH = 760
internal const val MAX_MATH_BATCH_CSS_HEIGHT = 760

internal const val MAX_MATH_CACHED_RESULTS = 1024
internal const val MAX_MATH_CACHED_BYTES = 24L * 1024L * 1024L
internal const val MAX_DIAGRAM_CACHED_RESULTS = 32
internal const val MAX_DIAGRAM_CACHED_BYTES = 24L * 1024L * 1024L

internal const val RENDER_SENTINEL_WIDTH_CSS = 16f
internal const val RENDER_SENTINEL_HEIGHT_CSS = 8f
internal const val RENDER_STAGE_TOP_CSS = 10f
internal const val RENDER_SENTINEL_MIN_CSS_WIDTH = 24f
internal const val RENDER_SENTINEL_MIN_CSS_HEIGHT = 12f
internal const val RENDER_ASSET_BASE_URL = "file:///android_asset/render/"

private val PURE_SPACING_LATEX_REGEX = Regex(
    """^(?:\s|\\[,;:! ]|\\q?quad|\\enspace|\\thinspace|\\medspace|\\thickspace|\\negthinspace|\\negmedspace|\\negthickspace|\\h?phantom\{[^}]*\}|\\hspace\*?\{[^}]*\}|\\kern\s*[-+]?\d*(?:\.\d+)?[a-z]+)+$""",
)

/**
 * Encodes a monotonic positive [nonce] into a deterministic opaque RGB sentinel color whose
 * channels avoid transparent/black/white and jump by >= 56 per step across 13,800 unique colors.
 */
internal fun encodeRenderSentinelRgb(nonce: Int): Int {
    val n = (nonce and 0x7FFF_FFFF).coerceAtLeast(1)
    val r = 0x20 + (((n * 7) % 23) * 8)
    val g = 0x20 + (((n * 11 + 3) % 24) * 8)
    val b = 0x20 + (((n * 13 + 7) % 25) * 8)
    return (0xFF shl 24) or (r shl 16) or (g shl 8) or b
}

/** Formats an opaque ARGB int as `#RRGGBB` for CSS styling. */
internal fun formatRgbHex(argb: Int): String = String.format(
    Locale.US,
    "#%02X%02X%02X",
    (argb ushr 16) and 0xFF,
    (argb ushr 8) and 0xFF,
    argb and 0xFF,
)

/** Returns true when [actualArgb] is opaque and matches [expectedArgb] within [channelTolerance]. */
internal fun sentinelColorMatches(
    actualArgb: Int,
    expectedArgb: Int,
    channelTolerance: Int = 6,
): Boolean {
    if (((actualArgb ushr 24) and 0xFF) < 250) return false
    val dr = abs(((actualArgb ushr 16) and 0xFF) - ((expectedArgb ushr 16) and 0xFF))
    val dg = abs(((actualArgb ushr 8) and 0xFF) - ((expectedArgb ushr 8) and 0xFF))
    val db = abs((actualArgb and 0xFF) - (expectedArgb and 0xFF))
    return dr <= channelTolerance && dg <= channelTolerance && db <= channelTolerance
}

/** Computes the physical pixel center of `#kettu-sentinel` inside a captured bitmap. */
internal fun computeSentinelSamplePoint(
    pixelRatio: Float,
    canvasScale: Float,
    bitmapWidthPx: Int,
    bitmapHeightPx: Int,
): Pair<Int, Int>? {
    if (bitmapWidthPx <= 0 || bitmapHeightPx <= 0) return null
    val safeRatio = pixelRatio.takeIf { it.isFinite() && it > 0f } ?: 2f
    val safeScale = canvasScale.takeIf { it.isFinite() && it > 0f } ?: 1f
    val pxW = (RENDER_SENTINEL_WIDTH_CSS * safeRatio * safeScale).toInt().coerceAtLeast(1)
    val pxH = (RENDER_SENTINEL_HEIGHT_CSS * safeRatio * safeScale).toInt().coerceAtLeast(1)
    val x = (pxW / 2).coerceIn(0, bitmapWidthPx - 1)
    val y = (pxH / 2).coerceIn(0, bitmapHeightPx - 1)
    return x to y
}

/**
 * Computes the sub-pixel crop removing the top sentinel band from a single-item capture bitmap.
 * Guarantees [MathBatchCropPlan.srcY] never overlaps `#kettu-sentinel`.
 */
internal fun computeSingleStageCrop(
    leftCss: Float,
    topCss: Float,
    widthCss: Float,
    heightCss: Float,
    baselineCss: Float,
    pixelRatio: Float,
    canvasScale: Float,
    captureWidthPx: Int,
    captureHeightPx: Int,
): MathBatchCropPlan? {
    if (
        !leftCss.isFinite() ||
        !topCss.isFinite() ||
        !widthCss.isFinite() ||
        !heightCss.isFinite() ||
        widthCss <= 0f ||
        heightCss <= 0f ||
        captureWidthPx <= 0 ||
        captureHeightPx <= 0
    ) {
        return null
    }
    val safeRatio = pixelRatio.takeIf { it.isFinite() && it > 0f } ?: 2f
    val safeScale = canvasScale.takeIf { it.isFinite() && it > 0f } ?: 1f
    val effectiveScale = safeRatio * safeScale
    val sentinelBottomPx = ceil(RENDER_SENTINEL_HEIGHT_CSS * effectiveScale).toInt()
    val rawSrcX = floor(leftCss * effectiveScale).toInt().coerceIn(0, captureWidthPx - 1)
    val rawSrcY = floor(topCss * effectiveScale).toInt()
    val srcY = max(sentinelBottomPx, rawSrcY).coerceIn(0, captureHeightPx - 1)
    val srcRight = ceil((leftCss + widthCss) * effectiveScale).toInt().coerceIn(rawSrcX + 1, captureWidthPx)
    val srcBottom = ceil((topCss + heightCss) * effectiveScale).toInt().coerceIn(srcY + 1, captureHeightPx)
    val cropW = srcRight - rawSrcX
    val cropH = srcBottom - srcY
    if (cropW <= 0 || cropH <= 0) return null
    val widthDp = cropW.toFloat() / effectiveScale
    val heightDp = cropH.toFloat() / effectiveScale
    val topOffsetDp = (topCss - srcY.toFloat() / effectiveScale).coerceAtLeast(0f)
    val rawBaseline = if (baselineCss.isFinite()) baselineCss + topOffsetDp else heightDp
    return MathBatchCropPlan(
        srcX = rawSrcX,
        srcY = srcY,
        widthPx = cropW,
        heightPx = cropH,
        widthDp = widthDp,
        heightDp = heightDp,
        baselineDp = rawBaseline.coerceIn(0f, heightDp),
    )
}

/**
 * Scans a dense grid across a rendered image to detect any non-transparent pixel without
 * missing thin glyphs like `-` or `.`. Extracted for deterministic JVM testing.
 */
internal fun hasVisiblePixelsInGrid(
    width: Int,
    height: Int,
    getPixel: (x: Int, y: Int) -> Int,
): Boolean {
    if (width <= 0 || height <= 0) return false
    val stepX = max(1, width / 48)
    val stepY = max(1, height / 24)
    var y = 0
    while (y < height) {
        var x = 0
        while (x < width) {
            if ((getPixel(x, y) ushr 24) != 0) return true
            x += stepX
        }
        y += stepY
    }
    return false
}

/** Returns true when [source] should draw at least one visible non-transparent pixel. */
internal fun formulaExpectsVisibleInk(source: String): Boolean {
    val trimmed = source.trim()
    if (trimmed.isEmpty()) return false
    return !PURE_SPACING_LATEX_REGEX.matches(trimmed)
}

/** Allows only bundled `assets/render/` files (without path traversal) and `data:` URIs. */
internal fun isAllowedRenderAssetUrl(url: String?): Boolean {
    if (url.isNullOrBlank()) return false
    if (url.any { it.code < 0x20 || it.code == 0x7F }) return false
    if (url.startsWith("data:")) return true
    if (!url.startsWith(RENDER_ASSET_BASE_URL)) return false
    val tail = url.removePrefix(RENDER_ASSET_BASE_URL)
    if (tail.isEmpty() || '?' in tail || '#' in tail || '\\' in tail) return false
    for (rawSegment in tail.split('/')) {
        if (rawSegment.isEmpty()) return false
        val decoded = LocalFileLink.percentDecode(rawSegment) ?: return false
        if (decoded.isEmpty() || decoded == "." || decoded == ".." || '/' in decoded || '\\' in decoded) {
            return false
        }
    }
    return true
}

/** Returns true when display density changed enough to require recreating the off-screen WebView. */
internal fun shouldRecreateWebViewForDensityChange(
    createdDensity: Float,
    currentDensity: Float,
): Boolean {
    if (!createdDensity.isFinite() || createdDensity <= 0f) return false
    if (!currentDensity.isFinite() || currentDensity <= 0f) return false
    return abs(createdDensity - currentDensity) > 0.01f
}

/** Outcome of validating a captured sheet/formula bitmap against the render sentinel and ink check. */
internal enum class CaptureValidationOutcome {
    VALID,
    STALE_OR_UNPAINTED_SENTINEL,
    BLANK_FORMULA_INK,
}

/** Pure capture-validation rule shared by batch and single-item verification tests. */
internal fun validateCapturedFrame(
    sentinelActualArgb: Int,
    sentinelExpectedArgb: Int,
    expectsVisibleInk: Boolean,
    hasVisibleInk: Boolean,
): CaptureValidationOutcome {
    if (!sentinelColorMatches(sentinelActualArgb, sentinelExpectedArgb)) {
        return CaptureValidationOutcome.STALE_OR_UNPAINTED_SENTINEL
    }
    if (expectsVisibleInk && !hasVisibleInk) {
        return CaptureValidationOutcome.BLANK_FORMULA_INK
    }
    return CaptureValidationOutcome.VALID
}

/** Target pixel bounds for resizing the shared off-screen WebView without clipping wide diagrams. */
internal data class OffscreenViewportPlan(
    val widthPx: Int,
    val heightPx: Int,
    val needsResize: Boolean,
)

/** Computes the steady-state default square side (in physical px) for the off-screen WebView. */
internal fun defaultOffscreenViewportSidePx(
    pixelRatio: Float,
    minSidePx: Int = 960,
): Int {
    val safeRatio = pixelRatio.takeIf { it.isFinite() && it > 0f } ?: 2f
    return max(minSidePx, ceil(DEFAULT_VIEWPORT_CSS_SIDE * safeRatio).toInt())
}

/**
 * Computes target dimensions for the shared off-screen WebView so wide or tall diagrams never
 * clip against a stale smaller viewport while oversized canvases reclaim backing memory.
 */
internal fun computeOffscreenViewportPx(
    currentWidthPx: Int,
    currentHeightPx: Int,
    requiredWidthPx: Int,
    requiredHeightPx: Int,
    pixelRatio: Float,
    minSidePx: Int = 960,
    maxCssSide: Float = MAX_RENDER_CSS_SIDE,
): OffscreenViewportPlan {
    val safeRatio = pixelRatio.takeIf { it.isFinite() && it > 0f } ?: 2f
    val defaultSidePx = defaultOffscreenViewportSidePx(safeRatio, minSidePx)
    val shrinkThresholdPx = max(defaultSidePx, ceil(SHRINK_VIEWPORT_THRESHOLD_CSS_SIDE * safeRatio).toInt())
    val maxSidePx = max(defaultSidePx, ceil(maxCssSide * safeRatio).toInt())
    val targetW = requiredWidthPx.coerceIn(defaultSidePx, maxSidePx)
    val targetH = requiredHeightPx.coerceIn(defaultSidePx, maxSidePx)

    if (currentWidthPx < targetW || currentHeightPx < targetH) {
        return OffscreenViewportPlan(widthPx = targetW, heightPx = targetH, needsResize = true)
    }
    val shrinkLimitW = max((targetW * 1.5f).roundToInt(), shrinkThresholdPx)
    val shrinkLimitH = max((targetH * 1.5f).roundToInt(), shrinkThresholdPx)
    if (currentWidthPx > shrinkLimitW || currentHeightPx > shrinkLimitH) {
        return OffscreenViewportPlan(widthPx = targetW, heightPx = targetH, needsResize = true)
    }
    return OffscreenViewportPlan(widthPx = currentWidthPx, heightPx = currentHeightPx, needsResize = false)
}

/**
 * Computes bounded layout and bitmap dimensions for a rendered `#stage` bounding box so wide
 * multi-subgraph flowcharts stay crisp up to 4096px while capping each bitmap at 4M pixels (~16 MB).
 */
internal fun computeRenderBitmapGeometry(
    cssWidth: Float,
    cssHeight: Float,
    pixelRatio: Float,
    isMath: Boolean = false,
    maxCssSide: Float = MAX_RENDER_CSS_SIDE,
    maxBitmapSidePx: Int = MAX_RENDER_BITMAP_SIDE_PX,
    maxBitmapPixels: Long = MAX_RENDER_BITMAP_PIXELS,
): RenderBitmapGeometry? {
    if (!cssWidth.isFinite() || !cssHeight.isFinite() || cssWidth <= 0f || cssHeight <= 0f) {
        return null
    }
    val safeRatio = pixelRatio.takeIf { it.isFinite() && it > 0f } ?: 2f
    val clampedCssW: Float
    val clampedCssH: Float
    if (isMath) {
        clampedCssW = min(cssWidth, maxCssSide)
        clampedCssH = min(cssHeight, maxCssSide)
    } else {
        val clampScale = min(1f, maxCssSide / max(cssWidth, cssHeight))
        clampedCssW = max(1f, cssWidth * clampScale)
        clampedCssH = max(1f, cssHeight * clampScale)
    }
    val layoutW = ceil(clampedCssW * safeRatio).toInt().coerceAtLeast(1)
    val layoutH = ceil(clampedCssH * safeRatio).toInt().coerceAtLeast(1)
    val maxSide = max(layoutW, layoutH)
    val sideScale = if (maxSide > maxBitmapSidePx) {
        maxBitmapSidePx.toFloat() / maxSide.toFloat()
    } else {
        1f
    }
    val totalPixels = layoutW.toLong() * layoutH.toLong()
    val areaScale = if (maxBitmapPixels > 0L && totalPixels > maxBitmapPixels) {
        sqrt(maxBitmapPixels.toDouble() / totalPixels.toDouble()).toFloat()
    } else {
        1f
    }
    val canvasScale = min(1f, min(sideScale, areaScale)).coerceAtLeast(0.05f)
    val bmpW = if (canvasScale < 1f) {
        floor(layoutW * canvasScale).toInt().coerceIn(1, maxBitmapSidePx)
    } else {
        layoutW.coerceIn(1, maxBitmapSidePx)
    }
    val bmpH = if (canvasScale < 1f) {
        floor(layoutH * canvasScale).toInt().coerceIn(1, maxBitmapSidePx)
    } else {
        layoutH.coerceIn(1, maxBitmapSidePx)
    }
    return RenderBitmapGeometry(
        widthDp = clampedCssW,
        heightDp = clampedCssH,
        layoutWidthPx = layoutW,
        layoutHeightPx = layoutH,
        bitmapWidthPx = bmpW,
        bitmapHeightPx = bmpH,
        canvasScale = canvasScale,
    )
}

/**
 * Computes bounded CSS dimensions for one shelf-packed math batch sheet so the batch always fits
 * inside the existing WebView viewport without resizing and keeps the temporary capture bitmap
 * crisp at 1:1 device pixels within [maxBatchPixels].
 */
internal fun computeMathBatchSheetLimits(
    viewportWidthPx: Int,
    viewportHeightPx: Int,
    pixelRatio: Float,
    maxBatchSidePx: Int = MAX_MATH_BATCH_SIDE_PX,
    maxBatchPixels: Long = MAX_MATH_BATCH_BITMAP_PIXELS,
): MathBatchSheetLimits {
    val safeRatio = pixelRatio.takeIf { it.isFinite() && it > 0f } ?: 2f
    val viewportCssW = floor(viewportWidthPx.coerceAtLeast(1) / safeRatio).toInt() - 8
    val viewportCssH = floor(viewportHeightPx.coerceAtLeast(1) / safeRatio).toInt() - 8
    val sideCapCss = floor(maxBatchSidePx / safeRatio).toInt().coerceAtLeast(160)
    val maxCssW = min(MAX_MATH_BATCH_CSS_WIDTH, min(viewportCssW, sideCapCss)).coerceAtLeast(160)
    val areaCapCssH = floor(
        maxBatchPixels.toDouble() / (maxCssW.toDouble() * safeRatio * safeRatio),
    ).toInt().coerceAtLeast(160)
    val maxCssH = min(MAX_MATH_BATCH_CSS_HEIGHT, min(viewportCssH, min(sideCapCss, areaCapCssH)))
        .coerceAtLeast(160)
    return MathBatchSheetLimits(maxCssWidth = maxCssW, maxCssHeight = maxCssH)
}

/**
 * Computes the sub-pixel-safe crop rectangle and baseline-adjusted dp size for one formula
 * rendered inside a batch sheet bitmap.
 */
internal fun computeMathBatchCrop(
    leftCss: Float,
    topCss: Float,
    widthCss: Float,
    heightCss: Float,
    baselineCss: Float,
    pixelRatio: Float,
    sheetWidthPx: Int,
    sheetHeightPx: Int,
): MathBatchCropPlan? {
    if (
        !leftCss.isFinite() ||
        !topCss.isFinite() ||
        !widthCss.isFinite() ||
        !heightCss.isFinite() ||
        widthCss <= 0f ||
        heightCss <= 0f ||
        sheetWidthPx <= 0 ||
        sheetHeightPx <= 0
    ) {
        return null
    }
    val safeRatio = pixelRatio.takeIf { it.isFinite() && it > 0f } ?: 2f
    val srcX = floor(leftCss * safeRatio).toInt().coerceIn(0, sheetWidthPx - 1)
    val srcY = floor(topCss * safeRatio).toInt().coerceIn(0, sheetHeightPx - 1)
    val srcRight = ceil((leftCss + widthCss) * safeRatio).toInt().coerceIn(srcX + 1, sheetWidthPx)
    val srcBottom = ceil((topCss + heightCss) * safeRatio).toInt().coerceIn(srcY + 1, sheetHeightPx)
    val cropW = srcRight - srcX
    val cropH = srcBottom - srcY
    if (cropW <= 0 || cropH <= 0) return null
    val widthDp = cropW.toFloat() / safeRatio
    val heightDp = cropH.toFloat() / safeRatio
    val topOffsetDp = (topCss - srcY.toFloat() / safeRatio).coerceAtLeast(0f)
    val rawBaseline = if (baselineCss.isFinite()) baselineCss + topOffsetDp else heightDp
    return MathBatchCropPlan(
        srcX = srcX,
        srcY = srcY,
        widthPx = cropW,
        heightPx = cropH,
        widthDp = widthDp,
        heightDp = heightDp,
        baselineDp = rawBaseline.coerceIn(0f, heightDp),
    )
}

/**
 * Returns true when an extra `kettuWaitForPaint` round-trip is required to synchronize a resized
 * or not-yet-propagated off-screen WebView viewport before snapshotting.
 */
internal fun shouldWaitForViewportPaint(
    viewportResized: Boolean,
    reportedViewportWidthCss: Float,
    reportedViewportHeightCss: Float,
    requiredCssWidth: Float,
    requiredCssHeight: Float,
): Boolean {
    if (viewportResized) return true
    if (!reportedViewportWidthCss.isFinite() || !reportedViewportHeightCss.isFinite()) return true
    if (reportedViewportWidthCss <= 0f || reportedViewportHeightCss <= 0f) return true
    return reportedViewportWidthCss < requiredCssWidth - 1f ||
        reportedViewportHeightCss < requiredCssHeight - 1f
}

/** Serializes a batch of math [RichRenderKey]s into a `window.kettuMathBatch(...)` invocation. */
internal fun buildMathBatchInvocation(
    keys: List<RichRenderKey>,
    limits: MathBatchSheetLimits,
    sentinelHex: String? = null,
): String = buildString(keys.size * 64 + 80) {
    append("window.kettuMathBatch([")
    keys.forEachIndexed { index, key ->
        if (index > 0) append(',')
        append("{\"t\":")
        append(toJsStringLiteral(key.source))
        append(",\"d\":")
        append(if (key.kind == RichRenderKind.DISPLAY_MATH) "true" else "false")
        append(",\"c\":")
        append(toJsStringLiteral(key.colorHex))
        append(",\"s\":")
        append(key.fontSizeCss)
        append('}')
    }
    append("],")
    append(limits.maxCssWidth)
    append(',')
    append(limits.maxCssHeight)
    if (!sentinelHex.isNullOrBlank()) {
        append(',')
        append(toJsStringLiteral(sentinelHex))
    }
    append(')')
}

/** Escapes a Kotlin string into a valid double-quoted JavaScript string literal. */
internal fun toJsStringLiteral(value: String): String = buildString(value.length + 2) {
    append('"')
    for (ch in value) {
        when (ch) {
            '\\' -> append("\\\\")
            '"' -> append("\\\"")
            '\n' -> append("\\n")
            '\r' -> append("\\r")
            '\t' -> append("\\t")
            '\b' -> append("\\b")
            '\u000C' -> append("\\f")
            '\u2028' -> append("\\u2028")
            '\u2029' -> append("\\u2029")
            else -> if (ch.code < 0x20) {
                append(String.format(Locale.US, "\\u%04x", ch.code))
            } else {
                append(ch)
            }
        }
    }
    append('"')
}

/** Converts a Compose [Color] into an opaque `#RRGGBB` hex string blended over the card ground. */
internal fun colorToRgbHex(color: Color, dark: Boolean): String {
    val argb = color.toArgb()
    val alpha = ((argb ushr 24) and 0xFF) / 255f
    val ground = if (dark) 0x21 / 255f else 1f
    fun blend(channel: Int): Int {
        val c = (channel and 0xFF) / 255f
        return ((c * alpha + ground * (1f - alpha)) * 255f).roundToInt().coerceIn(0, 255)
    }
    return String.format(Locale.US, "#%02X%02X%02X", blend(argb ushr 16), blend(argb ushr 8), blend(argb))
}

/** Soft semantic Mermaid theme variables aligned with desktop and iOS in light and dark appearance. */
internal fun diagramThemeVariables(dark: Boolean): Map<String, String> {
    val surface = if (dark) "#141416" else "#FFFFFF"
    val text = if (dark) "#E9E9EA" else "#1F1F1F"
    val nodeBg = if (dark) "#202026" else "#FFFFFF"
    val nodeBorder = if (dark) "#34363F" else "#D5DAE3"
    val primaryBg = if (dark) "#1B2538" else "#EEF4FE"
    val primaryBorder = if (dark) "#324D78" else "#ADC9F7"
    val primaryInk = if (dark) "#9BC0FB" else "#164999"
    val clusterBg = if (dark) "#1A1B20" else "#F7F8FA"
    val edge = if (dark) "#626977" else "#9CA5B4"
    return linkedMapOf(
        "background" to surface,
        "mainBkg" to nodeBg,
        "primaryColor" to primaryBg,
        "secondaryColor" to nodeBg,
        "tertiaryColor" to clusterBg,
        "primaryBorderColor" to primaryBorder,
        "secondaryBorderColor" to nodeBorder,
        "tertiaryBorderColor" to nodeBorder,
        "nodeBorder" to nodeBorder,
        "clusterBkg" to clusterBg,
        "clusterBorder" to nodeBorder,
        "primaryTextColor" to primaryInk,
        "secondaryTextColor" to text,
        "tertiaryTextColor" to text,
        "textColor" to text,
        "titleColor" to text,
        "edgeLabelBackground" to surface,
        "lineColor" to edge,
        "fontFamily" to "Roboto, system-ui, sans-serif",
        "fontSize" to "13px",
    )
}

/**
 * Access-ordered bounded LRU cache supporting both entry-count and byte-weight caps.
 * Extracted for deterministic JVM unit testing.
 */
internal class RichRenderLruCache<K, V>(
    private val maxEntries: Int,
    private val maxBytes: Long = Long.MAX_VALUE,
    private val sizeOf: (V) -> Long = { 0L },
) {
    private val map = LinkedHashMap<K, V>(maxEntries.coerceAtLeast(1), 0.75f, true)
    private val entryBytes = HashMap<K, Long>()

    var totalBytes: Long = 0L
        private set

    fun get(key: K): V? = map[key]

    fun contains(key: K): Boolean = map.containsKey(key)

    /** Inserts or updates [key] -> [value] and returns any keys evicted to stay within budget. */
    fun put(key: K, value: V): List<K> {
        val bytes = sizeOf(value).coerceAtLeast(0L)
        entryBytes.remove(key)?.let { previous ->
            totalBytes = (totalBytes - previous).coerceAtLeast(0L)
        }
        map[key] = value
        entryBytes[key] = bytes
        totalBytes += bytes

        return trimTo(maxEntries.coerceAtLeast(1), maxBytes, keepNewest = true)
    }

    fun trimTo(entryLimit: Int, byteLimit: Long, keepNewest: Boolean = false): List<K> {
        if (map.size <= entryLimit && totalBytes <= byteLimit) return emptyList()
        val evicted = ArrayList<K>()
        val iter = map.entries.iterator()
        while (iter.hasNext() && (map.size > entryLimit || totalBytes > byteLimit)) {
            if (keepNewest && map.size == 1) break
            val oldest = iter.next().key
            iter.remove()
            entryBytes.remove(oldest)?.let { removedBytes ->
                totalBytes = (totalBytes - removedBytes).coerceAtLeast(0L)
            }
            evicted.add(oldest)
        }
        return evicted
    }

    val size: Int get() = map.size
}

/** Estimates native pixel memory footprint of a [RichRenderResult] in bytes. */
internal fun estimateRichRenderResultBytes(result: RichRenderResult): Long = when (result) {
    is RichRenderResult.Drawn ->
        result.bitmap.width.toLong().coerceAtLeast(1L) *
            result.bitmap.height.toLong().coerceAtLeast(1L) * 4L
    is RichRenderResult.Failed -> 256L
}

/**
 * Two-tier LRU store that isolates formula caches from large Mermaid/SVG diagrams so a few large
 * diagrams never evict hundreds of tiny math bitmaps in formula-heavy threads.
 */
internal class RichRenderCacheStore(
    maxMathEntries: Int = MAX_MATH_CACHED_RESULTS,
    maxMathBytes: Long = MAX_MATH_CACHED_BYTES,
    maxDiagramEntries: Int = MAX_DIAGRAM_CACHED_RESULTS,
    maxDiagramBytes: Long = MAX_DIAGRAM_CACHED_BYTES,
    sizeOf: (RichRenderResult) -> Long = ::estimateRichRenderResultBytes,
) {
    private val mathCache = RichRenderLruCache<RichRenderKey, RichRenderResult>(
        maxEntries = maxMathEntries,
        maxBytes = maxMathBytes,
        sizeOf = sizeOf,
    )
    private val diagramCache = RichRenderLruCache<RichRenderKey, RichRenderResult>(
        maxEntries = maxDiagramEntries,
        maxBytes = maxDiagramBytes,
        sizeOf = sizeOf,
    )

    private fun poolFor(key: RichRenderKey): RichRenderLruCache<RichRenderKey, RichRenderResult> =
        if (key.kind.isMath) mathCache else diagramCache

    /** Looks up [key] and promotes it to most-recently-used on hit. */
    fun get(key: RichRenderKey): RichRenderResult? = poolFor(key).get(key)

    fun contains(key: RichRenderKey): Boolean = poolFor(key).contains(key)

    fun put(key: RichRenderKey, value: RichRenderResult): List<RichRenderKey> =
        poolFor(key).put(key, value)

    // Keep at most the previous background budget of 24 items and 8 MiB across both pools.
    fun trimMemory(aggressive: Boolean) {
        val bytes = if (aggressive) 0L else 4L * 1024 * 1024
        mathCache.trimTo(if (aggressive) 0 else 20, bytes)
        diagramCache.trimTo(if (aggressive) 0 else 4, bytes)
    }

    val mathSize: Int get() = mathCache.size
    val mathBytes: Long get() = mathCache.totalBytes
    val diagramSize: Int get() = diagramCache.size
    val diagramBytes: Long get() = diagramCache.totalBytes
}

/** Next unit of work dispatched to the off-screen WebView worker. */
internal sealed interface RichRenderWork {
    data class Single(val key: RichRenderKey) : RichRenderWork
    data class MathBatch(val keys: List<RichRenderKey>) : RichRenderWork
}

/**
 * Demand-aware scheduling queue for [RichBlockRenderer].
 *
 * Coalesces consecutive math formulas into bounded batches, drops formulas whose composables
 * already scrolled off-screen before rendering starts, deduplicates in-flight items, and routes
 * oversized formulas back to the dedicated single-item path.
 */
internal class RichRenderQueue {
    private val activeRefs = HashMap<RichRenderKey, Int>()
    private val untrackedKeys = HashSet<RichRenderKey>()
    private val pending = ArrayDeque<RichRenderKey>()
    private val queuedKeys = HashSet<RichRenderKey>()
    private val inFlightKeys = HashSet<RichRenderKey>()
    private val oversizedMathKeys = HashSet<RichRenderKey>()

    /** Registers active on-screen demand for [key] and enqueues it if not yet resolved/queued. */
    fun acquire(key: RichRenderKey, isResolved: Boolean): Boolean {
        activeRefs[key] = (activeRefs[key] ?: 0) + 1
        if (isResolved || key in inFlightKeys) return false
        if (queuedKeys.add(key)) {
            pending.addLast(key)
            return true
        }
        return false
    }

    /** Registers active on-screen demand for every key in [keys]. Returns true if any were enqueued. */
    fun acquireAll(keys: Collection<RichRenderKey>, isResolved: (RichRenderKey) -> Boolean): Boolean {
        var added = false
        for (key in keys) {
            if (acquire(key, isResolved(key))) {
                added = true
            }
        }
        return added
    }

    /** Decrements active on-screen demand for [key] without mutating queue order synchronously. */
    fun release(key: RichRenderKey) {
        val current = activeRefs[key] ?: return
        if (current <= 1) {
            activeRefs.remove(key)
        } else {
            activeRefs[key] = current - 1
        }
    }

    fun releaseAll(keys: Collection<RichRenderKey>) {
        for (key in keys) {
            release(key)
        }
    }

    /** Enqueues a one-shot request without composable lifecycle tracking. */
    fun requestUntracked(key: RichRenderKey, isResolved: Boolean): Boolean {
        if (isResolved || key in inFlightKeys) return false
        untrackedKeys.add(key)
        if (queuedKeys.add(key)) {
            pending.addLast(key)
            return true
        }
        return false
    }

    fun isDemanded(key: RichRenderKey): Boolean =
        (activeRefs[key] ?: 0) > 0 || key in untrackedKeys

    fun hasPending(): Boolean = pending.isNotEmpty()

    /**
     * Polls the next work item: either a single non-math / oversized item or a batch of up to
     * [maxMathBatchSize] consecutive demanded math keys. Stale off-screen or already-resolved keys
     * are discarded before batching.
     */
    fun pollNextWork(
        maxMathBatchSize: Int = MAX_MATH_BATCH_ITEMS,
        isResolved: (RichRenderKey) -> Boolean,
    ): RichRenderWork? {
        while (pending.isNotEmpty()) {
            val head = pending.first()
            if (isResolved(head) || !isDemanded(head)) {
                pending.removeFirst()
                queuedKeys.remove(head)
                untrackedKeys.remove(head)
                oversizedMathKeys.remove(head)
                continue
            }
            break
        }
        if (pending.isEmpty()) return null

        val first = pending.first()
        if (!first.kind.isMath || first in oversizedMathKeys) {
            pending.removeFirst()
            queuedKeys.remove(first)
            oversizedMathKeys.remove(first)
            inFlightKeys.add(first)
            return RichRenderWork.Single(first)
        }

        val limit = maxMathBatchSize.coerceAtLeast(1)
        val batch = ArrayList<RichRenderKey>(min(limit, pending.size))
        while (pending.isNotEmpty() && batch.size < limit) {
            val candidate = pending.first()
            if (isResolved(candidate) || !isDemanded(candidate)) {
                pending.removeFirst()
                queuedKeys.remove(candidate)
                untrackedKeys.remove(candidate)
                oversizedMathKeys.remove(candidate)
                continue
            }
            if (!candidate.kind.isMath || candidate in oversizedMathKeys) {
                break
            }
            pending.removeFirst()
            queuedKeys.remove(candidate)
            inFlightKeys.add(candidate)
            batch.add(candidate)
        }

        return when (batch.size) {
            0 -> null
            1 -> RichRenderWork.Single(batch[0])
            else -> RichRenderWork.MathBatch(batch)
        }
    }

    /** Marks [keys] as no longer in-flight and clears any one-shot untracked demand for them. */
    fun completeWork(keys: Collection<RichRenderKey>) {
        for (key in keys) {
            inFlightKeys.remove(key)
            untrackedKeys.remove(key)
            oversizedMathKeys.remove(key)
        }
    }

    /**
     * Re-queues in-flight [keys] that were deferred by a batch sheet back to the front of the
     * queue (preserving their original order) if they are still demanded.
     */
    fun requeueDeferred(keys: List<RichRenderKey>, markOversized: Boolean = false) {
        for (i in keys.lastIndex downTo 0) {
            val key = keys[i]
            inFlightKeys.remove(key)
            if (!isDemanded(key)) {
                untrackedKeys.remove(key)
                oversizedMathKeys.remove(key)
                continue
            }
            if (markOversized) {
                oversizedMathKeys.add(key)
            }
            if (queuedKeys.add(key)) {
                pending.addFirst(key)
            }
        }
    }
}

/**
 * Shared off-screen renderer for inline maths, display maths, Mermaid diagrams, and SVG blocks.
 *
 * Uses the bundled offline `assets/render/render.html` (KaTeX + Mermaid) in a single hidden
 * software-backed WebView, batches consecutive LaTeX formulas onto one shelf-packed off-screen
 * sheet per WebView draw cycle, caches bitmaps in a tiered byte-weighted LRU, and publishes
 * updates through per-key Compose state slots so unrelated paragraphs never recompose.
 */
// Process-wide off-screen WebView uses a MutableContextWrapper that resets to applicationContext on
// detach, so no Activity instance is ever retained across its lifecycle.
@SuppressLint("StaticFieldLeak")
internal object RichBlockRenderer {
    private const val RENDER_ASSET_URL = "file:///android_asset/render/render.html"
    private const val BRIDGE_NAME = "KettuRenderHost"
    private const val JS_TIMEOUT_MS = 10_000L
    private const val VIEWPORT_SYNC_TIMEOUT_MS = 3_000L
    private const val VISUAL_STATE_TIMEOUT_MS = 300L
    private const val MIN_STAGE_LAYOUT_PX = 960
    private const val SLOT_PRUNE_THRESHOLD = 256
    private const val SLOT_PRUNE_INTERVAL = 64
    private val SENTINEL_RETRY_DELAYS_MS = longArrayOf(24L, 48L, 96L, 160L)

    // Non-immediate Main dispatcher lets sibling composables in the same Compose commit finish
    // enqueueing all visible formulas before the worker pops its first batch.
    private val workerScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val bridgeScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val json = Json { ignoreUnknownKeys = true }
    private val nextRequestId = AtomicInteger(1)
    private val nextRenderNonce = AtomicInteger(1)

    private val cacheStore = RichRenderCacheStore()
    private val renderQueue = RichRenderQueue()
    private val slots = HashMap<RichRenderKey, WeakReference<MutableState<RichRenderResult?>>>()
    private var slotInsertCount = 0

    private var working = false
    private var latestContextRef: WeakReference<Context>? = null

    private var webView: WebView? = null
    private var webViewDensity: Float = 0f
    private var contextWrapper: MutableContextWrapper? = null
    private var attachedHost: WeakReference<ViewGroup>? = null
    private var pageReady = false
    private var pageLoadDeferred: CompletableDeferred<Boolean>? = null
    private var activeJsRequestId = -1
    private var activeJsDeferred: CompletableDeferred<String?>? = null

    /**
     * Returns a per-key Compose [State] slot initialized from the LRU cache. Reading `.value` on
     * this slot subscribes Compose ONLY to [key], preventing unrelated renders from recomposing
     * other paragraphs or cards.
     */
    fun slotFor(key: RichRenderKey): State<RichRenderResult?> {
        val existing = slots[key]?.get()
        if (existing != null) {
            val cached = cacheStore.get(key)
            if (cached != null && (existing.value == null || !shouldCacheRichRenderResult(existing.value!!))) {
                existing.value = cached
            }
            return existing
        }
        val state = mutableStateOf(cacheStore.get(key))
        slots[key] = WeakReference(state)
        slotInsertCount++
        if (slots.size > SLOT_PRUNE_THRESHOLD && slotInsertCount % SLOT_PRUNE_INTERVAL == 0) {
            pruneClearedSlots()
        }
        return state
    }

    /** Returns the current rendered result for [key], subscribing only to [key]'s state slot. */
    fun peek(key: RichRenderKey): RichRenderResult? = slotFor(key).value

    /** Registers active on-screen demand for [key] and schedules rendering if not cached. */
    fun acquire(context: Context, key: RichRenderKey) {
        rememberContext(context)
        if (renderQueue.acquire(key, isAlreadyResolved(key))) {
            scheduleDrain()
        }
    }

    /** Registers active on-screen demand for all [keys] in one call and schedules rendering. */
    fun acquireAll(context: Context, keys: List<RichRenderKey>) {
        if (keys.isEmpty()) return
        rememberContext(context)
        if (renderQueue.acquireAll(keys, ::isAlreadyResolved)) {
            scheduleDrain()
        }
    }

    /** Releases active on-screen demand for [key] when its composable leaves composition. */
    fun release(key: RichRenderKey) {
        renderQueue.release(key)
    }

    /** Releases active on-screen demand for all [keys] when their composable leaves composition. */
    fun releaseAll(keys: List<RichRenderKey>) {
        if (keys.isEmpty()) return
        renderQueue.releaseAll(keys)
    }

    fun trimMemory(aggressive: Boolean) {
        workerScope.launch {
            cacheStore.trimMemory(aggressive)
            pruneClearedSlots()
            shrinkWebViewToDefaultIfNeeded()
        }
    }

    /** Schedules one-shot off-screen rendering for [key] without composable lifecycle tracking. */
    fun request(context: Context, key: RichRenderKey) {
        rememberContext(context)
        if (renderQueue.requestUntracked(key, isAlreadyResolved(key))) {
            scheduleDrain()
        }
    }

    private fun isAlreadyResolved(key: RichRenderKey): Boolean =
        isRichRenderResultResolved(
            cached = cacheStore.contains(key),
            slotValue = slots[key]?.get()?.value,
        )

    private fun rememberContext(context: Context) {
        val current = latestContextRef?.get()
        if (context.findActivity() != null || current == null || current.findActivity() == null) {
            latestContextRef = WeakReference(context)
        }
    }

    private fun resolveContext(): Context? =
        latestContextRef?.get() ?: contextWrapper?.baseContext

    private fun pruneClearedSlots() {
        val iter = slots.entries.iterator()
        while (iter.hasNext()) {
            if (iter.next().value.get() == null) {
                iter.remove()
            }
        }
    }

    private fun scheduleDrain() {
        if (working) return
        working = true
        workerScope.launch {
            try {
                while (true) {
                    val work = renderQueue.pollNextWork(
                        maxMathBatchSize = MAX_MATH_BATCH_ITEMS,
                        isResolved = ::isAlreadyResolved,
                    ) ?: break
                    val ctx = resolveContext()
                    if (ctx == null) {
                        when (work) {
                            is RichRenderWork.Single -> renderQueue.completeWork(listOf(work.key))
                            is RichRenderWork.MathBatch -> renderQueue.completeWork(work.keys)
                        }
                        continue
                    }
                    when (work) {
                        is RichRenderWork.Single -> {
                            val rendered = renderOne(ctx, work.key)
                            renderQueue.completeWork(listOf(work.key))
                            if (rendered != null) {
                                publishResults(mapOf(work.key to rendered))
                            }
                        }
                        is RichRenderWork.MathBatch -> {
                            when (val outcome = renderMathBatch(ctx, work.keys)) {
                                BatchRenderOutcome.Aborted -> {
                                    renderQueue.completeWork(work.keys)
                                    break
                                }
                                BatchRenderOutcome.FallbackSingle -> {
                                    val first = work.keys.first()
                                    val tail = work.keys.drop(1)
                                    if (tail.isNotEmpty()) {
                                        renderQueue.requeueDeferred(tail, markOversized = false)
                                    }
                                    renderQueue.requeueDeferred(listOf(first), markOversized = true)
                                }
                                is BatchRenderOutcome.Resolved -> {
                                    val deferredSet = HashSet<RichRenderKey>(
                                        outcome.deferredOverflow.size + outcome.deferredOversized.size,
                                    )
                                    deferredSet.addAll(outcome.deferredOverflow)
                                    deferredSet.addAll(outcome.deferredOversized)
                                    val finished = work.keys.filter { it !in deferredSet }
                                    if (finished.isNotEmpty()) {
                                        renderQueue.completeWork(finished)
                                    }
                                    if (outcome.results.isNotEmpty()) {
                                        publishResults(outcome.results)
                                    }
                                    if (
                                        outcome.results.isEmpty() &&
                                        outcome.deferredOversized.isEmpty() &&
                                        outcome.deferredOverflow.isNotEmpty()
                                    ) {
                                        // Guarantee forward progress if every item overflowed the sheet.
                                        val firstOverflow = outcome.deferredOverflow.first()
                                        val remaining = outcome.deferredOverflow.drop(1)
                                        if (remaining.isNotEmpty()) {
                                            renderQueue.requeueDeferred(remaining, markOversized = false)
                                        }
                                        renderQueue.requeueDeferred(listOf(firstOverflow), markOversized = true)
                                    } else {
                                        if (outcome.deferredOverflow.isNotEmpty()) {
                                            renderQueue.requeueDeferred(outcome.deferredOverflow, markOversized = false)
                                        }
                                        if (outcome.deferredOversized.isNotEmpty()) {
                                            renderQueue.requeueDeferred(outcome.deferredOversized, markOversized = true)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } finally {
                working = false
                if (renderQueue.hasPending()) {
                    scheduleDrain()
                } else {
                    shrinkWebViewToDefaultIfNeeded()
                }
            }
        }
    }

    private fun publishResults(rendered: Map<RichRenderKey, RichRenderResult>) {
        if (rendered.isEmpty()) return
        for ((key, result) in rendered) {
            if (shouldCacheRichRenderResult(result)) {
                cacheStore.put(key, result)
            }
        }
        if (rendered.size == 1) {
            val entry = rendered.entries.first()
            slots[entry.key]?.get()?.value = entry.value
            return
        }
        // Apply all completed slots in a batch inside a single Compose snapshot so paragraphs with
        // multiple formulas recompose once instead of once per formula.
        Snapshot.withMutableSnapshot {
            for ((key, result) in rendered) {
                slots[key]?.get()?.value = result
            }
        }
    }

    private data class BatchDrawnItemSpec(
        val key: RichRenderKey,
        val leftCss: Float,
        val topCss: Float,
        val widthCss: Float,
        val heightCss: Float,
        val baselineCss: Float,
    )

    private sealed interface BatchRenderOutcome {
        data object Aborted : BatchRenderOutcome
        data object FallbackSingle : BatchRenderOutcome
        data class Resolved(
            val results: Map<RichRenderKey, RichRenderResult>,
            val deferredOverflow: List<RichRenderKey> = emptyList(),
            val deferredOversized: List<RichRenderKey> = emptyList(),
        ) : BatchRenderOutcome
    }

    private suspend fun renderMathBatch(
        context: Context,
        keys: List<RichRenderKey>,
    ): BatchRenderOutcome {
        val view = ensurePreparedWebView(context) ?: return BatchRenderOutcome.Aborted
        val density = context.resources.displayMetrics.density.takeIf { it > 0f } ?: 2f
        val defaultSidePx = defaultOffscreenViewportSidePx(density, MIN_STAGE_LAYOUT_PX)
        if (view.width < defaultSidePx || view.height < defaultSidePx) {
            layoutWebView(view, max(view.width, defaultSidePx), max(view.height, defaultSidePx))
        }
        resetScrollIfNeeded(view)

        val limits = computeMathBatchSheetLimits(
            viewportWidthPx = view.width,
            viewportHeightPx = view.height,
            pixelRatio = density,
        )
        val expectedSentinel = encodeRenderSentinelRgb(nextRenderNonce.getAndIncrement())
        val sentinelHex = formatRgbHex(expectedSentinel)
        val jsInvocation = buildMathBatchInvocation(keys, limits, sentinelHex)
        val rawResponse = evaluateRenderAsync(
            view = view,
            callExpression = jsInvocation,
            waitAnimationFrames = 1,
        ) ?: return BatchRenderOutcome.Resolved(
            results = keys.associateWith {
                RichRenderResult.Failed(
                    message = KettuStrings.t("Render timed out"),
                    isSyntaxError = false,
                    transient = true,
                )
            },
        )

        val parsed = runCatching { json.parseToJsonElement(rawResponse) as? JsonObject }.getOrNull()
            ?: return BatchRenderOutcome.FallbackSingle
        if (parsed["ok"]?.jsonPrimitive?.booleanOrNull != true) {
            return BatchRenderOutcome.FallbackSingle
        }
        val itemsArray = parsed["items"] as? JsonArray ?: return BatchRenderOutcome.FallbackSingle
        if (itemsArray.size != keys.size) {
            return BatchRenderOutcome.FallbackSingle
        }

        val dpr = parsed["dpr"]?.jsonPrimitive?.doubleOrNull?.toFloat()?.takeIf { it > 0f } ?: density
        val usedCssW = parsed["width"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
        val usedCssH = parsed["height"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
        val reportedVw = parsed["vw"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
        val reportedVh = parsed["vh"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f

        val resolved = LinkedHashMap<RichRenderKey, RichRenderResult>(keys.size)
        val deferredOverflow = ArrayList<RichRenderKey>()
        val deferredOversized = ArrayList<RichRenderKey>()
        val drawnSpecs = ArrayList<BatchDrawnItemSpec>(keys.size)

        for (index in keys.indices) {
            val key = keys[index]
            val itemObj = itemsArray[index] as? JsonObject
            if (itemObj == null) {
                resolved[key] = RichRenderResult.Failed(message = "", isSyntaxError = false, transient = true)
                continue
            }
            if (itemObj["deferred"]?.jsonPrimitive?.booleanOrNull == true) {
                if (itemObj["oversized"]?.jsonPrimitive?.booleanOrNull == true) {
                    deferredOversized.add(key)
                } else {
                    deferredOverflow.add(key)
                }
                continue
            }
            val itemOk = itemObj["ok"]?.jsonPrimitive?.booleanOrNull == true
            if (!itemOk) {
                val message = itemObj["message"]?.jsonPrimitive?.contentOrNull.orEmpty()
                val start = itemObj["start"]?.jsonPrimitive?.intOrNull ?: 0
                resolved[key] = RichRenderResult.Failed(
                    message = message,
                    errorStart = start,
                    isSyntaxError = true,
                    transient = false,
                )
                continue
            }
            val left = itemObj["left"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: -1f
            val top = itemObj["top"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: -1f
            val width = itemObj["width"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
            val height = itemObj["height"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
            val baseline = itemObj["baseline"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: height
            if (!left.isFinite() || !top.isFinite() || width <= 0f || height <= 0f) {
                resolved[key] = RichRenderResult.Failed(message = "", isSyntaxError = false, transient = true)
                continue
            }
            drawnSpecs.add(
                BatchDrawnItemSpec(
                    key = key,
                    leftCss = left,
                    topCss = top,
                    widthCss = width,
                    heightCss = height,
                    baselineCss = baseline,
                ),
            )
        }

        if (drawnSpecs.isEmpty()) {
            return BatchRenderOutcome.Resolved(
                results = resolved,
                deferredOverflow = deferredOverflow,
                deferredOversized = deferredOversized,
            )
        }

        val requiredCssW = max(RENDER_SENTINEL_MIN_CSS_WIDTH, ceil(usedCssW + 1f))
        val requiredCssH = max(RENDER_SENTINEL_MIN_CSS_HEIGHT, ceil(usedCssH + 1f))
        val sheetW = ceil(requiredCssW * dpr).toInt().coerceIn(1, MAX_RENDER_BITMAP_SIDE_PX)
        val sheetH = ceil(requiredCssH * dpr).toInt().coerceIn(1, MAX_RENDER_BITMAP_SIDE_PX)

        val viewportPlan = computeOffscreenViewportPx(
            currentWidthPx = view.width,
            currentHeightPx = view.height,
            requiredWidthPx = sheetW,
            requiredHeightPx = sheetH,
            pixelRatio = dpr,
            minSidePx = MIN_STAGE_LAYOUT_PX,
        )
        if (viewportPlan.needsResize) {
            layoutWebView(view, viewportPlan.widthPx, viewportPlan.heightPx)
        }
        resetScrollIfNeeded(view)
        if (
            shouldWaitForViewportPaint(
                viewportResized = viewportPlan.needsResize,
                reportedViewportWidthCss = reportedVw,
                reportedViewportHeightCss = reportedVh,
                requiredCssWidth = requiredCssW,
                requiredCssHeight = requiredCssH,
            )
        ) {
            waitForViewportPaint(
                view = view,
                minCssWidth = requiredCssW.toInt(),
                minCssHeight = requiredCssH.toInt(),
            )
            resetScrollIfNeeded(view)
        }

        val sheetGeometry = RenderBitmapGeometry(
            widthDp = requiredCssW,
            heightDp = requiredCssH,
            layoutWidthPx = sheetW,
            layoutHeightPx = sheetH,
            bitmapWidthPx = sheetW,
            bitmapHeightPx = sheetH,
            canvasScale = 1f,
        )
        val finalSheet = captureVerifiedStageBitmap(
            view = view,
            geometry = sheetGeometry,
            pixelRatio = dpr,
            expectedSentinelArgb = expectedSentinel,
        ) ?: return BatchRenderOutcome.FallbackSingle

        try {
            for (spec in drawnSpecs) {
                val crop = computeMathBatchCrop(
                    leftCss = spec.leftCss,
                    topCss = spec.topCss,
                    widthCss = spec.widthCss,
                    heightCss = spec.heightCss,
                    baselineCss = spec.baselineCss,
                    pixelRatio = dpr,
                    sheetWidthPx = finalSheet.width,
                    sheetHeightPx = finalSheet.height,
                )
                if (crop == null) {
                    deferredOversized.add(spec.key)
                    continue
                }
                val cropped = runCatching {
                    val raw = Bitmap.createBitmap(
                        finalSheet,
                        crop.srcX,
                        crop.srcY,
                        crop.widthPx,
                        crop.heightPx,
                    )
                    // Android returns `finalSheet` itself when cropping the exact full bounds;
                    // make an independent copy before recycling the temporary sheet bitmap.
                    if (raw === finalSheet) {
                        finalSheet.copy(Bitmap.Config.ARGB_8888, false)
                    } else {
                        raw
                    }
                }.getOrNull()
                if (cropped == null) {
                    deferredOversized.add(spec.key)
                } else if (formulaExpectsVisibleInk(spec.key.source) && !hasVisiblePixels(cropped)) {
                    // Never publish or cache an empty crop; isolate and retry via the single-formula path.
                    cropped.recycle()
                    deferredOversized.add(spec.key)
                } else {
                    resolved[spec.key] = RichRenderResult.Drawn(
                        bitmap = cropped.asImageBitmap(),
                        widthDp = crop.widthDp,
                        heightDp = crop.heightDp,
                        baselineDp = crop.baselineDp,
                    )
                }
            }
        } finally {
            finalSheet.recycle()
        }

        return BatchRenderOutcome.Resolved(
            results = resolved,
            deferredOverflow = deferredOverflow,
            deferredOversized = deferredOversized,
        )
    }

    private suspend fun renderOne(context: Context, key: RichRenderKey): RichRenderResult? {
        val view = ensurePreparedWebView(context) ?: return null
        val density = context.resources.displayMetrics.density.takeIf { it > 0f } ?: 2f
        val defaultSidePx = defaultOffscreenViewportSidePx(density, MIN_STAGE_LAYOUT_PX)

        // Ensure the viewport is wide enough so display maths and diagrams do not wrap prematurely.
        if (view.width < defaultSidePx || view.height < defaultSidePx) {
            layoutWebView(view, max(view.width, defaultSidePx), max(view.height, defaultSidePx))
        }
        resetScrollIfNeeded(view)

        val isMath = key.kind.isMath
        val expectedSentinel = encodeRenderSentinelRgb(nextRenderNonce.getAndIncrement())
        val sentinelHex = formatRgbHex(expectedSentinel)
        val jsInvocation = buildRenderInvocation(key, sentinelHex)
        val rawResponse = evaluateRenderAsync(
            view = view,
            callExpression = jsInvocation,
            waitAnimationFrames = if (isMath) 1 else 2,
        ) ?: return RichRenderResult.Failed(
            message = KettuStrings.t("Render timed out"),
            isSyntaxError = false,
            transient = true,
        )

        val parsed = runCatching { json.parseToJsonElement(rawResponse) as? JsonObject }.getOrNull()
            ?: return RichRenderResult.Failed(message = "", isSyntaxError = false, transient = true)

        val ok = parsed["ok"]?.jsonPrimitive?.booleanOrNull == true
        if (!ok) {
            val stale = parsed["stale"]?.jsonPrimitive?.booleanOrNull == true
            val message = parsed["message"]?.jsonPrimitive?.contentOrNull.orEmpty()
            val start = parsed["start"]?.jsonPrimitive?.intOrNull ?: 0
            return RichRenderResult.Failed(
                message = message,
                errorStart = start,
                isSyntaxError = !stale,
                transient = stale,
            )
        }

        val stageLeft = parsed["left"]?.jsonPrimitive?.doubleOrNull?.toFloat()?.takeIf { it.isFinite() && it >= 0f } ?: 0f
        val stageTop = parsed["top"]?.jsonPrimitive?.doubleOrNull?.toFloat()?.takeIf { it.isFinite() && it >= 0f }
            ?: RENDER_STAGE_TOP_CSS
        val cssWidth = parsed["width"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
        val cssHeight = parsed["height"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
        val baseline = parsed["baseline"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: cssHeight
        val title = parsed["title"]?.jsonPrimitive?.contentOrNull
        val dpr = parsed["dpr"]?.jsonPrimitive?.doubleOrNull?.toFloat()?.takeIf { it > 0f } ?: density
        val reportedVw = parsed["vw"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
        val reportedVh = parsed["vh"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f

        val stageGeometry = computeRenderBitmapGeometry(
            cssWidth = cssWidth,
            cssHeight = cssHeight,
            pixelRatio = dpr,
            isMath = isMath,
        ) ?: return RichRenderResult.Failed(message = "", isSyntaxError = false, transient = true)

        val captureCssW = max(RENDER_SENTINEL_MIN_CSS_WIDTH, stageLeft + stageGeometry.widthDp)
        val captureCssH = max(RENDER_SENTINEL_MIN_CSS_HEIGHT, stageTop + stageGeometry.heightDp)
        val captureGeometry = computeRenderBitmapGeometry(
            cssWidth = captureCssW,
            cssHeight = captureCssH,
            pixelRatio = dpr,
            isMath = isMath,
            maxCssSide = MAX_RENDER_CSS_SIDE + RENDER_STAGE_TOP_CSS + 16f,
        ) ?: return RichRenderResult.Failed(message = "", isSyntaxError = false, transient = true)

        val viewportPlan = computeOffscreenViewportPx(
            currentWidthPx = view.width,
            currentHeightPx = view.height,
            requiredWidthPx = captureGeometry.layoutWidthPx,
            requiredHeightPx = captureGeometry.layoutHeightPx,
            pixelRatio = dpr,
            minSidePx = MIN_STAGE_LAYOUT_PX,
        )
        if (viewportPlan.needsResize) {
            layoutWebView(view, viewportPlan.widthPx, viewportPlan.heightPx)
        }
        resetScrollIfNeeded(view)
        val requiredCssW = ceil(captureGeometry.widthDp).coerceAtLeast(1f)
        val requiredCssH = ceil(captureGeometry.heightDp).coerceAtLeast(1f)
        if (
            shouldWaitForViewportPaint(
                viewportResized = viewportPlan.needsResize,
                reportedViewportWidthCss = reportedVw,
                reportedViewportHeightCss = reportedVh,
                requiredCssWidth = requiredCssW,
                requiredCssHeight = requiredCssH,
            )
        ) {
            waitForViewportPaint(
                view = view,
                minCssWidth = requiredCssW.toInt(),
                minCssHeight = requiredCssH.toInt(),
            )
            resetScrollIfNeeded(view)
        }

        val expectsInk = !isMath || formulaExpectsVisibleInk(key.source)
        var finalStageBitmap: Bitmap? = null
        var finalCropPlan: MathBatchCropPlan? = null
        for (attempt in 0..2) {
            val verifiedCapture = captureVerifiedStageBitmap(
                view = view,
                geometry = captureGeometry,
                pixelRatio = dpr,
                expectedSentinelArgb = expectedSentinel,
            ) ?: break
            val cropPlan = computeSingleStageCrop(
                leftCss = stageLeft,
                topCss = stageTop,
                widthCss = stageGeometry.widthDp,
                heightCss = stageGeometry.heightDp,
                baselineCss = baseline,
                pixelRatio = dpr,
                canvasScale = captureGeometry.canvasScale,
                captureWidthPx = verifiedCapture.width,
                captureHeightPx = verifiedCapture.height,
            )
            val cropped = if (cropPlan != null) {
                runCatching {
                    val raw = Bitmap.createBitmap(
                        verifiedCapture,
                        cropPlan.srcX,
                        cropPlan.srcY,
                        cropPlan.widthPx,
                        cropPlan.heightPx,
                    )
                    if (raw === verifiedCapture) {
                        verifiedCapture.copy(Bitmap.Config.ARGB_8888, false)
                    } else {
                        raw
                    }
                }.getOrNull()
            } else {
                null
            }
            verifiedCapture.recycle()
            if (cropped != null && (!expectsInk || hasVisiblePixels(cropped))) {
                finalStageBitmap = cropped
                finalCropPlan = cropPlan
                break
            }
            cropped?.recycle()
            if (attempt < 2) {
                view.invalidate()
                delay(SENTINEL_RETRY_DELAYS_MS[attempt + 1])
            }
        }

        val finalBitmap = finalStageBitmap ?: return RichRenderResult.Failed(
            message = "",
            isSyntaxError = false,
            transient = true,
        )
        val cropPlan = finalCropPlan
        return RichRenderResult.Drawn(
            bitmap = finalBitmap.asImageBitmap(),
            widthDp = if (isMath && cropPlan != null) cropPlan.widthDp else stageGeometry.widthDp,
            heightDp = if (isMath && cropPlan != null) cropPlan.heightDp else stageGeometry.heightDp,
            baselineDp = (cropPlan?.baselineDp ?: baseline).coerceIn(
                0f,
                if (isMath && cropPlan != null) cropPlan.heightDp else stageGeometry.heightDp,
            ),
            title = title,
        )
    }

    private fun buildRenderInvocation(key: RichRenderKey, sentinelHex: String): String = when (key.kind) {
        RichRenderKind.INLINE_MATH ->
            "window.kettuMath(${toJsStringLiteral(key.source)}, false, ${toJsStringLiteral(key.colorHex)}, ${key.fontSizeCss}, ${toJsStringLiteral(sentinelHex)})"
        RichRenderKind.DISPLAY_MATH ->
            "window.kettuMath(${toJsStringLiteral(key.source)}, true, ${toJsStringLiteral(key.colorHex)}, ${key.fontSizeCss}, ${toJsStringLiteral(sentinelHex)})"
        RichRenderKind.MERMAID -> {
            val varsJson = diagramThemeVariables(key.dark).entries.joinToString(
                prefix = "{",
                postfix = "}",
            ) { (k, v) -> "${toJsStringLiteral(k)}:${toJsStringLiteral(v)}" }
            "window.kettuMermaid(${toJsStringLiteral(key.source)}, $varsJson, ${toJsStringLiteral(sentinelHex)})"
        }
        RichRenderKind.SVG ->
            "window.kettuSvg(${toJsStringLiteral(key.source)}, ${toJsStringLiteral(sentinelHex)})"
    }

    /**
     * Captures a WebView frame and verifies that `#kettu-sentinel` contains [expectedSentinelArgb],
     * retrying with short backoff if Chromium has not yet flushed the new DOM commit to software draw.
     */
    private suspend fun captureVerifiedStageBitmap(
        view: WebView,
        geometry: RenderBitmapGeometry,
        pixelRatio: Float,
        expectedSentinelArgb: Int,
    ): Bitmap? {
        val totalAttempts = SENTINEL_RETRY_DELAYS_MS.size + 1
        for (attempt in 0 until totalAttempts) {
            awaitVisualState(view)
            val candidate = captureStageBitmap(view, geometry)
            if (candidate != null) {
                val sample = computeSentinelSamplePoint(
                    pixelRatio = pixelRatio,
                    canvasScale = geometry.canvasScale,
                    bitmapWidthPx = candidate.width,
                    bitmapHeightPx = candidate.height,
                )
                if (sample != null) {
                    val actual = candidate.getPixel(sample.first, sample.second)
                    if (sentinelColorMatches(actual, expectedSentinelArgb)) {
                        return candidate
                    }
                }
                candidate.recycle()
            }
            if (attempt < SENTINEL_RETRY_DELAYS_MS.size) {
                view.invalidate()
                delay(SENTINEL_RETRY_DELAYS_MS[attempt])
            }
        }
        return null
    }

    private suspend fun waitForViewportPaint(view: WebView, minCssWidth: Int, minCssHeight: Int) {
        val call = "window.kettuWaitForPaint ? window.kettuWaitForPaint($minCssWidth, $minCssHeight) : Promise.resolve({matched:true})"
        // `kettuWaitForPaint` already awaits viewport resize + 2 rAFs internally, so do not wrap
        // it in a second redundant rAF wait.
        evaluateRenderAsync(
            view = view,
            callExpression = call,
            timeoutMs = VIEWPORT_SYNC_TIMEOUT_MS,
            waitAnimationFrames = 0,
        )
    }

    private fun resetScrollIfNeeded(view: WebView) {
        if (view.scrollX != 0 || view.scrollY != 0) {
            view.scrollTo(0, 0)
        }
    }

    private fun shrinkWebViewToDefaultIfNeeded() {
        val view = webView ?: return
        if (working || !pageReady) return
        val density = view.resources?.displayMetrics?.density?.takeIf { it > 0f } ?: 2f
        val defaultSidePx = defaultOffscreenViewportSidePx(density, MIN_STAGE_LAYOUT_PX)
        if (view.width > defaultSidePx || view.height > defaultSidePx) {
            layoutWebView(view, defaultSidePx, defaultSidePx)
            resetScrollIfNeeded(view)
        }
    }

    private suspend fun evaluateRenderAsync(
        view: WebView,
        callExpression: String,
        timeoutMs: Long = JS_TIMEOUT_MS,
        waitAnimationFrames: Int = 2,
    ): String? {
        val reqId = nextRequestId.getAndIncrement()
        val deferred = CompletableDeferred<String?>()
        activeJsRequestId = reqId
        activeJsDeferred = deferred

        val frameWaitBlock = when {
            waitAnimationFrames <= 0 -> ""
            waitAnimationFrames == 1 -> """
                await new Promise((resolve) => {
                  let done = false;
                  const finish = () => { if (!done) { done = true; resolve(); } };
                  setTimeout(finish, 40);
                  requestAnimationFrame(finish);
                });
            """.trimIndent()
            else -> """
                await new Promise((resolve) => {
                  let done = false;
                  const finish = () => { if (!done) { done = true; resolve(); } };
                  setTimeout(finish, 80);
                  requestAnimationFrame(() => requestAnimationFrame(finish));
                });
            """.trimIndent()
        }

        val script = """
            (async () => {
              try {
                const res = await $callExpression;
                $frameWaitBlock
                const payload = (res && typeof res === 'object')
                  ? Object.assign({}, res, {
                      dpr: window.devicePixelRatio || 1,
                      vw: window.innerWidth || document.documentElement.clientWidth || 0,
                      vh: window.innerHeight || document.documentElement.clientHeight || 0
                    })
                  : { ok: false, message: 'Invalid render result', start: 0 };
                window.$BRIDGE_NAME.onRenderDone($reqId, JSON.stringify(payload));
              } catch (e) {
                window.$BRIDGE_NAME.onRenderDone($reqId, JSON.stringify({
                  ok: false,
                  message: e && e.message ? String(e.message) : String(e),
                  start: 0
                }));
              }
            })();
        """.trimIndent()

        view.evaluateJavascript(script, null)
        val result = withTimeoutOrNull(timeoutMs) { deferred.await() }
        if (activeJsRequestId == reqId) {
            activeJsDeferred = null
            activeJsRequestId = -1
        }
        return result
    }

    private suspend fun awaitVisualState(view: WebView) {
        val ready = CompletableDeferred<Unit>()
        val reqId = nextRequestId.getAndIncrement().toLong()
        view.postVisualStateCallback(
            reqId,
            object : WebView.VisualStateCallback() {
                override fun onComplete(requestId: Long) {
                    if (requestId == reqId) {
                        ready.complete(Unit)
                    }
                }
            },
        )
        withTimeoutOrNull(VISUAL_STATE_TIMEOUT_MS) { ready.await() }
    }

    private fun captureStageBitmap(view: WebView, geometry: RenderBitmapGeometry): Bitmap? {
        return runCatching {
            if (view.width < geometry.layoutWidthPx || view.height < geometry.layoutHeightPx) {
                layoutWebView(
                    view,
                    max(view.width, geometry.layoutWidthPx),
                    max(view.height, geometry.layoutHeightPx),
                )
            }
            val bitmap = createBitmap(
                width = geometry.bitmapWidthPx,
                height = geometry.bitmapHeightPx,
                config = Bitmap.Config.ARGB_8888,
            )
            val canvas = Canvas(bitmap)
            if (geometry.canvasScale != 1f) {
                canvas.scale(geometry.canvasScale, geometry.canvasScale)
            }
            view.draw(canvas)
            bitmap
        }.getOrNull()
    }

    private fun hasVisiblePixels(bitmap: Bitmap): Boolean =
        hasVisiblePixelsInGrid(bitmap.width, bitmap.height) { x, y -> bitmap.getPixel(x, y) }

    private fun layoutWebView(view: WebView, widthPx: Int, heightPx: Int) {
        val lp = view.layoutParams
        if (lp != null && (lp.width != widthPx || lp.height != heightPx)) {
            lp.width = widthPx
            lp.height = heightPx
            view.layoutParams = lp
        }
        val wSpec = View.MeasureSpec.makeMeasureSpec(widthPx, View.MeasureSpec.EXACTLY)
        val hSpec = View.MeasureSpec.makeMeasureSpec(heightPx, View.MeasureSpec.EXACTLY)
        view.measure(wSpec, hSpec)
        view.layout(0, 0, widthPx, heightPx)
    }

    @SuppressLint("SetJavaScriptEnabled", "JavascriptInterface")
    private suspend fun ensurePreparedWebView(context: Context): WebView? {
        val activity = context.findActivity()
        val density = context.resources.displayMetrics.density.takeIf { it > 0f } ?: 2f
        val defaultSidePx = defaultOffscreenViewportSidePx(density, MIN_STAGE_LAYOUT_PX)
        val existing = webView
        if (existing != null && shouldRecreateWebViewForDensityChange(webViewDensity, density)) {
            destroyWebViewLocked(existing)
        } else if (existing != null) {
            attachOffscreenIfPossible(existing, activity, defaultSidePx)
            if (pageReady) return existing
            val pending = pageLoadDeferred
            if (pending != null) {
                val loaded = withTimeoutOrNull(JS_TIMEOUT_MS) { pending.await() } == true
                return if (loaded && pageReady) existing else null
            }
        }

        val appCtx = context.applicationContext
        val wrapper = MutableContextWrapper(activity ?: appCtx)
        contextWrapper = wrapper

        val created = runCatching {
            WebView(wrapper).apply {
                // Keep LAYER_TYPE_NONE: `captureStageBitmap` already passes a software Canvas into
                // `draw(Canvas)` directly, whereas `LAYER_TYPE_SOFTWARE` exceeds Android's
                // `maxDrawingCacheSize` on high-DPI viewports (>= 2100x2100) and causes Android to
                // refuse displaying/compositing the WebView altogether.
                setLayerType(View.LAYER_TYPE_NONE, null)
                setBackgroundColor(AndroidColor.TRANSPARENT)
                isClickable = false
                isFocusable = false
                isFocusableInTouchMode = false
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                translationX = -20_000f
                settings.applyKettuSandboxDefaults(
                    javaScriptEnabled = true,
                    domStorageEnabled = false,
                    blockNetworkLoads = true,
                    allowFileAccess = true,
                    allowFileAccessFromFileURLs = true,
                    cacheMode = null,
                    textZoom = 100,
                )
                addJavascriptInterface(RenderBridge(), BRIDGE_NAME)
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                        val url = request?.url?.toString()
                        return pageReady || url != RENDER_ASSET_URL
                    }

                    override fun shouldInterceptRequest(
                        view: WebView?,
                        request: WebResourceRequest?,
                    ): WebResourceResponse? {
                        val url = request?.url?.toString()
                        if (isAllowedRenderAssetUrl(url)) return null
                        return sandboxForbiddenResponse()
                    }

                    override fun onPageFinished(view: WebView?, url: String?) {
                        if (url == RENDER_ASSET_URL) {
                            pageReady = true
                            pageLoadDeferred?.complete(true)
                        }
                    }
                }
            }
        }.getOrNull() ?: return null

        webView = created
        webViewDensity = density
        attachOffscreenIfPossible(created, activity, defaultSidePx)
        layoutWebView(created, defaultSidePx, defaultSidePx)

        val deferred = CompletableDeferred<Boolean>()
        pageLoadDeferred = deferred
        pageReady = false
        created.loadUrl(RENDER_ASSET_URL)

        val loaded = withTimeoutOrNull(JS_TIMEOUT_MS) { deferred.await() } == true
        return if (loaded && pageReady) created else null
    }

    private fun destroyWebViewLocked(view: WebView) {
        activeJsDeferred?.complete(null)
        activeJsDeferred = null
        activeJsRequestId = -1
        pageLoadDeferred?.complete(false)
        pageLoadDeferred = null
        pageReady = false
        webView = null
        webViewDensity = 0f
        attachedHost = null
        runCatching {
            (view.parent as? ViewGroup)?.removeView(view)
            view.stopLoading()
            view.destroy()
        }
    }

    private fun attachOffscreenIfPossible(view: WebView, activity: Activity?, initialSidePx: Int) {
        if (activity == null || activity.isFinishing || activity.isDestroyed) return
        val contentRoot = activity.findViewById<ViewGroup>(android.R.id.content) ?: return
        if (attachedHost?.get() === contentRoot && view.parent === contentRoot) return

        (view.parent as? ViewGroup)?.removeView(view)
        contextWrapper?.baseContext = activity
        val params = FrameLayout.LayoutParams(initialSidePx, initialSidePx)
        contentRoot.addView(view, 0, params)
        view.onResume()
        attachedHost = WeakReference(contentRoot)
        view.addOnAttachStateChangeListener(
            object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(v: View) = Unit
                override fun onViewDetachedFromWindow(v: View) {
                    v.removeOnAttachStateChangeListener(this)
                    if (attachedHost?.get() === contentRoot) {
                        attachedHost = null
                    }
                    contextWrapper?.baseContext = activity.applicationContext
                }
            },
        )
    }

    private class RenderBridge {
        @JavascriptInterface
        fun onRenderDone(requestId: Int, payloadJson: String) {
            bridgeScope.launch {
                if (activeJsRequestId == requestId) {
                    activeJsDeferred?.complete(payloadJson)
                }
            }
        }
    }

    private tailrec fun Context.findActivity(): Activity? = when (this) {
        is Activity -> this
        is ContextWrapper -> baseContext.findActivity()
        else -> null
    }
}
