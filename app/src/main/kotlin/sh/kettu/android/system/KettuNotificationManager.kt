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
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.push.HostAttention
import java.util.concurrent.ConcurrentHashMap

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
        const val EXTRA_HOST_ID = "host_id"
        const val EXTRA_SESSION_ID = "session_id"
        const val EXTRA_REQUEST_ID = "request_id"
        const val EXTRA_OPTION_ID = "option_id"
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

        /** Opens a session of a computer in Kettu. */
        fun sessionIntent(context: Context, hostId: String, sessionId: String): Intent =
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_HOST_ID, hostId)
                putExtra(EXTRA_SESSION_ID, sessionId)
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
     * A request that waits for the user. Its buttons answer the request the host offered to allow
     * once; allowing needs an unlocked phone, and is left to the app when the notification hides
     * what it allows, when allowing must be verified first, or when the request is destructive.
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
    ) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = notificationId(hostId, sessionId)
        val contentPi = PendingIntent.getActivity(
            context,
            notifId,
            sessionIntent(context, hostId, sessionId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val showsDetails = details && showLockScreenDetails
        val waiting = KettuStrings.t("Waiting for your answer")
        val title = if (showsDetails) "$sessionTitle · $hostName" else hostName
        val body = if (showsDetails) summary else waiting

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

        if (isDestructive) {
            val reqId = denyRequestId ?: allowOnce?.requestId
            if (reqId != null) {
                val denyPi = actionPendingIntent(ACTION_DENY, hostId, sessionId, reqId, null, notifId, 2)
                builder.addAction(0, KettuStrings.t("Deny"), denyPi)
            }
            builder.addAction(0, KettuStrings.t("Open"), contentPi)
        } else if (allowOnce != null) {
            if (showsDetails && !requireBiometricForAllow) {
                val allowPi = actionPendingIntent(
                    ACTION_ALLOW_ONCE, hostId, sessionId, allowOnce.requestId, allowOnce.optionId, notifId, 1,
                )
                builder.addAction(
                    NotificationCompat.Action.Builder(0, KettuStrings.t("Allow once"), allowPi)
                        .setAuthenticationRequired(true)
                        .build(),
                )
            }
            val denyPi = actionPendingIntent(ACTION_DENY, hostId, sessionId, allowOnce.requestId, null, notifId, 2)
            builder.addAction(0, KettuStrings.t("Deny"), denyPi)
        }

        post(hostId, sessionId, HostAttention.Kind.PERMISSION, builder.build())
    }

    /** An answer from a notification that did not get through: it opens the request and offers no answers. */
    fun showAnswerNotSent(hostId: String, sessionId: String, text: String) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = notificationId(hostId, sessionId)
        val contentPi = PendingIntent.getActivity(
            context,
            notifId,
            sessionIntent(context, hostId, sessionId),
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
        val finalTitle = if (showsDetails) "$title · $hostName" else hostName
        val finalBody = if (showsDetails) body else activity
        val notif = NotificationCompat.Builder(context, CHANNEL_UPDATES)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(finalTitle)
            .setContentText(finalBody)
            .setStyle(NotificationCompat.BigTextStyle().bigText(finalBody))
            .setAutoCancel(true)
            .setContentIntent(pi)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(lockScreenVersion(CHANNEL_UPDATES, hostName, activity, pi))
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

    /** Updates or cancels the legacy (API <= 35) ongoing waiting notification. */
    fun updateLiveWaiting(
        waitingCount: Int,
        latestHostId: String? = null,
        latestHostName: String? = null,
        latestSessionId: String? = null,
        latestSessionTitle: String? = null,
        latestSummary: String? = null,
        details: Boolean = true,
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
        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            if (latestHostId != null) putExtra(EXTRA_HOST_ID, latestHostId)
            if (latestSessionId != null) putExtra(EXTRA_SESSION_ID, latestSessionId)
        }
        val pi = PendingIntent.getActivity(
            context,
            LIVE_NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val title = if (waitingCount == 1) {
            KettuStrings.t("1 request waiting")
        } else {
            KettuStrings.tf("%lld requests waiting", waitingCount)
        }
        val tapToAnswer = KettuStrings.t("Tap to answer in Kettu")
        val showsDetails = details && showLockScreenDetails
        val body = if (showsDetails && !latestSummary.isNullOrBlank()) {
            listOfNotNull(latestSessionTitle, latestHostName, latestSummary).joinToString(" · ")
        } else {
            tapToAnswer
        }
        val notif = NotificationCompat.Builder(context, CHANNEL_LIVE)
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
            .build()
        if (!notifyIfPermitted(LIVE_NOTIFICATION_ID, notif)) waitingSince = 0L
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
}

/** 处理通知栏快捷操作广播，委托给全局应用桥接回调发送授权结果。 */
class NotificationActionReceiver : BroadcastReceiver() {
    companion object {
        @Volatile
        var onQuickAnswer: (
            (hostId: String, sessionId: String, requestId: String, optionId: String?, allow: Boolean) -> Unit
        )? = null

        @Volatile
        var onLiveUpdateDismissed: ((key: String?) -> Unit)? = null
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == LiveUpdatesController.ACTION_LIVE_UPDATE_DISMISSED) {
            // 即使进程刚被系统重新拉起、回调尚未挂载，也先解绑并直接取消通知栏卡片，确保「知道了」100% 销卡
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
        val allow = intent.action == KettuNotificationManager.ACTION_ALLOW_ONCE
        // Android 12 and later unlock the phone before an allow is sent; earlier versions open the session.
        if (allow && Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            context.getSystemService(KeyguardManager::class.java)?.isDeviceLocked == true
        ) {
            context.startActivity(
                KettuNotificationManager.sessionIntent(context, hostId, sessionId).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            return
        }
        // 来自流体云（LIVE_PROMOTED_NOTIFICATION_ID）的快捷审批不可暴力取消整张实时活动，
        // 避免打断 KettuKeepAliveService 单岛挂靠；顺带撤回该会话重复普通横幅，由状态更新平滑切换流体云。
        if (notifId == LiveUpdatesController.LIVE_PROMOTED_NOTIFICATION_ID) {
            NotificationManagerCompat.from(context).cancel(
                KettuNotificationManager.sessionNotificationId(hostId, sessionId),
            )
        } else {
            NotificationManagerCompat.from(context).cancel(notifId)
        }
        onQuickAnswer?.invoke(
            hostId,
            sessionId,
            requestId,
            intent.getStringExtra(KettuNotificationManager.EXTRA_OPTION_ID),
            allow,
        )
    }
}
