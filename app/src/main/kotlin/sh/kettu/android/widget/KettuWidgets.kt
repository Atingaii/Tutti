package cn.sparkon.tutti.widget

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.actionSendBroadcast
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.color.ColorProvider
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import cn.sparkon.tutti.system.AppLockController
import cn.sparkon.tutti.system.AppShortcutsController
import cn.sparkon.tutti.system.CachedPendingApproval
import cn.sparkon.tutti.system.KettuNotificationManager
import cn.sparkon.tutti.system.LivePendingApproval
import cn.sparkon.tutti.system.LiveUpdatesController
import cn.sparkon.tutti.system.NotificationActionReceiver
import cn.sparkon.tutti.system.NotificationReplySupport
import cn.sparkon.tutti.system.PendingWidgetApprovalCache
import cn.sparkon.tutti.system.loadedPermissions
import cn.sparkon.tutti.ui.requests.buildPermissionRequestPresentation
import cn.sparkon.tutti.ui.requests.requestHeadline
import cn.sparkon.tutti.ui.requests.visualTextUnits
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.CardWindow
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.PlanLimit
import sh.kettu.kit.model.PlanLimitDisplayMode
import sh.kettu.kit.model.PlanLimitLevel
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.WidgetWindowResolver
import sh.kettu.kit.model.WidgetWindowSelection
import sh.kettu.kit.model.planSummary
import sh.kettu.kit.model.resolvePermissionRisk
import sh.kettu.kit.model.widgetBriefLabel
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import kotlin.math.max
import cn.sparkon.tutti.ui.requests.saysRequestWhole
import cn.sparkon.tutti.ui.requests.visibleRequestLine

/** Lightweight on-disk snapshot powering the Plan Limits and Overview Glance widgets. */
@Serializable
data class WidgetPlanSnapshot(
    val updatedAt: String = "",
    val accounts: List<WidgetPlanAccount> = emptyList(),
    val displayMode: String = PlanLimitDisplayMode.USED.rawValue,
)

@Serializable
data class WidgetPlanAccount(
    val name: String,
    val plan: String = "",
    val windowLabel: String,
    val percent: Int,
    val resetText: String = "",
    val hostId: String = "",
    val agentId: String = "",
    val limits: List<PlanLimit> = emptyList(),
    val selectedWindowId: String? = null,
)

@Serializable
data class WidgetSessionsSnapshot(
    val waitingCount: Int = 0,
    val runningCount: Int = 0,
    val topSessions: List<WidgetSessionItem> = emptyList(),
    val hasPairedHosts: Boolean = true,
    val finishedToday: Int = 0,
)

@Serializable
data class WidgetSessionItem(
    val title: String,
    val hostName: String,
    val waiting: Boolean = false,
    val running: Boolean = false,
    val hostId: String = "",
    val sessionId: String = "",
    val isTask: Boolean = false,
    val agentId: String = "",
    val planDone: Int = 0,
    val planTotal: Int = 0,
    val summary: String = "",
    val requestId: String? = null,
    val allowOptionId: String? = null,
    val isDestructive: Boolean = false,
    val requireBiometricForAllow: Boolean = false,
    val redacted: Boolean = false,
)

/** Severity classification across an account's visible quota windows. */
enum class WidgetLimitSeverity { NORMAL, WARN, BAD }

/** One ring arc spec rendered inside a concentric dual- or single-ring gauge bitmap. */
data class WidgetRingSpec(
    val usedPercent: Int,
    val shownPercent: Int,
    val level: PlanLimitLevel,
)

/** One aligned window detail row (`7d` / `5h` + displayed percent + reset time). */
data class WidgetWindowDetailRow(
    val label: String,
    val usedPercent: Int,
    val shownPercent: Int,
    val level: PlanLimitLevel,
    val resetText: String,
)

/** Resolved presentation model for one subscription account card inside [PlanLimitsWidget]. */
data class WidgetLimitCardPresentation(
    val title: String,
    val tier: String?,
    val scopedLabel: String?,
    val hostId: String,
    val isDual: Boolean,
    val rings: List<WidgetRingSpec>,
    val detailRows: List<WidgetWindowDetailRow>,
    val primaryShownPercent: Int,
    val primaryUsedPercent: Int,
    val severity: WidgetLimitSeverity,
    val showsHighBadge: Boolean,
    val isReached: Boolean,
    /** The fullest of the plan's independent pools, which the primary percentages are of; null otherwise. */
    val leadPool: String? = null,
)

/** Resolved quick-action capabilities for a waiting row in [SessionsWidget] or [OverviewWidget]. */
internal data class WidgetSessionApproval(
    val requestId: String?,
    val allowOptionId: String?,
    val summary: String,
    val isDestructive: Boolean,
    val requireBiometricForAllow: Boolean,
    val redacted: Boolean = false,
) {
    val canQuickDeny: Boolean
        get() = !requestId.isNullOrBlank()

    val canQuickAllowOnce: Boolean
        get() = !isDestructive && !requireBiometricForAllow && !redacted &&
            !requestId.isNullOrBlank() && !allowOptionId.isNullOrBlank()
}

/** Adaptive light/dark semantic color tokens for Home Screen Glance widgets (Kettu blue `#3C85E9` / `#4D8DFF`). */
private object WidgetPalette {
    val surface = ColorProvider(day = Color(0xFFFFFFFF), night = Color(0xFF1C1C1F))
    val subtle = ColorProvider(day = Color(0xFFF3F3F5), night = Color(0xFF2A2A2E))
    val rowBg = ColorProvider(day = Color(0xFFF7F7F8), night = Color(0xFF252529))
    val waitingBg = ColorProvider(day = Color(0xFFFFF4EE), night = Color(0xFF2E211B))
    val badBg = ColorProvider(day = Color(0xFFFEF2F2), night = Color(0xFF2D2022))
    val warnBg = ColorProvider(day = Color(0xFFFFFBEB), night = Color(0xFF2D281C))

    val ink = ColorProvider(day = Color(0xFF1F1F1F), night = Color(0xFFE9E9EA))
    val ink2 = ColorProvider(day = Color(0xFF5C5C5C), night = Color(0xFFABABAD))
    val ink3 = ColorProvider(day = Color(0xFF6E6E6E), night = Color(0xFF98989B))
    val faint = ColorProvider(day = Color(0xFF9A9A9A), night = Color(0xFF77777A))

    // Kettu blue tint (#3C85E9 light / #4D8DFF dark) for Allow once, Allow, and + New primary pills.
    val primaryBlueBg = ColorProvider(day = Color(0x1F3C85E9), night = Color(0x334D8DFF))
    val primaryBlueInk = ColorProvider(day = Color(0xFF0A59CC), night = Color(0xFF8AB8FF))
    val controlBlue = ColorProvider(day = Color(0xFF3C85E9), night = Color(0xFF4D8DFF))

    val waitingAccent = ColorProvider(day = Color(0xFFC2410C), night = Color(0xFFFB8A55))
    val waitingDot = ColorProvider(day = Color(0xFFFA5615), night = Color(0xFFFA6E28))
    val ok = ColorProvider(day = Color(0xFF22A06B), night = Color(0xFF3FBF86))

    val limitBad = ColorProvider(day = Color(0xFFDC3F3A), night = Color(0xFFE5605A))
    val limitWarn = ColorProvider(day = Color(0xFFD4A017), night = Color(0xFFE5A000))
    val limitOk = ColorProvider(day = Color(0xFF3C85E9), night = Color(0xFF4D8DFF))
}

