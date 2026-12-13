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
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.compose.runtime.mutableStateMapOf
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
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import cn.sparkon.tutti.app.KettuStrings
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import java.lang.ref.WeakReference
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger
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
    ) : RichRenderResult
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

internal const val MAX_RENDER_CSS_SIDE = 4096f
internal const val MAX_RENDER_BITMAP_SIDE_PX = 4096
internal const val MAX_RENDER_BITMAP_PIXELS = 4_000_000L
internal const val DEFAULT_VIEWPORT_CSS_SIDE = 800f
internal const val SHRINK_VIEWPORT_THRESHOLD_CSS_SIDE = 1280f

/** Target pixel bounds for resizing the shared off-screen WebView without clipping wide diagrams. */
internal data class OffscreenViewportPlan(
    val widthPx: Int,
    val heightPx: Int,
    val needsResize: Boolean,
)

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
    val defaultSidePx = max(minSidePx, ceil(DEFAULT_VIEWPORT_CSS_SIDE * safeRatio).toInt())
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

/** Bounded LRU cache used by [RichBlockRenderer] (extracted for deterministic unit testing). */
internal class RichRenderLruCache<K, V>(
    private val maxEntries: Int,
    private val maxBytes: Long = Long.MAX_VALUE,
    private val sizeOf: (V) -> Long = { 0L },
) {
    private val map = LinkedHashMap<K, V>(maxEntries.coerceAtLeast(1), 0.75f, true)
    private var totalBytes: Long = 0L

    fun get(key: K): V? = map[key]

    fun contains(key: K): Boolean = map.containsKey(key)

    /** Inserts [key] -> [value] and returns any keys evicted to stay within [maxEntries] and [maxBytes]. */
    fun put(key: K, value: V): List<K> {
        val prev = map.put(key, value)
        if (prev != null) {
            totalBytes = (totalBytes - sizeOf(prev)).coerceAtLeast(0L)
        }
        totalBytes += sizeOf(value).coerceAtLeast(0L)
        return trimTo(maxEntries, maxBytes)
    }

    /** Evicts least-recently-used entries until count <= [targetEntries] and bytes <= [targetBytes]. */
    fun trimTo(targetEntries: Int, targetBytes: Long): List<K> {
        val safeEntries = targetEntries.coerceAtLeast(0)
        val safeBytes = targetBytes.coerceAtLeast(0L)
        if (map.size <= safeEntries && totalBytes <= safeBytes) return emptyList()
        val evicted = ArrayList<K>()
        val iter = map.entries.iterator()
        while ((map.size > safeEntries || totalBytes > safeBytes) && iter.hasNext()) {
            val entry = iter.next()
            iter.remove()
            totalBytes = (totalBytes - sizeOf(entry.value)).coerceAtLeast(0L)
            evicted.add(entry.key)
        }
        return evicted
    }

    /** Clears all cached entries and returns the evicted keys. */
    fun clear(): List<K> {
        if (map.isEmpty()) return emptyList()
        val evicted = ArrayList<K>(map.keys)
        map.clear()
        totalBytes = 0L
        return evicted
    }

    val size: Int get() = map.size
    val currentBytes: Long get() = totalBytes
}

/**
 * Shared off-screen renderer for inline maths, display maths, Mermaid diagrams, and SVG blocks.
 *
 * Uses the bundled offline `assets/render/render.html` (KaTeX + Mermaid) in a single hidden
 * software-backed WebView, serializes render requests, and publishes crisp cached [ImageBitmap]
 * results to Compose. Because replies draw native Compose images instead of live embedded
 * WebViews, vertical drags starting on maths or diagram blocks scroll the enclosing thread
 * seamlessly while wide formulas remain horizontally scrollable.
 */
