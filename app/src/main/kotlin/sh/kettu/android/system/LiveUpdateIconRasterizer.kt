package cn.sparkon.tutti.system

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.Icon
import androidx.compose.ui.graphics.toArgb
import androidx.core.content.ContextCompat
import androidx.core.graphics.createBitmap
import androidx.core.graphics.withClip
import cn.sparkon.tutti.R
import cn.sparkon.tutti.theme.DarkKettuColors
import cn.sparkon.tutti.theme.LightKettuColors
import cn.sparkon.tutti.theme.previewDrawableRes
import cn.sparkon.tutti.theme.rasterizeAgentMarkBitmap
import java.util.concurrent.ConcurrentHashMap

/**
 * Rasterizes official bundled harness vector marks from [cn.sparkon.tutti.theme.BrandMarks]
 * (and Kettu's brand mark as fallback) into cached notification icons for Android 16+ Live Updates.
 */
internal class LiveUpdateIconRasterizer(private val context: Context) {

    private companion object {
        const val SMALL_ICON_PX = 64
        const val SMALL_GLYPH_PX = 48
        const val LARGE_ICON_PX = 128
        const val LARGE_GLYPH_PX = 76
        const val TRACKER_ICON_PX = 56
        const val TRACKER_GLYPH_PX = 32
    }

    private val smallBitmapCache = ConcurrentHashMap<String, Bitmap>()
    private val largeBitmapCache = ConcurrentHashMap<String, Bitmap>()
    private val trackerBitmapCache = ConcurrentHashMap<String, Bitmap>()

