package cn.sparkon.tutti.system

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import androidx.annotation.RequiresApi
import androidx.compose.ui.graphics.toArgb
import androidx.core.app.NotificationManagerCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import cn.sparkon.tutti.theme.DarkKettuColors
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.LightKettuColors
import sh.kettu.kit.model.PlanItem

/**
 * Renders Android 16+ (API 36) standard Promoted Ongoing Live Updates (`POST_PROMOTED_NOTIFICATIONS`
 * + `Notification.ProgressStyle` + `setShortCriticalText`) without any OEM SDKs or polling.
 *
 * Uses dedicated notification ID [LIVE_PROMOTED_NOTIFICATION_ID] so [KettuKeepAliveService] can
 * attach `startForeground()` directly to the active Live Update notification when backgrounded.
 */
class LiveUpdatesController(
    private val context: Context,
    private val scope: CoroutineScope,
    private val onTransientExpired: () -> Unit,
    private val onActiveHeartbeatCheck: () -> Unit = {},
) {
    companion object {
        const val CHANNEL_LIVE_PROMOTED = "kettu_live_promoted"
        const val LIVE_PROMOTED_NOTIFICATION_ID = 90011
        const val ACTION_LIVE_UPDATE_DISMISSED = "cn.sparkon.tutti.action.LIVE_UPDATE_DISMISSED"
        const val EXTRA_DISMISSED_KEY = "live_dismissed_key"
        const val EXTRA_OPEN_OVERVIEW = "open_overview"

        /** 活跃态系统级通知超时租约（30 分钟）：进程被系统冻结或回收后由 SystemUI 兜底自动撤卡。 */
        internal const val ACTIVE_NOTIFICATION_LEASE_MS = LiveUpdateReducer.ACTIVE_STALE_TIMEOUT_MS
        /** 活跃态续约核验与无感刷卡周期（15 分钟）：正常长耗时任务存活时自动续期，防止被误取消。 */
        internal const val ACTIVE_LEASE_RENEW_INTERVAL_MS = 15 * 60_000L

        private const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"
        internal const val SEGMENT_UNIT = 100
        internal const val MAX_PLAN_SEGMENTS = 12
        internal const val MAX_MILESTONE_POINTS = 8
        private const val DISMISS_REQUEST_CODE = 90012
        private const val ALLOW_ACTION_REQUEST_CODE = 90013
        private const val DENY_ACTION_REQUEST_CODE = 90014
        private const val OVERVIEW_ACTION_REQUEST_CODE = 90015
        private const val OPEN_SESSION_ACTION_REQUEST_CODE = 90016

        /** Returns true on Android 16 (API 36) and later where Promoted Live Updates are supported. */
        fun supportsPromotedLiveUpdates(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA

        /** Checks whether the user currently allows promoted live update notifications in Android settings. */
        fun canPostPromotedNotifications(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.BAKLAVA) return false
            return runCatching {
                context.getSystemService(NotificationManager::class.java)?.canPostPromotedNotifications() == true
            }.getOrDefault(false)
        }

        /**
         * Registers the dedicated silent `IMPORTANCE_DEFAULT` promoted Live Updates channel on API 36+.
         * Sound and vibration remain exclusively on `CHANNEL_ATTENTION` and `CHANNEL_UPDATES`.
         */
        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.BAKLAVA) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            val channel = NotificationChannel(
                CHANNEL_LIVE_PROMOTED,
                KettuStrings.t("Live updates"),
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = KettuStrings.t("Live status for active sessions and pending requests")
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private data class RenderKey(
        val phase: LiveUpdatePhase,
        val leadKey: String?,
        val redacted: Boolean,
        val isHeterogeneous: Boolean,
        val title: String,
        val body: String,
        val subText: String?,
        val chipText: String?,
        val planSignature: String?,
        val activeSignature: String,
        val allowOnceSignature: String?,
        val requireBiometricForAllow: Boolean,
        val startedAtMs: Long,
        val tapTarget: LiveTapTarget?,
        val localeTag: String,
        val isDark: Boolean,
    )

    private val iconRasterizer = LiveUpdateIconRasterizer(context)
    private val lock = Any()
    private var lastRenderKey: RenderKey? = null
    private var activeNotification: Notification? = null
    private var activeIsOngoingSession: Boolean = false
    private var lastPostedAtMs: Long = 0L
    private var lastPostedTimeoutDeadlineMs: Long = 0L
    private var expiryJob: Job? = null

    /** 当前是否正在展示活跃态（WAITING / RUNNING）流体云通知，供回到前台时触发状态核验。 */
    fun hasActiveNotification(): Boolean = synchronized(lock) {
        activeNotification != null && activeIsOngoingSession
    }

    /** Returns the currently posted Live Update notification for [KettuKeepAliveService] single-island attach. */
    fun currentActiveNotification(): KettuKeepAliveService.ActiveLiveUpdate? = synchronized(lock) {
        val notif = activeNotification ?: return@synchronized null
        if (!activeIsOngoingSession) return@synchronized null
        KettuKeepAliveService.ActiveLiveUpdate(LIVE_PROMOTED_NOTIFICATION_ID, notif)
    }

    /** Renders or cancels the Android 16+ Promoted Live Update notification for [state]. */
    @SuppressLint("MissingPermission")
    fun render(
        state: LiveUpdateState,
        enabled: Boolean,
        hasPermission: Boolean,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        if (!supportsPromotedLiveUpdates()) return

        if (!enabled || !hasPermission || state.phase == LiveUpdatePhase.IDLE) {
            cancel()
            return
        }

        ensureChannel(context)
        val isDark = isNightMode()
        val palette = if (isDark) DarkKettuColors else LightKettuColors
        val content = buildContent(state, nowMs)
        val planSig = LiveUpdateReducer.planSignature(state.leadPlan, state.leadPlanItems)
        val activeSig = "${state.waitingSessionCount}:${state.waitingRequestCount}:${state.runningSessionCount}:${state.totalActiveCount}"
        val allowOnceSig = buildString {
            append(state.leadAllowOnce?.let { "${it.requestId}:${it.optionId}" }.orEmpty())
            append(':')
            append(state.leadApprovalIsDestructive)
            append(':')
            append(state.leadDenyRequestId.orEmpty())
        }
        val key = RenderKey(
            phase = state.phase,
            leadKey = state.leadKey,
            redacted = state.redacted,
            isHeterogeneous = state.isHeterogeneous,
            title = content.title,
            body = content.body,
            subText = content.subText,
            chipText = content.chipText,
            planSignature = planSig,
            activeSignature = activeSig,
            allowOnceSignature = allowOnceSig,
            requireBiometricForAllow = state.requireBiometricForAllow,
            startedAtMs = state.startedAtMs,
            tapTarget = state.tapTarget,
            localeTag = if (KettuStrings.isChinese()) "zh" else "en",
            isDark = isDark,
        )

        val (shouldPost, maintenancePlan) = synchronized(lock) {
            val plan = resolveLiveUpdateMaintenancePlan(
                state = state,
                lastPostedAtMs = lastPostedAtMs,
                lastPostedTimeoutDeadlineMs = lastPostedTimeoutDeadlineMs,
                nowMs = nowMs,
            )
            val contentChanged = lastRenderKey != key || activeNotification == null
            val needPost = contentChanged || plan.forceRepostForLease
            if (needPost) {
                lastRenderKey = key
            }
            val effectivePlan = if (needPost && !plan.forceRepostForLease && state.isActive) {
                // 若因内容变化即将重发通知，则续约核验起点以本次实际发布时间 nowMs 为准
                resolveLiveUpdateMaintenancePlan(
                    state = state,
                    lastPostedAtMs = nowMs,
                    lastPostedTimeoutDeadlineMs = nowMs + resolveActiveNotificationTimeoutMs(state.expiresAtMs, nowMs),
                    nowMs = nowMs,
                )
            } else {
                plan
            }
            needPost to effectivePlan
        }
        scheduleMaintenanceIfNeeded(maintenancePlan)
        if (!shouldPost) return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            val timeoutMs = if (state.isActive) {
                resolveActiveNotificationTimeoutMs(state.expiresAtMs, nowMs)
            } else {
                state.expiresAtMs?.let { (it - nowMs).coerceAtLeast(1_000L) }
            }
            val notification = buildPromotedNotification(state, content, palette, isDark, nowMs, timeoutMs)
            // 从活跃态切换到 DONE / ERROR 瞬态前先解除前台服务挂靠，避免系统强制保留 FLAG_FOREGROUND_SERVICE 阻塞划走与自动超时退场
            if (!state.isActive) {
                KettuKeepAliveService.detachIfUsing(LIVE_PROMOTED_NOTIFICATION_ID)
            }
            synchronized(lock) {
                activeNotification = notification
                activeIsOngoingSession = state.isActive
                lastPostedAtMs = nowMs
                lastPostedTimeoutDeadlineMs = timeoutMs?.let { nowMs + it } ?: 0L
            }
            runCatching {
                NotificationManagerCompat.from(context).notify(LIVE_PROMOTED_NOTIFICATION_ID, notification)
            }
            if (state.isActive) {
                KettuKeepAliveService.attachToLiveUpdateIfRunning(LIVE_PROMOTED_NOTIFICATION_ID, notification)
            }
        }
    }

    /** Detaches keep-alive if needed and cancels the promoted Live Update notification. */
    fun cancel() {
        val (hadActive, oldJob) = synchronized(lock) {
            val prev = activeNotification != null || lastRenderKey != null
            val prevJob = expiryJob
            expiryJob = null
            lastRenderKey = null
            activeNotification = null
            activeIsOngoingSession = false
            lastPostedAtMs = 0L
            lastPostedTimeoutDeadlineMs = 0L
            prev to prevJob
        }
        oldJob?.cancel()
        KettuKeepAliveService.detachIfUsing(LIVE_PROMOTED_NOTIFICATION_ID)
        if (hadActive || supportsPromotedLiveUpdates()) {
            runCatching {
                NotificationManagerCompat.from(context).cancel(LIVE_PROMOTED_NOTIFICATION_ID)
            }
        }
    }

    private fun scheduleMaintenanceIfNeeded(plan: LiveUpdateMaintenancePlan) {
        val prevJob = synchronized(lock) {
            val old = expiryJob
            expiryJob = null
            old
        }
        prevJob?.cancel()
        val delayMs = plan.nextDelayMs ?: return
        val action = plan.action ?: return
        val nextJob = scope.launch {
            delay(delayMs)
            when (action) {
                LiveUpdateMaintenanceAction.HEARTBEAT_CHECK -> onActiveHeartbeatCheck()
                LiveUpdateMaintenanceAction.EXPIRE_CHECK -> onTransientExpired()
            }
        }
        synchronized(lock) {
            expiryJob = nextJob
        }
    }

    private fun buildContent(state: LiveUpdateState, nowMs: Long): LiveUpdateRenderedContent =
        buildLiveUpdateContent(state, nowMs)

    @RequiresApi(Build.VERSION_CODES.BAKLAVA)
    private fun buildPromotedNotification(
        state: LiveUpdateState,
        content: LiveUpdateRenderedContent,
        palette: KettuColors,
        isDark: Boolean,
        nowMs: Long,
        timeoutAfterMs: Long?,
    ): Notification {
        // Lead-session-first card: always display the lead session's harness mark unless redacted,
        // so the icon matches the card's title and progress bar without duplicate icons on the track.
        val useBrandFallback = state.redacted
        val contentPi = buildTapPendingIntent(state.tapTarget)
        val accentColor = accentColorFor(state.phase, palette)

        val builder = Notification.Builder(context, CHANNEL_LIVE_PROMOTED)
            .setSmallIcon(iconRasterizer.smallIcon(state.leadAgentId, useBrandFallback))
            .setLargeIcon(iconRasterizer.largeIcon(state.leadAgentId, useBrandFallback, isDark))
            .setContentTitle(content.title.ifBlank { KettuStrings.t("Kettu") })
            .setContentText(content.body)
            // D5：活跃态（WAITING/RUNNING）锁定常驻以维持流体云胶囊；瞬态（DONE/ERROR）解除常驻支持随时左滑关闭
            .setOngoing(state.isActive)
            .setAutoCancel(!state.isActive)
            .setColorized(false)
            .setOnlyAlertOnce(true)
            .setColor(accentColor)
            .setCategory(if (state.isActive) Notification.CATEGORY_PROGRESS else Notification.CATEGORY_STATUS)
            .setContentIntent(contentPi)

        // 仅活跃持续任务请求提升为系统 Promoted Ongoing 流体云胶囊，避免非 ongoing 瞬态卡被降级锁定
        if (state.isActive) {
            builder.addExtras(Bundle().apply { putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true) })
        }

        // D2：仅存在明确短状态文案时设置 setShortCriticalText；无多步 Plan 的单会话运行态返回 null，
        // 将 ColorOS 16 居中胶囊右翼自然让位给系统原生实时计时器（Chronometer）
        if (!content.chipText.isNullOrBlank()) {
            builder.setShortCriticalText(content.chipText)
        }

        if (!content.subText.isNullOrBlank()) {
            builder.setSubText(content.subText)
        }

        val timestamp = if (state.isActive) {
            state.startedAtMs.takeIf { it > 0L } ?: nowMs
        } else {
            state.endedAtMs?.takeIf { it > 0L } ?: nowMs
        }
        builder
            .setWhen(timestamp)
            .setShowWhen(true)
            .setUsesChronometer(state.isActive)

        // D5：活跃态使用分段/不确定 ProgressStyle 并附加系统级超时租约兜底；完成与限额瞬态使用满格绿/红 ProgressStyle，普通错误用 BigTextStyle
        if (state.isActive) {
            builder.setStyle(buildActiveProgressStyle(state, palette))
            if (timeoutAfterMs != null) {
                builder.setTimeoutAfter(timeoutAfterMs)
            }
        } else {
            when (resolveTerminalProgressBarSpec(state)) {
                LiveTerminalBarSpec.FullSuccess -> {
                    builder.setStyle(
                        Notification.ProgressStyle()
                            .setStyledByProgress(false)
                            .addProgressSegment(
                                Notification.ProgressStyle.Segment(SEGMENT_UNIT)
                                    .setColor(palette.ok.toArgb()),
                            )
                            .setProgress(SEGMENT_UNIT),
                    )
                }
                LiveTerminalBarSpec.FullLimitDanger -> {
                    builder.setStyle(
                        Notification.ProgressStyle()
                            .setStyledByProgress(false)
                            .addProgressSegment(
                                Notification.ProgressStyle.Segment(SEGMENT_UNIT)
                                    .setColor(palette.dangerStrong.toArgb()),
                            )
                            .setProgress(SEGMENT_UNIT),
                    )
                }
                null -> {
                    builder.setStyle(Notification.BigTextStyle().bigText(content.expandedBody))
                }
            }
            if (timeoutAfterMs != null) {
                builder.setTimeoutAfter(timeoutAfterMs)
            }
            builder.setDeleteIntent(buildDismissPendingIntent(state.leadKey))
        }

        // D3 & D5：按状态与安全开关挂载流体云展开卡原生操作按钮
        applyNotificationActions(builder, resolveLiveNotificationActions(state))

        // 锁屏隐私控制：开启隐藏敏感内容时使用 VISIBILITY_PRIVATE + 脱敏 publicVersion（绝不挂审批按钮）
        if (state.redacted) {
            val publicVersion = Notification.Builder(context, CHANNEL_LIVE_PROMOTED)
                .setSmallIcon(R.drawable.ic_notification_icon)
                .setContentTitle(content.redactedTitle.ifBlank { KettuStrings.t("Kettu") })
                .setContentText(content.redactedBody)
                .setOngoing(state.isActive)
                .setColorized(false)
                .setContentIntent(contentPi)
                .setWhen(timestamp)
                .setShowWhen(true)
                .setUsesChronometer(state.isActive)
                .build()
            builder
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPublicVersion(publicVersion)
        } else {
            builder.setVisibility(Notification.VISIBILITY_PUBLIC)
        }

        return builder.build()
    }

    /** 将纯逻辑解析出的通知动作规格转换为 Android 原生 [Notification.Action] 并挂到展开卡片。 */
    @RequiresApi(Build.VERSION_CODES.BAKLAVA)
    private fun applyNotificationActions(
        builder: Notification.Builder,
        spec: LiveNotificationActionsSpec,
    ) {
        when (spec) {
            LiveNotificationActionsSpec.None -> Unit
            is LiveNotificationActionsSpec.Approval -> {
                if (spec.requestId.isNotBlank()) {
                    val denyPi = KettuNotificationManager.quickActionPendingIntent(
                        context = context,
                        action = KettuNotificationManager.ACTION_DENY,
                        hostId = spec.hostId,
                        sessionId = spec.sessionId,
                        requestId = spec.requestId,
                        optionId = null,
                        notifId = LIVE_PROMOTED_NOTIFICATION_ID,
                        requestCode = DENY_ACTION_REQUEST_CODE,
                    )
                    builder.addAction(
                        Notification.Action.Builder(null, KettuStrings.t("Deny"), denyPi)
                            .setAuthenticationRequired(false)
                            .build(),
                    )
                }
                if (spec.allowOnceEnabled && spec.optionId.isNotBlank()) {
                    val allowPi = KettuNotificationManager.quickActionPendingIntent(
                        context = context,
                        action = KettuNotificationManager.ACTION_ALLOW_ONCE,
                        hostId = spec.hostId,
                        sessionId = spec.sessionId,
                        requestId = spec.requestId,
                        optionId = spec.optionId,
                        notifId = LIVE_PROMOTED_NOTIFICATION_ID,
                        requestCode = ALLOW_ACTION_REQUEST_CODE,
                    )
                    // Require device unlock before allowing from the lock screen.
                    builder.addAction(
                        Notification.Action.Builder(null, KettuStrings.t("Allow once"), allowPi)
                            .setAuthenticationRequired(true)
                            .build(),
                    )
                }
                if (spec.openActionEnabled) {
                    val openPi = buildTapPendingIntent(
                        LiveTapTarget.Session(spec.hostId, spec.sessionId),
                        OPEN_SESSION_ACTION_REQUEST_CODE,
                    )
                    builder.addAction(
                        Notification.Action.Builder(null, KettuStrings.t("Open"), openPi).build(),
                    )
                }
                if (spec.openOverviewEnabled) {
                    val overviewPi = buildTapPendingIntent(LiveTapTarget.Overview, OVERVIEW_ACTION_REQUEST_CODE)
                    builder.addAction(
                        Notification.Action.Builder(null, KettuStrings.t("View all requests"), overviewPi).build(),
                    )
                }
            }
            LiveNotificationActionsSpec.OpenOverview -> {
                val overviewPi = buildTapPendingIntent(LiveTapTarget.Overview, OVERVIEW_ACTION_REQUEST_CODE)
                builder.addAction(
                    Notification.Action.Builder(null, KettuStrings.t("View all requests"), overviewPi).build(),
                )
            }
            is LiveNotificationActionsSpec.DismissTransient -> {
                val dismissPi = buildDismissPendingIntent(spec.leadKey)
                builder.addAction(
                    Notification.Action.Builder(null, KettuStrings.t("Got it"), dismissPi).build(),
                )
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.BAKLAVA)
    private fun buildActiveProgressStyle(
        state: LiveUpdateState,
        palette: KettuColors,
    ): Notification.ProgressStyle {
        // D4：WAITING 语义强调色统一采用 Kettu 狐狸橙（attDot），与桌面端与 iOS 灵动岛完全一致
        val waitingColor = palette.attDot.toArgb()
        val runningColor = palette.control.toArgb()
        val completedColor = palette.ok.toArgb()
        val pendingColor = palette.track.toArgb()
        val activeColor = if (state.phase == LiveUpdatePhase.WAITING) waitingColor else runningColor

        return when (val spec = resolveLiveProgressBarSpec(state)) {
            is LiveProgressBarSpec.Segmented -> {
                val style = Notification.ProgressStyle()
                    .setStyledByProgress(false)
                spec.segments.forEachIndexed { idx, kind ->
                    val segColor = when (kind) {
                        LiveProgressSegmentKind.COMPLETED -> completedColor
                        LiveProgressSegmentKind.ACTIVE -> activeColor
                        LiveProgressSegmentKind.PENDING -> pendingColor
                    }
                    style.addProgressSegment(Notification.ProgressStyle.Segment(SEGMENT_UNIT).setColor(segColor))
                    if (spec.segments.size <= MAX_MILESTONE_POINTS && idx < spec.segments.lastIndex) {
                        val pointColor = if (kind == LiveProgressSegmentKind.COMPLETED) completedColor else pendingColor
                        style.addProgressPoint(
                            Notification.ProgressStyle.Point((idx + 1) * SEGMENT_UNIT).setColor(pointColor),
                        )
                    }
                }
                style.setProgress(spec.progress)
                style
            }
            is LiveProgressBarSpec.Continuous -> {
                Notification.ProgressStyle()
                    .setStyledByProgress(true)
                    .addProgressSegment(Notification.ProgressStyle.Segment(spec.total).setColor(activeColor))
                    .setProgress(spec.done)
            }
            LiveProgressBarSpec.Indeterminate -> {
                Notification.ProgressStyle()
                    .setProgressIndeterminate(true)
            }
        }
    }

    private fun accentColorFor(phase: LiveUpdatePhase, palette: KettuColors): Int =
        resolveLiveAccentColorArgb(phase, palette)

    private fun buildTapPendingIntent(
        target: LiveTapTarget?,
        requestCode: Int = LIVE_PROMOTED_NOTIFICATION_ID,
    ): PendingIntent {
        val intent = when (target) {
            is LiveTapTarget.Session -> KettuNotificationManager.sessionIntent(context, target.hostId, target.sessionId)
            LiveTapTarget.Overview -> Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_OPEN_OVERVIEW, true)
            }
            null -> Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun buildDismissPendingIntent(leadKey: String?): PendingIntent {
        val intent = Intent(context, NotificationActionReceiver::class.java).apply {
            action = ACTION_LIVE_UPDATE_DISMISSED
            if (leadKey != null) putExtra(EXTRA_DISMISSED_KEY, leadKey)
        }
        return PendingIntent.getBroadcast(
            context,
            DISMISS_REQUEST_CODE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun isNightMode(): Boolean {
        val nightMask = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        return nightMask == Configuration.UI_MODE_NIGHT_YES
    }
}

/** 流体云定时维护动作类型：区分活跃态心跳核验与终态/失联到期退场。 */
internal enum class LiveUpdateMaintenanceAction {
    HEARTBEAT_CHECK,
    EXPIRE_CHECK,
}

/** 流体云单次渲染后的系统租约续约决策与下次唤醒计划（纯 JVM 可单测）。 */
internal data class LiveUpdateMaintenancePlan(
    val forceRepostForLease: Boolean,
    val nextDelayMs: Long?,
    val action: LiveUpdateMaintenanceAction?,
)

/** 计算活跃态通知交由系统自动超时退场的 `setTimeoutAfter` 租约时长（下限 5s，上限 30 分钟）。 */
internal fun resolveActiveNotificationTimeoutMs(
    expiresAtMs: Long?,
    nowMs: Long,
): Long {
    val maxLease = LiveUpdatesController.ACTIVE_NOTIFICATION_LEASE_MS
    val remaining = expiresAtMs?.let { it - nowMs } ?: return maxLease
    return remaining.coerceIn(5_000L, maxLease)
}

/**
 * 计算活跃态与瞬态卡片的租约续约重发策略及下一次定时维护唤醒计划：
 * - 活跃态：达到 15 分钟续约间隔或截止时刻明显提前（如主机断线进入 2 分钟宽限）时强制重发刷新系统租约，
 *   并在续约核验点与过期截止点之间选择较早者调度。
 * - 瞬态（DONE / ERROR）：直接按 `expiresAtMs` 调度到期退场。
 */
internal fun resolveLiveUpdateMaintenancePlan(
    state: LiveUpdateState,
    lastPostedAtMs: Long,
    lastPostedTimeoutDeadlineMs: Long,
    nowMs: Long,
): LiveUpdateMaintenancePlan {
    if (state.phase == LiveUpdatePhase.IDLE) {
        return LiveUpdateMaintenancePlan(forceRepostForLease = false, nextDelayMs = null, action = null)
    }

    val expiresAtMs = state.expiresAtMs
    if (!state.isActive) {
        val delayMs = expiresAtMs?.let { (it - nowMs).coerceAtLeast(250L) }
        return LiveUpdateMaintenancePlan(
            forceRepostForLease = false,
            nextDelayMs = delayMs,
            action = if (delayMs != null) LiveUpdateMaintenanceAction.EXPIRE_CHECK else null,
        )
    }

    val renewInterval = LiveUpdatesController.ACTIVE_LEASE_RENEW_INTERVAL_MS
    val leaseExpiredForRepost = lastPostedAtMs > 0L && (nowMs - lastPostedAtMs) >= renewInterval
    val deadlineTightened = expiresAtMs != null &&
        lastPostedTimeoutDeadlineMs > 0L &&
        expiresAtMs + 5_000L < lastPostedTimeoutDeadlineMs
    // 主机从短宽限恢复在线或心跳刷新显著延展过期截止时刻（>= 5 分钟）时同步拉长系统 setTimeoutAfter 租约
    val deadlineSignificantlyExtended = expiresAtMs != null &&
        lastPostedTimeoutDeadlineMs > 0L &&
        expiresAtMs >= lastPostedTimeoutDeadlineMs + 5 * 60_000L
    val forceRepost = leaseExpiredForRepost || deadlineTightened || deadlineSignificantlyExtended

    val effectivePostedAt = if (lastPostedAtMs <= 0L || forceRepost) nowMs else lastPostedAtMs
    val renewAtMs = effectivePostedAt + renewInterval

    return when {
        expiresAtMs != null && expiresAtMs <= renewAtMs -> LiveUpdateMaintenancePlan(
            forceRepostForLease = forceRepost,
            nextDelayMs = (expiresAtMs - nowMs).coerceAtLeast(250L),
            action = LiveUpdateMaintenanceAction.EXPIRE_CHECK,
        )
        else -> LiveUpdateMaintenancePlan(
            forceRepostForLease = forceRepost,
            nextDelayMs = (renewAtMs - nowMs).coerceAtLeast(250L),
            action = LiveUpdateMaintenanceAction.HEARTBEAT_CHECK,
        )
    }
}

/** Pure render-ready text fields for an Android 16 / ColorOS 16 Promoted Live Update card. */
internal data class LiveUpdateRenderedContent(
    val title: String,
    val body: String,
    val expandedBody: String,
    val subText: String?,
    val chipText: String?,
    val redactedTitle: String,
    val redactedBody: String,
)

/** 流体云展开卡片上需要挂载的快捷操作按钮规格（纯 JVM 可单测）。 */
internal sealed interface LiveNotificationActionsSpec {
    data object None : LiveNotificationActionsSpec

    data class Approval(
        val hostId: String,
        val sessionId: String,
        val requestId: String,
        val optionId: String = "",
        val allowOnceEnabled: Boolean,
        val openActionEnabled: Boolean = false,
        val openOverviewEnabled: Boolean = false,
    ) : LiveNotificationActionsSpec

    data object OpenOverview : LiveNotificationActionsSpec

    data class DismissTransient(val leadKey: String?) : LiveNotificationActionsSpec
}

/** 瞬态 DONE / LIMIT 卡片的满格进度条样式规格（纯 JVM 可单测）。 */
internal enum class LiveTerminalBarSpec {
    FullSuccess,
    FullLimitDanger,
}

/** D4：统一解析流体云各生命周期语义强调色（WAITING 为狐狸橙 attDot）。 */
internal fun resolveLiveAccentColorArgb(phase: LiveUpdatePhase, palette: KettuColors): Int = when (phase) {
    LiveUpdatePhase.WAITING -> palette.attDot.toArgb()
    LiveUpdatePhase.RUNNING -> palette.control.toArgb()
    LiveUpdatePhase.DONE -> palette.ok.toArgb()
    LiveUpdatePhase.ERROR -> palette.dangerStrong.toArgb()
    LiveUpdatePhase.IDLE -> palette.fox.toArgb()
}

/** Resolves expanded Live Update / Fluid Cloud notification actions (Deny first, then Allow once / Open). */
internal fun resolveLiveNotificationActions(state: LiveUpdateState): LiveNotificationActionsSpec = when (state.phase) {
    LiveUpdatePhase.WAITING -> when {
        state.redacted -> LiveNotificationActionsSpec.None
        state.leadApprovalIsDestructive &&
            !state.leadHostId.isNullOrBlank() &&
            !state.leadSessionId.isNullOrBlank() -> LiveNotificationActionsSpec.Approval(
                hostId = state.leadHostId,
                sessionId = state.leadSessionId,
                requestId = state.leadDenyRequestId.orEmpty(),
                optionId = "",
                allowOnceEnabled = false,
                openActionEnabled = true,
                openOverviewEnabled = state.waitingRequestCount > 1,
            )
        state.leadAllowOnce != null &&
            !state.leadHostId.isNullOrBlank() &&
            !state.leadSessionId.isNullOrBlank() -> LiveNotificationActionsSpec.Approval(
                hostId = state.leadHostId,
                sessionId = state.leadSessionId,
                requestId = state.leadAllowOnce.requestId,
                optionId = state.leadAllowOnce.optionId,
                allowOnceEnabled = !state.requireBiometricForAllow,
                openActionEnabled = state.requireBiometricForAllow,
                openOverviewEnabled = state.waitingRequestCount > 1,
            )
        state.waitingRequestCount > 1 -> LiveNotificationActionsSpec.OpenOverview
        else -> LiveNotificationActionsSpec.None
    }
    LiveUpdatePhase.DONE,
    LiveUpdatePhase.ERROR,
    -> LiveNotificationActionsSpec.DismissTransient(leadKey = state.leadKey)
    LiveUpdatePhase.RUNNING,
    LiveUpdatePhase.IDLE,
    -> LiveNotificationActionsSpec.None
}

/** D5：决定瞬态完成/限额卡片是否展示满格进度条（普通错误返回 null 使用 BigTextStyle）。 */
internal fun resolveTerminalProgressBarSpec(state: LiveUpdateState): LiveTerminalBarSpec? = when (state.phase) {
    LiveUpdatePhase.DONE -> LiveTerminalBarSpec.FullSuccess
    LiveUpdatePhase.ERROR -> if (state.limitResetsAtMs != null || !state.limitLabel.isNullOrBlank()) {
        LiveTerminalBarSpec.FullLimitDanger
    } else {
        null
    }
    else -> null
}

/** Semantic color role for one step segment inside [LiveProgressBarSpec.Segmented]. */
internal enum class LiveProgressSegmentKind {
    COMPLETED,
    ACTIVE,
    PENDING,
}

/** Pure representation of the Android 16 ProgressStyle bar for an active Live Update notification. */
internal sealed interface LiveProgressBarSpec {
    data class Segmented(
        val segments: List<LiveProgressSegmentKind>,
        val progress: Int,
    ) : LiveProgressBarSpec

    data class Continuous(
        val total: Int,
        val done: Int,
    ) : LiveProgressBarSpec

    data object Indeterminate : LiveProgressBarSpec
}

/**
 * Resolves the lead-session-first notification copy matching iOS Live Activity structure:
 * - Always leads with the highest-priority session's title and current step/request detail rather
 *   than concatenating truncated multi-session titles into one noisy line.
 * - Surfaces extra concurrent activity quietly in `subText` (e.g. `friendMac · +1 running`).
 */
internal fun buildLiveUpdateContent(state: LiveUpdateState, nowMs: Long): LiveUpdateRenderedContent {
    val hostName = state.leadHostName.orEmpty().ifBlank { KettuStrings.t("Kettu") }
    val chip = buildLiveShortCriticalChip(state, nowMs)
    val redactedTitle = buildLiveRedactedTitle(state, hostName)
    val redactedBody = buildLiveRedactedBody(state, nowMs)

    if (state.redacted) {
        return LiveUpdateRenderedContent(
            title = redactedTitle,
            body = redactedBody,
            expandedBody = redactedBody,
            subText = if (state.totalActiveCount >= 2) {
                KettuStrings.tf("+%lld running", (state.totalActiveCount - 1).coerceAtLeast(1))
            } else {
                null
            },
            chipText = chip,
            redactedTitle = redactedTitle,
            redactedBody = redactedBody,
        )
    }

    val sessionTitle = state.leadTitle.orEmpty().ifBlank { KettuStrings.t("Untitled session") }
    val agentLabel = state.leadAgentName?.takeIf { it.isNotBlank() }
    val extraActive = (state.totalActiveCount - 1).coerceAtLeast(0)
    val subText = if (state.isActive && extraActive > 0) {
        listOfNotNull(
            state.leadHostName?.takeIf { it.isNotBlank() },
            KettuStrings.tf("+%lld running", extraActive),
        ).joinToString(" · ").ifBlank { null }
    } else {
        listOfNotNull(
            agentLabel,
            state.leadHostName?.takeIf { it.isNotBlank() },
        ).joinToString(" · ").ifBlank { null }
    }

    return when (state.phase) {
        LiveUpdatePhase.WAITING -> {
            val detail = state.leadApprovalSummary?.takeIf { it.isNotBlank() }
                ?: state.leadDescription?.takeIf { it.isNotBlank() }
                ?: state.leadPlan?.current?.text?.takeIf { it.isNotBlank() }
                ?: state.leadUserPrompt?.takeIf { it.isNotBlank() }
                ?: KettuStrings.t("Waiting for approval")
            val cleanDetail = LiveUpdateMarkdown.cleanSingleLine(detail, 140)
            val title = if (state.waitingRequestCount > 1) {
                KettuStrings.tf("%lld need you", state.waitingRequestCount)
            } else {
                sessionTitle
            }
            val body = if (state.waitingRequestCount > 1) {
                LiveUpdateMarkdown.cleanSingleLine("$sessionTitle · $cleanDetail", 140)
            } else {
                cleanDetail
            }
            LiveUpdateRenderedContent(
                title = title,
                body = body,
                expandedBody = body,
                subText = subText,
                chipText = chip,
                redactedTitle = redactedTitle,
                redactedBody = redactedBody,
            )
        }

        LiveUpdatePhase.RUNNING -> {
            val plan = state.leadPlan
            val hasActivePlan = plan != null && plan.total > 0 && plan.done < plan.total
            val currentStepText = plan?.current?.text?.takeIf { it.isNotBlank() }
                ?: state.leadPlanItems.firstOrNull { it.status == PlanItem.Status.IN_PROGRESS }?.content
            val body = when {
                hasActivePlan && !currentStepText.isNullOrBlank() ->
                    KettuStrings.tf(
                        "Step %lld/%lld · %@",
                        (plan.done + 1).coerceAtMost(plan.total),
                        plan.total,
                        LiveUpdateMarkdown.cleanSingleLine(currentStepText, 96),
                    )
                hasActivePlan ->
                    KettuStrings.tf("%lld/%lld steps", plan.done, plan.total)
                !state.leadUserPrompt.isNullOrBlank() ->
                    LiveUpdateMarkdown.cleanSingleLine(state.leadUserPrompt, 140)
                !state.leadDescription.isNullOrBlank() ->
                    LiveUpdateMarkdown.cleanSingleLine(state.leadDescription, 140)
                else -> KettuStrings.t("Working…")
            }
            LiveUpdateRenderedContent(
                title = sessionTitle,
                body = body,
                expandedBody = body,
                subText = subText,
                chipText = chip,
                redactedTitle = redactedTitle,
                redactedBody = redactedBody,
            )
        }

        LiveUpdatePhase.DONE -> {
            val summary = state.leadReplySummary?.takeIf { it.isNotBlank() }
                ?: state.leadPlan?.takeIf { it.total > 0 }?.let {
                    KettuStrings.tf("Completed %lld/%lld steps", it.done, it.total)
                }
                ?: KettuStrings.t("Turn finished")
            val expandedParts = buildList {
                state.leadUserPrompt?.takeIf { it.isNotBlank() }?.let { prompt ->
                    if (summary != prompt) add(LiveUpdateMarkdown.cleanSingleLine(prompt, 90))
                }
                add(summary)
            }
            LiveUpdateRenderedContent(
                title = sessionTitle,
                body = summary,
                expandedBody = expandedParts.joinToString("\n"),
                subText = subText,
                chipText = chip,
                redactedTitle = redactedTitle,
                redactedBody = redactedBody,
            )
        }

        LiveUpdatePhase.ERROR -> {
            val countdown = LiveUpdateReducer.formatLimitCountdown(state.limitResetsAtMs, nowMs)
            val body = when {
                !state.limitLabel.isNullOrBlank() && countdown != null ->
                    KettuStrings.tf("%@ limit reached · resets in %@", state.limitLabel, countdown)
                !state.limitLabel.isNullOrBlank() ->
                    KettuStrings.tf("%@ limit reached", state.limitLabel)
                state.limitResetsAtMs != null && countdown != null ->
                    KettuStrings.tf("Plan limit reached · resets in %@", countdown)
                state.limitResetsAtMs != null ->
                    KettuStrings.t("Plan limit reached")
                !state.leadError.isNullOrBlank() ->
                    LiveUpdateMarkdown.summarize(state.leadError, 160)
                else -> KettuStrings.t("Session needs attention")
            }
            LiveUpdateRenderedContent(
                title = sessionTitle,
                body = body,
                expandedBody = body,
                subText = subText,
                chipText = chip,
                redactedTitle = redactedTitle,
                redactedBody = redactedBody,
            )
        }

        LiveUpdatePhase.IDLE -> LiveUpdateRenderedContent(
            title = hostName,
            body = "",
            expandedBody = "",
            subText = null,
            chipText = null,
            redactedTitle = hostName,
            redactedBody = "",
        )
    }
}

/**
 * Resolves the active progress bar presentation from the lead session's real plan state.
 * Never fabricates full-color multi-session bars pinned at progress 0; falls back to native
 * indeterminate progress whenever no in-progress multi-step plan exists.
 */
internal fun resolveLiveProgressBarSpec(state: LiveUpdateState): LiveProgressBarSpec {
    if (state.redacted) return LiveProgressBarSpec.Indeterminate

    val items = state.leadPlanItems
    if (items.size in 2..LiveUpdatesController.MAX_PLAN_SEGMENTS &&
        items.any { it.status != PlanItem.Status.COMPLETED }
    ) {
        var completedCount = 0
        var hasInProgress = false
        val segments = items.map { item ->
            when (item.status) {
                PlanItem.Status.COMPLETED -> {
                    completedCount++
                    LiveProgressSegmentKind.COMPLETED
                }
                PlanItem.Status.IN_PROGRESS -> {
                    hasInProgress = true
                    LiveProgressSegmentKind.ACTIVE
                }
                PlanItem.Status.PENDING -> LiveProgressSegmentKind.PENDING
            }
        }
        val totalSpan = items.size * LiveUpdatesController.SEGMENT_UNIT
        val progress = (completedCount * LiveUpdatesController.SEGMENT_UNIT +
            if (hasInProgress) LiveUpdatesController.SEGMENT_UNIT / 2 else 0)
            .coerceIn(0, totalSpan)
        return LiveProgressBarSpec.Segmented(segments = segments, progress = progress)
    }

    val plan = state.leadPlan
    if (plan != null && plan.total >= 2 && plan.done < plan.total) {
        val done = plan.done.coerceIn(0, plan.total)
        return if (plan.total <= LiveUpdatesController.MAX_PLAN_SEGMENTS) {
            val segments = List(plan.total) { idx ->
                when {
                    idx < done -> LiveProgressSegmentKind.COMPLETED
                    idx == done -> LiveProgressSegmentKind.ACTIVE
                    else -> LiveProgressSegmentKind.PENDING
                }
            }
            val totalSpan = plan.total * LiveUpdatesController.SEGMENT_UNIT
            val progress = (done * LiveUpdatesController.SEGMENT_UNIT + LiveUpdatesController.SEGMENT_UNIT / 2)
                .coerceIn(0, totalSpan)
            LiveProgressBarSpec.Segmented(segments = segments, progress = progress)
        } else {
            LiveProgressBarSpec.Continuous(total = plan.total, done = done)
        }
    }

    return LiveProgressBarSpec.Indeterminate
}

/**
 * D2：构建 ColorOS 16 / Android 16 居中胶囊右翼的精炼短文案（严格 <= 4 汉字 / <= 7 字符）。
 * 当单会话处于 RUNNING 且无未完成多步 Plan 时返回 null，让出胶囊右翼给系统原生实时计时器（Chronometer）。
 */
internal fun buildLiveShortCriticalChip(state: LiveUpdateState, nowMs: Long): String? = when (state.phase) {
    LiveUpdatePhase.WAITING -> when {
        state.redacted -> KettuStrings.tf("%lld wait", state.waitingRequestCount.coerceAtLeast(1))
        state.waitingRequestCount > 1 -> KettuStrings.tf("%lld wait", state.waitingRequestCount)
        else -> KettuStrings.t("Needs OK")
    }
    LiveUpdatePhase.RUNNING -> {
        val plan = state.leadPlan
        when {
            !state.redacted && plan != null && plan.total > 0 && plan.done < plan.total ->
                "${plan.done}/${plan.total}"
            state.totalActiveCount >= 2 ->
                KettuStrings.tf("%lld run", state.totalActiveCount)
            else ->
                null
        }
    }
    LiveUpdatePhase.DONE -> KettuStrings.t("Done")
    LiveUpdatePhase.ERROR -> {
        val shortCountdown = LiveUpdateReducer.formatShortLimitCountdown(state.limitResetsAtMs, nowMs)
        when {
            shortCountdown != null -> shortCountdown
            state.limitResetsAtMs != null || !state.limitLabel.isNullOrBlank() -> KettuStrings.t("Limit")
            else -> KettuStrings.t("Failed")
        }
    }
    LiveUpdatePhase.IDLE -> null
}

private fun buildLiveRedactedTitle(state: LiveUpdateState, hostName: String): String = when (state.phase) {
    LiveUpdatePhase.WAITING -> if (state.waitingRequestCount <= 1) {
        KettuStrings.t("1 needs you")
    } else {
        KettuStrings.tf("%lld need you", state.waitingRequestCount)
    }
    LiveUpdatePhase.RUNNING,
    LiveUpdatePhase.DONE,
    LiveUpdatePhase.ERROR,
    LiveUpdatePhase.IDLE,
    -> hostName
}

private fun buildLiveRedactedBody(state: LiveUpdateState, nowMs: Long): String = when (state.phase) {
    LiveUpdatePhase.WAITING -> KettuStrings.t("Tap to answer in Kettu")
    LiveUpdatePhase.RUNNING -> KettuStrings.t("Session running")
    LiveUpdatePhase.DONE -> KettuStrings.t("Turn finished")
    LiveUpdatePhase.ERROR -> {
        val countdown = LiveUpdateReducer.formatLimitCountdown(state.limitResetsAtMs, nowMs)
        if (state.limitResetsAtMs != null && countdown != null) {
            KettuStrings.tf("Plan limit reached · resets in %@", countdown)
        } else if (state.limitResetsAtMs != null) {
            KettuStrings.t("Plan limit reached")
        } else {
            KettuStrings.t("Session needs attention")
        }
    }
    LiveUpdatePhase.IDLE -> ""
}