// Process-wide off-screen WebView uses a MutableContextWrapper that resets to applicationContext on
// detach, so no Activity instance is ever retained across its lifecycle.
@SuppressLint("StaticFieldLeak")
internal object RichBlockRenderer {
    private const val MAX_CACHED_RESULTS = 96
    private const val MAX_CACHED_BITMAP_BYTES = 24L * 1024L * 1024L
    private const val BACKGROUND_TRIM_RESULTS = 24
    private const val BACKGROUND_TRIM_BITMAP_BYTES = 8L * 1024L * 1024L
    private const val RENDER_ASSET_URL = "file:///android_asset/render/render.html"
    private const val BRIDGE_NAME = "KettuRenderHost"
    private const val JS_TIMEOUT_MS = 10_000L
    private const val VIEWPORT_SYNC_TIMEOUT_MS = 3_000L
    private const val VISUAL_STATE_TIMEOUT_MS = 300L
    private const val MIN_STAGE_LAYOUT_PX = 960

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val json = Json { ignoreUnknownKeys = true }
    private val nextRequestId = AtomicInteger(1)

    /** Compose-observable cache of rendered results keyed by [RichRenderKey]. */
    val results = mutableStateMapOf<RichRenderKey, RichRenderResult>()

    private val lru = RichRenderLruCache<RichRenderKey, RichRenderResult>(
        maxEntries = MAX_CACHED_RESULTS,
        maxBytes = MAX_CACHED_BITMAP_BYTES,
        sizeOf = { result ->
            when (result) {
                is RichRenderResult.Drawn -> result.bitmap.width.toLong() * result.bitmap.height.toLong() * 4L
                is RichRenderResult.Failed -> 256L
            }
        },
    )
    private val queue = ArrayDeque<Pair<RichRenderKey, WeakReference<Context>>>()
    private val queuedKeys = HashSet<RichRenderKey>()
    private var working = false

    private var webView: WebView? = null
    private var contextWrapper: MutableContextWrapper? = null
    private var attachedHost: WeakReference<ViewGroup>? = null
    private var pageReady = false
    private var pageLoadDeferred: CompletableDeferred<Boolean>? = null
    private var activeJsRequestId = -1
    private var activeJsDeferred: CompletableDeferred<String?>? = null

    /** Returns a cached result for [key], or null while queued for off-screen rendering. */
    fun peek(key: RichRenderKey): RichRenderResult? {
        val hit = results[key] ?: return null
        lru.get(key)
        return hit
    }

    /** Trims cached rich-block bitmaps and idle WebView backing memory under Android memory pressure. */
    fun trimMemory(aggressive: Boolean) {
        scope.launch {
            val evicted = if (aggressive) {
                lru.clear()
            } else {
                lru.trimTo(BACKGROUND_TRIM_RESULTS, BACKGROUND_TRIM_BITMAP_BYTES)
            }
            evicted.forEach { results.remove(it) }
            shrinkWebViewToDefaultIfNeeded()
        }
    }

    /** Schedules off-screen rendering for [key] if not already cached or queued. */
    fun request(context: Context, key: RichRenderKey) {
        if (results.containsKey(key) || !queuedKeys.add(key)) return
        queue.addLast(key to WeakReference(context))
        if (working) return
        working = true
        scope.launch {
            try {
                while (queue.isNotEmpty()) {
                    val (nextKey, ctxRef) = queue.removeFirst()
                    queuedKeys.remove(nextKey)
                    if (results.containsKey(nextKey)) continue
                    val ctx = ctxRef.get() ?: contextWrapper?.baseContext ?: continue
                    val rendered = renderOne(ctx, nextKey)
                    if (rendered != null) {
                        val evicted = lru.put(nextKey, rendered)
                        results[nextKey] = rendered
                        evicted.forEach { results.remove(it) }
                    }
                }
            } finally {
                working = false
                shrinkWebViewToDefaultIfNeeded()
            }
        }
    }