/**
 * Resolves an account's pool-consistent concentric ring windows and detail rows via
 * [WidgetWindowResolver], respecting [PlanLimitDisplayMode] (`Used` vs `Left`).
 */
internal fun resolveWidgetLimitCard(
    account: WidgetPlanAccount,
    mode: PlanLimitDisplayMode,
    nowMs: Double,
): WidgetLimitCardPresentation {
    val shortTitle = when (account.name) {
        "Google Antigravity" -> "Antigravity"
        "Claude Code" -> "Claude"
        else -> account.name
    }
    val tier = account.plan.trim().takeIf { it.isNotEmpty() }
    val selection = account.selectedWindowId?.let { WidgetWindowSelection.fromId(it) }

    val summary = if (selection == null) account.limits.planSummary(nowMs) else null
    if (summary != null && summary.pools.size > 1) {
        // Independent pools get a ring and a row each, by the same rule as the Overview.
        val rows = summary.pools.map { pool ->
            val used = if (pool.window.reached) 100 else pool.window.percent.coerceIn(0, 100)
            WidgetWindowDetailRow(
                label = pool.name.orEmpty(),
                usedPercent = used,
                shownPercent = mode.shownPercent(used),
                level = pool.window.level,
                resetText = pool.window.limit.resetsAt
                    ?.let { formatWidgetResetShort(it.toLong(), nowMs.toLong()) }.orEmpty(),
            )
        }
        val lead = rows.first()
        return WidgetLimitCardPresentation(
            title = shortTitle,
            tier = tier,
            scopedLabel = null,
            hostId = account.hostId,
            isDual = false,
            rings = rows.map { WidgetRingSpec(it.usedPercent, it.shownPercent, it.level) },
            detailRows = rows,
            primaryShownPercent = lead.shownPercent,
            primaryUsedPercent = lead.usedPercent,
            severity = when (lead.level) {
                PlanLimitLevel.BAD -> WidgetLimitSeverity.BAD
                PlanLimitLevel.WARN -> WidgetLimitSeverity.WARN
                PlanLimitLevel.OK -> WidgetLimitSeverity.NORMAL
            },
            showsHighBadge = lead.usedPercent >= WidgetWindowResolver.HIGH_USAGE_THRESHOLD_PERCENT,
            isReached = summary.usedUp,
            leadPool = lead.label,
        )
    }

    if (account.limits.isNotEmpty()) {
        val resolved = WidgetWindowResolver.resolve(account.limits, selection, nowMs)
        val ringWindows = resolved.ringWindows.ifEmpty {
            listOfNotNull(resolved.primaryWindow)
        }
        val detailWindows = resolved.detailWindows.ifEmpty { ringWindows }.take(2)

        fun toRing(w: CardWindow): WidgetRingSpec {
            val used = if (w.reached) 100 else w.percent.coerceIn(0, 100)
            return WidgetRingSpec(
                usedPercent = used,
                shownPercent = mode.shownPercent(used),
                level = w.level,
            )
        }

        fun toDetail(w: CardWindow): WidgetWindowDetailRow {
            val used = if (w.reached) 100 else w.percent.coerceIn(0, 100)
            return WidgetWindowDetailRow(
                label = localizeWidgetWindowLabel(w.limit.widgetBriefLabel),
                usedPercent = used,
                shownPercent = mode.shownPercent(used),
                level = w.level,
                resetText = w.limit.resetsAt?.let { formatWidgetResetShort(it.toLong(), nowMs.toLong()) }.orEmpty(),
            )
        }

        val rings = ringWindows.map(::toRing)
        val details = detailWindows.map(::toDetail)
        val visible = detailWindows.ifEmpty { ringWindows }
        val severity = when {
            visible.any { it.reached || it.level == PlanLimitLevel.BAD } -> WidgetLimitSeverity.BAD
            visible.any { it.level == PlanLimitLevel.WARN } -> WidgetLimitSeverity.WARN
            else -> WidgetLimitSeverity.NORMAL
        }
        val primary = resolved.primaryWindow ?: visible.firstOrNull()
        val primaryUsed = primary?.let { if (it.reached) 100 else it.percent.coerceIn(0, 100) }
            ?: account.percent.coerceIn(0, 100)

        return WidgetLimitCardPresentation(
            title = shortTitle,
            tier = tier,
            scopedLabel = resolved.scope?.let { WidgetWindowSelection.shortScope(it) },
            hostId = account.hostId,
            isDual = resolved.isDual,
            rings = rings.ifEmpty {
                listOf(
                    WidgetRingSpec(
                        usedPercent = primaryUsed,
                        shownPercent = mode.shownPercent(primaryUsed),
                        level = levelForPercent(primaryUsed),
                    ),
                )
            },
            detailRows = details,
            primaryShownPercent = mode.shownPercent(primaryUsed),
            primaryUsedPercent = primaryUsed,
            severity = severity,
            showsHighBadge = resolved.showsHighBadge,
            isReached = visible.any { it.reached },
        )
    }

    // Backwards-compatible fallback when a legacy snapshot only stored a single window summary.
    val used = account.percent.coerceIn(0, 100)
    val shown = mode.shownPercent(used)
    val level = levelForPercent(used)
    val severity = when (level) {
        PlanLimitLevel.BAD -> WidgetLimitSeverity.BAD
        PlanLimitLevel.WARN -> WidgetLimitSeverity.WARN
        PlanLimitLevel.OK -> WidgetLimitSeverity.NORMAL
    }
    return WidgetLimitCardPresentation(
        title = shortTitle,
        tier = tier,
        scopedLabel = null,
        hostId = account.hostId,
        isDual = false,
        rings = listOf(WidgetRingSpec(usedPercent = used, shownPercent = shown, level = level)),
        detailRows = listOf(
            WidgetWindowDetailRow(
                label = localizeWidgetWindowLabel(briefLegacyLabel(account.windowLabel)),
                usedPercent = used,
                shownPercent = shown,
                level = level,
                resetText = account.resetText,
            ),
        ),
        primaryShownPercent = shown,
        primaryUsedPercent = used,
        severity = severity,
        showsHighBadge = used >= WidgetWindowResolver.HIGH_USAGE_THRESHOLD_PERCENT,
        isReached = used >= 100,
    )
}

/** The request a widget row stands for, with the text and the option of that same request. */
internal data class WidgetRequest(
    val requestId: String?,
    val allowOptionId: String?,
    val summary: String,
    val isDestructive: Boolean,
)

/**
 * Picks what a widget row shows and offers for a waiting session: the notice's request, else the
 * first permission loaded, else the one kept from before. The loaded request decides over the
 * notice, and Allow once is offered only where the line says all it allows.
 */
