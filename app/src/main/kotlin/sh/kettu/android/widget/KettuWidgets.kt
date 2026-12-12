package cn.sparkon.tutti.widget

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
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
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.updateAll
import androidx.glance.background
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
import androidx.glance.unit.ColorProvider
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import cn.sparkon.tutti.system.KettuNotificationManager
import cn.sparkon.tutti.system.LiveUpdatesController
import sh.kettu.kit.model.CardWindow
import sh.kettu.kit.model.PlanLimit
import sh.kettu.kit.model.PlanLimitDisplayMode
import sh.kettu.kit.model.PlanLimitLevel
import sh.kettu.kit.model.WidgetWindowResolver
import sh.kettu.kit.model.WidgetWindowSelection
import sh.kettu.kit.model.widgetBriefLabel
import java.io.File
import kotlin.math.max

/** Lightweight on-disk snapshot powering the Plan Limits Glance widget. */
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
    val severity: WidgetLimitSeverity,
    val isReached: Boolean,
)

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
            severity = severity,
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
        severity = severity,
        isReached = used >= 100,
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

/**
 * Renders concentric progress rings (matching iOS `PlanRings`: outer longest window, inner shorter
 * window, clockwise from -90°, round caps) into an Android [Bitmap] for Glance `ImageProvider`.
 */
internal fun renderPlanRingsBitmap(
    rings: List<WidgetRingSpec>,
    sizePx: Int = 120,
    strokePx: Float = 13f,
    gapPx: Float = 6f,
): Bitmap {
    val safeSize = sizePx.coerceAtLeast(32)
    val bitmap = Bitmap.createBitmap(safeSize, safeSize, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = strokePx
        color = 0x1A1F1F1F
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
            PlanLimitLevel.BAD -> 0xFFDC3F3A.toInt()
            PlanLimitLevel.WARN -> 0xFFD4A017.toInt()
            PlanLimitLevel.OK -> 0xFF2A78D6.toInt()
        }
        val sweep = (spec.shownPercent.coerceIn(0, 100) / 100f) * 360f
        if (sweep > 0.5f) {
            canvas.drawArc(rect, -90f, sweep, false, arcPaint)
        }
    }
    return bitmap
}

/** Persists lightweight widget snapshots and triggers Glance widget updates. */
object WidgetSnapshotStore {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    private fun planFile(context: Context) = File(context.filesDir, "widget_plan_snapshot.json")
    private fun sessionsFile(context: Context) = File(context.filesDir, "widget_sessions_snapshot.json")

    suspend fun savePlan(context: Context, snapshot: WidgetPlanSnapshot) {
        runCatching { planFile(context).writeText(json.encodeToString(snapshot)) }
        runCatching { PlanLimitsWidget().updateAll(context) }
    }

    fun readPlan(context: Context): WidgetPlanSnapshot {
        return runCatching {
            val file = planFile(context)
            if (file.exists()) json.decodeFromString<WidgetPlanSnapshot>(file.readText())
            else WidgetPlanSnapshot()
        }.getOrDefault(WidgetPlanSnapshot())
    }

    suspend fun saveSessions(context: Context, snapshot: WidgetSessionsSnapshot) {
        runCatching { sessionsFile(context).writeText(json.encodeToString(snapshot)) }
        runCatching { SessionsWidget().updateAll(context) }
    }

    fun readSessions(context: Context): WidgetSessionsSnapshot {
        return runCatching {
            val file = sessionsFile(context)
            if (file.exists()) json.decodeFromString<WidgetSessionsSnapshot>(file.readText())
            else WidgetSessionsSnapshot()
        }.getOrDefault(WidgetSessionsSnapshot())
    }
}

private fun usageIntent(context: Context, hostId: String?): Intent =
    Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        putExtra(MainActivity.EXTRA_OPEN_USAGE_HOST_ID, hostId.orEmpty())
    }

private fun overviewIntent(context: Context): Intent =
    Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        putExtra(LiveUpdatesController.EXTRA_OPEN_OVERVIEW, true)
    }

private fun newSessionIntent(context: Context, hostId: String? = null): Intent =
    Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        putExtra(MainActivity.EXTRA_OPEN_NEW_SESSION, true)
        if (!hostId.isNullOrBlank()) {
            putExtra(KettuNotificationManager.EXTRA_HOST_ID, hostId)
        }
    }

private fun sessionOrTaskIntent(context: Context, item: WidgetSessionItem): Intent =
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
    }

