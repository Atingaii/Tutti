package cn.sparkon.tutti.theme

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas as AndroidCanvas
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser as ComposePathParser
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.PathParser
import androidx.core.graphics.createBitmap
import cn.sparkon.tutti.R
import cn.sparkon.tutti.system.KettuAppIcon
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

/** 缓存构建好的 Compose ImageVector，避免列表滚动重复解析 SVG 路径。 */
private val iconVectorCache = ConcurrentHashMap<KettuIcon, ImageVector>()

/** 将 KettuIcon 转换为 24dp 视口的 Compose ImageVector（线宽 1.8，与桌面端 Hugeicons 保持一致）。 */
fun KettuIcon.toImageVector(): ImageVector = iconVectorCache.getOrPut(this) {
    ImageVector.Builder(
        name = key,
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
    ).apply {
        for (p in paths) {
            val nodes = try {
                ComposePathParser().parsePathString(p.d).toNodes()
            } catch (_: Throwable) {
                continue
            }
            addPath(
                pathData = nodes,
                fill = if (p.filled) SolidColor(Color.Black) else null,
                stroke = if (p.filled) null else SolidColor(Color.Black),
                strokeLineWidth = p.strokeWidth,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
        }
    }.build()
}

/** 绘制 Kettu 套件线条图标（Hugeicons）。 */
@Composable
fun KettuIconView(
    icon: KettuIcon,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp,
    tint: Color = LocalContentColor.current,
    contentDescription: String? = null,
) {
    Icon(
        imageVector = remember(icon) { icon.toImageVector() },
        contentDescription = contentDescription,
        modifier = modifier.size(size),
        tint = tint,
    )
}

/** Drawable preview resource for each selectable [KettuAppIcon] variant. */
fun KettuAppIcon.previewDrawableRes(): Int = when (this) {
    KettuAppIcon.Default -> R.drawable.app_icon_preview_kettu
    KettuAppIcon.Ink -> R.drawable.app_icon_preview_ink
    KettuAppIcon.Paper -> R.drawable.app_icon_preview_paper
    KettuAppIcon.OrangeFlat -> R.drawable.app_icon_preview_orange_flat
    KettuAppIcon.InkSheets -> R.drawable.app_icon_preview_ink_sheets
    KettuAppIcon.PaperSheets -> R.drawable.app_icon_preview_paper_sheets
    KettuAppIcon.OrigamiKettu -> R.drawable.app_icon_preview_origami_kettu
    KettuAppIcon.OrigamiWarm -> R.drawable.app_icon_preview_origami_warm
    KettuAppIcon.OrigamiOrange -> R.drawable.app_icon_preview_origami_orange
    KettuAppIcon.OrigamiInk -> R.drawable.app_icon_preview_origami_ink
    KettuAppIcon.OrigamiPaper -> R.drawable.app_icon_preview_origami_paper
    KettuAppIcon.OrigamiNight -> R.drawable.app_icon_preview_origami_night
    KettuAppIcon.OrigamiSage -> R.drawable.app_icon_preview_origami_sage
    KettuAppIcon.OrigamiIndigo -> R.drawable.app_icon_preview_origami_indigo
    KettuAppIcon.OrigamiRose -> R.drawable.app_icon_preview_origami_rose
    KettuAppIcon.CurledWarm -> R.drawable.app_icon_preview_curled_warm
    KettuAppIcon.CurledNight -> R.drawable.app_icon_preview_curled_night
    KettuAppIcon.CurledSnow -> R.drawable.app_icon_preview_curled_snow
    KettuAppIcon.CurledInk -> R.drawable.app_icon_preview_curled_ink
}

/**
 * Official rounded-square Kettu app icon. Follows the user's selected app icon via
 * [LocalKettuAppIcon] unless [appIcon] pins a specific variant.
 */
@Composable
fun KettuBrandIcon(
    size: Dp,
    modifier: Modifier = Modifier,
    appIcon: KettuAppIcon = LocalKettuAppIcon.current,
    elevated: Boolean = size >= 48.dp,
    contentDescription: String? = null,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(size * 0.225f)
    val borderColor = if (colors.isDark) {
        Color.White.copy(alpha = 0.16f)
    } else {
        Color.Black.copy(alpha = 0.10f)
    }
    val shadowElevation = when {
        !elevated -> 0.dp
        size >= 72.dp -> 10.dp
        else -> 6.dp
    }
    val shadowColor = if (colors.isDark) {
        Color.Black.copy(alpha = 0.45f)
    } else {
        Color(0x331E325A)
    }
    Image(
        painter = painterResource(id = appIcon.previewDrawableRes()),
        contentDescription = contentDescription,
        contentScale = ContentScale.Crop,
        modifier = modifier
            .size(size)
            .then(
                if (shadowElevation > 0.dp) {
                    Modifier.shadow(
                        elevation = shadowElevation,
                        shape = shape,
                        ambientColor = shadowColor,
                        spotColor = shadowColor,
                    )
                } else {
                    Modifier
                },
            )
            .clip(shape)
            .border(0.5.dp, borderColor, shape),
    )
}

/** 主机操作系统矢量图标（macOS / Linux / Windows，对应 iOS HostIcon.swift）。 */
@Composable
fun HostSystemIcon(
    system: String?,
    kind: String? = null,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp,
    tint: Color = LocalContentColor.current,
) {
    val key = when {
        system.equals("macOS", ignoreCase = true) || system.equals("darwin", ignoreCase = true) -> "macOS"
        system.equals("Linux", ignoreCase = true) -> "Linux"
        system.equals("Windows", ignoreCase = true) || system.equals("win32", ignoreCase = true) -> "Windows"
        else -> null
    }
    if (key == null) {
        val fallback = when (kind) {
            "laptop" -> KettuIcon.Laptop
            "server" -> KettuIcon.Server
            else -> KettuIcon.Computer
        }
        KettuIconView(icon = fallback, modifier = modifier, size = size, tint = tint)
        return
    }
    val path = remember(key) { HostVectorPaths.of(key) }
    val matrix = remember { Matrix() }
    val paint = remember {
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
        }
    }
    val pad = if (key == "Windows") 3.2f else 2.4f
    val argb = tint.toArgb()
    Canvas(modifier = modifier.size(size)) {
        val vbW = 24f + 2f * pad
        val scale = min(this.size.width, this.size.height) / vbW
        matrix.reset()
        matrix.postTranslate(pad, pad)
        matrix.postScale(scale, scale)
        paint.color = argb
        drawIntoCanvas { canvas ->
            val native = canvas.nativeCanvas
            native.save()
            native.concat(matrix)
            native.drawPath(path, paint)
            native.restore()
        }
    }
}