internal fun resolveWidgetRequest(
    live: LivePendingApproval?,
    waiting: List<ThreadRequest>,
    cached: CachedPendingApproval?,
    fallbackSummary: String,
): WidgetRequest {
    val permissions = loadedPermissions(waiting)
    val liveId = live?.requestId
    val loaded = if (liveId != null) {
        permissions.firstOrNull { it.permission.requestId == liveId }
    } else {
        permissions.firstOrNull()
    }
    val destructive = live?.isDestructive == true ||
        cached?.isDestructive == true ||
        loaded?.let { resolvePermissionRisk(it.permission, it.tool.toolKind) } == PermissionRisk.DESTRUCTIVE
    if (loaded != null) {
        val presentation = buildPermissionRequestPresentation(loaded)
        return WidgetRequest(
            requestId = loaded.permission.requestId,
            // For a Bot's work session only the computer's own offer counts.
            allowOptionId = (
                if (loaded in waiting) {
                    loaded.permission.options.firstOrNull { it.kind == PermissionKind.ALLOW_ONCE }?.id
                } else {
                    live?.allowOnce?.optionId
                }
                )
                ?.takeIf { !destructive && presentation.offersAllowOnce },
            summary = presentation.headline,
            isDestructive = destructive,
        )
    }
    val kept = cached?.takeIf { liveId == null || it.requestId == liveId }
    val liveSummary = live?.summary?.takeIf { it.isNotBlank() }
    return WidgetRequest(
        requestId = liveId ?: kept?.requestId,
        allowOptionId = when {
            destructive -> null
            live != null -> live.allowOnce?.optionId.takeIf { liveSummary != null }
            waiting.isEmpty() -> kept?.allowOptionId.takeIf { !kept?.summary.isNullOrBlank() }
            else -> null
        },
        summary = liveSummary
            ?: waiting.firstOrNull()?.let { requestHeadline(it) }?.takeIf { it.isNotBlank() }
            ?: kept?.summary?.takeIf { it.isNotBlank() }
            ?: fallbackSummary,
        isDestructive = destructive,
    )
}

/** About two lines of the narrowest widget, beside its button. */
private const val WIDGET_SUMMARY_MAX_UNITS = 40

internal fun resolveWidgetSessionApproval(
    item: WidgetSessionItem,
    externalAllowRequiresUnlock: Boolean = false,
    showLockScreenDetails: Boolean = true,
): WidgetSessionApproval {
    val cached = if (item.hostId.isNotBlank() && item.sessionId.isNotBlank() && !item.isTask) {
        PendingWidgetApprovalCache.get(item.hostId, item.sessionId)
    } else {
        null
    }
    val reqId = item.requestId?.takeIf { it.isNotBlank() } ?: cached?.requestId
    val destructive = item.isDestructive || cached?.isDestructive == true
    val biometric = item.requireBiometricForAllow || externalAllowRequiresUnlock || cached?.requireBiometricForAllow == true
    val redacted = item.redacted || !showLockScreenDetails
    if (redacted) {
        return WidgetSessionApproval(
            requestId = reqId,
            allowOptionId = null,
            summary = KettuStrings.t("Waiting for your answer"),
            isDestructive = destructive,
            requireBiometricForAllow = biometric,
            redacted = true,
        )
    }
    // The row's own request decides; the kept one stands in only for a row that has none.
    val fromRow = !item.requestId.isNullOrBlank()
    val summary = if (fromRow) item.summary else cached?.summary?.takeIf { it.isNotBlank() } ?: item.summary
    val allowOpt = (if (fromRow) item.allowOptionId else cached?.allowOptionId)
        ?.takeIf { it.isNotBlank() && !destructive && !biometric }
        // A line the widget would cut is opened, not allowed.
        ?.takeIf { saysRequestWhole(summary) && visualTextUnits(summary) <= WIDGET_SUMMARY_MAX_UNITS }
    return WidgetSessionApproval(
        requestId = reqId,
        allowOptionId = allowOpt,
        summary = visibleRequestLine(summary),
        isDestructive = destructive,
        requireBiometricForAllow = biometric,
        redacted = false,
    )
}

private fun levelForPercent(usedPercent: Int): PlanLimitLevel = when {
    usedPercent >= 90 -> PlanLimitLevel.BAD
    usedPercent >= 70 -> PlanLimitLevel.WARN
    else -> PlanLimitLevel.OK
}

private fun localizeWidgetWindowLabel(raw: String): String {
    if (!KettuStrings.isChinese()) return raw
    return when (raw) {
        "5h" -> "5小时"
        "7d" -> "7天"
        "30d" -> "30天"
        "1y" -> "1年"
        else -> KettuStrings.t(raw)
    }
}

private fun briefLegacyLabel(label: String): String = when {
    label.contains("5", ignoreCase = true) && label.contains("hour", ignoreCase = true) -> "5h"
    label.contains("week", ignoreCase = true) || label.contains("7", ignoreCase = true) -> "7d"
    label.contains("month", ignoreCase = true) -> "30d"
    else -> label
}

private fun formatWidgetResetShort(resetsAtMs: Long, nowMs: Long): String {
    val diffSec = max(0L, (resetsAtMs - nowMs) / 1000L)
    val isZh = KettuStrings.isChinese()
    if (diffSec < 60L) return if (isZh) "<1分" else "<1m"
    val mins = diffSec / 60L
    if (mins < 60L) return if (isZh) "${mins}分" else "${mins}m"
    val hours = mins / 60L
    val remMins = mins % 60L
    if (hours < 24L) {
        return if (isZh) {
            if (remMins > 0) "${hours}时${remMins}分" else "${hours}小时"
        } else {
            if (remMins > 0) "${hours}h${remMins}m" else "${hours}h"
        }
    }
    val days = hours / 24L
    val remHours = hours % 24L
    return if (isZh) {
        if (remHours > 0) "${days}天${remHours}时" else "${days}天"
    } else {
        if (remHours > 0) "${days}d${remHours}h" else "${days}d"
    }
}

private fun Context.isNightTheme(): Boolean =
    (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

/**
 * Renders concentric progress rings (matching iOS `PlanRings`: outer longest window, inner shorter
 * window, clockwise from -90°, round caps) into an Android [Bitmap] for Glance `ImageProvider`.
 */
internal fun renderPlanRingsBitmap(
    rings: List<WidgetRingSpec>,
    sizePx: Int = 120,
    strokePx: Float = 13f,
    gapPx: Float = 6f,
    isDark: Boolean = false,
): Bitmap {
    val safeSize = sizePx.coerceAtLeast(32)
    val bitmap = Bitmap.createBitmap(safeSize, safeSize, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = strokePx
        color = if (isDark) 0x22FFFFFF else 0x1A1F1F1F
    }
    val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = strokePx
        strokeCap = Paint.Cap.ROUND
    }

    val halfStroke = strokePx / 2f
    val rect = RectF()
    rings.take(3).forEachIndexed { index, spec ->
        val inset = halfStroke + index * (strokePx + gapPx)
        if (inset * 2f >= safeSize - 4f) return@forEachIndexed
        rect.set(inset, inset, safeSize - inset, safeSize - inset)
        canvas.drawOval(rect, trackPaint)
        arcPaint.color = when (spec.level) {
            PlanLimitLevel.BAD -> if (isDark) 0xFFE5605A.toInt() else 0xFFDC3F3A.toInt()
            PlanLimitLevel.WARN -> if (isDark) 0xFFE5A000.toInt() else 0xFFD4A017.toInt()
            PlanLimitLevel.OK -> if (isDark) 0xFF4D8DFF.toInt() else 0xFF3C85E9.toInt()
        }
        val sweep = (spec.shownPercent.coerceIn(0, 100) / 100f) * 360f
        if (sweep > 0.5f) {
            canvas.drawArc(rect, -90f, sweep, false, arcPaint)
        }
    }
    return bitmap
}