private fun levelColor(level: PlanLimitLevel): Color = when (level) {
    PlanLimitLevel.BAD -> Color(0xFFDC3F3A)
    PlanLimitLevel.WARN -> Color(0xFFD4A017)
    PlanLimitLevel.OK -> Color(0xFF2A78D6)
}

/** Plan Limits home-screen Glance widget featuring concentric dual-ring gauges and deep-linking. */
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
    val mode = PlanLimitDisplayMode.resolve(snapshot.displayMode)
    val nowMs = System.currentTimeMillis().toDouble()
    val leadHostId = snapshot.accounts.firstOrNull()?.hostId?.takeIf { it.isNotBlank() }

    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(ColorProvider(Color(0xFFFFFFFF)))
            .cornerRadius(18.dp)
            .clickable(actionStartActivity(usageIntent(context, leadHostId)))
            .padding(12.dp),
    ) {
        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Kettu · Plan limits"),
                style = TextStyle(fontSize = 12.sp, fontWeight = FontWeight.Medium, color = ColorProvider(Color(0xFF6E6E6E))),
                maxLines = 1,
                modifier = GlanceModifier.defaultWeight(),
            )
            Spacer(GlanceModifier.width(6.dp))
            Box(
                modifier = GlanceModifier
                    .background(ColorProvider(Color(0xFFF3F3F5)))
                    .cornerRadius(5.dp)
                    .padding(horizontal = 6.dp, vertical = 2.dp),
            ) {
                Text(
                    text = if (mode == PlanLimitDisplayMode.LEFT) {
                        KettuStrings.t("Plan limit display: Left")
                    } else {
                        KettuStrings.t("Plan limit display: Used")
                    },
                    style = TextStyle(fontSize = 10.sp, fontWeight = FontWeight.Medium, color = ColorProvider(Color(0xFF6E6E6E))),
                )
            }
        }
        Spacer(GlanceModifier.height(8.dp))
        if (snapshot.accounts.isEmpty()) {
            Box(modifier = GlanceModifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(
                    text = KettuStrings.t("Open Kettu to sync limits"),
                    style = TextStyle(fontSize = 13.sp, color = ColorProvider(Color(0xFF9A9A9A))),
                )
            }
        } else {
            val cards = snapshot.accounts.take(3).map { resolveWidgetLimitCard(it, mode, nowMs) }
            cards.forEachIndexed { index, card ->
                if (index > 0) Spacer(GlanceModifier.height(6.dp))
                val cardBg = when (card.severity) {
                    WidgetLimitSeverity.BAD -> Color(0xFFFEF2F2)
                    WidgetLimitSeverity.WARN -> Color(0xFFFFFBEB)
                    WidgetLimitSeverity.NORMAL -> Color(0xFFF7F7F8)
                }
                val ringBitmap = renderPlanRingsBitmap(
                    rings = card.rings,
                    sizePx = 112,
                    strokePx = if (card.rings.size > 1) 12f else 14f,
                    gapPx = 5f,
                )
                Row(
                    modifier = GlanceModifier
                        .fillMaxWidth()
                        .background(ColorProvider(cardBg))
                        .cornerRadius(12.dp)
                        .clickable(actionStartActivity(usageIntent(context, card.hostId.ifBlank { leadHostId })))
                        .padding(horizontal = 9.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Image(
                        provider = ImageProvider(ringBitmap),
                        contentDescription = "${card.title} ${card.primaryShownPercent}%",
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
                                    color = ColorProvider(Color(0xFF1F1F1F)),
                                ),
                                maxLines = 1,
                                modifier = GlanceModifier.defaultWeight(),
                            )
                            if (card.severity == WidgetLimitSeverity.BAD) {
                                Text(
                                    text = if (card.isReached) KettuStrings.t("Plan limit: Full") else KettuStrings.t("High"),
                                    style = TextStyle(
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = ColorProvider(Color(0xFFDC3F3A)),
                                    ),
                                )
                            } else if (!card.tier.isNullOrBlank()) {
                                Text(
                                    text = card.tier,
                                    style = TextStyle(
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Medium,
                                        color = ColorProvider(Color(0xFF6E6E6E)),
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
                                Text(
                                    text = detail.label,
                                    style = TextStyle(fontSize = 11.sp, color = ColorProvider(Color(0xFF6E6E6E))),
                                    maxLines = 1,
                                )
                                Spacer(GlanceModifier.width(5.dp))
                                Text(
                                    text = "${detail.shownPercent}%",
                                    style = TextStyle(
                                        fontSize = 11.5.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = ColorProvider(levelColor(detail.level)),
                                    ),
                                    maxLines = 1,
                                )
                                if (detail.resetText.isNotBlank()) {
                                    Spacer(GlanceModifier.width(6.dp))
                                    Text(
                                        text = detail.resetText,
                                        style = TextStyle(fontSize = 10.5.sp, color = ColorProvider(Color(0xFF8E8E93))),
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

/** Sessions home-screen Glance widget with direct session/task/overview/new-session deep links. */
class SessionsWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val snapshot = WidgetSnapshotStore.readSessions(context)
        provideContent {
            SessionsWidgetContent(snapshot)
        }
    }
}

@Composable
private fun SessionsWidgetContent(snapshot: WidgetSessionsSnapshot) {
    val context = LocalContext.current
    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(ColorProvider(Color(0xFFFFFFFF)))
            .cornerRadius(18.dp)
            .clickable(actionStartActivity(overviewIntent(context)))
            .padding(12.dp),
    ) {
        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = "Kettu",
                style = TextStyle(fontSize = 13.sp, fontWeight = FontWeight.Bold, color = ColorProvider(Color(0xFF1F1F1F))),
            )
            Spacer(GlanceModifier.width(8.dp))
            if (snapshot.waitingCount > 0) {
                Text(
                    text = KettuStrings.tf("%lld waiting", snapshot.waitingCount),
                    style = TextStyle(fontSize = 11.5.sp, fontWeight = FontWeight.Medium, color = ColorProvider(Color(0xFFC2410C))),
                    maxLines = 1,
                )
                Spacer(GlanceModifier.width(6.dp))
            }
            Text(
                text = KettuStrings.tf("%lld running", snapshot.runningCount),
                style = TextStyle(fontSize = 11.5.sp, color = ColorProvider(Color(0xFF5C5C5C))),
                maxLines = 1,
                modifier = GlanceModifier.defaultWeight(),
            )
            Spacer(GlanceModifier.width(6.dp))
            Box(
                modifier = GlanceModifier
                    .background(ColorProvider(Color(0xFFF3F3F5)))
                    .cornerRadius(8.dp)
                    .clickable(actionStartActivity(newSessionIntent(context)))
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            ) {
                Text(
                    text = "+ ${KettuStrings.t("New (create)")}",
                    style = TextStyle(fontSize = 11.sp, fontWeight = FontWeight.Medium, color = ColorProvider(Color(0xFF1F1F1F))),
                )
            }
        }
        Spacer(GlanceModifier.height(8.dp))
        if (snapshot.topSessions.isEmpty()) {
            Box(modifier = GlanceModifier.fillMaxSize(), contentAlignment = Alignment.CenterStart) {
                Text(
                    text = KettuStrings.t("All quiet across your computers"),
                    style = TextStyle(fontSize = 13.sp, color = ColorProvider(Color(0xFF9A9A9A))),
                )
            }
        } else {
            snapshot.topSessions.take(3).forEachIndexed { idx, item ->
                if (idx > 0) Spacer(GlanceModifier.height(4.dp))
                val dot = if (item.waiting) "● " else if (item.running) "◌ " else ""
                val titleColor = if (item.waiting) Color(0xFFFA5615) else Color(0xFF1F1F1F)
                val rowBg = if (item.waiting) Color(0xFFFFF4EE) else Color(0xFFF7F7F8)
                val subtitle = buildString {
                    append(item.hostName)
                    if (item.planTotal > 0) {
                        append(" · ")
                        append("${item.planDone}/${item.planTotal}")
                    }
                }
                Column(
                    modifier = GlanceModifier
                        .fillMaxWidth()
                        .background(ColorProvider(rowBg))
                        .cornerRadius(10.dp)
                        .clickable(actionStartActivity(sessionOrTaskIntent(context, item)))
                        .padding(horizontal = 9.dp, vertical = 6.dp),
                ) {
                    Text(
                        text = "$dot${item.title}",
                        style = TextStyle(fontSize = 12.5.sp, fontWeight = FontWeight.Medium, color = ColorProvider(titleColor)),
                        maxLines = 1,
                    )
                    Text(
                        text = subtitle,
                        style = TextStyle(fontSize = 10.5.sp, color = ColorProvider(Color(0xFF6E6E6E))),
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

class SessionsWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = SessionsWidget()
}