private object HostVectorPaths {
    private val macOS = parseSvgPathSafe(
        "M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701",
    ).apply { fillType = Path.FillType.EVEN_ODD }

    private val linux = parseSvgPathSafe(
        "M12.504 0c-.155 0-.315.008-.48.021-4.226.333-3.105 4.807-3.17 6.298-.076 1.092-.3 1.953-1.05 3.02-.885 1.051-2.127 2.75-2.716 4.521-.278.832-.41 1.684-.287 2.489a.424.424 0 0 0 -.11.135c-.26.268-.45.6-.663.839-.199.199-.485.267-.797.4-.313.136-.658.269-.864.68-.09.189-.136.394-.132.602 0 .199.027.4.055.536.058.399.116.728.04.97-.249.68-.28 1.145-.106 1.484.174.334.535.47.94.601.81.2 1.91.135 2.774.6.926.466 1.866.67 2.616.47.526-.116.97-.464 1.208-.946.587-.003 1.23-.269 2.26-.334.699-.058 1.574.267 2.577.2.025.134.063.198.114.333l.003.003c.391.778 1.113 1.132 1.884 1.071.771-.06 1.592-.536 2.257-1.306.631-.765 1.683-1.084 2.378-1.503.348-.199.629-.469.649-.853.023-.4-.2-.811-.714-1.376v-.097l-.003-.003c-.17-.2-.25-.535-.338-.926-.085-.401-.182-.786-.492-1.046h-.003c-.059-.054-.123-.067-.188-.135a.357.357 0 0 0 -.19-.064c.431-1.278.264-2.55-.173-3.694-.533-1.41-1.465-2.638-2.175-3.483-.796-1.005-1.576-1.957-1.56-3.368.026-2.152.236-6.133-3.544-6.139zM8.1 15.6a3.9 5.4 0 1 1 7.8 0a3.9 5.4 0 1 1 -7.8 0zM9.55 6.1a0.95 1.1875 0 1 1 1.9 0a0.95 1.1875 0 1 1 -1.9 0zM12.55 6.1a0.95 1.1875 0 1 1 1.9 0a0.95 1.1875 0 1 1 -1.9 0z",
    ).apply { fillType = Path.FillType.EVEN_ODD }

