package cn.sparkon.tutti.system

import android.Manifest
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.RemoteInput
import androidx.core.content.ContextCompat
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.KettuApplication
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.push.HostAttention
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Android 原生通知与 Live Updates 管理器（对应 iOS Notifications + Live Activity）。
 * - 每个会话保留一条最新通知，新的覆盖旧的，已在其他设备回答的自动撤回
 * - 授权请求通知带「允许一次」与「拒绝」锁屏快捷按钮
 * - 当存在待处理请求时展示持续性的 Live Updates 进度通知
 */
class KettuNotificationManager(private val context: Context) {

    companion object {
        const val CHANNEL_ATTENTION = "kettu_attention"
        const val CHANNEL_UPDATES = "kettu_updates"
        const val CHANNEL_LIVE = "kettu_live_updates"

        const val ACTION_ALLOW_ONCE = "cn.sparkon.tutti.action.ALLOW_ONCE"
        const val ACTION_DENY = "cn.sparkon.tutti.action.DENY"
        const val ACTION_QUESTION_REPLY = "cn.sparkon.tutti.action.QUESTION_REPLY"
        const val ACTION_QUESTION_CHOICE = "cn.sparkon.tutti.action.QUESTION_CHOICE"
        const val KEY_QUESTION_REPLY_TEXT = "kettu_question_reply_text"
        const val EXTRA_HOST_ID = "host_id"
        const val EXTRA_SESSION_ID = "session_id"
        const val EXTRA_REQUEST_ID = "request_id"
        const val EXTRA_OPTION_ID = "option_id"
        const val EXTRA_CHOICE_INDEX = "choice_index"
        const val EXTRA_NOTIFICATION_ID = "notification_id"
        const val EXTRA_DISCOVERY_HOST_ID = "discovery_host_id"
        const val EXTRA_DISCOVERY_REQUEST_ID = "discovery_request_id"

        private const val LIVE_NOTIFICATION_ID = 90001

        /** 计算指定会话独立通知的稳定 ID，便于快捷操作后精准撤回。 */
        fun sessionNotificationId(hostId: String, sessionId: String): Int =
            "$hostId:$sessionId".hashCode()

        /** 构造通知栏 / 流体云展开卡上的「允许一次 / 拒绝」广播 PendingIntent。 */
        fun quickActionPendingIntent(
            context: Context,
            action: String,
            hostId: String,
            sessionId: String,
            requestId: String,
            optionId: String?,
            notifId: Int,
            requestCode: Int,
        ): PendingIntent {
            val intent = Intent(context, NotificationActionReceiver::class.java).apply {
                this.action = action
                putExtra(EXTRA_HOST_ID, hostId)
                putExtra(EXTRA_SESSION_ID, sessionId)
                putExtra(EXTRA_REQUEST_ID, requestId)
                if (optionId != null) putExtra(EXTRA_OPTION_ID, optionId)
                putExtra(EXTRA_NOTIFICATION_ID, notifId)
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /** Opens a session of a computer in Kettu, optionally focusing [requestId]. */
        fun sessionIntent(
            context: Context,
            hostId: String,
            sessionId: String,
            requestId: String? = null,
        ): Intent =
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_HOST_ID, hostId)
                putExtra(EXTRA_SESSION_ID, sessionId)
                if (!requestId.isNullOrBlank()) {
                    putExtra(EXTRA_REQUEST_ID, requestId)
                }
            }

        /** Opens Kettu and prioritizes the pending discovery pairing sheet for [hostId]. */
        fun discoveryIntent(context: Context, hostId: String, requestId: Int? = null): Intent =
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_DISCOVERY_HOST_ID, hostId)
                if (requestId != null) putExtra(EXTRA_DISCOVERY_REQUEST_ID, requestId)
            }
    }

    private class Shown(val kind: HostAttention.Kind, var applied: Boolean = false)

    private val prefs = context.getSharedPreferences("kettu_notify_prefs", Context.MODE_PRIVATE)
    private val shown = ConcurrentHashMap<String, Shown>()
    private var waitingSince = 0L

    /** Optional hook invoked when notifications or Live Updates are disabled. */
    @Volatile
    var onCancelLiveUpdates: (() -> Unit)? = null

    /** Settings > Allow notifications, which every notification of Kettu's follows. */
    var enabled: Boolean
        get() = prefs.getBoolean("notificationsEnabled", true)
        set(value) {
            prefs.edit().putBoolean("notificationsEnabled", value).apply()
            if (!value) {
                onCancelLiveUpdates?.invoke()
                KettuKeepAliveService.stop(context)
                shown.clear()
                NotificationManagerCompat.from(context).cancelAll()
            }
        }

    var showLockScreenDetails: Boolean
        get() = prefs.getBoolean("showLockScreenDetails", true)
        set(value) = prefs.edit().putBoolean("showLockScreenDetails", value).apply()

    var liveUpdatesEnabled: Boolean
        get() = prefs.getBoolean("liveUpdatesEnabled", true)
        set(value) {
            prefs.edit().putBoolean("liveUpdatesEnabled", value).apply()
            if (!value) {
                cancelLegacyLiveWaiting()
                onCancelLiveUpdates?.invoke()
            }
        }

    /** 是否在有运行中会话或待处理请求且退入后台时按需保持加密长连接。 */
    var keepAliveInBackgroundEnabled: Boolean
        get() = prefs.getBoolean("keepAliveInBackgroundEnabled", true)
        set(value) {
            prefs.edit().putBoolean("keepAliveInBackgroundEnabled", value).apply()
            if (!value) {
                KettuKeepAliveService.stop(context)
            }
        }

    /** Registers notification channels, isolating the API 36+ promoted channel from the legacy channel. */
    fun ensureChannels() {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        val attention = NotificationChannel(
            CHANNEL_ATTENTION,
            KettuStrings.t("Needs your answer"),
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = KettuStrings.t("Permission approvals, questions, and plan reviews")
            enableVibration(true)
        }
        val updates = NotificationChannel(
            CHANNEL_UPDATES,
            KettuStrings.t("Session updates"),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = KettuStrings.t("Finished turns and errors")
        }
        val channels = ArrayList<NotificationChannel>(3).apply {
            add(attention)
            add(updates)
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.BAKLAVA) {
                add(
                    NotificationChannel(
                        CHANNEL_LIVE,
                        KettuStrings.t("Live updates"),
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply {
                        description = KettuStrings.t("Ongoing requests waiting for your answer")
                        setShowBadge(false)
                    },
                )
            }
        }
        nm.createNotificationChannels(channels)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            LiveUpdatesController.ensureChannel(context)
        }
        KettuKeepAliveService.ensureChannel(context)
    }

    /** Returns true on Android 16 (API 36) and later where Promoted Live Updates are supported. */
    fun supportsPromotedLiveUpdates(): Boolean = LiveUpdatesController.supportsPromotedLiveUpdates()

    /** 检测当前设备的 ColorOS / OxygenOS / realme UI 流体云环境。 */
    fun oemLiveEnvironment(): OemLiveEnvironment = OemLiveUpdates.detect()

    /** Checks whether Android currently allows promoted live update notifications for Kettu. */
    fun canPostPromotedNotifications(): Boolean = LiveUpdatesController.canPostPromotedNotifications(context)

    /** Cancels any legacy (API <= 35) waiting Live Update banner. */
    fun cancelLegacyLiveWaiting() {
        waitingSince = 0L
        runCatching { NotificationManagerCompat.from(context).cancel(LIVE_NOTIFICATION_ID) }
    }

    fun hasPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    /**
     * A request that waits for the user.
     * - For permission approvals, buttons follow Android system order: **Deny** first, then
     *   **Allow once** (requiring unlock). Destructive or biometric-gated approvals withhold Allow
     *   once and offer **Deny** + **Open**.
     * - For single non-multi-select questions (either via [questionSpec] or inferred from an
     *   `Asks:` summary when no permission allow-once is present), exposes concise option names as
     *   action buttons plus an inline `RemoteInput` text reply that works without unlocking.
     */
    fun showApprovalNotification(
        hostId: String,
        hostName: String,
        sessionId: String,
        sessionTitle: String,
        summary: String,
        allowOnce: HostAttention.AllowOnce?,
        details: Boolean = true,
        requireBiometricForAllow: Boolean = false,
        isDestructive: Boolean = false,
        denyRequestId: String? = allowOnce?.requestId,
        agentName: String? = null,
        questionSpec: QuestionNotificationSpec? = null,
    ) {
        val resolvedDenyId = denyRequestId?.takeIf { it.isNotBlank() } ?: allowOnce?.requestId
        if (resolvedDenyId != null) {
            PendingWidgetApprovalCache.put(
                CachedPendingApproval(
                    hostId = hostId,
                    sessionId = sessionId,
                    requestId = resolvedDenyId,
                    allowOptionId = if (isDestructive) null else allowOnce?.optionId,
                    summary = summary.trim(),
                    isDestructive = isDestructive,
                    requireBiometricForAllow = requireBiometricForAllow,
                ),
            )
        }
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = notificationId(hostId, sessionId)
        val contentPi = PendingIntent.getActivity(
            context,
            notifId,
            sessionIntent(context, hostId, sessionId, requestId = resolvedDenyId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val showsDetails = details && showLockScreenDetails
        val waiting = KettuStrings.t("Waiting for your answer")
        val title = if (showsDetails) sessionTitle.ifBlank { hostName } else hostName
        val body = if (showsDetails) summary else waiting
        val subText = if (showsDetails) buildHeaderSubText(agentName, hostName) else null

        val builder = NotificationCompat.Builder(context, CHANNEL_ATTENTION)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(contentPi)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(lockScreenVersion(CHANNEL_ATTENTION, hostName, waiting, contentPi))
            .apply { if (!subText.isNullOrBlank()) setSubText(subText) }

        val effectiveQuestion = questionSpec ?: if (!isDestructive && allowOnce == null) {
            NotificationReplySupport.inferQuestionFromAttentionBody(resolvedDenyId, summary)
        } else {
            null
        }

        if (effectiveQuestion != null) {
            applyQuestionActions(
                builder = builder,
                hostId = hostId,
                sessionId = sessionId,
                spec = effectiveQuestion,
                showsDetails = showsDetails,
                isDestructive = isDestructive,
                notifId = notifId,
                contentPi = contentPi,
            )
        } else {
            val permSpec = NotificationReplySupport.resolvePermissionActions(
                allowOnce = allowOnce,
                denyRequestId = resolvedDenyId,
                showsDetails = showsDetails,
                isDestructive = isDestructive,
                requireBiometricForAllow = requireBiometricForAllow,
            )
            for (actionKind in permSpec.orderedActions) {
                when (actionKind) {
                    PermissionActionKind.DENY -> {
                        val reqId = permSpec.denyRequestId ?: continue
                        val denyPi = actionPendingIntent(ACTION_DENY, hostId, sessionId, reqId, null, notifId, 2)
                        builder.addAction(
                            NotificationCompat.Action.Builder(0, KettuStrings.t("Deny"), denyPi)
                                .setAuthenticationRequired(false)
                                .build(),
                        )
                    }
                    PermissionActionKind.ALLOW_ONCE -> {
                        val allow = permSpec.allowOnce ?: continue
                        val allowPi = actionPendingIntent(
                            ACTION_ALLOW_ONCE, hostId, sessionId, allow.requestId, allow.optionId, notifId, 1,
                        )
                        builder.addAction(
                            NotificationCompat.Action.Builder(0, KettuStrings.t("Allow once"), allowPi)
                                .setAuthenticationRequired(true)
                                .build(),
                        )
                    }
                    PermissionActionKind.OPEN -> {
                        builder.addAction(0, KettuStrings.t("Open"), contentPi)
                    }
                }
            }
        }

        post(hostId, sessionId, HostAttention.Kind.PERMISSION, builder.build())
    }

    /**
     * Posts a question notification with concise option-name buttons and an inline `RemoteInput`
     * text reply action so the user can answer directly from the lock screen or shade without unlocking.
     */
    fun showQuestionNotification(
        hostId: String,
        hostName: String,
        sessionId: String,
        sessionTitle: String,
        summary: String,
        spec: QuestionNotificationSpec,
        details: Boolean = true,
        agentName: String? = null,
    ) {
        showApprovalNotification(
            hostId = hostId,
            hostName = hostName,
            sessionId = sessionId,
            sessionTitle = sessionTitle,
            summary = summary,
            allowOnce = null,
            details = details,
            requireBiometricForAllow = false,
            isDestructive = false,
            denyRequestId = spec.requestId,
            agentName = agentName,
            questionSpec = spec,
        )
    }

    private fun applyQuestionActions(
        builder: NotificationCompat.Builder,
        hostId: String,
        sessionId: String,
        spec: QuestionNotificationSpec,
        showsDetails: Boolean,
        isDestructive: Boolean,
        notifId: Int,
        contentPi: PendingIntent,
    ) {
        val actionsSpec = NotificationReplySupport.resolveQuestionActions(
            spec = spec,
            showsDetails = showsDetails,
            isDestructive = isDestructive,
        )
        actionsSpec.optionActions.forEachIndexed { idx, option ->
            val choicePi = questionChoicePendingIntent(
                hostId = hostId,
                sessionId = sessionId,
                requestId = spec.requestId,
                choiceIndex = option.index,
                notifId = notifId,
                salt = 10 + idx,
            )
            builder.addAction(
                NotificationCompat.Action.Builder(0, option.label, choicePi)
                    .setAuthenticationRequired(false)
                    .setShowsUserInterface(false)
                    .build(),
            )
        }
        if (actionsSpec.showTextReply) {
            val remoteInput = RemoteInput.Builder(KEY_QUESTION_REPLY_TEXT)
                .setLabel(KettuStrings.t("Type an answer…"))
                .setAllowFreeFormInput(true)
                .build()
            val replyPi = questionReplyPendingIntent(
                hostId = hostId,
                sessionId = sessionId,
                requestId = spec.requestId,
                notifId = notifId,
                salt = 20,
            )
            builder.addAction(
                NotificationCompat.Action.Builder(0, KettuStrings.t("Reply"), replyPi)
                    .addRemoteInput(remoteInput)
                    .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                    .setAllowGeneratedReplies(false)
                    .setAuthenticationRequired(false)
                    .setShowsUserInterface(false)
                    .build(),
            )
        }
        if (actionsSpec.showOpenAction) {
            builder.addAction(0, KettuStrings.t("Open"), contentPi)
        }
    }

    /** An answer from a notification that did not get through: it opens the request and offers no answers. */
    fun showAnswerNotSent(
        hostId: String,
        sessionId: String,
        text: String,
        requestId: String? = null,
    ) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = notificationId(hostId, sessionId)
        val contentPi = PendingIntent.getActivity(
            context,
            notifId,
            sessionIntent(context, hostId, sessionId, requestId = requestId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ATTENTION)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(KettuStrings.t("Your answer wasn't sent"))
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(contentPi)
            .addAction(0, KettuStrings.t("Open"), contentPi)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()
        post(hostId, sessionId, HostAttention.Kind.PERMISSION, notification)
    }

    /** A session's turn that finished or failed. */
    fun showSessionNotification(
        hostId: String,
        hostName: String,
        sessionId: String,
        title: String,
        body: String,
        kind: HostAttention.Kind,
        details: Boolean = true,
        agentName: String? = null,
    ) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = notificationId(hostId, sessionId)
        val pi = PendingIntent.getActivity(
            context,
            notifId,
            sessionIntent(context, hostId, sessionId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val showsDetails = details && showLockScreenDetails
        val activity = KettuStrings.t("Activity on your computer")
        val finalTitle = if (showsDetails) title.ifBlank { hostName } else hostName
        val finalBody = if (showsDetails) body else activity
        val subText = if (showsDetails) buildHeaderSubText(agentName, hostName) else null
        val notif = NotificationCompat.Builder(context, CHANNEL_UPDATES)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(finalTitle)
            .setContentText(finalBody)
            .setStyle(NotificationCompat.BigTextStyle().bigText(finalBody))
            .setAutoCancel(true)
            .setContentIntent(pi)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(lockScreenVersion(CHANNEL_UPDATES, hostName, activity, pi))
            .apply { if (!subText.isNullOrBlank()) setSubText(subText) }
            .build()
        post(hostId, sessionId, kind, notif)
    }

    /**
     * Withdraws a session's notification once the session leaves the state it was shown for: its
     * requests answered, or its turn seen, elsewhere.
     */
    fun sessionChanged(hostId: String, summary: SessionSummary) {
        val notice = shown[key(hostId, summary.id)] ?: return
        val applies = when (notice.kind) {
            HostAttention.Kind.PERMISSION -> summary.permissionCount > 0
            HostAttention.Kind.TURN_ENDED -> summary.attention == SessionAttention.UNREAD
            HostAttention.Kind.ERROR -> summary.attention == SessionAttention.ERROR
        }
        if (applies) {
            notice.applied = true
        } else if (notice.applied) {
            cancelForSession(hostId, summary.id)
        }
    }

    /** 撤回指定会话已处理的通知。 */
    fun cancelForSession(hostId: String, sessionId: String) {
        shown.remove(key(hostId, sessionId))
        PendingWidgetApprovalCache.remove(hostId, sessionId)
        NotificationManagerCompat.from(context).cancel(notificationId(hostId, sessionId))
    }

    /** Posts a high-priority notification for a same-account discovery pairing request. */
    fun showDiscoveryRequestNotification(
        hostId: String,
        hostName: String,
        requestId: Int,
        deviceName: String,
    ) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = discoveryNotificationId(hostId, requestId)
        val contentPi = PendingIntent.getActivity(
            context,
            notifId,
            discoveryIntent(context, hostId, requestId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val genericTitle = hostName
        val genericBody = KettuStrings.t("A new device wants to connect")
        val title = if (showLockScreenDetails) {
            KettuStrings.tf("%@ wants to connect to %@", deviceName, hostName)
        } else {
            genericTitle
        }
        val body = if (showLockScreenDetails) {
            KettuStrings.t("Open Kettu to check the code and approve")
        } else {
            genericBody
        }
        val notif = NotificationCompat.Builder(context, CHANNEL_ATTENTION)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(contentPi)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(lockScreenVersion(CHANNEL_ATTENTION, genericTitle, genericBody, contentPi))
            .build()
        notifyIfPermitted(notifId, notif)
    }

    /** Withdraws the notification for a resolved or expired discovery request. */
    fun cancelDiscoveryRequest(hostId: String, requestId: Int) {
        NotificationManagerCompat.from(context).cancel(discoveryNotificationId(hostId, requestId))
    }

    private fun discoveryNotificationId(hostId: String, requestId: Int): Int =
        "discovery:$hostId:$requestId".hashCode()

    /** Updates or cancels the legacy (API <= 35) ongoing waiting notification aligned with Home counts. */
    fun updateLiveWaiting(
        waitingCount: Int,
        latestHostId: String? = null,
        latestHostName: String? = null,
        latestSessionId: String? = null,
        latestSessionTitle: String? = null,
        latestSummary: String? = null,
        details: Boolean = true,
        requireBiometricForAllow: Boolean = false,
    ) {
        val nm = NotificationManagerCompat.from(context)
        if (!enabled || !liveUpdatesEnabled || waitingCount <= 0 || !hasPermission()) {
            waitingSince = 0L
            nm.cancel(LIVE_NOTIFICATION_ID)
            return
        }
        ensureChannels()
        // The timer counts from when requests started waiting, not from each update.
        if (waitingSince == 0L) waitingSince = System.currentTimeMillis()
        val cached = if (latestHostId != null && latestSessionId != null) {
            PendingWidgetApprovalCache.get(latestHostId, latestSessionId)
        } else {
            null
        }
        val openIntent = if (waitingCount > 1) {
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(LiveUpdatesController.EXTRA_OPEN_OVERVIEW, true)
            }
        } else {
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                if (latestHostId != null) putExtra(EXTRA_HOST_ID, latestHostId)
                if (latestSessionId != null) putExtra(EXTRA_SESSION_ID, latestSessionId)
                if (!cached?.requestId.isNullOrBlank()) putExtra(EXTRA_REQUEST_ID, cached?.requestId)
            }
        }
        val pi = PendingIntent.getActivity(
            context,
            LIVE_NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val title = NotificationReplySupport.formatWaitingCountHeadline(
            count = waitingCount,
            singleText = KettuStrings.t("1 needs you"),
            pluralFormatter = { KettuStrings.tf("%lld need you", it) },
        )
        val tapToAnswer = KettuStrings.t("Tap to answer in Kettu")
        val showsDetails = details && showLockScreenDetails
        val detailSummary = cached?.summary?.takeIf { it.isNotBlank() } ?: latestSummary?.takeIf { it.isNotBlank() }
        val body = if (showsDetails && detailSummary != null) {
            listOfNotNull(latestSessionTitle?.takeIf { it.isNotBlank() }, detailSummary).joinToString(" · ")
        } else {
            tapToAnswer
        }
        val builder = NotificationCompat.Builder(context, CHANNEL_LIVE)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setWhen(waitingSince)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setContentIntent(pi)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(lockScreenVersion(CHANNEL_LIVE, title, tapToAnswer, pi, since = waitingSince))
            .apply {
                if (showsDetails && !latestHostName.isNullOrBlank()) {
                    setSubText(latestHostName)
                }
            }

        if (showsDetails && cached != null && latestHostId != null && latestSessionId != null) {
            val allowOnce = cached.allowOptionId?.let { HostAttention.AllowOnce(cached.requestId, it) }
            val effectiveBiometric = requireBiometricForAllow || cached.requireBiometricForAllow
            val permSpec = NotificationReplySupport.resolvePermissionActions(
                allowOnce = allowOnce,
                denyRequestId = cached.requestId,
                showsDetails = true,
                isDestructive = cached.isDestructive,
                requireBiometricForAllow = effectiveBiometric,
            )
            for (kind in permSpec.orderedActions) {
                when (kind) {
                    PermissionActionKind.DENY -> {
                        val reqId = permSpec.denyRequestId ?: continue
                        val denyPi = actionPendingIntent(ACTION_DENY, latestHostId, latestSessionId, reqId, null, LIVE_NOTIFICATION_ID, 2)
                        builder.addAction(
                            NotificationCompat.Action.Builder(0, KettuStrings.t("Deny"), denyPi)
                                .setAuthenticationRequired(false)
                                .build(),
                        )
                    }
                    PermissionActionKind.ALLOW_ONCE -> {
                        val allow = permSpec.allowOnce ?: continue
                        val allowPi = actionPendingIntent(
                            ACTION_ALLOW_ONCE, latestHostId, latestSessionId, allow.requestId, allow.optionId, LIVE_NOTIFICATION_ID, 1,
                        )
                        builder.addAction(
                            NotificationCompat.Action.Builder(0, KettuStrings.t("Allow once"), allowPi)
                                .setAuthenticationRequired(true)
                                .build(),
                        )
                    }
                    PermissionActionKind.OPEN -> {
                        builder.addAction(0, KettuStrings.t("Open"), pi)
                    }
                }
            }
        }
        if (!notifyIfPermitted(LIVE_NOTIFICATION_ID, builder.build())) waitingSince = 0L
    }

    private fun key(hostId: String, sessionId: String) = "$hostId:$sessionId"

    private fun notificationId(hostId: String, sessionId: String) = sessionNotificationId(hostId, sessionId)

    private fun post(hostId: String, sessionId: String, kind: HostAttention.Kind, notification: Notification) {
        if (notifyIfPermitted(notificationId(hostId, sessionId), notification)) {
            shown[key(hostId, sessionId)] = Shown(kind)
        }
    }

    private fun notifyIfPermitted(id: Int, notification: Notification): Boolean {
        if (!hasPermission()) return false
        return try {
            NotificationManagerCompat.from(context).notify(id, notification)
            true
        } catch (_: SecurityException) {
            // Permission can be revoked between the check and the system call.
            false
        }
    }

    /** What a secure Lock Screen shows in place of a notification: no session, request or reply. */
    private fun lockScreenVersion(
        channel: String,
        title: String,
        body: String,
        contentIntent: PendingIntent,
        since: Long? = null,
    ): Notification =
        NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(contentIntent)
            .apply { if (since != null) setWhen(since).setShowWhen(true).setUsesChronometer(true) }
            .build()

    private fun buildHeaderSubText(agentName: String?, hostName: String): String? =
        listOfNotNull(
            agentName?.trim()?.takeIf { it.isNotEmpty() },
            hostName.trim().takeIf { it.isNotEmpty() },
        ).joinToString(" · ").ifBlank { null }

    private fun actionPendingIntent(
        action: String,
        hostId: String,
        sessionId: String,
        requestId: String,
        optionId: String?,
        notifId: Int,
        salt: Int,
    ): PendingIntent {
        val intent = Intent(context, NotificationActionReceiver::class.java).apply {
            this.action = action
            putExtra(EXTRA_HOST_ID, hostId)
            putExtra(EXTRA_SESSION_ID, sessionId)
            putExtra(EXTRA_REQUEST_ID, requestId)
            if (optionId != null) putExtra(EXTRA_OPTION_ID, optionId)
            putExtra(EXTRA_NOTIFICATION_ID, notifId)
        }
        return PendingIntent.getBroadcast(
            context,
            notifId * 31 + salt,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun questionChoicePendingIntent(
        hostId: String,
        sessionId: String,
        requestId: String,
        choiceIndex: Int,
        notifId: Int,
        salt: Int,
    ): PendingIntent {
        val intent = Intent(context, NotificationActionReceiver::class.java).apply {
            action = ACTION_QUESTION_CHOICE
            putExtra(EXTRA_HOST_ID, hostId)
            putExtra(EXTRA_SESSION_ID, sessionId)
            putExtra(EXTRA_REQUEST_ID, requestId)
            putExtra(EXTRA_CHOICE_INDEX, choiceIndex)
            putExtra(EXTRA_NOTIFICATION_ID, notifId)
        }
        return PendingIntent.getBroadcast(
            context,
            notifId * 31 + salt,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /**
     * Explicit broadcast PendingIntent using [PendingIntent.FLAG_MUTABLE] on API 31+ so Android
     * attaches the user's [RemoteInput] inline reply text to the delivered intent.
     */
    private fun questionReplyPendingIntent(
        hostId: String,
        sessionId: String,
        requestId: String,
        notifId: Int,
        salt: Int,
    ): PendingIntent {
        val intent = Intent(context, NotificationActionReceiver::class.java).apply {
            action = ACTION_QUESTION_REPLY
            putExtra(EXTRA_HOST_ID, hostId)
            putExtra(EXTRA_SESSION_ID, sessionId)
            putExtra(EXTRA_REQUEST_ID, requestId)
            putExtra(EXTRA_NOTIFICATION_ID, notifId)
        }
        val mutability = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else {
            0
        }
        return PendingIntent.getBroadcast(
            context,
            notifId * 31 + salt,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or mutability,
        )
    }
}

/** Handles notification quick actions (Deny, Allow once, question choice, inline RemoteInput reply, and dismiss). */
class NotificationActionReceiver : BroadcastReceiver() {
    companion object {
        private const val GO_ASYNC_TIMEOUT_MS = 8_000L

        @Volatile
        var onQuickAnswer: (
            (
                hostId: String,
                sessionId: String,
                requestId: String,
                optionId: String?,
                allow: Boolean,
                onSettled: () -> Unit,
            ) -> Unit
        )? = null

        @Volatile
        var onQuestionAnswer: (
            (
                hostId: String,
                sessionId: String,
                requestId: String,
                answer: QuestionAnswer,
                onSettled: () -> Unit,
            ) -> Unit
        )? = null

        @Volatile
        var onLiveUpdateDismissed: ((key: String?) -> Unit)? = null
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == LiveUpdatesController.ACTION_LIVE_UPDATE_DISMISSED) {
            // Detach keep-alive and cancel the card immediately so "Got it" always clears the card.
            KettuKeepAliveService.detachIfUsing(LiveUpdatesController.LIVE_PROMOTED_NOTIFICATION_ID)
            runCatching {
                NotificationManagerCompat.from(context).cancel(LiveUpdatesController.LIVE_PROMOTED_NOTIFICATION_ID)
            }
            onLiveUpdateDismissed?.invoke(intent.getStringExtra(LiveUpdatesController.EXTRA_DISMISSED_KEY))
            return
        }
        if (intent.action == KettuKeepAliveService.ACTION_STOP_BROADCAST) {
            KettuKeepAliveService.stop(context)
            runCatching { NotificationManagerCompat.from(context).cancel(KettuKeepAliveService.NOTIFICATION_ID) }
            return
        }
        val hostId = intent.getStringExtra(KettuNotificationManager.EXTRA_HOST_ID) ?: return
        val sessionId = intent.getStringExtra(KettuNotificationManager.EXTRA_SESSION_ID) ?: return
        val requestId = intent.getStringExtra(KettuNotificationManager.EXTRA_REQUEST_ID) ?: return
        val notifId = intent.getIntExtra(KettuNotificationManager.EXTRA_NOTIFICATION_ID, 0)

        when (intent.action) {
            KettuNotificationManager.ACTION_QUESTION_REPLY -> {
                val results = RemoteInput.getResultsFromIntent(intent)
                val rawText = results?.getCharSequence(KettuNotificationManager.KEY_QUESTION_REPLY_TEXT)
                val answer = NotificationReplySupport.parseQuestionTextReply(rawText) ?: return
                dismissNotificationAfterAction(context, hostId, sessionId, notifId)
                val finishAsync = beginGuardedAsync()
                dispatchQuestionAnswer(context, hostId, sessionId, requestId, answer, finishAsync)
                return
            }
            KettuNotificationManager.ACTION_QUESTION_CHOICE -> {
                val choiceIndex = intent.getIntExtra(KettuNotificationManager.EXTRA_CHOICE_INDEX, -1)
                val answer = NotificationReplySupport.parseQuestionChoiceReply(choiceIndex) ?: return
                dismissNotificationAfterAction(context, hostId, sessionId, notifId)
                val finishAsync = beginGuardedAsync()
                dispatchQuestionAnswer(context, hostId, sessionId, requestId, answer, finishAsync)
                return
            }
        }

        val allow = intent.action == KettuNotificationManager.ACTION_ALLOW_ONCE
        // Android 12 and later unlock the phone before an allow is sent; earlier versions open the session.
        if (allow && Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            context.getSystemService(KeyguardManager::class.java)?.isDeviceLocked == true
        ) {
            context.startActivity(
                KettuNotificationManager.sessionIntent(context, hostId, sessionId, requestId = requestId)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            return
        }
        dismissNotificationAfterAction(context, hostId, sessionId, notifId)
        val finishAsync = beginGuardedAsync()
        val optionId = intent.getStringExtra(KettuNotificationManager.EXTRA_OPTION_ID)
        val callback = onQuickAnswer
        if (callback != null) {
            callback.invoke(hostId, sessionId, requestId, optionId, allow, finishAsync)
        } else {
            val app = (context.applicationContext as? KettuApplication)?.appModel
            val host = app?.hostById(hostId)
            if (host != null) {
                host.answerFromNotification(
                    sessionId = sessionId,
                    requestId = requestId,
                    allowOptionId = optionId,
                    allow = allow,
                    onSettled = finishAsync,
                )
            } else {
                finishAsync()
            }
        }
    }

    /**
     * Keeps the receiver process active while the encrypted RPC answer completes in background,
     * with a hard ceiling below Android's 10-second BroadcastReceiver ANR timeout.
     */
    private fun beginGuardedAsync(): () -> Unit {
        val pending = runCatching { goAsync() }.getOrNull() ?: return {}
        val finished = AtomicBoolean(false)
        val handler = Handler(Looper.getMainLooper())
        lateinit var timeoutRunnable: Runnable
        val complete = {
            if (finished.compareAndSet(false, true)) {
                handler.removeCallbacks(timeoutRunnable)
                runCatching { pending.finish() }
            }
        }
        timeoutRunnable = Runnable { complete() }
        handler.postDelayed(timeoutRunnable, GO_ASYNC_TIMEOUT_MS)
        return complete
    }

    private fun dismissNotificationAfterAction(
        context: Context,
        hostId: String,
        sessionId: String,
        notifId: Int,
    ) {
        PendingWidgetApprovalCache.remove(hostId, sessionId)
        val nm = NotificationManagerCompat.from(context)
        val sessionNotifId = KettuNotificationManager.sessionNotificationId(hostId, sessionId)
        // Avoid cancelling the promoted Live Update card directly so single-island keep-alive stays intact.
        if (notifId == LiveUpdatesController.LIVE_PROMOTED_NOTIFICATION_ID || notifId == 0) {
            nm.cancel(sessionNotifId)
        } else {
            nm.cancel(notifId)
            if (notifId != sessionNotifId) {
                nm.cancel(sessionNotifId)
            }
        }
    }

    private fun dispatchQuestionAnswer(
        context: Context,
        hostId: String,
        sessionId: String,
        requestId: String,
        answer: QuestionAnswer,
        onSettled: () -> Unit,
    ) {
        val hook = onQuestionAnswer
        if (hook != null) {
            hook.invoke(hostId, sessionId, requestId, answer, onSettled)
            return
        }
        val app = (context.applicationContext as? KettuApplication)?.appModel
        val host = app?.hostById(hostId)
        if (host == null) {
            onSettled()
            return
        }
        host.answerQuestionFromNotification(
            sessionId = sessionId,
            requestId = requestId,
            answer = answer,
            onSettled = onSettled,
        )
    }
}