    private suspend fun renderOne(context: Context, key: RichRenderKey): RichRenderResult? {
        val view = ensurePreparedWebView(context) ?: return null
        val density = context.resources.displayMetrics.density.takeIf { it > 0f } ?: 2f

        // Ensure the viewport is wide enough so display maths and diagrams do not wrap prematurely.
        layoutWebView(view, max(view.width, MIN_STAGE_LAYOUT_PX), max(view.height, MIN_STAGE_LAYOUT_PX))

        val jsInvocation = buildRenderInvocation(key)
        val rawResponse = evaluateRenderAsync(view, jsInvocation)
            ?: return RichRenderResult.Failed(message = KettuStrings.t("Render timed out"))

        val parsed = runCatching { json.parseToJsonElement(rawResponse) as? JsonObject }.getOrNull()
            ?: return RichRenderResult.Failed(message = "")

        val ok = parsed["ok"]?.jsonPrimitive?.booleanOrNull == true
        if (!ok) {
            val message = parsed["message"]?.jsonPrimitive?.contentOrNull.orEmpty()
            val start = parsed["start"]?.jsonPrimitive?.intOrNull ?: 0
            return RichRenderResult.Failed(message = message, errorStart = start)
        }

        val cssWidth = parsed["width"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
        val cssHeight = parsed["height"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: 0f
        val baseline = parsed["baseline"]?.jsonPrimitive?.doubleOrNull?.toFloat() ?: cssHeight
        val title = parsed["title"]?.jsonPrimitive?.contentOrNull
        val dpr = parsed["dpr"]?.jsonPrimitive?.doubleOrNull?.toFloat()?.takeIf { it > 0f } ?: density

        val isMath = key.kind == RichRenderKind.INLINE_MATH || key.kind == RichRenderKind.DISPLAY_MATH
        val geometry = computeRenderBitmapGeometry(
            cssWidth = cssWidth,
            cssHeight = cssHeight,
            pixelRatio = dpr,
            isMath = isMath,
        ) ?: return RichRenderResult.Failed(message = "")

        val viewportPlan = computeOffscreenViewportPx(
            currentWidthPx = view.width,
            currentHeightPx = view.height,
            requiredWidthPx = geometry.layoutWidthPx,
            requiredHeightPx = geometry.layoutHeightPx,
            pixelRatio = dpr,
            minSidePx = MIN_STAGE_LAYOUT_PX,
        )
        if (viewportPlan.needsResize) {
            layoutWebView(view, viewportPlan.widthPx, viewportPlan.heightPx)
        }
        view.scrollTo(0, 0)
        waitForViewportPaint(
            view = view,
            minCssWidth = ceil(geometry.widthDp).toInt().coerceAtLeast(1),
            minCssHeight = ceil(geometry.heightDp).toInt().coerceAtLeast(1),
        )
        view.scrollTo(0, 0)
        awaitVisualState(view)

        var bitmap = captureStageBitmap(view, geometry)
        // Cold-start software rasterization can occasionally flush one frame late; retry once if blank.
        if (bitmap != null && !hasVisiblePixels(bitmap)) {
            delay(60L)
            awaitVisualState(view)
            val retry = captureStageBitmap(view, geometry)
            if (retry != null && hasVisiblePixels(retry)) {
                bitmap.recycle()
                bitmap = retry
            } else {
                retry?.recycle()
            }
        }
        val finalBitmap = bitmap ?: return RichRenderResult.Failed(message = "")

        return RichRenderResult.Drawn(
            bitmap = finalBitmap.asImageBitmap(),
            widthDp = geometry.widthDp,
            heightDp = geometry.heightDp,
            baselineDp = baseline.coerceIn(0f, geometry.heightDp),
            title = title,
        )
    }

    private fun buildRenderInvocation(key: RichRenderKey): String = when (key.kind) {
        RichRenderKind.INLINE_MATH ->
            "window.kettuMath(${toJsStringLiteral(key.source)}, false, ${toJsStringLiteral(key.colorHex)}, ${key.fontSizeCss})"
        RichRenderKind.DISPLAY_MATH ->
            "window.kettuMath(${toJsStringLiteral(key.source)}, true, ${toJsStringLiteral(key.colorHex)}, ${key.fontSizeCss})"
        RichRenderKind.MERMAID -> {
            val varsJson = diagramThemeVariables(key.dark).entries.joinToString(
                prefix = "{",
                postfix = "}",
            ) { (k, v) -> "${toJsStringLiteral(k)}:${toJsStringLiteral(v)}" }
            "window.kettuMermaid(${toJsStringLiteral(key.source)}, $varsJson)"
        }
        RichRenderKind.SVG ->
            "window.kettuSvg(${toJsStringLiteral(key.source)})"
    }

    private suspend fun waitForViewportPaint(view: WebView, minCssWidth: Int, minCssHeight: Int) {
        val call = "window.kettuWaitForPaint ? window.kettuWaitForPaint($minCssWidth, $minCssHeight) : Promise.resolve({matched:true})"
        evaluateRenderAsync(view, call, timeoutMs = VIEWPORT_SYNC_TIMEOUT_MS)
    }

    private fun shrinkWebViewToDefaultIfNeeded() {
        val view = webView ?: return
        if (working || !pageReady) return
        val density = view.resources?.displayMetrics?.density?.takeIf { it > 0f } ?: 2f
        val defaultSidePx = max(MIN_STAGE_LAYOUT_PX, ceil(DEFAULT_VIEWPORT_CSS_SIDE * density).toInt())
        if (view.width > defaultSidePx || view.height > defaultSidePx) {
            layoutWebView(view, defaultSidePx, defaultSidePx)
            view.scrollTo(0, 0)
        }
    }

    private suspend fun evaluateRenderAsync(
        view: WebView,
        callExpression: String,
        timeoutMs: Long = JS_TIMEOUT_MS,
    ): String? {
        val reqId = nextRequestId.getAndIncrement()
        val deferred = CompletableDeferred<String?>()
        activeJsRequestId = reqId
        activeJsDeferred = deferred

        val script = """
            (async () => {
              try {
                const res = await $callExpression;
                await new Promise((resolve) => {
                  let done = false;
                  const finish = () => { if (!done) { done = true; resolve(); } };
                  setTimeout(finish, 80);
                  requestAnimationFrame(() => requestAnimationFrame(finish));
                });
                const payload = (res && typeof res === 'object')
                  ? Object.assign({}, res, { dpr: window.devicePixelRatio || 1 })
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

    private fun hasVisiblePixels(bitmap: Bitmap): Boolean {
        val w = bitmap.width
        val h = bitmap.height
        if (w <= 0 || h <= 0) return false
        val stepX = max(1, w / 20)
        val stepY = max(1, h / 20)
        var y = 0
        while (y < h) {
            var x = 0
            while (x < w) {
                if ((bitmap.getPixel(x, y) ushr 24) != 0) return true
                x += stepX
            }
            y += stepY
        }
        return false
    }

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
        val existing = webView
        if (existing != null) {
            attachOffscreenIfPossible(existing, activity)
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
                // Software layer guarantees `draw(Canvas)` rasterizes off-screen content reliably
                // across Android API levels without depending on an on-screen hardware surface.
                setLayerType(View.LAYER_TYPE_SOFTWARE, null)
                setBackgroundColor(AndroidColor.TRANSPARENT)
                isClickable = false
                isFocusable = false
                isFocusableInTouchMode = false
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                translationX = -20_000f
                settings.apply {
                    javaScriptEnabled = true
                    allowFileAccess = true
                    @Suppress("DEPRECATION")
                    allowFileAccessFromFileURLs = true
                    @Suppress("DEPRECATION")
                    allowUniversalAccessFromFileURLs = false
                    allowContentAccess = false
                    domStorageEnabled = false
                    blockNetworkLoads = true
                    textZoom = 100
                    setSupportZoom(false)
                    builtInZoomControls = false
                    displayZoomControls = false
                }
                addJavascriptInterface(RenderBridge(), BRIDGE_NAME)
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                        val url = request?.url?.toString()
                        return pageReady || url != RENDER_ASSET_URL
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
        attachOffscreenIfPossible(created, activity)
        layoutWebView(created, MIN_STAGE_LAYOUT_PX, MIN_STAGE_LAYOUT_PX)

        val deferred = CompletableDeferred<Boolean>()
        pageLoadDeferred = deferred
        pageReady = false
        created.loadUrl(RENDER_ASSET_URL)

        val loaded = withTimeoutOrNull(JS_TIMEOUT_MS) { deferred.await() } == true
        return if (loaded && pageReady) created else null
    }

    private fun attachOffscreenIfPossible(view: WebView, activity: Activity?) {
        if (activity == null || activity.isFinishing || activity.isDestroyed) return
        val contentRoot = activity.findViewById<ViewGroup>(android.R.id.content) ?: return
        if (attachedHost?.get() === contentRoot && view.parent === contentRoot) return

        (view.parent as? ViewGroup)?.removeView(view)
        contextWrapper?.baseContext = activity
        val params = FrameLayout.LayoutParams(MIN_STAGE_LAYOUT_PX, MIN_STAGE_LAYOUT_PX)
        contentRoot.addView(view, 0, params)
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
            scope.launch {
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