    private val windows = parseSvgPathSafe(
        "M0 0h11.4v11.4H0zM12.6 0H24v11.4H12.6zM0 12.6h11.4V24H0zM12.6 12.6H24V24H12.6z",
    ).apply { fillType = Path.FillType.EVEN_ODD }

    fun of(key: String): Path = when (key) {
        "macOS" -> macOS
        "Linux" -> linux
        else -> windows
    }
}

/**
 * 规范化 SVG 路径中 `a`/`A` 椭圆弧命令的紧凑标志位（如 `00`、`01`、`10`、`11` 后紧贴坐标），
 * 解决 AndroidX `PathParser` 不支持无分隔弧线标志导致越界或解析失败的问题。
 */
internal fun normalizeSvgArcFlags(d: String): String {
    if (!d.contains('a') && !d.contains('A')) return d
    val out = StringBuilder(d.length + 24)
    val n = d.length
    var i = 0

    fun skipSep() {
        while (i < n && (d[i] == ' ' || d[i] == ',' || d[i] == '\t' || d[i] == '\n' || d[i] == '\r')) i++
    }

    fun readNumber(): String? {
        skipSep()
        if (i >= n) return null
        val start = i
        if (d[i] == '+' || d[i] == '-') i++
        var hasDigit = false
        while (i < n && d[i] in '0'..'9') {
            hasDigit = true
            i++
        }
        if (i < n && d[i] == '.') {
            i++
            while (i < n && d[i] in '0'..'9') {
                hasDigit = true
                i++
            }
        }
        if (!hasDigit) {
            i = start
            return null
        }
        if (i < n && (d[i] == 'e' || d[i] == 'E')) {
            val expStart = i
            i++
            if (i < n && (d[i] == '+' || d[i] == '-')) i++
            var expDigits = false
            while (i < n && d[i] in '0'..'9') {
                expDigits = true
                i++
            }
            if (!expDigits) i = expStart
        }
        return d.substring(start, i)
    }

    fun readFlag(): Char? {
        skipSep()
        if (i >= n) return null
        val ch = d[i]
        return if (ch == '0' || ch == '1') {
            i++
            ch
        } else {
            null
        }
    }

    while (i < n) {
        val ch = d[i]
        if (ch == 'a' || ch == 'A') {
            out.append(ch)
            i++
            var firstTuple = true
            while (true) {
                val save = i
                val rx = readNumber()
                val ry = if (rx != null) readNumber() else null
                val rot = if (ry != null) readNumber() else null
                val large = if (rot != null) readFlag() else null
                val sweep = if (large != null) readFlag() else null
                val x = if (sweep != null) readNumber() else null
                val y = if (x != null) readNumber() else null
                if (rx == null || ry == null || rot == null || large == null || sweep == null || x == null || y == null) {
                    i = save
                    break
                }
                if (!firstTuple) out.append(' ')
                out.append(rx).append(' ')
                    .append(ry).append(' ')
                    .append(rot).append(' ')
                    .append(large).append(' ')
                    .append(sweep).append(' ')
                    .append(x).append(' ')
                    .append(y)
                firstTuple = false
            }
        } else {
            out.append(ch)
            i++
        }
    }
    return out.toString()
}

