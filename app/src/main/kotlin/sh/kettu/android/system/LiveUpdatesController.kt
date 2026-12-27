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
import cn.sparkon.tutti.ui.requests.saysRequestWhole
import cn.sparkon.tutti.ui.requests.visibleRequestLine
import sh.kettu.kit.model.PlanItem
import sh.kettu.kit.model.PlanProgress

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
        val expandedBody: String,
        val subText: String?,
        val chipText: String?,
        val planSignature: String?,
        val progressBarSpec: LiveProgressBarSpec?,
        val terminalBarSpec: LiveTerminalBarSpec?,
        val activeSignature: String,
        val allowOnceSignature: String?,
        val requireBiometricForAllow: Boolean,
        val startedAtMs: Long,
        val tapTarget: LiveTapTarget?,
        val localeTag: String,
        val isDark: Boolean,
        val appIcon: KettuAppIcon,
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
        appIcon: KettuAppIcon,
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
        val activeProgressSpec = if (state.isActive && resolveLiveActiveNotificationStyle(state) == LiveActiveNotificationStyle.PROGRESS) {
            resolveLiveProgressBarSpec(state)
        } else {
            null
        }
        val terminalBarSpec = if (!state.isActive) resolveTerminalProgressBarSpec(state) else null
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
            expandedBody = content.expandedBody,
            subText = content.subText,
            chipText = content.chipText,
            planSignature = planSig,
            progressBarSpec = activeProgressSpec,
            terminalBarSpec = terminalBarSpec,
            activeSignature = activeSig,
            allowOnceSignature = allowOnceSig,
            requireBiometricForAllow = state.requireBiometricForAllow,
            startedAtMs = state.startedAtMs,
            tapTarget = state.tapTarget,
            localeTag = if (KettuStrings.isChinese()) "zh" else "en",
            isDark = isDark,
            appIcon = appIcon,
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
            val notification = buildPromotedNotification(state, content, palette, isDark, appIcon, nowMs, timeoutMs)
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
        buildLiveUpdateContent(state, nowMs, context.getString(R.string.app_name))

    @RequiresApi(Build.VERSION_CODES.BAKLAVA)
    private fun buildPromotedNotification(
        state: LiveUpdateState,
        content: LiveUpdateRenderedContent,
        palette: KettuColors,
        isDark: Boolean,
        appIcon: KettuAppIcon,
        nowMs: Long,
        timeoutAfterMs: Long?,
    ): Notification {
        // Fall back to Kettu's brand mark when redacted or when multiple heterogeneous harnesses
        // are active concurrently.
        val useBrandFallback = shouldUseBrandIconFallback(state)
        val contentPi = buildTapPendingIntent(state.tapTarget)
        val accentColor = accentColorFor(state.phase, palette)

        val activeProgressSpec = if (state.isActive && resolveLiveActiveNotificationStyle(state) == LiveActiveNotificationStyle.PROGRESS) {
            resolveLiveProgressBarSpec(state)
        } else {
            null
        }
        val terminalBarSpec = if (!state.isActive) resolveTerminalProgressBarSpec(state) else null
        val hasProgressBar = activeProgressSpec != null || terminalBarSpec != null

        val builder = Notification.Builder(context, CHANNEL_LIVE_PROMOTED)
            .setSmallIcon(iconRasterizer.smallIcon(state.leadAgentId, useBrandFallback))
            .setLargeIcon(iconRasterizer.largeIcon(state.leadAgentId, useBrandFallback, isDark, appIcon))
            .setContentTitle(content.title.ifBlank { KettuStrings.t("Kettu") })
            .setContentText(content.body)
            // Keep active cards ongoing so the promoted status chip stays up; allow dismissing terminal cards.
            .setOngoing(state.isActive)
            .setAutoCancel(!state.isActive)
            .setColorized(false)
            .setOnlyAlertOnce(true)
            .setColor(accentColor)
            .setCategory(if (hasProgressBar) Notification.CATEGORY_PROGRESS else Notification.CATEGORY_STATUS)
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

        val timestamp = if (showsLiveClock(state)) {
            state.startedAtMs.takeIf { it > 0L }?.coerceAtMost(nowMs) ?: nowMs
        } else {
            state.endedAtMs?.takeIf { it > 0L } ?: nowMs
        }
        builder
            .setWhen(timestamp)
            .setShowWhen(true)
            .setUsesChronometer(showsLiveClock(state))

        // Only attach ProgressStyle when there is displayable step progress; otherwise use
        // promotable BigTextStyle so Android never renders an empty progress track.
        if (state.isActive) {
            if (activeProgressSpec != null) {
                builder.setStyle(buildActiveProgressStyle(activeProgressSpec, state.phase, palette))
            } else {
                builder.setStyle(Notification.BigTextStyle().bigText(content.expandedBody))
            }
            if (timeoutAfterMs != null) {
                builder.setTimeoutAfter(timeoutAfterMs)
            }
            if (state.phase == LiveUpdatePhase.BACKGROUND) {
                builder.setDeleteIntent(buildDismissPendingIntent(state.leadKey))
            }
        } else {
            when (terminalBarSpec) {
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
                null -> {
                    builder.setStyle(Notification.BigTextStyle().bigText(content.expandedBody))
                }
            }
            if (timeoutAfterMs != null) {
                builder.setTimeoutAfter(timeoutAfterMs)
            }
            builder.setDeleteIntent(buildDismissPendingIntent(state.leadKey))
        }

        // Attach expanded Live Update / Fluid Cloud notification actions based on phase and safety guards.
        applyNotificationActions(builder, state, resolveLiveNotificationActions(state))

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
                .setUsesChronometer(showsLiveClock(state))
                .build()
            builder
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPublicVersion(publicVersion)
        } else {
            builder.setVisibility(Notification.VISIBILITY_PUBLIC)
        }

        return builder.build()
    }

    /** Converts pure notification action specs into native Android [Notification.Action] buttons. */
    @RequiresApi(Build.VERSION_CODES.BAKLAVA)
    private fun applyNotificationActions(
        builder: Notification.Builder,
        state: LiveUpdateState,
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
                    Notification.Action.Builder(null, resolveOverviewActionLabel(state), overviewPi).build(),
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
        spec: LiveProgressBarSpec,
        phase: LiveUpdatePhase,
        palette: KettuColors,
    ): Notification.ProgressStyle {
        val waitingColor = palette.attDot.toArgb()
        val runningColor = palette.control.toArgb()
        val completedColor = palette.ok.toArgb()
        val pendingColor = palette.track.toArgb()
        val activeColor = if (phase == LiveUpdatePhase.WAITING) waitingColor else runningColor

        return when (spec) {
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
        return openAppPendingIntent(context, requestCode, intent)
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

/** Terminal progress bar style shown only when a completed turn had displayable step progress. */
internal enum class LiveTerminalBarSpec {
    FullSuccess,
}

/** D4：统一解析流体云各生命周期语义强调色（WAITING 为狐狸橙 attDot）。 */
internal fun resolveLiveAccentColorArgb(phase: LiveUpdatePhase, palette: KettuColors): Int = when (phase) {
    LiveUpdatePhase.WAITING -> palette.attDot.toArgb()
    LiveUpdatePhase.RUNNING -> palette.control.toArgb()
    LiveUpdatePhase.DONE -> palette.ok.toArgb()
    LiveUpdatePhase.ERROR -> palette.dangerStrong.toArgb()
    LiveUpdatePhase.BACKGROUND -> palette.ink3.toArgb()
    LiveUpdatePhase.IDLE -> palette.fox.toArgb()
}

/** Promotable Android 16 notification template selected for active Live Update states. */
internal enum class LiveActiveNotificationStyle {
    PROGRESS,
    BIG_TEXT,
}

/** Whether the card counts the time up: only while an agent is at work or asks for something. */
internal fun showsLiveClock(state: LiveUpdateState): Boolean =
    state.isActive && state.phase != LiveUpdatePhase.BACKGROUND

/**
 * Selects ProgressStyle only for a single active session that has displayable step progress and
 * does not need BigTextStyle for multi-session lists, background-only waits, or full Allow once
 * approval text. Falls back to promotable BigTextStyle whenever there is no progress to display.
 */
internal fun resolveLiveActiveNotificationStyle(state: LiveUpdateState): LiveActiveNotificationStyle =
    if (
        state.isMultiAgent ||
        state.phase == LiveUpdatePhase.BACKGROUND ||
        offersLiveAllowOnce(state) ||
        resolveLiveProgressBarSpec(state) == null
    ) {
        LiveActiveNotificationStyle.BIG_TEXT
    } else {
        LiveActiveNotificationStyle.PROGRESS
    }

private fun offersLiveAllowOnce(state: LiveUpdateState): Boolean =
    (resolveLiveNotificationActions(state) as? LiveNotificationActionsSpec.Approval)?.allowOnceEnabled == true

/** Whether the opened card has the whole text of the request its Allow once would answer. */
private fun showsLeadRequestWhole(state: LiveUpdateState): Boolean {
    val summary = state.leadApprovalSummary?.trim() ?: return false
    return saysRequestWhole(summary) && summary in buildLiveUpdateContent(state, nowMs = 0L).expandedBody
}

/** Returns true when the notification icon should fall back to Kettu's brand mark. */
internal fun shouldUseBrandIconFallback(state: LiveUpdateState): Boolean =
    state.redacted || state.isHeterogeneous

/** Resolves the localized label for the Open Overview notification action button. */
internal fun resolveOverviewActionLabel(state: LiveUpdateState): String = when {
    state.phase == LiveUpdatePhase.WAITING && state.waitingRequestCount > 1 -> KettuStrings.t("View all requests")
    else -> KettuStrings.t("Open overview")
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
                allowOnceEnabled = !state.requireBiometricForAllow && showsLeadRequestWhole(state),
                openActionEnabled = state.requireBiometricForAllow || !showsLeadRequestWhole(state),
                openOverviewEnabled = state.waitingRequestCount > 1,
            )
        // Allow once was withheld, or this is a question: the session has the rest.
        state.leadDenyRequestId != null &&
            !state.leadHostId.isNullOrBlank() &&
            !state.leadSessionId.isNullOrBlank() -> LiveNotificationActionsSpec.Approval(
                hostId = state.leadHostId,
                sessionId = state.leadSessionId,
                requestId = "",
                allowOnceEnabled = false,
                openActionEnabled = true,
                openOverviewEnabled = state.waitingRequestCount > 1,
            )
        state.waitingRequestCount > 1 || state.isMultiAgent -> LiveNotificationActionsSpec.OpenOverview
        else -> LiveNotificationActionsSpec.None
    }
    LiveUpdatePhase.DONE,
    LiveUpdatePhase.ERROR,
    LiveUpdatePhase.BACKGROUND,
    -> LiveNotificationActionsSpec.DismissTransient(leadKey = state.leadKey)
    LiveUpdatePhase.RUNNING -> if (!state.redacted && state.isMultiAgent) {
        LiveNotificationActionsSpec.OpenOverview
    } else {
        LiveNotificationActionsSpec.None
    }
    LiveUpdatePhase.IDLE -> LiveNotificationActionsSpec.None
}

