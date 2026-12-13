package cn.sparkon.tutti.system

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.net.Uri
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.PathParser
import androidx.core.graphics.createBitmap
import androidx.core.graphics.drawable.IconCompat
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import cn.sparkon.tutti.theme.KettuIcon
import sh.kettu.kit.model.ExternalNavigationPlanner

/** Pure shortcut metadata specification (testable on JVM without Android framework bindings). */
internal data class DynamicShortcutSpec(
    val id: String,
    val shortLabel: String,
    val longLabel: String,
    val deepLinkUri: String,
    val icon: KettuIcon,
    val accentArgb: Int,
    val rank: Int,
)

/**
 * Manages Android dynamic App Shortcuts via [ShortcutManagerCompat] for all 15 launcher icon
 * aliases: **Requests** (with live waiting count), **New session**, **Search**, and **Usage**
 * (or **Scan a pairing code** when no computer is paired yet).
 */
object AppShortcutsController {
    /** Extra recognized for the Search shortcut (`kettu://search`). */
    const val EXTRA_OPEN_SEARCH: String = "open_search"

    /** Extra recognized for the Scan a pairing code shortcut (`kettu://pair`). */
    const val EXTRA_OPEN_PAIRING: String = "open_pairing"

    /** Extra carrying the canonical shortcut ID for [ExternalNavigationPlanner.parseShortcutDestination]. */
    const val EXTRA_SHORTCUT_ID: String = "kettu_shortcut_id"

    private const val ICON_SIZE_PX = 108
    private const val ICON_GLYPH_DP_SCALE = 2.0f
    private const val BG_LIGHT_ARGB = 0xFFF4F6FA.toInt()
    private const val INK_BLUE_ARGB = 0xFF3C85E9.toInt()
    private const val INK_ORANGE_ARGB = 0xFFF2581B.toInt()
    private const val INK_DARK_ARGB = 0xFF1F1F1F.toInt()

    @Volatile
    private var lastSignature: String? = null

    @Volatile
    private var lastWaitingCount: Int = 0

    @Volatile
    private var lastHasPairedHosts: Boolean = true

    /** Builds the ordered list of up to 4 dynamic shortcut specifications for the launcher popup. */
    internal fun buildSpecs(
        waitingCount: Int,
        hasPairedHosts: Boolean,
    ): List<DynamicShortcutSpec> {
        val safeWaiting = waitingCount.coerceAtLeast(0)
        val requestsShort = if (safeWaiting > 0) {
            "${KettuStrings.t("Requests")} ($safeWaiting)"
        } else {
            KettuStrings.t("Requests")
        }
        val requestsLong = if (safeWaiting > 0) {
            val countText = NotificationReplySupport.formatWaitingCountHeadline(
                count = safeWaiting,
                singleText = KettuStrings.t("1 needs you"),
                pluralFormatter = { KettuStrings.tf("%lld need you", it) },
            )
            "${KettuStrings.t("Requests")} · $countText"
        } else {
            KettuStrings.t("Requests")
        }

        val fourth = if (hasPairedHosts) {
            DynamicShortcutSpec(
                id = ExternalNavigationPlanner.SHORTCUT_USAGE,
                shortLabel = KettuStrings.t("Usage"),
                longLabel = KettuStrings.t("Plan limits"),
                deepLinkUri = "kettu://usage",
                icon = KettuIcon.Usage,
                accentArgb = INK_DARK_ARGB,
                rank = 3,
            )
        } else {
            DynamicShortcutSpec(
                id = ExternalNavigationPlanner.SHORTCUT_SCAN_PAIR,
                shortLabel = KettuStrings.t("Scan a pairing code"),
                longLabel = KettuStrings.t("Scan a pairing code"),
                deepLinkUri = "kettu://pair",
                icon = KettuIcon.Scan,
                accentArgb = INK_BLUE_ARGB,
                rank = 3,
            )
        }

        return listOf(
            DynamicShortcutSpec(
                id = ExternalNavigationPlanner.SHORTCUT_REQUESTS,
                shortLabel = requestsShort,
                longLabel = requestsLong,
                deepLinkUri = "kettu://requests",
                icon = KettuIcon.Hand,
                accentArgb = if (safeWaiting > 0) INK_ORANGE_ARGB else INK_DARK_ARGB,
                rank = 0,
            ),
            DynamicShortcutSpec(
                id = ExternalNavigationPlanner.SHORTCUT_NEW_SESSION,
                shortLabel = KettuStrings.t("New session"),
                longLabel = KettuStrings.t("New session"),
                deepLinkUri = "kettu://new-session",
                icon = KettuIcon.Plus,
                accentArgb = INK_BLUE_ARGB,
                rank = 1,
            ),
            DynamicShortcutSpec(
                id = ExternalNavigationPlanner.SHORTCUT_SEARCH,
                shortLabel = KettuStrings.t("Search"),
                longLabel = KettuStrings.t("Search"),
                deepLinkUri = "kettu://search",
                icon = KettuIcon.Search,
                accentArgb = INK_DARK_ARGB,
                rank = 2,
            ),
            fourth,
        )
    }