internal fun parseSvgPathSafe(d: String): Path = runCatching {
    PathParser.createPathFromPathData(normalizeSvgArcFlags(d))
}.getOrNull() ?: Path()

// MARK: Agent 矢量标志数据结构与离屏光栅化缓存（列表滚动零开销）

data class MarkColor(val light: Long, val dark: Long, val opacity: Float = 1f) {
    fun resolveArgb(isDark: Boolean, layerOpacity: Float): Int {
        val base = if (isDark) dark else light
        val a = (((base ushr 24) and 0xFF) * opacity * layerOpacity).toInt().coerceIn(0, 255)
        return (a shl 24) or (base.toInt() and 0x00FFFFFF)
    }
}

data class MarkStop(val color: MarkColor, val offset: Float)

data class MarkGradient(
    val stops: List<MarkStop>,
    val radial: Boolean,
    val points: FloatArray,
    val objectBox: Boolean = true,
    val transform: FloatArray? = null,
)

sealed interface MarkPaint {
    data object Ink : MarkPaint
    data class Solid(val color: MarkColor) : MarkPaint
    data class Grad(val gradient: MarkGradient) : MarkPaint
}

data class MarkStroke(
    val width: Float,
    val cap: String = "butt",
    val join: String = "miter",
    val dash: FloatArray? = null,
)

data class MarkLayer(
    val d: String,
    val paint: MarkPaint,
    val transform: FloatArray? = null,
    val evenOdd: Boolean = false,
    val stroke: MarkStroke? = null,
    val opacity: Float = 1f,
    val blur: Float = 0f,
    val clip: String? = null,
    val clipTransform: FloatArray? = null,
)

data class MarkArt(
    val vbX: Float,
    val vbY: Float,
    val vbW: Float,
    val vbH: Float,
    val color: List<MarkLayer>,
    val mono: List<MarkLayer>,
)

private class CachedAgentMark(val bitmap: Bitmap) {
    val imageBitmap: ImageBitmap by lazy(LazyThreadSafetyMode.PUBLICATION) { bitmap.asImageBitmap() }
}

private val agentMarkCache = ConcurrentHashMap<String, CachedAgentMark>()

/** Converts an SVG [a,b,c,d,e,f] affine matrix into an Android [Matrix]. */
private fun svgMatrix(m: FloatArray?): Matrix {
    val matrix = Matrix()
    if (m != null && m.size == 6) {
        matrix.setValues(floatArrayOf(m[0], m[2], m[4], m[1], m[3], m[5], 0f, 0f, 1f))
    }
    return matrix
}

/**
 * Offscreen-rasterizes and caches an official bundled harness vector mark from [AgentMarkArt].
 * Returns null if the harness has no bundled vector mark.
 */
fun rasterizeAgentMarkBitmap(
    agentId: String,
    pxSize: Int,
    isDark: Boolean,
    mono: Boolean,
    inkArgb: Int,
): Bitmap? {
    val harness = agentId.substringBefore("~")
    val art = AgentMarkArt.of(harness) ?: return null
    return rasterizeAgentMarkCached(harness, art, pxSize, isDark, mono, inkArgb).bitmap
}