/** Shows a completed progress bar only on unredacted DONE cards that carry multi-step progress. */
internal fun resolveTerminalProgressBarSpec(state: LiveUpdateState): LiveTerminalBarSpec? = when (state.phase) {
    LiveUpdatePhase.DONE -> {
        val hasStepProgress = !state.redacted && (
            state.leadPlanItems.size >= 2 ||
                (state.leadPlan != null && state.leadPlan.total >= 2)
            )
        if (hasStepProgress) LiveTerminalBarSpec.FullSuccess else null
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
}

/**
 * Single source of truth for an active (in-progress) multi-step plan's 1-based current step.
 * Shared across the collapsed capsule chip, expanded single-session body, multi-session bullet
 * lines, and Settings preview card so every surface reports the exact same `N/M` step number
 * (matching iOS Live Activity and the in-app PlanStrip).
 */
internal data class LiveActivePlanStep(
    /** 1-based current step number (`1..total`). */
    val stepNumber: Int,
    /** Total number of steps (`>= 1`). */
    val total: Int,
    /** Sanitized single-line description of the active step, or null when unavailable. */
    val stepText: String?,
) {
    /** Compact `N/M` ratio (e.g. `5/6`) used by the collapsed capsule chip and multi-session lines. */
    val ratioLabel: String get() = "$stepNumber/$total"
}

/**
 * Resolves the 1-based current step for an in-progress plan, or returns null when there is no
 * active incomplete plan (`plan == null`, `total <= 0`, or `done >= total`).
 */
internal fun resolveLiveActivePlanStep(
    plan: PlanProgress?,
    planItems: List<PlanItem> = emptyList(),
): LiveActivePlanStep? {
    if (plan == null || plan.total <= 0) return null
    val safeDone = plan.done.coerceAtLeast(0)
    if (safeDone >= plan.total) return null

    val inProgressItemIndex = planItems
        .takeIf { it.size == plan.total }
        ?.indexOfFirst { it.status == PlanItem.Status.IN_PROGRESS }
        ?.takeIf { it >= 0 }

    val currentIndex = plan.current?.index?.takeIf { it in 0 until plan.total }
        ?: inProgressItemIndex
    val stepNumber = if (currentIndex != null) {
        (currentIndex + 1).coerceIn(1, plan.total)
    } else {
        (safeDone + 1).coerceIn(1, plan.total)
    }

    val rawStepText = plan.current?.text?.takeIf { it.isNotBlank() }
        ?: inProgressItemIndex?.let { planItems[it].content.takeIf { text -> text.isNotBlank() } }
        ?: planItems.firstOrNull { it.status == PlanItem.Status.IN_PROGRESS }?.content?.takeIf { it.isNotBlank() }

    return LiveActivePlanStep(
        stepNumber = stepNumber,
        total = plan.total,
        stepText = rawStepText?.let { LiveUpdateMarkdown.cleanSingleLine(it, 96) }?.takeIf { it.isNotBlank() },
    )
}

/** Formats an active plan step for single-session expanded notification body copy. */
internal fun formatLiveActivePlanStepBody(activeStep: LiveActivePlanStep): String =
    if (!activeStep.stepText.isNullOrBlank()) {
        KettuStrings.tf(
            "Step %lld/%lld · %@",
            activeStep.stepNumber,
            activeStep.total,
            activeStep.stepText,
        )
    } else {
        KettuStrings.tf(
            "Step %lld/%lld",
            activeStep.stepNumber,
            activeStep.total,
        )
    }

/**
 * Resolves notification copy for Android 16 / Fluid Cloud Live Updates:
 * - Single active session: leads with the session title, step/request detail, and ProgressStyle bar.
 * - 2+ concurrent active sessions: shows explicit aggregate counts in the title and capsule chip,
 *   surfaces active sessions in the collapsed summary, and lists up to
 *   [LiveUpdateReducer.MAX_ACTIVE_SUMMARY_ITEMS] active sessions plus an overflow count line in
 *   `expandedBody` for BigTextStyle rendering.
 * - Lock screen redacted mode: displays only aggregate counts and guidance copy without leaking
 *   session titles, plans, or approval details.
 */
internal fun buildLiveUpdateContent(
    state: LiveUpdateState,
    nowMs: Long,
    appName: String = "Kettu",
): LiveUpdateRenderedContent {
    val hostName = LiveUpdateMarkdown.cleanSingleLine(state.leadHostName, 48).ifBlank { appName }
    val chip = buildLiveShortCriticalChip(state, nowMs)
    val redactedTitle = buildLiveRedactedTitle(state, hostName)
    val redactedBody = buildLiveRedactedBody(state, nowMs, appName)

    if (state.redacted) {
        return LiveUpdateRenderedContent(
            title = redactedTitle,
            body = redactedBody,
            expandedBody = redactedBody,
            subText = null,
            chipText = chip,
            redactedTitle = redactedTitle,
            redactedBody = redactedBody,
        )
    }

    val sessionTitle = LiveUpdateMarkdown.cleanSingleLine(state.leadTitle, 120)
        .ifBlank { KettuStrings.t("Untitled session") }
    val agentLabel = LiveUpdateMarkdown.cleanSingleLine(state.leadAgentName, 32).takeIf { it.isNotBlank() }
    val distinctHosts = state.activeItems
        .mapNotNull { LiveUpdateMarkdown.cleanSingleLine(it.hostName, 48).takeIf { name -> name.isNotBlank() } }
        .distinct()
    val hostSummary = when {
        state.isMultiAgent && distinctHosts.size > 1 -> KettuStrings.tf("%lld computers", distinctHosts.size)
        state.isMultiAgent && distinctHosts.size == 1 -> distinctHosts[0]
        else -> LiveUpdateMarkdown.cleanSingleLine(state.leadHostName, 48).takeIf { it.isNotBlank() }
    }
    val subText = listOfNotNull(
        agentLabel.takeIf { !state.isHeterogeneous },
        hostSummary,
    ).joinToString(" · ").ifBlank { null }

    return when (state.phase) {
        LiveUpdatePhase.WAITING -> {
            val request = state.leadApprovalSummary?.takeIf { it.isNotBlank() }?.let(::visibleRequestLine)
            val detail = state.leadDescription?.takeIf { it.isNotBlank() }
                ?: state.leadPlan?.current?.text?.takeIf { it.isNotBlank() }
                ?: state.leadUserPrompt?.takeIf { it.isNotBlank() }
                ?: KettuStrings.t("Waiting for approval")
            val cleanDetail = request ?: LiveUpdateMarkdown.cleanSingleLine(detail, 140)
            // The title gives way so that the request is not the part that gets cut.
            val shortTitle = LiveUpdateMarkdown.cleanSingleLine(sessionTitle, 56)
            if (state.isMultiAgent) {
                val title = buildMultiSessionTitle(state)
                val fallbackBody = "$shortTitle · $cleanDetail"
                val body = if (request != null) fallbackBody else buildMultiSessionCollapsedBody(state, fallbackBody)
                val expandedBody = buildMultiSessionExpandedBody(state, fallbackBody)
                LiveUpdateRenderedContent(
                    title = title,
                    body = body,
                    expandedBody = expandedBody,
                    subText = subText,
                    chipText = chip,
                    redactedTitle = redactedTitle,
                    redactedBody = redactedBody,
                )
            } else {
                val title = if (state.waitingRequestCount > 1) {
                    KettuStrings.tf("%lld need you", state.waitingRequestCount)
                } else {
                    sessionTitle
                }
                val body = if (state.waitingRequestCount > 1) {
                    "$shortTitle · $cleanDetail"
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
        }

        LiveUpdatePhase.RUNNING -> {
            val activeStep = resolveLiveActivePlanStep(state.leadPlan, state.leadPlanItems)
            val singleBody = when {
                activeStep != null ->
                    formatLiveActivePlanStepBody(activeStep)
                !state.leadUserPrompt.isNullOrBlank() ->
                    LiveUpdateMarkdown.cleanSingleLine(state.leadUserPrompt, 140)
                !state.leadDescription.isNullOrBlank() ->
                    LiveUpdateMarkdown.cleanSingleLine(state.leadDescription, 140)
                else -> KettuStrings.t("Working…")
            }
            if (state.isMultiAgent) {
                val title = buildMultiSessionTitle(state)
                val fallbackBody = LiveUpdateMarkdown.cleanSingleLine("$sessionTitle · $singleBody", 140)
                val body = buildMultiSessionCollapsedBody(state, fallbackBody)
                val expandedBody = buildMultiSessionExpandedBody(state, fallbackBody)
                LiveUpdateRenderedContent(
                    title = title,
                    body = body,
                    expandedBody = expandedBody,
                    subText = subText,
                    chipText = chip,
                    redactedTitle = redactedTitle,
                    redactedBody = redactedBody,
                )
            } else {
                LiveUpdateRenderedContent(
                    title = sessionTitle,
                    body = singleBody,
                    expandedBody = singleBody,
                    subText = subText,
                    chipText = chip,
                    redactedTitle = redactedTitle,
                    redactedBody = redactedBody,
                )
            }
        }

        LiveUpdatePhase.BACKGROUND -> {
            val words = BackgroundWords.card(state)
            val reply = state.leadReplySummary?.let { LiveUpdateMarkdown.cleanSingleLine(it, 200) }
                ?.takeIf { it.isNotBlank() }
            LiveUpdateRenderedContent(
                title = sessionTitle,
                body = words,
                expandedBody = listOfNotNull(words, reply).joinToString("\n"),
                subText = subText,
                chipText = chip,
                redactedTitle = redactedTitle,
                redactedBody = redactedBody,
            )
        }

        LiveUpdatePhase.DONE -> {
            val summary = state.leadReplySummary?.takeIf { it.isNotBlank() }
                ?.let { LiveUpdateMarkdown.cleanSingleLine(it, 200) }
                ?.takeIf { it.isNotBlank() }
                ?: state.leadPlan?.takeIf { it.total > 0 }?.let {
                    KettuStrings.tf("Completed %lld/%lld steps", it.done.coerceIn(0, it.total), it.total)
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
 * Returns null whenever there is no displayable in-progress multi-step plan (including redacted
 * lock-screen states) so the notification uses BigTextStyle without an empty progress bar.
 */
internal fun resolveLiveProgressBarSpec(state: LiveUpdateState): LiveProgressBarSpec? {
    if (state.redacted) return null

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

    return null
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
        val activeStep = if (!state.redacted) {
            resolveLiveActivePlanStep(state.leadPlan, state.leadPlanItems)
        } else {
            null
        }
        when {
            state.totalActiveCount >= 2 ->
                KettuStrings.tf("%lld run", state.totalActiveCount)
            activeStep != null ->
                activeStep.ratioLabel
            else ->
                null
        }
    }
    LiveUpdatePhase.BACKGROUND -> KettuStrings.t("Replied (live chip)")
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

private fun buildMultiSessionTitle(state: LiveUpdateState): String = when (state.phase) {
    LiveUpdatePhase.WAITING -> {
        val waitingCount = state.waitingRequestCount.coerceAtLeast(state.waitingSessionCount).coerceAtLeast(1)
        val runningCount = state.runningSessionCount.coerceAtLeast(0)
        when {
            runningCount > 0 && waitingCount <= 1 -> KettuStrings.tf("1 needs you · %lld running", runningCount)
            runningCount > 0 -> KettuStrings.tf("%lld need you · %lld running", waitingCount, runningCount)
            waitingCount <= 1 -> KettuStrings.t("1 needs you")
            else -> KettuStrings.tf("%lld need you", waitingCount)
        }
    }
    LiveUpdatePhase.RUNNING -> KettuStrings.tf("%lld sessions running", state.totalActiveCount.coerceAtLeast(2))
    else -> LiveUpdateMarkdown.cleanSingleLine(state.leadHostName, 48).ifBlank { KettuStrings.t("Kettu") }
}

private fun formatCollapsedActiveItemLabel(item: LiveActiveSessionItem): String = if (item.redacted) {
    LiveUpdateMarkdown.cleanSingleLine(item.hostName.ifBlank { KettuStrings.t("Kettu") }, 32)
} else {
    LiveUpdateMarkdown.cleanSingleLine(
        item.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Untitled session"),
        32,
    )
}

private fun buildMultiSessionCollapsedBody(state: LiveUpdateState, fallbackBody: String): String {
    if (state.activeItems.isEmpty()) return fallbackBody
    val preview = state.activeItems.take(2)
    val totalCount = maxOf(state.totalActiveCount, state.activeItems.size)
    val overflow = (totalCount - preview.size).coerceAtLeast(0)
    val parts = buildList {
        preview.forEach { add(formatCollapsedActiveItemLabel(it)) }
        if (overflow > 0) {
            add(KettuStrings.tf("+%lld more", overflow))
        }
    }
    return LiveUpdateMarkdown.cleanSingleLine(parts.joinToString(" · "), 140)
}

private fun formatExpandedActiveItemLine(
    item: LiveActiveSessionItem,
    state: LiveUpdateState,
): String {
    if (item.redacted) {
        val itemHost = LiveUpdateMarkdown.cleanSingleLine(item.hostName.ifBlank { KettuStrings.t("Kettu") }, 40)
        val status = when {
            item.isWaiting && item.permissionCount > 1 -> KettuStrings.tf("%lld need you", item.permissionCount)
            item.isWaiting -> KettuStrings.t("Waiting for approval")
            else -> KettuStrings.t("Session running")
        }
        return "• $itemHost · $status"
    }

    val itemTitle = LiveUpdateMarkdown.cleanSingleLine(
        item.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Untitled session"),
        56,
    )
    if (item.isWaiting) {
        val leadSummary = if (item.key == state.leadKey) {
            state.leadApprovalSummary?.takeIf { it.isNotBlank() }?.let(::visibleRequestLine)
        } else {
            null
        }
        val status = when {
            item.permissionCount > 1 -> KettuStrings.tf("%lld need you", item.permissionCount)
            leadSummary != null -> KettuStrings.t("Needs OK")
            else -> KettuStrings.t("Waiting for approval")
        }
        return if (leadSummary != null) {
            "• $itemTitle · $status · $leadSummary"
        } else {
            "• $itemTitle · $status"
        }
    }

    val itemPlanItems = if (item.key == state.leadKey) state.leadPlanItems else emptyList()
    val activeStep = resolveLiveActivePlanStep(item.plan, itemPlanItems)
    return when {
        activeStep != null && !activeStep.stepText.isNullOrBlank() ->
            "• $itemTitle · ${activeStep.ratioLabel} · ${LiveUpdateMarkdown.cleanSingleLine(activeStep.stepText, 44)}"
        activeStep != null ->
            "• $itemTitle · ${activeStep.ratioLabel}"
        else ->
            "• $itemTitle · ${KettuStrings.t("Working…")}"
    }
}

private fun buildMultiSessionExpandedBody(state: LiveUpdateState, fallbackBody: String): String {
    if (state.activeItems.isEmpty()) return fallbackBody
    val visible = state.activeItems.take(LiveUpdateReducer.MAX_ACTIVE_SUMMARY_ITEMS)
    val totalCount = maxOf(state.totalActiveCount, state.activeItems.size)
    val overflow = (totalCount - visible.size).coerceAtLeast(0)
    val lines = buildList {
        visible.forEach { add(formatExpandedActiveItemLine(it, state)) }
        if (overflow > 0) {
            add(KettuStrings.tf("+%lld more", overflow))
        }
    }
    return lines.joinToString("\n")
}

private fun buildLiveRedactedTitle(state: LiveUpdateState, hostName: String): String = when (state.phase) {
    LiveUpdatePhase.WAITING -> if (state.isMultiAgent) {
        buildMultiSessionTitle(state)
    } else if (state.waitingRequestCount <= 1) {
        KettuStrings.t("1 needs you")
    } else {
        KettuStrings.tf("%lld need you", state.waitingRequestCount)
    }
    LiveUpdatePhase.RUNNING -> if (state.isMultiAgent) {
        buildMultiSessionTitle(state)
    } else {
        hostName
    }
    LiveUpdatePhase.DONE,
    LiveUpdatePhase.ERROR,
    LiveUpdatePhase.BACKGROUND,
    LiveUpdatePhase.IDLE,
    -> hostName
}

private fun buildLiveRedactedBody(state: LiveUpdateState, nowMs: Long, appName: String): String = when (state.phase) {
    LiveUpdatePhase.WAITING -> KettuStrings.tf("Tap to answer in %@", appName)
    LiveUpdatePhase.RUNNING -> if (state.isMultiAgent) {
        KettuStrings.tf("Tap to view in %@", appName)
    } else {
        KettuStrings.t("Session running")
    }
    LiveUpdatePhase.BACKGROUND -> BackgroundWords.card(state)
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