/** Renders a slim rounded horizontal quota progress bar bitmap for [OverviewWidget]. */
internal fun renderLimitBarBitmap(
    percent: Int,
    level: PlanLimitLevel,
    widthPx: Int = 180,
    heightPx: Int = 10,
    isDark: Boolean = false,
): Bitmap {
    val safeW = widthPx.coerceAtLeast(24)
    val safeH = heightPx.coerceAtLeast(6)
    val bitmap = Bitmap.createBitmap(safeW, safeH, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val radius = safeH / 2f
    val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = if (isDark) 0x24FFFFFF else 0x18000000
    }
    val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = when (level) {
            PlanLimitLevel.BAD -> if (isDark) 0xFFE5605A.toInt() else 0xFFDC3F3A.toInt()
            PlanLimitLevel.WARN -> if (isDark) 0xFFE5A000.toInt() else 0xFFD4A017.toInt()
            PlanLimitLevel.OK -> if (isDark) 0xFF4D8DFF.toInt() else 0xFF3C85E9.toInt()
        }
    }
    canvas.drawRoundRect(RectF(0f, 0f, safeW.toFloat(), safeH.toFloat()), radius, radius, trackPaint)
    val fillW = (safeW * (percent.coerceIn(0, 100) / 100f)).coerceAtLeast(if (percent > 0) safeH.toFloat() else 0f)
    if (fillW > 0f) {
        canvas.drawRoundRect(RectF(0f, 0f, fillW, safeH.toFloat()), radius, radius, fillPaint)
    }
    return bitmap
}

internal const val MAX_WIDGET_PLAN_ACCOUNTS = 4

/** Per-host plan-limit state used to reconcile [WidgetPlanSnapshot] across syncs. */
internal data class WidgetPlanHostInput(
    val hostId: String,
    val accounts: List<WidgetPlanAccount>,
    val authoritative: Boolean,
)

/** Outcome of reconciling the persisted [WidgetPlanSnapshot] against currently visible hosts. */
internal sealed interface WidgetPlanSyncDecision {
    /** Leave the persisted plan snapshot untouched (e.g., cold start before visible hosts load). */
    data object Skip : WidgetPlanSyncDecision

    /** Persist [snapshot] and refresh Plan Limits and Overview widgets. */
    data class Save(val snapshot: WidgetPlanSnapshot) : WidgetPlanSyncDecision
}

/** Builds a host's [WidgetPlanHostInput] from its visible agents and authority state. */
internal fun buildWidgetPlanHostInput(
    hostId: String,
    agents: List<AgentStatus>,
    authoritative: Boolean,
    nowMs: Long,
    formatResetCountdown: (Double) -> String,
): WidgetPlanHostInput {
    val accounts = agents
        .filter { it.limits.isNotEmpty() }
        .map { agent ->
            val resolved = WidgetWindowResolver.resolve(
                limits = agent.limits,
                selection = null,
                now = nowMs.toDouble(),
            )
            val primary = resolved.primaryWindow
            val tightest = primary?.limit ?: agent.limits.maxByOrNull {
                if (it.state == PlanLimit.State.REACHED) 100.0 else (it.usedPercent ?: 0.0)
            }
            val usedPct = when {
                primary != null -> if (primary.reached) 100 else primary.percent.coerceIn(0, 100)
                tightest == null -> 0
                tightest.state == PlanLimit.State.REACHED -> 100
                else -> (tightest.usedPercent ?: 0.0).toInt().coerceIn(0, 100)
            }
            WidgetPlanAccount(
                name = agent.name,
                plan = agent.account?.tier ?: agent.account?.label.orEmpty(),
                windowLabel = tightest?.label ?: "Weekly",
                percent = usedPct,
                resetText = tightest?.resetsAt?.let(formatResetCountdown).orEmpty(),
                hostId = hostId,
                agentId = agent.id,
                limits = agent.limits,
            )
        }
    return WidgetPlanHostInput(
        hostId = hostId,
        accounts = accounts,
        authoritative = authoritative,
    )
}

/**
 * Reconciles the persisted [WidgetPlanSnapshot] against currently visible hosts:
 * - Skips before visible hosts finish initializing so cold-start lifecycle hooks never wipe cache.
 * - Clears to empty when no visible paired hosts remain.
 * - Drops entries belonging to removed or out-of-scope hosts immediately.
 * - Replaces entries for hosts whose agent state is authoritative (including authoritative empty)
 *   or that already hold in-memory plan accounts.
 * - Preserves existing cached entries only for still-paired hosts whose agent list has not yet
 *   synced in this process (transient offline/loading state).
 */
internal fun resolveWidgetPlanSnapshot(
    visibleHostsInitialized: Boolean,
    hosts: List<WidgetPlanHostInput>,
    displayMode: String,
    existing: WidgetPlanSnapshot,
): WidgetPlanSyncDecision {
    if (!visibleHostsInitialized && hosts.isEmpty()) {
        return WidgetPlanSyncDecision.Skip
    }
    if (hosts.isEmpty()) {
        return WidgetPlanSyncDecision.Save(
            WidgetPlanSnapshot(
                accounts = emptyList(),
                displayMode = displayMode,
            ),
        )
    }
    val existingByHost = existing.accounts
        .filter { it.hostId.isNotBlank() }
        .groupBy { it.hostId }
    val legacyExisting = existing.accounts.filter { it.hostId.isBlank() }

    val merged = ArrayList<WidgetPlanAccount>()
    for (host in hosts) {
        val hostAccounts = when {
            host.authoritative -> host.accounts
            host.accounts.isNotEmpty() -> host.accounts
            else -> existingByHost[host.hostId].orEmpty()
        }
        merged.addAll(hostAccounts)
    }

    val finalAccounts = if (
        merged.isEmpty() &&
        legacyExisting.isNotEmpty() &&
        hosts.any { !it.authoritative }
    ) {
        legacyExisting
    } else {
        merged
    }.take(MAX_WIDGET_PLAN_ACCOUNTS)

    val preservedUpdatedAt = if (finalAccounts.isNotEmpty() && finalAccounts == existing.accounts) {
        existing.updatedAt
    } else {
        ""
    }

    return WidgetPlanSyncDecision.Save(
        WidgetPlanSnapshot(
            updatedAt = preservedUpdatedAt,
            accounts = finalAccounts,
            displayMode = displayMode,
        ),
    )
}

/** Persists lightweight widget snapshots and triggers Glance widget + dynamic shortcut updates. */
object WidgetSnapshotStore {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    private fun planFile(context: Context) = File(context.filesDir, "widget_plan_snapshot.json")
    private fun sessionsFile(context: Context) = File(context.filesDir, "widget_sessions_snapshot.json")