/** Offscreen-rasterizes and caches an agent mark in a single shared cache for Compose and notifications. */
private fun rasterizeAgentMarkCached(
    harness: String,
    art: MarkArt,
    pxSize: Int,
    isDark: Boolean,
    mono: Boolean,
    inkArgb: Int,
): CachedAgentMark {
    val key = "$harness|$pxSize|$isDark|$mono|${if (mono) inkArgb else 0}"
    return agentMarkCache.getOrPut(key) {
        val safePx = max(8, pxSize)
        val bitmap = createBitmap(safePx, safePx)
        val canvas = AndroidCanvas(bitmap)
        val scale = min(safePx / max(1f, art.vbW), safePx / max(1f, art.vbH))
        val tx = (safePx - art.vbW * scale) / 2f - art.vbX * scale
        val ty = (safePx - art.vbH * scale) / 2f - art.vbY * scale
        val rootMatrix = Matrix().apply {
            postScale(scale, scale)
            postTranslate(tx, ty)
        }
        canvas.concat(rootMatrix)

        val layers = if (mono) art.mono else art.color
        for (layer in layers) {
            val rawPath = try {
                PathParser.createPathFromPathData(normalizeSvgArcFlags(layer.d))
            } catch (_: Throwable) {
                null
            } ?: continue
            val path = Path(rawPath).apply {
                fillType = if (layer.evenOdd) Path.FillType.EVEN_ODD else Path.FillType.WINDING
                if (layer.transform != null) transform(svgMatrix(layer.transform))
            }
            val bounds = RectF()
            path.computeBounds(bounds, true)

            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            if (layer.stroke != null) {
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = layer.stroke.width
                paint.strokeCap = when (layer.stroke.cap) {
                    "round" -> Paint.Cap.ROUND
                    "square" -> Paint.Cap.SQUARE
                    else -> Paint.Cap.BUTT
                }
                paint.strokeJoin = when (layer.stroke.join) {
                    "round" -> Paint.Join.ROUND
                    "bevel" -> Paint.Join.BEVEL
                    else -> Paint.Join.MITER
                }
            } else {
                paint.style = Paint.Style.FILL
            }

            if (layer.blur > 0.05f) {
                paint.maskFilter = BlurMaskFilter(layer.blur, BlurMaskFilter.Blur.NORMAL)
            }

            when (val p = layer.paint) {
                is MarkPaint.Ink -> {
                    val a = (((inkArgb ushr 24) and 0xFF) * layer.opacity).toInt().coerceIn(0, 255)
                    paint.color = (a shl 24) or (inkArgb and 0x00FFFFFF)
                }
                is MarkPaint.Solid -> {
                    paint.color = p.color.resolveArgb(isDark, layer.opacity)
                }
                is MarkPaint.Grad -> {
                    val g = p.gradient
                    if (g.stops.isNotEmpty()) {
                        val stopColors = IntArray(g.stops.size) { i ->
                            g.stops[i].color.resolveArgb(isDark, layer.opacity)
                        }
                        val stopPos = FloatArray(g.stops.size) { i -> g.stops[i].offset.coerceIn(0f, 1f) }
                        val shader: Shader = if (g.radial && g.points.size >= 3) {
                            val cx = if (g.objectBox) bounds.left + g.points[0] * bounds.width() else g.points[0]
                            val cy = if (g.objectBox) bounds.top + g.points[1] * bounds.height() else g.points[1]
                            val r = max(0.01f, if (g.objectBox) g.points[2] * max(bounds.width(), bounds.height()) else g.points[2])
                            RadialGradient(cx, cy, r, stopColors, stopPos, Shader.TileMode.CLAMP)
                        } else if (g.points.size >= 4) {
                            val x1 = if (g.objectBox) bounds.left + g.points[0] * bounds.width() else g.points[0]
                            val y1 = if (g.objectBox) bounds.top + g.points[1] * bounds.height() else g.points[1]
                            val x2 = if (g.objectBox) bounds.left + g.points[2] * bounds.width() else g.points[2]
                            val y2 = if (g.objectBox) bounds.top + g.points[3] * bounds.height() else g.points[3]
                            LinearGradient(x1, y1, x2, y2, stopColors, stopPos, Shader.TileMode.CLAMP)
                        } else {
                            paint.color = stopColors.first()
                            LinearGradient(0f, 0f, 1f, 0f, stopColors, stopPos, Shader.TileMode.CLAMP)
                        }
                        if (g.transform != null) shader.setLocalMatrix(svgMatrix(g.transform))
                        paint.shader = shader
                    }
                }
            }

            canvas.save()
            if (layer.clip != null) {
                val clipPath = try {
                    PathParser.createPathFromPathData(normalizeSvgArcFlags(layer.clip))
                } catch (_: Throwable) {
                    null
                }
                if (clipPath != null) {
                    if (layer.clipTransform != null) clipPath.transform(svgMatrix(layer.clipTransform))
                    canvas.clipPath(clipPath)
                }
            }
            canvas.drawPath(path, paint)
            canvas.restore()
        }
        CachedAgentMark(bitmap)
    }
}