    /**
     * Monochrome status bar icon: renders the official harness mono vector mark when a single
     * (or homogeneous) unredacted agent is active, otherwise falls back to Kettu's status icon.
     */
    fun smallIcon(agentId: String?, useBrandFallback: Boolean): Icon {
        if (!useBrandFallback && !agentId.isNullOrBlank()) {
            val harness = agentId.substringBefore("~")
            val cached = smallBitmapCache[harness] ?: run {
                val mark = rasterizeAgentMarkBitmap(
                    agentId = harness,
                    pxSize = SMALL_GLYPH_PX,
                    isDark = true,
                    mono = true,
                    inkArgb = Color.WHITE,
                ) ?: return@run null
                val padded = createBitmap(SMALL_ICON_PX, SMALL_ICON_PX)
                val canvas = Canvas(padded)
                val offset = (SMALL_ICON_PX - SMALL_GLYPH_PX) / 2f
                canvas.drawBitmap(mark, offset, offset, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
                smallBitmapCache.putIfAbsent(harness, padded) ?: padded
            }
            if (cached != null) {
                return Icon.createWithBitmap(cached)
            }
        }
        return Icon.createWithResource(context, R.drawable.ic_notification_icon)
    }

    /**
     * Circular badge large icon for expanded Live Update cards: renders the official colored
     * harness mark or the chosen Kettu app icon for heterogeneous / redacted cards.
     */
    fun largeIcon(
        agentId: String?,
        useBrandFallback: Boolean,
        isDark: Boolean,
        appIcon: KettuAppIcon,
    ): Bitmap {
        val harness = if (useBrandFallback || agentId.isNullOrBlank()) {
            "__kettu__"
        } else {
            agentId.substringBefore("~")
        }
        val key = "$harness|$isDark|${appIcon.key}"
        return largeBitmapCache.getOrPut(key) {
            val palette = if (isDark) DarkKettuColors else LightKettuColors
            if (harness != "__kettu__") {
                val mark = rasterizeAgentMarkBitmap(
                    agentId = harness,
                    pxSize = LARGE_GLYPH_PX,
                    isDark = isDark,
                    mono = false,
                    inkArgb = palette.ink.toArgb(),
                )
                if (mark != null) {
                    return@getOrPut renderCircularBadge(
                        sizePx = LARGE_ICON_PX,
                        glyph = mark,
                        glyphPx = LARGE_GLYPH_PX,
                        bgColor = palette.subtle.toArgb(),
                        ringColor = palette.line.toArgb(),
                        ringStrokePx = 2f,
                    )
                }
            }
            renderBrandCircle(LARGE_ICON_PX, appIcon, fallbackFillColor = palette.fox.toArgb())
        }
    }

    /**
     * Progress tracker icon for Android 16 [android.app.Notification.ProgressStyle.setProgressTrackerIcon].
     */
    fun progressTrackerIcon(
        agentId: String?,
        useBrandFallback: Boolean,
        accentColor: Int,
        isDark: Boolean,
        appIcon: KettuAppIcon,
    ): Icon {
        val harness = if (useBrandFallback || agentId.isNullOrBlank()) {
            "__kettu__"
        } else {
            agentId.substringBefore("~")
        }
        val key = "$harness|$accentColor|$isDark|${appIcon.key}"
        val bitmap = trackerBitmapCache.getOrPut(key) {
            val palette = if (isDark) DarkKettuColors else LightKettuColors
            if (harness != "__kettu__") {
                val mark = rasterizeAgentMarkBitmap(
                    agentId = harness,
                    pxSize = TRACKER_GLYPH_PX,
                    isDark = isDark,
                    mono = false,
                    inkArgb = palette.ink.toArgb(),
                )
                if (mark != null) {
                    return@getOrPut renderCircularBadge(
                        sizePx = TRACKER_ICON_PX,
                        glyph = mark,
                        glyphPx = TRACKER_GLYPH_PX,
                        bgColor = palette.card.toArgb(),
                        ringColor = accentColor,
                        ringStrokePx = 3f,
                    )
                }
            }
            renderBrandCircle(
                sizePx = TRACKER_ICON_PX,
                appIcon = appIcon,
                ringColor = accentColor,
                ringStrokePx = 2.5f,
                fallbackFillColor = palette.fox.toArgb(),
            )
        }
        return Icon.createWithBitmap(bitmap)
    }

    private fun renderCircularBadge(
        sizePx: Int,
        glyph: Bitmap,
        glyphPx: Int,
        bgColor: Int,
        ringColor: Int,
        ringStrokePx: Float,
    ): Bitmap {
        val out = createBitmap(sizePx, sizePx)
        val canvas = Canvas(out)
        val radius = sizePx / 2f
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = bgColor
        }
        canvas.drawCircle(radius, radius, radius - ringStrokePx / 2f, bgPaint)

        val offset = (sizePx - glyphPx) / 2f
        val dst = RectF(offset, offset, offset + glyphPx, offset + glyphPx)
        val bmpPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawBitmap(glyph, null, dst, bmpPaint)

        if (ringStrokePx > 0f) {
            val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = ringStrokePx
                color = ringColor
            }
            canvas.drawCircle(radius, radius, radius - ringStrokePx / 2f, ringPaint)
        }
        return out
    }

    private fun renderBrandCircle(
        sizePx: Int,
        appIcon: KettuAppIcon,
        ringColor: Int = 0,
        ringStrokePx: Float = 0f,
        fallbackFillColor: Int,
    ): Bitmap {
        val out = createBitmap(sizePx, sizePx)
        val canvas = Canvas(out)
        val radius = sizePx / 2f
        val clipPath = Path().apply {
            addCircle(radius, radius, radius - ringStrokePx / 2f, Path.Direction.CW)
        }
        canvas.withClip(clipPath) {
            val drawable = ContextCompat.getDrawable(context, appIcon.previewDrawableRes())
                ?: ContextCompat.getDrawable(context, R.mipmap.ic_launcher)
            if (drawable != null) {
                drawable.bounds = Rect(0, 0, sizePx, sizePx)
                drawable.draw(this)
            } else {
                val fallbackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fallbackFillColor }
                drawCircle(radius, radius, radius, fallbackPaint)
            }
        }

        if (ringStrokePx > 0f && ringColor != 0) {
            val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = ringStrokePx
                color = ringColor
            }
            canvas.drawCircle(radius, radius, radius - ringStrokePx / 2f, ringPaint)
        }
        return out
    }
}