    private fun writeAtomicText(file: File, text: String) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(text, Charsets.UTF_8)
        try {
            Files.move(
                tmp.toPath(),
                file.toPath(),
                StandardCopyOption.ATOMIC_MOVE,
                StandardCopyOption.REPLACE_EXISTING,
            )
        } catch (_: Exception) {
            try {
                Files.move(
                    tmp.toPath(),
                    file.toPath(),
                    StandardCopyOption.REPLACE_EXISTING,
                )
            } catch (_: Exception) {
                file.writeText(text, Charsets.UTF_8)
                tmp.delete()
            }
        }
    }

    internal fun writePlanFile(file: File, snapshot: WidgetPlanSnapshot) {
        writeAtomicText(file, json.encodeToString(snapshot))
    }

    internal fun readPlanFile(file: File): WidgetPlanSnapshot {
        return runCatching {
            if (file.exists()) json.decodeFromString<WidgetPlanSnapshot>(file.readText())
            else WidgetPlanSnapshot()
        }.getOrDefault(WidgetPlanSnapshot())
    }

    internal suspend fun reconcileAndSavePlanToFile(
        file: File,
        visibleHostsInitialized: Boolean,
        hosts: List<WidgetPlanHostInput>,
        displayMode: String,
        onRefreshWidgets: suspend () -> Unit = {},
    ): WidgetPlanSnapshot? {
        val decision = resolveWidgetPlanSnapshot(
            visibleHostsInitialized = visibleHostsInitialized,
            hosts = hosts,
            displayMode = displayMode,
            existing = readPlanFile(file),
        )
        return when (decision) {
            WidgetPlanSyncDecision.Skip -> null
            is WidgetPlanSyncDecision.Save -> {
                runCatching { writePlanFile(file, decision.snapshot) }
                runCatching { onRefreshWidgets() }
                decision.snapshot
            }
        }
    }

    internal suspend fun syncSnapshots(
        context: Context,
        sessions: WidgetSessionsSnapshot,
        visibleHostsInitialized: Boolean,
        planHosts: List<WidgetPlanHostInput>,
        planDisplayMode: String,
    ) {
        val planDecision = resolveWidgetPlanSnapshot(
            visibleHostsInitialized = visibleHostsInitialized,
            hosts = planHosts,
            displayMode = planDisplayMode,
            existing = readPlan(context),
        )
        if (planDecision is WidgetPlanSyncDecision.Save) {
            runCatching { writePlanFile(planFile(context), planDecision.snapshot) }
        }
        runCatching { writeAtomicText(sessionsFile(context), json.encodeToString(sessions)) }
        runCatching { SessionsWidgetReceiver().updateInstances(context) }
        if (planDecision is WidgetPlanSyncDecision.Save) {
            runCatching { PlanLimitsWidgetReceiver().updateInstances(context) }
        }
        runCatching { OverviewWidgetReceiver().updateInstances(context) }
        runCatching {
            AppShortcutsController.sync(
                context = context,
                waitingCount = sessions.waitingCount,
                hasPairedHosts = sessions.hasPairedHosts,
            )
        }
    }

    suspend fun savePlan(context: Context, snapshot: WidgetPlanSnapshot) {
        runCatching { writePlanFile(planFile(context), snapshot) }
        runCatching { PlanLimitsWidgetReceiver().updateInstances(context) }
        runCatching { OverviewWidgetReceiver().updateInstances(context) }
    }

    fun readPlan(context: Context): WidgetPlanSnapshot = readPlanFile(planFile(context))

    suspend fun saveSessions(context: Context, snapshot: WidgetSessionsSnapshot) {
        runCatching { writeAtomicText(sessionsFile(context), json.encodeToString(snapshot)) }
        runCatching { SessionsWidgetReceiver().updateInstances(context) }
        runCatching { OverviewWidgetReceiver().updateInstances(context) }
        runCatching {
            AppShortcutsController.sync(
                context = context,
                waitingCount = snapshot.waitingCount,
                hasPairedHosts = snapshot.hasPairedHosts,
            )
        }
    }

    fun readSessions(context: Context): WidgetSessionsSnapshot {
        return runCatching {
            val file = sessionsFile(context)
            if (file.exists()) json.decodeFromString<WidgetSessionsSnapshot>(file.readText())
            else WidgetSessionsSnapshot()
        }.getOrDefault(WidgetSessionsSnapshot())
    }
}

private suspend fun GlanceAppWidgetReceiver.updateInstances(context: Context) {
    // R8 can merge the Glance widget classes. Use the manifest receiver to find its own instances.
    val receiver = ComponentName(context, javaClass)
    val appWidgetIds = AppWidgetManager.getInstance(context).getAppWidgetIds(receiver)
    val glanceManager = GlanceAppWidgetManager(context)
    for (appWidgetId in appWidgetIds) {
        val glanceId = try {
            glanceManager.getGlanceIdBy(appWidgetId)
        } catch (_: IllegalArgumentException) {
            // The widget was removed after its ID was queried.
            continue
        }
        glanceAppWidget.update(context, glanceId)
    }
}

private fun usageIntent(context: Context, hostId: String?): Intent =
    cn.sparkon.tutti.system.InternalIntentAuth.sign(
        context,
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(MainActivity.EXTRA_OPEN_USAGE_HOST_ID, hostId.orEmpty())
        },
    )

private fun overviewIntent(context: Context): Intent =
    cn.sparkon.tutti.system.InternalIntentAuth.sign(
        context,
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(LiveUpdatesController.EXTRA_OPEN_OVERVIEW, true)
        },
    )

private fun newSessionIntent(context: Context, hostId: String? = null): Intent =
    cn.sparkon.tutti.system.InternalIntentAuth.sign(
        context,
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(MainActivity.EXTRA_OPEN_NEW_SESSION, true)
            if (!hostId.isNullOrBlank()) {
                putExtra(KettuNotificationManager.EXTRA_HOST_ID, hostId)
            }
        },
    )

private fun sessionOrTaskIntent(context: Context, item: WidgetSessionItem): Intent =
    cn.sparkon.tutti.system.InternalIntentAuth.sign(
        context,
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            if (item.hostId.isNotBlank() && item.sessionId.isNotBlank()) {
                putExtra(KettuNotificationManager.EXTRA_HOST_ID, item.hostId)
                if (item.isTask) {
                    putExtra(MainActivity.EXTRA_TASK_ID, item.sessionId)
                } else {
                    putExtra(KettuNotificationManager.EXTRA_SESSION_ID, item.sessionId)
                }
            }
        },
    )

private fun quickApprovalBroadcastIntent(
    context: Context,
    action: String,
    hostId: String,
    sessionId: String,
    requestId: String,
    optionId: String?,
): Intent = Intent(context, NotificationActionReceiver::class.java).apply {
    this.action = action
    // Widget actions share a request code. Android ignores extras when matching pending intents.
    data = Uri.Builder().scheme("tutti").authority("widget-approval")
        .appendPath(hostId).appendPath(sessionId).appendPath(requestId)
        .apply { if (optionId != null) appendPath(optionId) }
        .build()
    putExtra(KettuNotificationManager.EXTRA_HOST_ID, hostId)
    putExtra(KettuNotificationManager.EXTRA_SESSION_ID, sessionId)
    putExtra(KettuNotificationManager.EXTRA_REQUEST_ID, requestId)
    if (optionId != null) putExtra(KettuNotificationManager.EXTRA_OPTION_ID, optionId)
    putExtra(KettuNotificationManager.EXTRA_NOTIFICATION_ID, KettuNotificationManager.sessionNotificationId(hostId, sessionId))
}

private fun levelColorProvider(level: PlanLimitLevel) = when (level) {
    PlanLimitLevel.BAD -> WidgetPalette.limitBad
    PlanLimitLevel.WARN -> WidgetPalette.limitWarn
    PlanLimitLevel.OK -> WidgetPalette.limitOk
}

private fun severityLevel(severity: WidgetLimitSeverity): PlanLimitLevel = when (severity) {
    WidgetLimitSeverity.BAD -> PlanLimitLevel.BAD
    WidgetLimitSeverity.WARN -> PlanLimitLevel.WARN
    WidgetLimitSeverity.NORMAL -> PlanLimitLevel.OK
}