private fun rasterizeAgentMark(
    harness: String,
    art: MarkArt,
    pxSize: Int,
    isDark: Boolean,
    mono: Boolean,
    inkArgb: Int,
): ImageBitmap = rasterizeAgentMarkCached(harness, art, pxSize, isDark, mono, inkArgb).imageBitmap

/** Maps an added agent instance color token (`teal`, `violet`, `amber`, `rose`, `green`, `slate`) to its [Color]. */
fun agentColorValue(name: String?): Color? = when (name?.trim()?.lowercase(Locale.ROOT)) {
    "teal" -> Color(0xFF14B8A6)
    "violet" -> Color(0xFF8B5CF6)
    "amber" -> Color(0xFFF59E0B)
    "rose" -> Color(0xFFF43F5E)
    "green" -> Color(0xFF22C55E)
    "slate" -> Color(0xFF64748B)
    else -> null
}

/** Draws the agent brand mark with an optional bottom-end semantic instance color dot. */
@Composable
fun AgentMark(
    agentId: String,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp,
    mono: Boolean = false,
    color: String? = null,
    dotRingColor: Color = Palette.colors.card,
) {
    val harness = remember(agentId) { agentId.substringBefore("~") }
    val art = remember(harness) { AgentMarkArt.of(harness) }
    val colors = Palette.colors
    val tint = if (mono) LocalContentColor.current else colors.ink
    val dotColor = remember(color) { agentColorValue(color) }

    val markContent: @Composable (Modifier) -> Unit = { contentModifier ->
        if (art != null) {
            val density = LocalDensity.current
            val pxSize = ceil(with(density) { size.toPx() }).toInt().coerceAtLeast(16)
            val bmp = remember(harness, pxSize, colors.isDark, mono, tint) {
                rasterizeAgentMark(harness, art, pxSize, colors.isDark, mono, tint.toArgb())
            }
            Image(
                bitmap = bmp,
                contentDescription = null,
                modifier = contentModifier.size(size),
            )
        } else {
            val initial = (agentId.firstOrNull()?.uppercaseChar() ?: 'A').toString()
            Box(
                modifier = contentModifier
                    .size(size)
                    .background(
                        if (mono) Color.Transparent else colors.subtle,
                        RoundedCornerShape(size * 0.25f),
                    ),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = initial,
                    fontSize = (size.value * 0.58f).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (mono) tint else colors.ink2,
                )
            }
        }
    }

    if (dotColor == null) {
        markContent(modifier)
    } else {
        val dotDiameter = (size.value / 3.4f).coerceIn(4.5f, 7f).dp
        val ringWidth = (dotDiameter.value * 0.22f).coerceIn(1f, 1.5f).dp
        Box(
            modifier = modifier.size(size),
            contentAlignment = Alignment.Center,
        ) {
            markContent(Modifier)
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .offset(x = ringWidth, y = ringWidth)
                    .size(dotDiameter + ringWidth * 2)
                    .clip(CircleShape)
                    .background(dotRingColor)
                    .padding(ringWidth)
                    .clip(CircleShape)
                    .background(dotColor),
            )
        }
    }
}