    /**
     * Publishes dynamic Android App Shortcuts when the waiting count, pairing state, or language
     * changes. Safe to call repeatedly from background threads.
     */
    fun sync(
        context: Context,
        waitingCount: Int,
        hasPairedHosts: Boolean = true,
        force: Boolean = false,
    ) {
        lastWaitingCount = waitingCount.coerceAtLeast(0)
        lastHasPairedHosts = hasPairedHosts
        val localeTag = if (KettuStrings.isChinese()) "zh" else "en"
        val signature = "$lastWaitingCount|$hasPairedHosts|$localeTag"
        if (!force && lastSignature == signature) return

        val appContext = context.applicationContext
        val specs = buildSpecs(lastWaitingCount, hasPairedHosts)
        val shortcuts = specs.map { spec ->
            ShortcutInfoCompat.Builder(appContext, spec.id)
                .setShortLabel(spec.shortLabel)
                .setLongLabel(spec.longLabel)
                .setIcon(IconCompat.createWithAdaptiveBitmap(rasterizeShortcutIcon(spec.icon, spec.accentArgb)))
                .setIntent(buildShortcutIntent(appContext, spec))
                .setRank(spec.rank)
                .build()
        }
        runCatching {
            ShortcutManagerCompat.setDynamicShortcuts(appContext, shortcuts)
            lastSignature = signature
        }
    }

    /** Re-publishes dynamic shortcuts after the user switches among the 15 launcher icon aliases. */
    fun refreshForActiveLauncherIcon(context: Context) {
        sync(
            context = context,
            waitingCount = lastWaitingCount,
            hasPairedHosts = lastHasPairedHosts,
            force = true,
        )
    }

    /** Builds the explicit [MainActivity] intent with both extras and canonical `kettu://` data URI. */
    internal fun buildShortcutIntent(context: Context, spec: DynamicShortcutSpec): Intent =
        Intent(Intent.ACTION_VIEW, Uri.parse(spec.deepLinkUri), context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_SHORTCUT_ID, spec.id)
            when (spec.id) {
                ExternalNavigationPlanner.SHORTCUT_REQUESTS ->
                    putExtra(LiveUpdatesController.EXTRA_OPEN_OVERVIEW, true)
                ExternalNavigationPlanner.SHORTCUT_NEW_SESSION ->
                    putExtra(MainActivity.EXTRA_OPEN_NEW_SESSION, true)
                ExternalNavigationPlanner.SHORTCUT_SEARCH ->
                    putExtra(EXTRA_OPEN_SEARCH, true)
                ExternalNavigationPlanner.SHORTCUT_USAGE ->
                    putExtra(MainActivity.EXTRA_OPEN_USAGE_HOST_ID, "")
                ExternalNavigationPlanner.SHORTCUT_SCAN_PAIR ->
                    putExtra(EXTRA_OPEN_PAIRING, true)
            }
        }

    private fun rasterizeShortcutIcon(icon: KettuIcon, tintArgb: Int): Bitmap {
        val bmp = createBitmap(ICON_SIZE_PX, ICON_SIZE_PX)
        val canvas = Canvas(bmp)
        canvas.drawColor(BG_LIGHT_ARGB)

        val glyphSize = 24f * ICON_GLYPH_DP_SCALE
        val offset = (ICON_SIZE_PX - glyphSize) / 2f
        val matrix = Matrix().apply {
            postScale(ICON_GLYPH_DP_SCALE, ICON_GLYPH_DP_SCALE)
            postTranslate(offset, offset)
        }
        val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            color = tintArgb
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = tintArgb
        }
        for (segment in icon.paths) {
            val path = runCatching { PathParser.createPathFromPathData(segment.d) }.getOrNull() ?: continue
            path.transform(matrix)
            if (segment.filled) {
                canvas.drawPath(path, fillPaint)
            } else {
                strokePaint.strokeWidth = segment.strokeWidth * ICON_GLYPH_DP_SCALE
                canvas.drawPath(path, strokePaint)
            }
        }
        return bmp
    }
}