/** Shared widget header aligned with Home counts (`3 need you · 2 running` + blue `+ New`). */
@Composable
private fun SessionsWidgetHeader(
    snapshot: WidgetSessionsSnapshot,
    showNewButton: Boolean = snapshot.hasPairedHosts,
) {
    val context = LocalContext.current
    Row(
        modifier = GlanceModifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (snapshot.waitingCount > 0) {
            val waitingLabel = NotificationReplySupport.formatWaitingCountHeadline(
                count = snapshot.waitingCount,
                singleText = KettuStrings.t("1 needs you"),
                pluralFormatter = { KettuStrings.tf("%lld need you", it) },
            )
            Text(
                text = "● $waitingLabel",
                style = TextStyle(
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold,
                    color = WidgetPalette.waitingAccent,
                ),
                maxLines = 1,
            )
            if (snapshot.runningCount > 0) {
                Spacer(GlanceModifier.width(5.dp))
                Text(
                    text = "·",
                    style = TextStyle(fontSize = 12.sp, color = WidgetPalette.faint),
                    maxLines = 1,
                )
                Spacer(GlanceModifier.width(5.dp))
                Text(
                    text = KettuStrings.tf("%lld running", snapshot.runningCount),
                    style = TextStyle(
                        fontSize = 11.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = WidgetPalette.controlBlue,
                    ),
                    maxLines = 1,
                    modifier = GlanceModifier.defaultWeight(),
                )
            } else {
                Spacer(GlanceModifier.defaultWeight())
            }
        } else if (snapshot.runningCount > 0) {
            Text(
                text = KettuStrings.tf("%lld running", snapshot.runningCount),
                style = TextStyle(
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.Bold,
                    color = WidgetPalette.ink,
                ),
                maxLines = 1,
                modifier = GlanceModifier.defaultWeight(),
            )
        } else {
            Text(
                text = KettuStrings.t("Sessions"),
                style = TextStyle(
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.Bold,
                    color = WidgetPalette.ink,
                ),
                maxLines = 1,
                modifier = GlanceModifier.defaultWeight(),
            )
        }
        if (showNewButton) {
            Spacer(GlanceModifier.width(6.dp))
            Box(
                modifier = GlanceModifier
                    .background(WidgetPalette.primaryBlueBg)
                    .cornerRadius(10.dp)
                    .clickable(actionStartActivity(newSessionIntent(context)))
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            ) {
                Text(
                    text = "+ ${KettuStrings.t("New (create)")}",
                    style = TextStyle(
                        fontSize = 10.5.sp,
                        fontWeight = FontWeight.Bold,
                        color = WidgetPalette.primaryBlueInk,
                    ),
                    maxLines = 1,
                )
            }
        }
    }
}

/** Plan Limits home-screen Glance widget featuring adaptive light/dark rings and deep-linking. */
class PlanLimitsWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val snapshot = WidgetSnapshotStore.readPlan(context)
        provideContent {
            PlanLimitsWidgetContent(snapshot)
        }
    }
}

@Composable
private fun PlanLimitsWidgetContent(snapshot: WidgetPlanSnapshot) {
    val context = LocalContext.current
    val isDark = context.isNightTheme()
    val mode = PlanLimitDisplayMode.resolve(snapshot.displayMode)
    val nowMs = System.currentTimeMillis().toDouble()
    val leadHostId = snapshot.accounts.firstOrNull()?.hostId?.takeIf { it.isNotBlank() }

    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(WidgetPalette.surface)
            .cornerRadius(20.dp)
            .clickable(actionStartActivity(usageIntent(context, leadHostId)))
            .padding(12.dp),
    ) {
        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Plan limits"),
                style = TextStyle(
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.Bold,
                    color = WidgetPalette.ink,
                ),
                maxLines = 1,
                modifier = GlanceModifier.defaultWeight(),
            )
            if (snapshot.accounts.isNotEmpty()) {
                Spacer(GlanceModifier.width(6.dp))
                Box(
                    modifier = GlanceModifier
                        .background(WidgetPalette.subtle)
                        .cornerRadius(6.dp)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                ) {
                    Text(
                        text = if (mode == PlanLimitDisplayMode.LEFT) {
                            KettuStrings.t("Plan limit display: Left")
                        } else {
                            KettuStrings.t("Plan limit display: Used")
                        },
                        style = TextStyle(
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Medium,
                            color = WidgetPalette.ink3,
                        ),
                    )
                }
            }
        }
        Spacer(GlanceModifier.height(8.dp))
        if (snapshot.accounts.isEmpty()) {
            Column(
                modifier = GlanceModifier.fillMaxSize(),
                verticalAlignment = Alignment.Bottom,
            ) {
                Text(
                    text = KettuStrings.t("No plan limits yet"),
                    style = TextStyle(
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.Bold,
                        color = WidgetPalette.ink,
                    ),
                    maxLines = 1,
                )
                Spacer(GlanceModifier.height(3.dp))
                Text(
                    text = KettuStrings.t("Open Kettu once an agent on your computer reports its limits."),
                    style = TextStyle(fontSize = 11.5.sp, color = WidgetPalette.ink3),
                    maxLines = 2,
                )
            }
        } else {
            val cards = snapshot.accounts.take(3).map { resolveWidgetLimitCard(it, mode, nowMs) }
            cards.forEachIndexed { index, card ->
                if (index > 0) Spacer(GlanceModifier.height(6.dp))
                val cardBg = when (card.severity) {
                    WidgetLimitSeverity.BAD -> WidgetPalette.badBg
                    WidgetLimitSeverity.WARN -> WidgetPalette.warnBg
                    WidgetLimitSeverity.NORMAL -> WidgetPalette.rowBg
                }
                val ringBitmap = renderPlanRingsBitmap(
                    rings = card.rings,
                    sizePx = 112,
                    strokePx = if (card.rings.size > 1) 12f else 14f,
                    gapPx = 5f,
                    isDark = isDark,
                )
                Row(
                    modifier = GlanceModifier
                        .fillMaxWidth()
                        .background(cardBg)
                        .cornerRadius(12.dp)
                        .clickable(actionStartActivity(usageIntent(context, card.hostId.ifBlank { leadHostId })))
                        .padding(horizontal = 9.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Image(
                        provider = ImageProvider(ringBitmap),
                        contentDescription = listOfNotNull(card.title, card.leadPool, "${card.primaryShownPercent}%")
                            .joinToString(" "),
                        modifier = GlanceModifier.size(38.dp),
                    )
                    Spacer(GlanceModifier.width(9.dp))
                    Column(modifier = GlanceModifier.defaultWeight()) {
                        Row(
                            modifier = GlanceModifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val heading = buildString {
                                append(card.title)
                                card.scopedLabel?.let { append(" · ").append(it) }
                            }
                            Text(
                                text = heading,
                                style = TextStyle(
                                    fontSize = 12.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = WidgetPalette.ink,
                                ),
                                maxLines = 1,
                                modifier = GlanceModifier.defaultWeight(),
                            )
                            if (card.showsHighBadge) {
                                Text(
                                    text = if (card.isReached) KettuStrings.t("Plan limit: Full") else KettuStrings.t("High"),
                                    style = TextStyle(
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = WidgetPalette.limitBad,
                                    ),
                                )
                            } else if (!card.tier.isNullOrBlank()) {
                                Text(
                                    text = card.tier,
                                    style = TextStyle(
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Medium,
                                        color = WidgetPalette.ink3,
                                    ),
                                )
                            }
                        }
                        Spacer(GlanceModifier.height(2.dp))
                        card.detailRows.forEach { detail ->
                            Row(
                                modifier = GlanceModifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                val label = @Composable {
                                    Text(
                                        text = detail.label,
                                        style = TextStyle(fontSize = 11.sp, color = WidgetPalette.ink3),
                                        maxLines = 1,
                                    )
                                }
                                val percent = @Composable {
                                    Text(
                                        text = "${detail.shownPercent}%",
                                        style = TextStyle(
                                            fontSize = 11.5.sp,
                                            fontWeight = FontWeight.Bold,
                                            color = levelColorProvider(detail.level),
                                        ),
                                        maxLines = 1,
                                    )
                                }
                                // A pool's name can fill the small size, so its percentage comes first.
                                val percentFirst = card.leadPool != null
                                if (percentFirst) percent() else label()
                                Spacer(GlanceModifier.width(5.dp))
                                if (percentFirst) label() else percent()
                                if (detail.resetText.isNotBlank()) {
                                    Spacer(GlanceModifier.width(6.dp))
                                    Text(
                                        text = detail.resetText,
                                        style = TextStyle(fontSize = 10.5.sp, color = WidgetPalette.faint),
                                        maxLines = 1,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

class PlanLimitsWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = PlanLimitsWidget()
}

/** Sessions home-screen Glance widget with Kettu blue tint Allow once, Deny, and Home count parity. */
class SessionsWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val snapshot = WidgetSnapshotStore.readSessions(context)
        val externalAllowRequiresUnlock = AppLockController.requiresUnlockToAllowExternally(context)
        val showLockScreenDetails = KettuNotificationManager.readsLockScreenDetails(context)
        provideContent {
            SessionsWidgetContent(
                snapshot = snapshot,
                externalAllowRequiresUnlock = externalAllowRequiresUnlock,
                showLockScreenDetails = showLockScreenDetails,
            )
        }
    }
}

@Composable
private fun SessionsWidgetContent(
    snapshot: WidgetSessionsSnapshot,
    externalAllowRequiresUnlock: Boolean = false,
    showLockScreenDetails: Boolean = true,
) {
    val context = LocalContext.current
    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(WidgetPalette.surface)
            .cornerRadius(20.dp)
            .clickable(actionStartActivity(overviewIntent(context)))
            .padding(12.dp),
    ) {
        SessionsWidgetHeader(snapshot = snapshot)
        Spacer(GlanceModifier.height(8.dp))
        if (snapshot.topSessions.isEmpty()) {
            Column(
                modifier = GlanceModifier.fillMaxSize(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = if (snapshot.hasPairedHosts) {
                        KettuStrings.t("All clear")
                    } else {
                        KettuStrings.t("Open Kettu")
                    },
                    style = TextStyle(
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Bold,
                        color = WidgetPalette.ink,
                    ),
                    maxLines = 1,
                )
                Spacer(GlanceModifier.height(2.dp))
                Text(
                    text = if (snapshot.hasPairedHosts) {
                        KettuStrings.t("Nothing needs you, and nothing runs.")
                    } else {
                        KettuStrings.t("Connect a computer to see live sessions here.")
                    },
                    style = TextStyle(fontSize = 11.5.sp, color = WidgetPalette.ink3),
                    maxLines = 2,
                )
            }
        } else {
            val lead = snapshot.topSessions.first()
            if (lead.waiting) {
                WaitingLeadCard(
                    context = context,
                    item = lead,
                    externalAllowRequiresUnlock = externalAllowRequiresUnlock,
                    showLockScreenDetails = showLockScreenDetails,
                )
                snapshot.topSessions.drop(1).take(1).forEach { secondary ->
                    Spacer(GlanceModifier.height(6.dp))
                    CompactSessionRow(context = context, item = secondary)
                }
            } else {
                snapshot.topSessions.take(3).forEachIndexed { idx, item ->
                    if (idx > 0) Spacer(GlanceModifier.height(5.dp))
                    CompactSessionRow(context = context, item = item)
                }
            }
        }
    }
}

@Composable
private fun WaitingLeadCard(
    context: Context,
    item: WidgetSessionItem,
    externalAllowRequiresUnlock: Boolean = false,
    showLockScreenDetails: Boolean = true,
) {
    val approval = resolveWidgetSessionApproval(
        item = item,
        externalAllowRequiresUnlock = externalAllowRequiresUnlock,
        showLockScreenDetails = showLockScreenDetails,
    )
    Column(
        modifier = GlanceModifier
            .fillMaxWidth()
            .background(WidgetPalette.waitingBg)
            .cornerRadius(12.dp)
            .clickable(actionStartActivity(sessionOrTaskIntent(context, item)))
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = item.title,
                style = TextStyle(
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.Bold,
                    color = WidgetPalette.ink,
                ),
                maxLines = 1,
                modifier = GlanceModifier.defaultWeight(),
            )
            if (item.hostName.isNotBlank()) {
                Spacer(GlanceModifier.width(6.dp))
                Text(
                    text = item.hostName,
                    style = TextStyle(fontSize = 10.5.sp, color = WidgetPalette.faint),
                    maxLines = 1,
                )
            }
        }
        if (approval.summary.isNotBlank()) {
            Spacer(GlanceModifier.height(2.dp))
            Text(
                text = approval.summary,
                style = TextStyle(fontSize = 11.sp, color = WidgetPalette.ink2),
                maxLines = if (approval.canQuickAllowOnce) 2 else 1,
            )
        }
        Spacer(GlanceModifier.height(7.dp))
        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (approval.canQuickDeny && approval.requestId != null) {
                Box(
                    modifier = GlanceModifier
                        .defaultWeight()
                        .background(WidgetPalette.subtle)
                        .cornerRadius(9.dp)
                        .clickable(
                            actionSendBroadcast(
                                quickApprovalBroadcastIntent(
                                    context = context,
                                    action = KettuNotificationManager.ACTION_DENY,
                                    hostId = item.hostId,
                                    sessionId = item.sessionId,
                                    requestId = approval.requestId,
                                    optionId = null,
                                ),
                            ),
                        )
                        .padding(vertical = 5.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = KettuStrings.t("Deny"),
                        style = TextStyle(
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold,
                            color = WidgetPalette.ink,
                        ),
                        maxLines = 1,
                    )
                }
                Spacer(GlanceModifier.width(6.dp))
            }

            if (approval.canQuickAllowOnce && approval.requestId != null && approval.allowOptionId != null) {
                // Primary Allow once button uses Kettu blue tint (#3C85E9 light / #4D8DFF dark).
                Box(
                    modifier = GlanceModifier
                        .defaultWeight()
                        .background(WidgetPalette.primaryBlueBg)
                        .cornerRadius(9.dp)
                        .clickable(
                            actionSendBroadcast(
                                quickApprovalBroadcastIntent(
                                    context = context,
                                    action = KettuNotificationManager.ACTION_ALLOW_ONCE,
                                    hostId = item.hostId,
                                    sessionId = item.sessionId,
                                    requestId = approval.requestId,
                                    optionId = approval.allowOptionId,
                                ),
                            ),
                        )
                        .padding(vertical = 5.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = KettuStrings.t("Allow once"),
                        style = TextStyle(
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold,
                            color = WidgetPalette.primaryBlueInk,
                        ),
                        maxLines = 1,
                    )
                }
            } else {
                Box(
                    modifier = GlanceModifier
                        .defaultWeight()
                        .background(
                            if (approval.isDestructive) WidgetPalette.subtle else WidgetPalette.primaryBlueBg,
                        )
                        .cornerRadius(9.dp)
                        .clickable(actionStartActivity(sessionOrTaskIntent(context, item)))
                        .padding(vertical = 5.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = if (approval.requireBiometricForAllow) {
                            KettuStrings.t("Open to allow")
                        } else {
                            KettuStrings.t("Open")
                        },
                        style = TextStyle(
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold,
                            color = if (approval.isDestructive) WidgetPalette.ink else WidgetPalette.primaryBlueInk,
                        ),
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

@Composable
private fun CompactSessionRow(
    context: Context,
    item: WidgetSessionItem,
) {
    val dot = when {
        item.waiting -> "● "
        item.running -> "◌ "
        else -> ""
    }
    val titleColor = if (item.waiting) WidgetPalette.waitingAccent else WidgetPalette.ink
    val rowBg = if (item.waiting) WidgetPalette.waitingBg else WidgetPalette.rowBg
    val trailing = buildString {
        if (item.planTotal > 0) {
            append("${item.planDone}/${item.planTotal}")
            if (item.hostName.isNotBlank()) append(" · ")
        }
        append(item.hostName)
    }
    Row(
        modifier = GlanceModifier
            .fillMaxWidth()
            .background(rowBg)
            .cornerRadius(10.dp)
            .clickable(actionStartActivity(sessionOrTaskIntent(context, item)))
            .padding(horizontal = 9.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = "$dot${item.title}",
            style = TextStyle(
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                color = titleColor,
            ),
            maxLines = 1,
            modifier = GlanceModifier.defaultWeight(),
        )
        if (trailing.isNotBlank()) {
            Spacer(GlanceModifier.width(6.dp))
            Text(
                text = trailing,
                style = TextStyle(fontSize = 10.5.sp, color = WidgetPalette.faint),
                maxLines = 1,
            )
        }
    }
}

class SessionsWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = SessionsWidget()
}

/**
 * Combined Overview home-screen Glance widget (hi-fi `g13-system` `_wg-overview.html`):
 * pairs the top waiting/active session with a Kettu blue `Allow` action and up to three compact
 * subscription quota bars below.
 */
class OverviewWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val sessions = WidgetSnapshotStore.readSessions(context)
        val plan = WidgetSnapshotStore.readPlan(context)
        val externalAllowRequiresUnlock = AppLockController.requiresUnlockToAllowExternally(context)
        val showLockScreenDetails = KettuNotificationManager.readsLockScreenDetails(context)
        provideContent {
            OverviewWidgetContent(
                sessions = sessions,
                plan = plan,
                externalAllowRequiresUnlock = externalAllowRequiresUnlock,
                showLockScreenDetails = showLockScreenDetails,
            )
        }
    }
}

@Composable
private fun OverviewWidgetContent(
    sessions: WidgetSessionsSnapshot,
    plan: WidgetPlanSnapshot,
    externalAllowRequiresUnlock: Boolean = false,
    showLockScreenDetails: Boolean = true,
) {
    val context = LocalContext.current
    val isDark = context.isNightTheme()
    val mode = PlanLimitDisplayMode.resolve(plan.displayMode)
    val nowMs = System.currentTimeMillis().toDouble()
    val cards = plan.accounts.take(3).map { resolveWidgetLimitCard(it, mode, nowMs) }
    val lead = sessions.topSessions.firstOrNull()

    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(WidgetPalette.surface)
            .cornerRadius(20.dp)
            .clickable(actionStartActivity(overviewIntent(context)))
            .padding(12.dp),
    ) {
        SessionsWidgetHeader(snapshot = sessions)
        Spacer(GlanceModifier.height(8.dp))

        if (lead != null) {
            val approval = if (lead.waiting) {
                resolveWidgetSessionApproval(
                    item = lead,
                    externalAllowRequiresUnlock = externalAllowRequiresUnlock,
                    showLockScreenDetails = showLockScreenDetails,
                )
            } else {
                null
            }
            Row(
                modifier = GlanceModifier
                    .fillMaxWidth()
                    .background(if (lead.waiting) WidgetPalette.waitingBg else WidgetPalette.rowBg)
                    .cornerRadius(12.dp)
                    .clickable(actionStartActivity(sessionOrTaskIntent(context, lead)))
                    .padding(horizontal = 9.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = GlanceModifier.defaultWeight()) {
                    Text(
                        text = lead.title,
                        style = TextStyle(
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Bold,
                            color = WidgetPalette.ink,
                        ),
                        maxLines = 1,
                    )
                    val detailLine = approval?.summary?.takeIf { it.isNotBlank() } ?: lead.hostName
                    if (detailLine.isNotBlank()) {
                        Text(
                            text = detailLine,
                            style = TextStyle(fontSize = 10.5.sp, color = WidgetPalette.ink3),
                            maxLines = if (approval?.canQuickAllowOnce == true) 2 else 1,
                        )
                    }
                }
                if (lead.waiting && approval != null) {
                    Spacer(GlanceModifier.width(8.dp))
                    if (approval.canQuickAllowOnce && approval.requestId != null && approval.allowOptionId != null) {
                        Box(
                            modifier = GlanceModifier
                                .background(WidgetPalette.primaryBlueBg)
                                .cornerRadius(8.dp)
                                .clickable(
                                    actionSendBroadcast(
                                        quickApprovalBroadcastIntent(
                                            context = context,
                                            action = KettuNotificationManager.ACTION_ALLOW_ONCE,
                                            hostId = lead.hostId,
                                            sessionId = lead.sessionId,
                                            requestId = approval.requestId,
                                            optionId = approval.allowOptionId,
                                        ),
                                    ),
                                )
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Allow"),
                                style = TextStyle(
                                    fontSize = 10.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = WidgetPalette.primaryBlueInk,
                                ),
                                maxLines = 1,
                            )
                        }
                    } else {
                        Box(
                            modifier = GlanceModifier
                                .background(WidgetPalette.subtle)
                                .cornerRadius(8.dp)
                                .clickable(actionStartActivity(sessionOrTaskIntent(context, lead)))
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Open"),
                                style = TextStyle(
                                    fontSize = 10.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = WidgetPalette.ink,
                                ),
                                maxLines = 1,
                            )
                        }
                    }
                }
            }
        } else {
            Text(
                text = if (sessions.hasPairedHosts) {
                    KettuStrings.t("All clear")
                } else {
                    KettuStrings.t("Open Kettu")
                },
                style = TextStyle(
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = WidgetPalette.ink3,
                ),
                maxLines = 1,
            )
        }

        Spacer(GlanceModifier.defaultWeight())

        if (cards.isNotEmpty()) {
            Spacer(GlanceModifier.height(8.dp))
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                cards.forEachIndexed { idx, card ->
                    if (idx > 0) Spacer(GlanceModifier.width(10.dp))
                    val level = severityLevel(card.severity)
                    val barBitmap = renderLimitBarBitmap(
                        percent = card.primaryShownPercent,
                        level = level,
                        isDark = isDark,
                    )
                    Column(
                        modifier = GlanceModifier
                            .defaultWeight()
                            .clickable(actionStartActivity(usageIntent(context, card.hostId.ifBlank { null }))),
                    ) {
                        Row(
                            modifier = GlanceModifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = card.leadPool ?: card.title,
                                style = TextStyle(fontSize = 10.5.sp, color = WidgetPalette.ink2),
                                maxLines = 1,
                                modifier = GlanceModifier.defaultWeight(),
                            )
                            Text(
                                text = "${card.primaryShownPercent}%",
                                style = TextStyle(
                                    fontSize = 10.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = levelColorProvider(level),
                                ),
                                maxLines = 1,
                            )
                        }
                        Spacer(GlanceModifier.height(3.dp))
                        Image(
                            provider = ImageProvider(barBitmap),
                            contentDescription = listOfNotNull(card.title, card.leadPool, "${card.primaryShownPercent}%")
                                .joinToString(" "),
                            modifier = GlanceModifier.fillMaxWidth().height(5.dp),
                        )
                    }
                }
            }
        }
    }
}

class OverviewWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = OverviewWidget()
}
