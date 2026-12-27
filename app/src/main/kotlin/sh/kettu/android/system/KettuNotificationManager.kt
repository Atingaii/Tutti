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
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.util.concurrent.atomic.AtomicBoolean
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.RemoteInput
import androidx.core.content.ContextCompat
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.KettuApplication
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.TypedAnswer
import cn.sparkon.tutti.app.MainActivity
import cn.sparkon.tutti.theme.ThemeSoundManager
import sh.kettu.kit.model.KettuNotificationSoundScenario
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionWork
import sh.kettu.kit.model.work
import sh.kettu.kit.push.HostAttention
import java.util.concurrent.ConcurrentHashMap
import cn.sparkon.tutti.ui.requests.saysRequestWhole
import cn.sparkon.tutti.ui.requests.visibleRequestLine
import cn.sparkon.tutti.ui.requests.visibleRequestText

/**
 * Android 原生通知与 Live Updates 管理器（对应 iOS Notifications + Live Activity）。
 * - 每个会话保留一条最新通知，新的覆盖旧的，已在其他设备回答的自动撤回
 * - 授权请求通知带「允许一次」与「拒绝」锁屏快捷按钮
 * - 当存在待处理请求时展示持续性的 Live Updates 进度通知
 */
class KettuNotificationManager(
    private val context: Context,
    private val soundManager: ThemeSoundManager? = null,
) {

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
        const val EXTRA_TYPED_ANSWER = "typed_answer"
        const val EXTRA_DISCOVERY_HOST_ID = "discovery_host_id"
        const val EXTRA_DISCOVERY_REQUEST_ID = "discovery_request_id"

        internal const val PREFS_NAME = "kettu_notify_prefs"
        internal const val KEY_SHOW_LOCK_SCREEN_DETAILS = "showLockScreenDetails"
        internal const val KEY_THEMED_CHANNEL_GEN = "themedChannelGen"

        private const val LIVE_NOTIFICATION_ID = 90001

        /** Reads the lock-screen detail visibility setting from the live manager or persisted preferences. */
        fun readsLockScreenDetails(context: Context): Boolean {
            val live = (context.applicationContext as? KettuApplication)?.appModel?.notifications
            if (live != null) return live.showLockScreenDetails
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_SHOW_LOCK_SCREEN_DETAILS, true)
        }

        /** 计算指定会话独立通知的稳定 ID，便于快捷操作后精准撤回。 */
        fun sessionNotificationId(hostId: String, sessionId: String): Int =
            "$hostId:$sessionId".hashCode()

        /** Stable notification ID for the per-host summary grouping caught-up Bot replies. */
        fun botRepliesSummaryNotificationId(hostId: String): Int =
            "bot_replies_summary:$hostId".hashCode()

        /**
         * The id of the notification that keeps an answer typed for a request. It is not the
         * session's own, so nothing that shows or withdraws that one takes the text away.
         */
        fun typedAnswerNotificationId(hostId: String, sessionId: String, requestId: String): Int =
            "typed:$hostId:$sessionId:$requestId".hashCode()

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

    /**
     * Metadata for a posted question notification whose request ID was not yet cached when the
     * host `attention` event arrived, so it can be re-posted silently with choices and Reply once
     * `sessions.requests` finishes reading.
     */
    data class PendingQuestionNotice(
        val attention: HostAttention,
        val hostName: String,
        val sessionTitle: String,
        val summary: String,
        val details: Boolean,
        val agentName: String?,
        val soundScenario: KettuNotificationSoundScenario,
    )

    private class Shown(
        val kind: HostAttention.Kind,
        var applied: Boolean = false,
        /** The request it shows, for one that waits. */
        val requestId: String? = null,
        /** Unresolved question notice waiting for its request ID and structured options. */
        val pendingQuestion: PendingQuestionNotice? = null,
    ) {
        /** Shows it again without its background tasks, once the last one ended. */
        @Volatile var settle: (() -> Unit)? = null
    }

    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val shown = ConcurrentHashMap<String, Shown>()
    private var waitingSince = 0L

    /** Optional hook invoked when notifications or Live Updates are disabled. */
    @Volatile
    var onCancelLiveUpdates: (() -> Unit)? = null

    /** Optional hook invoked when background keep-alive preference changes. */
    @Volatile
    var onKeepAlivePreferenceChanged: (() -> Unit)? = null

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
        get() = prefs.getBoolean(KEY_SHOW_LOCK_SCREEN_DETAILS, true)
        set(value) = prefs.edit().putBoolean(KEY_SHOW_LOCK_SCREEN_DETAILS, value).apply()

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
            onKeepAlivePreferenceChanged?.invoke()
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
        AppUpdateDownloadService.ensureChannel(context)
    }

    /**
     * Resolves the notification channel ID for [scenario], creating a themed sound channel when
     * the active theme supplies a custom audio cue and falling back to [defaultChannelId] otherwise.
     * Preserves user-configured mute, custom sound, importance, vibration, and badge settings from
     * both the base channel and any previous themed channel for this scenario, and cleans up stale
     * themed channels when rotating or returning to default sounds.
     */
    private fun resolveChannelForScenario(
        defaultChannelId: String,
        channelTitle: String,
        channelDescription: String,
        importance: Int,
        scenario: KettuNotificationSoundScenario,
    ): String {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return defaultChannelId
        val prefix = "${defaultChannelId}_kettu-theme-${scenario.wireValue}-"
        val defaultSystemSoundUri = runCatching { Settings.System.DEFAULT_NOTIFICATION_URI?.toString() }
            .getOrNull() ?: DEFAULT_SYSTEM_NOTIFICATION_SOUND_URI
        val allScenarioChannels = runCatching {
            nm.notificationChannels.filter { it.id.startsWith(prefix) }
        }.getOrDefault(emptyList())
        val baseChannelObj = runCatching { nm.getNotificationChannel(defaultChannelId) }.getOrNull()
        val baseSnapshot = baseChannelObj?.toSettingsSnapshot(
            isThemedChannel = false,
            defaultSystemSoundUri = defaultSystemSoundUri,
        )

        val soundInfo = soundManager?.notificationSoundFor(scenario)
        if (soundInfo == null) {
            if (allScenarioChannels.isEmpty()) return defaultChannelId
            val outdatedSnapshots = allScenarioChannels.map {
                it.toSettingsSnapshot(isThemedChannel = true, defaultSystemSoundUri = defaultSystemSoundUri)
            }
            val noThemePlan = resolveNoThemedSoundPlan(
                defaultChannelId = defaultChannelId,
                baseChannel = baseSnapshot,
                outdatedThemedChannels = outdatedSnapshots,
            )
            if (noThemePlan.deleteChannelIds.isNotEmpty()) {
                runCatching { noThemePlan.deleteChannelIds.forEach { nm.deleteNotificationChannel(it) } }
            }
            return noThemePlan.channelId
        }

        val (soundUri, tag) = soundInfo
        val (matchingCurrent, outdatedRaw) = allScenarioChannels.partition {
            matchesThemedChannelTag(it.id, defaultChannelId, tag)
        }
        val existingObj = matchingCurrent.maxByOrNull { themedChannelGeneration(it.id) }
        val extraCurrentDuplicates = matchingCurrent.filter { it.id != existingObj?.id }
        val outdatedChannels = outdatedRaw + extraCurrentDuplicates

        val existingSnapshot = existingObj?.toSettingsSnapshot(
            isThemedChannel = true,
            defaultSystemSoundUri = defaultSystemSoundUri,
        )
        val outdatedSnapshots = outdatedChannels.map {
            it.toSettingsSnapshot(isThemedChannel = true, defaultSystemSoundUri = defaultSystemSoundUri)
        }

        val nextGen = prefs.getInt(KEY_THEMED_CHANNEL_GEN, 0) + 1
        val candidateChannelId = "${defaultChannelId}_${tag}_g$nextGen"

        val plan = resolveThemedChannelPlan(
            defaultChannelId = defaultChannelId,
            themedChannelId = candidateChannelId,
            defaultImportance = importance,
            defaultVibrate = importance >= NotificationManager.IMPORTANCE_HIGH,
            baseChannel = baseSnapshot,
            existingThemedChannel = existingSnapshot,
            outdatedThemedChannels = outdatedSnapshots,
        )

        return when (plan) {
            is ThemedChannelPlan.UseExisting -> {
                if (plan.deleteChannelIds.isNotEmpty()) {
                    runCatching { plan.deleteChannelIds.forEach { nm.deleteNotificationChannel(it) } }
                }
                plan.channelId
            }
            is ThemedChannelPlan.Create -> {
                val defaultAttrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                val channel = NotificationChannel(plan.channelId, channelTitle, plan.importance).apply {
                    description = channelDescription
                    when (val soundPlan = plan.sound) {
                        ThemedChannelSound.ThemeCue -> setSound(soundUri, defaultAttrs)
                        ThemedChannelSound.Muted -> setSound(null, null)
                        is ThemedChannelSound.UserCustom -> {
                            val sourceChannel = (outdatedChannels + listOfNotNull(existingObj, baseChannelObj))
                                .firstOrNull { it.sound?.toString() == soundPlan.soundUri }
                            val preservedUri = sourceChannel?.sound
                                ?: runCatching { Uri.parse(soundPlan.soundUri) }.getOrNull()
                            if (preservedUri != null) {
                                setSound(preservedUri, sourceChannel?.audioAttributes ?: defaultAttrs)
                            } else {
                                setSound(soundUri, defaultAttrs)
                            }
                        }
                    }
                    enableVibration(plan.shouldVibrate)
                    if (plan.shouldVibrate && plan.vibrationPattern != null) {
                        vibrationPattern = plan.vibrationPattern
                    }
                    setShowBadge(plan.canShowBadge)
                    if (plan.lockscreenVisibility != CHANNEL_VISIBILITY_UNSET) {
                        lockscreenVisibility = plan.lockscreenVisibility
                    }
                    enableLights(plan.shouldShowLights)
                    if (plan.shouldShowLights && plan.lightColor != 0) {
                        lightColor = plan.lightColor
                    }
                }
                val created = runCatching { nm.createNotificationChannel(channel) }.isSuccess
                if (!created) return defaultChannelId
                prefs.edit().putInt(KEY_THEMED_CHANNEL_GEN, nextGen).apply()
                if (plan.deleteChannelIds.isNotEmpty()) {
                    runCatching { plan.deleteChannelIds.forEach { nm.deleteNotificationChannel(it) } }
                }
                plan.channelId
            }
        }
    }

    private fun NotificationChannel.toSettingsSnapshot(
        isThemedChannel: Boolean,
        defaultSystemSoundUri: String?,
    ): ChannelSettingsSnapshot {
        val userSetSound = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            hasUserSetSound()
        } else {
            null
        }
        val soundState = classifyChannelSound(
            isThemedChannel = isThemedChannel,
            soundUri = sound?.toString(),
            hasUserSetSound = userSetSound,
            defaultSystemSoundUri = defaultSystemSoundUri,
        )
        return ChannelSettingsSnapshot(
            id = id,
            importance = importance,
            soundMuted = soundState.soundMuted,
            shouldVibrate = shouldVibrate(),
            canShowBadge = canShowBadge(),
            userCustomSoundUri = soundState.userCustomSoundUri,
            lockscreenVisibility = lockscreenVisibility,
            shouldShowLights = shouldShowLights(),
            lightColor = lightColor,
            vibrationPattern = vibrationPattern,
        )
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
     * A request that waits for the user. The computer decides which answers it offers, so what they
     * go by is [sentText], the text as the computer sent it, and not [summary], its words in the
     * app's language. [kept] is what the widgets and the live notification go by.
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
        soundScenario: KettuNotificationSoundScenario = KettuNotificationSoundScenario.APPROVAL,
        silent: Boolean = false,
        kept: LivePendingApproval = LivePendingApproval(allowOnce, summary),
        sentText: String = summary,
        pendingQuestion: PendingQuestionNotice? = null,
    ) {
        val resolvedDenyId = denyRequestId?.takeIf { it.isNotBlank() } ?: allowOnce?.requestId
        if (resolvedDenyId != null) {
            PendingWidgetApprovalCache.put(
                CachedPendingApproval(
                    hostId = hostId,
                    sessionId = sessionId,
                    requestId = resolvedDenyId,
                    allowOptionId = if (isDestructive) null else kept.allowOnce?.optionId,
                    summary = kept.summary.orEmpty().trim(),
                    isDestructive = isDestructive,
                    requireBiometricForAllow = requireBiometricForAllow,
                ),
            )
        }
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = notificationId(hostId, sessionId)
        val contentPi = openAppPendingIntent(context, notifId, sessionIntent(context, hostId, sessionId))

        val showsDetails = details && showLockScreenDetails
        val waiting = KettuStrings.t("Waiting for your answer")
        val title = if (showsDetails) sessionTitle.ifBlank { hostName } else hostName
        val body = if (showsDetails) visibleRequestText(summary) else waiting
        val subText = if (showsDetails) buildHeaderSubText(agentName, hostName) else null

        val attentionChannelId = resolveChannelForScenario(
            defaultChannelId = CHANNEL_ATTENTION,
            channelTitle = KettuStrings.t("Needs your answer"),
            channelDescription = KettuStrings.t("Permission approvals, questions, and plan reviews"),
            importance = NotificationManager.IMPORTANCE_HIGH,
            scenario = soundScenario,
        )
        val alertConfig = resolveNotificationAlertConfig(silent)
        val builder = NotificationCompat.Builder(context, attentionChannelId)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(contentPi)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(lockScreenVersion(attentionChannelId, hostName, waiting, contentPi))
            .setSilent(alertConfig.silent)
            .setOnlyAlertOnce(alertConfig.onlyAlertOnce)
            .apply { if (!subText.isNullOrBlank()) setSubText(subText) }

        val effectiveQuestion = questionSpec ?: if (!isDestructive && allowOnce == null) {
            NotificationReplySupport.inferQuestionFromAttentionBody(resolvedDenyId, sentText)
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

        post(
            hostId = hostId,
            sessionId = sessionId,
            kind = HostAttention.Kind.PERMISSION,
            notification = builder.build(),
            requestId = resolvedDenyId,
            pendingQuestion = if (effectiveQuestion == null) pendingQuestion else null,
            preserveApplied = alertConfig.preserveApplied,
        )
    }

    /** The request a session's posted notification shows; null when there is none, or it was put away. */
    fun shownRequestId(hostId: String, sessionId: String): String? =
        shown[key(hostId, sessionId)]?.requestId?.takeIf { isPosted(notificationId(hostId, sessionId)) }

    /** The unresolved question notice still posted for a session; null once updated, withdrawn, or dismissed. */
    internal fun pendingQuestionNotice(hostId: String, sessionId: String): PendingQuestionNotice? =
        shown[key(hostId, sessionId)]?.pendingQuestion?.takeIf { isPosted(notificationId(hostId, sessionId)) }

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
    fun showAnswerNotSent(hostId: String, sessionId: String, text: String) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = notificationId(hostId, sessionId)
        val contentPi = openAppPendingIntent(context, notifId, sessionIntent(context, hostId, sessionId))
        val display = resolveAnswerNoticeDisplay(
            title = KettuStrings.t("Your answer wasn't sent"),
            detailBody = text,
            showLockScreenDetails = showLockScreenDetails,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ATTENTION)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(display.title)
            .setContentText(display.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(display.body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(contentPi)
            .setVisibility(display.visibility)
            .setPublicVersion(lockScreenVersion(CHANNEL_ATTENTION, display.publicTitle, display.publicBody, contentPi))
            .build()
        post(hostId, sessionId, HostAttention.Kind.PERMISSION, notification)
    }

    /**
     * An answer typed under a notification that was not used. It keeps the text, which is nowhere
     * else, until the text is in the session's composer or the user puts the notification away.
     */
    fun showTypedAnswerUnused(hostId: String, sessionId: String, requestId: String, answer: TypedAnswer) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = typedAnswerNotificationId(hostId, sessionId, requestId)
        val contentPi = openAppPendingIntent(
            context,
            notifId,
            sessionIntent(context, hostId, sessionId)
                .putExtra(EXTRA_REQUEST_ID, requestId)
                .putExtra(EXTRA_TYPED_ANSWER, answer.text),
        )
        val display = resolveAnswerNoticeDisplay(
            title = answer.title,
            detailBody = answer.body,
            showLockScreenDetails = showLockScreenDetails,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ATTENTION)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(display.title)
            .setContentText(display.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(display.body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            // Opening it withdraws it only once the text is in the composer.
            .setAutoCancel(false)
            .setContentIntent(contentPi)
            .setVisibility(display.visibility)
            .setPublicVersion(
                lockScreenVersion(CHANNEL_ATTENTION, display.publicTitle, display.publicBody, contentPi),
            )
            .build()
        notifyIfAllowed(notifId, notification)
    }

    /** Whether the notification that keeps this typed answer is still shown. */
    fun keepsTypedAnswer(hostId: String, sessionId: String, requestId: String): Boolean =
        isPosted(typedAnswerNotificationId(hostId, sessionId, requestId))

    fun cancelTypedAnswer(hostId: String, sessionId: String, requestId: String) =
        NotificationManagerCompat.from(context).cancel(typedAnswerNotificationId(hostId, sessionId, requestId))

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
        soundScenario: KettuNotificationSoundScenario = ThemeSoundManager.scenarioFor(kind),
        backgroundTasks: Int = 0,
        silent: Boolean = false,
        groupKey: String? = null,
        groupAlertBehavior: Int? = null,
    ) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        val notifId = notificationId(hostId, sessionId)
        val pi = openAppPendingIntent(context, notifId, sessionIntent(context, hostId, sessionId))
        val showsDetails = details && showLockScreenDetails
        val activity = KettuStrings.t("Activity on your computer")
        val finalTitle = if (showsDetails) title.ifBlank { hostName } else hostName
        val finalBody = if (showsDetails) BackgroundWords.notification(backgroundTasks, body) else activity
        val subText = if (showsDetails) buildHeaderSubText(agentName, hostName) else null
        val updatesChannelId = resolveChannelForScenario(
            defaultChannelId = CHANNEL_UPDATES,
            channelTitle = KettuStrings.t("Session updates"),
            channelDescription = KettuStrings.t("Finished turns and errors"),
            importance = NotificationManager.IMPORTANCE_DEFAULT,
            scenario = soundScenario,
        )
        val alertConfig = resolveNotificationAlertConfig(silent)
        val notif = NotificationCompat.Builder(context, updatesChannelId)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(finalTitle)
            .setContentText(finalBody)
            .setStyle(NotificationCompat.BigTextStyle().bigText(finalBody))
            .setAutoCancel(true)
            .setContentIntent(pi)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(lockScreenVersion(updatesChannelId, hostName, activity, pi))
            .setSilent(alertConfig.silent)
            .setOnlyAlertOnce(alertConfig.onlyAlertOnce)
            .apply {
                if (!subText.isNullOrBlank()) setSubText(subText)
                if (!groupKey.isNullOrBlank()) {
                    setGroup(groupKey)
                    if (groupAlertBehavior != null) {
                        setGroupAlertBehavior(groupAlertBehavior)
                    }
                }
            }
            .build()
        post(hostId, sessionId, kind, notif, preserveApplied = alertConfig.preserveApplied)
        if (backgroundTasks > 0) {
            shown[key(hostId, sessionId)]?.settle = {
                showSessionNotification(
                    hostId = hostId,
                    hostName = hostName,
                    sessionId = sessionId,
                    title = title,
                    body = body,
                    kind = kind,
                    details = details,
                    agentName = agentName,
                    soundScenario = soundScenario,
                    silent = true,
                    groupKey = groupKey,
                    groupAlertBehavior = groupAlertBehavior,
                )
            }
        }
    }

    /**
     * Posts one or grouped catch-up notifications for unseen Bot replies that arrived while
     * disconnected. Multiple replies alert once via a per-host group summary with silent children,
     * and every notification opens its exact Bot conversation and respects lock-screen privacy.
     */
    internal fun showCaughtUpBotReplies(
        hostId: String,
        hostName: String,
        plan: BotReplyNotificationPlan,
        details: Boolean = true,
        agentNamesBySession: Map<String, String> = emptyMap(),
    ) {
        if (!enabled || !hasPermission()) return
        ensureChannels()
        when (plan) {
            is BotReplyNotificationPlan.Single -> {
                val item = plan.item
                showSessionNotification(
                    hostId = hostId,
                    hostName = hostName,
                    sessionId = item.sessionId,
                    title = item.title,
                    body = item.body,
                    kind = HostAttention.Kind.TURN_ENDED,
                    details = details,
                    agentName = agentNamesBySession[item.sessionId],
                    soundScenario = KettuNotificationSoundScenario.BOT,
                    backgroundTasks = item.backgroundTasks,
                    silent = false,
                )
            }
            is BotReplyNotificationPlan.Grouped -> {
                for (child in plan.children) {
                    showSessionNotification(
                        hostId = hostId,
                        hostName = hostName,
                        sessionId = child.sessionId,
                        title = child.title,
                        body = child.body,
                        kind = HostAttention.Kind.TURN_ENDED,
                        details = details,
                        agentName = agentNamesBySession[child.sessionId],
                        soundScenario = KettuNotificationSoundScenario.BOT,
                        backgroundTasks = child.backgroundTasks,
                        silent = true,
                        groupKey = plan.groupKey,
                        groupAlertBehavior = NotificationCompat.GROUP_ALERT_SUMMARY,
                    )
                }
                val showsDetails = details && showLockScreenDetails
                val summaryId = botRepliesSummaryNotificationId(hostId)
                val latestChild = plan.children.last()
                val summaryPi = openAppPendingIntent(
                    context,
                    summaryId,
                    sessionIntent(context, hostId, latestChild.sessionId),
                )
                val updatesChannelId = resolveChannelForScenario(
                    defaultChannelId = CHANNEL_UPDATES,
                    channelTitle = KettuStrings.t("Session updates"),
                    channelDescription = KettuStrings.t("Finished turns and errors"),
                    importance = NotificationManager.IMPORTANCE_DEFAULT,
                    scenario = KettuNotificationSoundScenario.BOT,
                )
                val title = if (showsDetails) plan.summaryTitle else plan.redactedTitle
                val body = if (showsDetails) plan.summaryBody else plan.redactedBody
                val style: NotificationCompat.Style = if (showsDetails && plan.summaryLines.isNotEmpty()) {
                    NotificationCompat.InboxStyle()
                        .setBigContentTitle(title)
                        .also { inbox -> plan.summaryLines.forEach { line -> inbox.addLine(line) } }
                } else {
                    NotificationCompat.BigTextStyle().bigText(body)
                }
                val summaryNotification = NotificationCompat.Builder(context, updatesChannelId)
                    .setSmallIcon(R.drawable.ic_notification_icon)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setStyle(style)
                    .setAutoCancel(true)
                    .setContentIntent(summaryPi)
                    .setGroup(plan.groupKey)
                    .setGroupSummary(true)
                    .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY)
                    .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                    .setPublicVersion(
                        lockScreenVersion(
                            channel = updatesChannelId,
                            title = plan.redactedTitle,
                            body = plan.redactedBody,
                            contentIntent = summaryPi,
                        ),
                    )
                    .apply {
                        if (showsDetails && hostName.isNotBlank()) setSubText(hostName)
                    }
                    .build()
                notifyIfAllowed(summaryId, summaryNotification)
            }
        }
    }

    /**
     * Withdraws a session's notification once the session leaves the state it was shown for: its
     * requests answered, or its turn seen, elsewhere. Archiving the session withdraws any.
     */
    fun sessionChanged(hostId: String, summary: SessionSummary) {
        val notice = shown[key(hostId, summary.id)]
        when (noticeStep(notice?.kind, notice?.applied == true, summary)) {
            NoticeStep.WITHDRAW -> cancelForSession(hostId, summary.id)
            NoticeStep.WAIT -> Unit
            NoticeStep.KEEP -> {
                notice ?: return
                notice.applied = true
                val settle = notice.settle
                if (settle != null && summary.work == SessionWork.Ended) {
                    notice.settle = null
                    // One the user put away does not come back.
                    if (isPosted(notificationId(hostId, summary.id))) settle()
                }
            }
        }
    }

    /** Withdraws what is still shown for sessions archived while the app was not connected. */
    fun sessionsArchived(hostId: String, sessionIds: Collection<String>) {
        if (sessionIds.isEmpty()) return
        val posted = runCatching {
            NotificationManagerCompat.from(context).activeNotifications.mapTo(HashSet()) { it.id }
        }.getOrDefault(emptySet())
        if (posted.isEmpty()) return
        sessionIds.filter { notificationId(hostId, it) in posted }.forEach { cancelForSession(hostId, it) }
    }

    private fun isPosted(id: Int): Boolean = runCatching {
        NotificationManagerCompat.from(context).activeNotifications.any { it.id == id }
    }.getOrDefault(false)

    /** 撤回指定会话已处理的通知。 */
    fun cancelForSession(hostId: String, sessionId: String) {
        shown.remove(key(hostId, sessionId))
        PendingWidgetApprovalCache.remove(hostId, sessionId)
        val nm = NotificationManagerCompat.from(context)
        val childId = notificationId(hostId, sessionId)
        nm.cancel(childId)
        // Withdraw the per-host Bot replies group summary once no child notifications remain in that group.
        val groupKey = BotReplyCatchUpTracker.groupKeyForHost(hostId)
        val summaryId = botRepliesSummaryNotificationId(hostId)
        runCatching {
            val active = nm.activeNotifications
            val hasSummary = active.any { it.id == summaryId }
            if (hasSummary) {
                val hasRemainingChildren = active.any { sbn ->
                    sbn.id != summaryId &&
                        sbn.id != childId &&
                        sbn.notification.group == groupKey
                }
                if (!hasRemainingChildren) {
                    nm.cancel(summaryId)
                }
            }
        }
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
        val contentPi = openAppPendingIntent(context, notifId, discoveryIntent(context, hostId, requestId))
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
        notifyIfAllowed(notifId, notif)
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
            }
        }
        val pi = openAppPendingIntent(context, LIVE_NOTIFICATION_ID, openIntent)
        val title = NotificationReplySupport.formatWaitingCountHeadline(
            count = waitingCount,
            singleText = KettuStrings.t("1 needs you"),
            pluralFormatter = { KettuStrings.tf("%lld need you", it) },
        )
        val tapToAnswer = KettuStrings.t("Tap to answer in Kettu")
        val showsDetails = details && showLockScreenDetails
        val cached = if (latestHostId != null && latestSessionId != null) {
            PendingWidgetApprovalCache.get(latestHostId, latestSessionId)
        } else {
            null
        }
        val detailSummary = cached?.summary?.takeIf { it.isNotBlank() } ?: latestSummary?.takeIf { it.isNotBlank() }
        val body = if (showsDetails && detailSummary != null) {
            listOfNotNull(latestSessionTitle?.takeIf { it.isNotBlank() }, visibleRequestLine(detailSummary))
                .joinToString(" · ")
        } else {
            tapToAnswer
        }
        val builder = NotificationCompat.Builder(context, CHANNEL_LIVE)
            .setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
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
            val allowOnce = cached.allowOptionId
                ?.takeIf { saysRequestWhole(cached.summary) }
                ?.let { HostAttention.AllowOnce(cached.requestId, it) }
            val effectiveBiometric = requireBiometricForAllow || cached.requireBiometricForAllow
            val permSpec = NotificationReplySupport.resolvePermissionActions(
                allowOnce = allowOnce,
                denyRequestId = cached.requestId,
                showsDetails = true,
                isDestructive = cached.isDestructive,
                requireBiometricForAllow = effectiveBiometric,
                opensWithoutAllow = true,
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
        notifyIfAllowed(LIVE_NOTIFICATION_ID, builder.build())
    }

    private fun notifyIfAllowed(id: Int, notification: Notification): Boolean {
        if (!hasPermission()) return false
        return try {
            NotificationManagerCompat.from(context).notify(id, notification)
            true
        } catch (_: SecurityException) {
            // The user can revoke the permission between the check and the system call.
            false
        } catch (_: RuntimeException) {
            // A rejected notification must not interrupt the host event collector.
            false
        }
    }

    private fun key(hostId: String, sessionId: String) = "$hostId:$sessionId"

    private fun notificationId(hostId: String, sessionId: String) = sessionNotificationId(hostId, sessionId)

    private fun post(
        hostId: String,
        sessionId: String,
        kind: HostAttention.Kind,
        notification: Notification,
        requestId: String? = null,
        pendingQuestion: PendingQuestionNotice? = null,
        preserveApplied: Boolean = false,
    ) {
        val entryKey = key(hostId, sessionId)
        val keptApplied = preserveApplied && shown[entryKey]?.let { it.kind == kind && it.applied } == true
        val notice = Shown(
            kind = kind,
            applied = keptApplied,
            requestId = requestId,
            pendingQuestion = pendingQuestion,
        )
        shown[entryKey] = notice
        if (!notifyIfAllowed(notificationId(hostId, sessionId), notification)) {
            shown.remove(entryKey, notice)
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
                onAccepted: () -> Unit,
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
                onAccepted: () -> Unit,
                onSettled: () -> Unit,
            ) -> Unit
        )? = null

        @Volatile
        var onLiveUpdateDismissed: ((key: String?) -> Unit)? = null

        @Volatile
        var onCancelUpdateDownload: (() -> Unit)? = null

        @Volatile
        var onRetryUpdateDownload: (() -> Unit)? = null

        @Volatile
        var onKeepAliveStoppedByUser: (() -> Unit)? = null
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
            val hook = onKeepAliveStoppedByUser
            if (hook != null) {
                hook.invoke()
            } else {
                (context.applicationContext as? KettuApplication)?.appModel?.onKeepAliveStoppedByUser()
            }
            return
        }
        if (intent.action == AppUpdateDownloadService.ACTION_CANCEL_BROADCAST) {
            val hook = onCancelUpdateDownload
            if (hook != null) {
                hook.invoke()
            } else {
                val app = (context.applicationContext as? KettuApplication)?.appModel
                if (app != null) {
                    app.updater.cancelDownload()
                } else {
                    AppUpdateDownloadService.stopDownload(context)
                    AppUpdateDownloadService.cancelResultNotification(context)
                }
            }
            return
        }
        if (intent.action == AppUpdateDownloadService.ACTION_RETRY_BROADCAST) {
            AppUpdateDownloadService.cancelResultNotification(context)
            val hook = onRetryUpdateDownload
            if (hook != null) {
                hook.invoke()
            } else {
                val app = (context.applicationContext as? KettuApplication)?.appModel
                app?.updater?.retryDownloadFromNotification()
            }
            return
        }
        val hostId = intent.getStringExtra(KettuNotificationManager.EXTRA_HOST_ID) ?: return
        val sessionId = intent.getStringExtra(KettuNotificationManager.EXTRA_SESSION_ID) ?: return
        val requestId = intent.getStringExtra(KettuNotificationManager.EXTRA_REQUEST_ID) ?: return
        val notifId = intent.getIntExtra(KettuNotificationManager.EXTRA_NOTIFICATION_ID, 0)

        val appContext = context.applicationContext
        val dismiss = { dismissNotificationAfterAction(appContext, hostId, sessionId, notifId) }

        when (intent.action) {
            KettuNotificationManager.ACTION_QUESTION_REPLY -> {
                val results = RemoteInput.getResultsFromIntent(intent)
                val rawText = results?.getCharSequence(KettuNotificationManager.KEY_QUESTION_REPLY_TEXT)
                val answer = NotificationReplySupport.parseQuestionTextReply(rawText) ?: return
                dispatchQuestionAnswer(appContext, hostId, sessionId, requestId, answer, onAccepted = dismiss)
                return
            }
            KettuNotificationManager.ACTION_QUESTION_CHOICE -> {
                val choiceIndex = intent.getIntExtra(KettuNotificationManager.EXTRA_CHOICE_INDEX, -1)
                val answer = NotificationReplySupport.parseQuestionChoiceReply(choiceIndex) ?: return
                dispatchQuestionAnswer(appContext, hostId, sessionId, requestId, answer, onAccepted = dismiss)
                return
            }
        }

        val allow = intent.action == KettuNotificationManager.ACTION_ALLOW_ONCE
        if (!allow && intent.action != KettuNotificationManager.ACTION_DENY) return
        if (shouldBlockExternalAllow(allow, AppLockController.requiresUnlockToAllowExternally(appContext))) {
            val notifier = (appContext as? KettuApplication)?.appModel?.notifications
                ?: KettuNotificationManager(appContext)
            notifier.showAnswerNotSent(hostId, sessionId, KettuStrings.t("Open Kettu to allow this request."))
            return
        }
        // Android 12 and later unlock the phone before an allow is sent; earlier versions open the session.
        if (allow && Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            context.getSystemService(KeyguardManager::class.java)?.isDeviceLocked == true
        ) {
            context.startActivity(
                InternalIntentAuth.sign(
                    context,
                    KettuNotificationManager.sessionIntent(context, hostId, sessionId).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                ),
            )
            return
        }
        val finishAsync = beginGuardedAsync()
        val callback = onQuickAnswer
        if (callback != null) {
            callback.invoke(
                hostId,
                sessionId,
                requestId,
                intent.getStringExtra(KettuNotificationManager.EXTRA_OPTION_ID),
                allow,
                dismiss,
                finishAsync,
            )
        } else {
            val app = (appContext as? KettuApplication)?.appModel
            app?.hostById(hostId)?.answerFromNotification(
                sessionId = sessionId,
                requestId = requestId,
                allowOptionId = intent.getStringExtra(KettuNotificationManager.EXTRA_OPTION_ID),
                allow = allow,
                onAccepted = dismiss,
                onSettled = finishAsync,
            ) ?: finishAsync()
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
        // Avoid cancelling the promoted Live Update card directly so single-island keep-alive stays intact.
        if (notifId == LiveUpdatesController.LIVE_PROMOTED_NOTIFICATION_ID || notifId == 0) {
            NotificationManagerCompat.from(context).cancel(
                KettuNotificationManager.sessionNotificationId(hostId, sessionId),
            )
        } else {
            NotificationManagerCompat.from(context).cancel(notifId)
        }
    }

    private fun dispatchQuestionAnswer(
        context: Context,
        hostId: String,
        sessionId: String,
        requestId: String,
        answer: QuestionAnswer,
        onAccepted: () -> Unit,
    ) {
        val hook = onQuestionAnswer
        if (hook != null) {
            hook.invoke(hostId, sessionId, requestId, answer, onAccepted, beginGuardedAsync())
            return
        }
        val app = (context.applicationContext as? KettuApplication)?.appModel ?: return
        val host = app.hostById(hostId) ?: return
        host.answerQuestionFromNotification(
            sessionId = sessionId,
            requestId = requestId,
            answer = answer,
            onAccepted = onAccepted,
            onSettled = beginGuardedAsync(),
        )
    }
}

internal enum class NoticeStep { KEEP, WITHDRAW, WAIT }

/** Resolved visibility and text for answer-delivery notifications so lock-screen privacy always applies. */
internal data class AnswerNoticeDisplay(
    val title: String,
    val body: String,
    val publicTitle: String,
    val publicBody: String,
    val visibility: Int,
)

internal fun resolveAnswerNoticeDisplay(
    title: String,
    detailBody: String,
    showLockScreenDetails: Boolean,
    redactedBody: String = KettuStrings.t("Activity on your computer"),
): AnswerNoticeDisplay = AnswerNoticeDisplay(
    title = title,
    body = if (showLockScreenDetails) detailBody else redactedBody,
    publicTitle = title,
    publicBody = redactedBody,
    visibility = NotificationCompat.VISIBILITY_PRIVATE,
)

/** Returns true when an external allow broadcast must be held back because app lock or approval verification is on. */
internal fun shouldBlockExternalAllow(
    allow: Boolean,
    requiresUnlockToAllowExternally: Boolean,
): Boolean = allow && requiresUnlockToAllowExternally

/** Alert and state-preservation flags applied when posting or silently updating a notification. */
internal data class NotificationAlertConfig(
    val silent: Boolean,
    val onlyAlertOnce: Boolean,
    val preserveApplied: Boolean,
)

internal fun resolveNotificationAlertConfig(silent: Boolean): NotificationAlertConfig =
    NotificationAlertConfig(
        silent = silent,
        onlyAlertOnce = silent,
        preserveApplied = silent,
    )

/** Sentinel matching Android's default unset `NotificationChannel.lockscreenVisibility`. */
internal const val CHANNEL_VISIBILITY_UNSET = -1000

/** Default Android notification sound URI string used when classifying channels on API 26-29. */
internal const val DEFAULT_SYSTEM_NOTIFICATION_SOUND_URI = "content://settings/system/notification_sound"

/** User-visible sound state read from an existing Android notification channel. */
internal data class ChannelSoundState(
    val soundMuted: Boolean,
    val userCustomSoundUri: String? = null,
)

/**
 * Classifies an Android notification channel's sound setting so user mutes and custom system
 * ringtones are never overwritten when rotating themed sound channels.
 */
internal fun classifyChannelSound(
    isThemedChannel: Boolean,
    soundUri: String?,
    hasUserSetSound: Boolean? = null,
    defaultSystemSoundUri: String? = DEFAULT_SYSTEM_NOTIFICATION_SOUND_URI,
): ChannelSoundState {
    val trimmed = soundUri?.trim().orEmpty()
    if (trimmed.isEmpty()) {
        return ChannelSoundState(soundMuted = true, userCustomSoundUri = null)
    }
    val userSelected = if (isThemedChannel) {
        hasUserSetSound == true || !isKettuThemedSoundUri(trimmed)
    } else {
        when (hasUserSetSound) {
            true -> true
            false -> false
            null -> !defaultSystemSoundUri.isNullOrBlank() && trimmed != defaultSystemSoundUri
        }
    }
    return ChannelSoundState(
        soundMuted = false,
        userCustomSoundUri = if (userSelected) trimmed else null,
    )
}

/** Returns true when [soundUri] points to a staged Kettu theme audio file. */
internal fun isKettuThemedSoundUri(soundUri: String): Boolean {
    val lastSegment = soundUri.substringBefore('?').substringBefore('#').substringAfterLast('/')
    return lastSegment.startsWith("kettu-theme-")
}

/**
 * Returns true when [channelId] belongs to [defaultChannelId] + [tag], matching both legacy
 * IDs (`base_tag`) and generation-suffixed IDs (`base_tag_gN`).
 */
internal fun matchesThemedChannelTag(
    channelId: String,
    defaultChannelId: String,
    tag: String,
): Boolean {
    val exact = "${defaultChannelId}_$tag"
    return channelId == exact || channelId.startsWith("${exact}_g")
}

internal fun themedChannelGeneration(channelId: String): Int =
    channelId.substringAfterLast("_g", missingDelimiterValue = "").toIntOrNull() ?: 0

/** Snapshot of user-editable Android notification channel settings used when rotating themed sound channels. */
internal data class ChannelSettingsSnapshot(
    val id: String,
    val importance: Int,
    val soundMuted: Boolean,
    val shouldVibrate: Boolean,
    val canShowBadge: Boolean,
    val userCustomSoundUri: String? = null,
    val lockscreenVisibility: Int = CHANNEL_VISIBILITY_UNSET,
    val shouldShowLights: Boolean = false,
    val lightColor: Int = 0,
    val vibrationPattern: LongArray? = null,
) {
    val isSilenced: Boolean
        get() = importance <= NotificationManager.IMPORTANCE_LOW || soundMuted

    val hasUserCustomSound: Boolean
        get() = !soundMuted && !userCustomSoundUri.isNullOrBlank()
}

/** Sound configuration to apply when creating a new themed notification channel. */
internal sealed interface ThemedChannelSound {
    /** Use the active theme's custom audio cue. */
    data object ThemeCue : ThemedChannelSound
    /** Keep the channel silent (sound disabled). */
    data object Muted : ThemedChannelSound
    /** Preserve a user-chosen ringtone/sound URI from an existing channel. */
    data class UserCustom(val soundUri: String) : ThemedChannelSound
}

/** Resolution plan for selecting or creating a themed notification sound channel without overriding user settings. */
internal sealed interface ThemedChannelPlan {
    data class UseExisting(
        val channelId: String,
        val deleteChannelIds: List<String> = emptyList(),
    ) : ThemedChannelPlan

    data class Create(
        val channelId: String,
        val importance: Int,
        val sound: ThemedChannelSound,
        val shouldVibrate: Boolean,
        val canShowBadge: Boolean,
        val lockscreenVisibility: Int = CHANNEL_VISIBILITY_UNSET,
        val shouldShowLights: Boolean = false,
        val lightColor: Int = 0,
        val vibrationPattern: LongArray? = null,
        val deleteChannelIds: List<String> = emptyList(),
    ) : ThemedChannelPlan {
        val useCustomSound: Boolean
            get() = sound == ThemedChannelSound.ThemeCue
    }
}

/**
 * Computes which notification channel to use when the active theme provides no custom sound for a
 * scenario. Cleans up stale themed channels unless an outdated themed channel holds a stricter
 * user mute/block or user-chosen ringtone that the base channel does not already enforce.
 */
internal fun resolveNoThemedSoundPlan(
    defaultChannelId: String,
    baseChannel: ChannelSettingsSnapshot?,
    outdatedThemedChannels: List<ChannelSettingsSnapshot>,
): ThemedChannelPlan.UseExisting {
    if (outdatedThemedChannels.isEmpty()) {
        return ThemedChannelPlan.UseExisting(channelId = defaultChannelId)
    }
    val outdatedIds = outdatedThemedChannels.map { it.id }

    if (baseChannel != null && baseChannel.importance == NotificationManager.IMPORTANCE_NONE) {
        return ThemedChannelPlan.UseExisting(
            channelId = defaultChannelId,
            deleteChannelIds = outdatedIds,
        )
    }

    val strictestMutedOrBlocked = outdatedThemedChannels
        .filter { it.importance == NotificationManager.IMPORTANCE_NONE || it.isSilenced }
        .minWithOrNull(compareBy<ChannelSettingsSnapshot> { it.importance }.thenBy { !it.soundMuted })

    if (strictestMutedOrBlocked != null) {
        val baseAlreadyAtLeastAsStrict = baseChannel != null &&
            baseChannel.isSilenced &&
            baseChannel.importance <= strictestMutedOrBlocked.importance
        if (!baseAlreadyAtLeastAsStrict) {
            return ThemedChannelPlan.UseExisting(
                channelId = strictestMutedOrBlocked.id,
                deleteChannelIds = outdatedIds.filter { it != strictestMutedOrBlocked.id },
            )
        }
    }

    val customSoundOutdated = outdatedThemedChannels.firstOrNull { it.hasUserCustomSound }
    if (customSoundOutdated != null &&
        (baseChannel == null || (!baseChannel.isSilenced && !baseChannel.hasUserCustomSound && customSoundOutdated.importance <= baseChannel.importance))
    ) {
        return ThemedChannelPlan.UseExisting(
            channelId = customSoundOutdated.id,
            deleteChannelIds = outdatedIds.filter { it != customSoundOutdated.id },
        )
    }

    return ThemedChannelPlan.UseExisting(
        channelId = defaultChannelId,
        deleteChannelIds = outdatedIds,
    )
}

/**
 * Computes which notification channel to post to for a themed sound cue while preserving any
 * mute, custom sound, importance, vibration, or badge changes the user made on the base channel
 * or on an outdated themed channel for the same scenario.
 */
internal fun resolveThemedChannelPlan(
    defaultChannelId: String,
    themedChannelId: String,
    defaultImportance: Int,
    defaultVibrate: Boolean,
    baseChannel: ChannelSettingsSnapshot?,
    existingThemedChannel: ChannelSettingsSnapshot?,
    outdatedThemedChannels: List<ChannelSettingsSnapshot>,
): ThemedChannelPlan {
    val outdatedIds = outdatedThemedChannels.map { it.id }

    if (existingThemedChannel != null) {
        if (baseChannel != null) {
            val baseBlockedWhileThemedActive =
                baseChannel.importance == NotificationManager.IMPORTANCE_NONE &&
                    existingThemedChannel.importance > NotificationManager.IMPORTANCE_NONE
            val baseSilencedWhileThemedAudible =
                baseChannel.isSilenced && !existingThemedChannel.isSilenced
            val baseLoweredBelowDefaultAndThemed =
                baseChannel.importance < defaultImportance &&
                    baseChannel.importance < existingThemedChannel.importance
            val baseCustomSoundWhileThemedUsesTheme =
                baseChannel.hasUserCustomSound &&
                    !existingThemedChannel.isSilenced &&
                    existingThemedChannel.importance > NotificationManager.IMPORTANCE_NONE &&
                    !existingThemedChannel.hasUserCustomSound &&
                    baseChannel.importance <= existingThemedChannel.importance
            if (baseBlockedWhileThemedActive ||
                baseSilencedWhileThemedAudible ||
                baseLoweredBelowDefaultAndThemed ||
                baseCustomSoundWhileThemedUsesTheme
            ) {
                return ThemedChannelPlan.UseExisting(
                    channelId = defaultChannelId,
                    deleteChannelIds = (outdatedIds + existingThemedChannel.id).distinct(),
                )
            }
            val baseDisabledVibrate =
                defaultVibrate && !baseChannel.shouldVibrate && existingThemedChannel.shouldVibrate
            val baseDisabledBadge =
                !baseChannel.canShowBadge && existingThemedChannel.canShowBadge
            if (!existingThemedChannel.isSilenced &&
                existingThemedChannel.importance > NotificationManager.IMPORTANCE_NONE &&
                (baseDisabledVibrate || baseDisabledBadge)
            ) {
                val rotatedSound = when {
                    existingThemedChannel.hasUserCustomSound ->
                        ThemedChannelSound.UserCustom(existingThemedChannel.userCustomSoundUri!!)
                    existingThemedChannel.importance < NotificationManager.IMPORTANCE_DEFAULT ->
                        ThemedChannelSound.Muted
                    else -> ThemedChannelSound.ThemeCue
                }
                return ThemedChannelPlan.Create(
                    channelId = themedChannelId,
                    importance = existingThemedChannel.importance,
                    sound = rotatedSound,
                    shouldVibrate = existingThemedChannel.shouldVibrate && baseChannel.shouldVibrate,
                    canShowBadge = existingThemedChannel.canShowBadge && baseChannel.canShowBadge,
                    lockscreenVisibility = existingThemedChannel.lockscreenVisibility,
                    shouldShowLights = existingThemedChannel.shouldShowLights,
                    lightColor = existingThemedChannel.lightColor,
                    vibrationPattern = existingThemedChannel.vibrationPattern,
                    deleteChannelIds = (outdatedIds + existingThemedChannel.id).distinct(),
                )
            }
        }
        return ThemedChannelPlan.UseExisting(
            channelId = existingThemedChannel.id,
            deleteChannelIds = outdatedIds,
        )
    }

    val sources = buildList {
        if (baseChannel != null) add(baseChannel)
        addAll(outdatedThemedChannels)
    }

    if (sources.isEmpty()) {
        return ThemedChannelPlan.Create(
            channelId = themedChannelId,
            importance = defaultImportance,
            sound = if (defaultImportance >= NotificationManager.IMPORTANCE_DEFAULT) {
                ThemedChannelSound.ThemeCue
            } else {
                ThemedChannelSound.Muted
            },
            shouldVibrate = defaultVibrate,
            canShowBadge = true,
            deleteChannelIds = outdatedIds,
        )
    }

    val inheritedImportance: Int
    val inheritedSoundMuted: Boolean
    val inheritedVibrate: Boolean
    val inheritedBadge: Boolean
    val preferredExtras: ChannelSettingsSnapshot

    if (sources.size == 1) {
        val only = sources.single()
        inheritedImportance = only.importance
        inheritedSoundMuted = only.soundMuted
        inheritedVibrate = only.shouldVibrate
        inheritedBadge = only.canShowBadge
        preferredExtras = only
    } else {
        val minImp = sources.minOf { it.importance }
        val maxImp = sources.maxOf { it.importance }
        inheritedImportance = when {
            minImp < defaultImportance -> minImp
            maxImp > defaultImportance -> maxImp
            else -> defaultImportance
        }
        inheritedSoundMuted = sources.any { it.soundMuted }
        inheritedVibrate = when {
            inheritedImportance <= NotificationManager.IMPORTANCE_LOW -> false
            defaultVibrate -> sources.all { it.shouldVibrate }
            else -> sources.any { it.shouldVibrate }
        }
        inheritedBadge = sources.all { it.canShowBadge }
        preferredExtras = outdatedThemedChannels.firstOrNull() ?: baseChannel ?: sources.first()
    }

    val preservedUserSoundUri = outdatedThemedChannels
        .firstOrNull { it.hasUserCustomSound }
        ?.userCustomSoundUri
        ?: baseChannel?.takeIf { it.hasUserCustomSound }?.userCustomSoundUri

    val inheritedSound = when {
        inheritedSoundMuted || inheritedImportance < NotificationManager.IMPORTANCE_DEFAULT ->
            ThemedChannelSound.Muted
        preservedUserSoundUri != null ->
            ThemedChannelSound.UserCustom(preservedUserSoundUri)
        else ->
            ThemedChannelSound.ThemeCue
    }

    // If the base channel itself is already silenced and no outdated themed channel is even
    // stricter, post straight to the base channel instead of spawning a redundant muted channel.
    if (baseChannel != null && baseChannel.isSilenced && baseChannel.importance <= inheritedImportance) {
        return ThemedChannelPlan.UseExisting(
            channelId = defaultChannelId,
            deleteChannelIds = outdatedIds,
        )
    }

    // If the user chose a custom system sound on the base channel and no outdated themed channel
    // imposes stricter settings or its own custom sound, keep posting directly to the base channel.
    if (baseChannel != null &&
        baseChannel.hasUserCustomSound &&
        !inheritedSoundMuted &&
        baseChannel.importance <= inheritedImportance &&
        outdatedThemedChannels.none { it.hasUserCustomSound } &&
        (!baseChannel.shouldVibrate || inheritedVibrate) &&
        (!baseChannel.canShowBadge || inheritedBadge)
    ) {
        return ThemedChannelPlan.UseExisting(
            channelId = defaultChannelId,
            deleteChannelIds = outdatedIds,
        )
    }

    return ThemedChannelPlan.Create(
        channelId = themedChannelId,
        importance = inheritedImportance,
        sound = inheritedSound,
        shouldVibrate = inheritedVibrate,
        canShowBadge = inheritedBadge,
        lockscreenVisibility = preferredExtras.lockscreenVisibility,
        shouldShowLights = preferredExtras.shouldShowLights,
        lightColor = preferredExtras.lightColor,
        vibrationPattern = preferredExtras.vibrationPattern,
        deleteChannelIds = outdatedIds,
    )
}

/**
 * What a change of its session means for a notification of [kind], null when this run of the app
 * showed none. One whose session has not reached its state yet ([applied]) waits for it.
 */
internal fun noticeStep(kind: HostAttention.Kind?, applied: Boolean, summary: SessionSummary): NoticeStep {
    // An archived session keeps its attention. One shown before the app was last started goes too.
    if (summary.archivedAt != null) return NoticeStep.WITHDRAW
    val applies = when (kind) {
        null -> return NoticeStep.WAIT
        HostAttention.Kind.PERMISSION -> summary.permissionCount > 0
        HostAttention.Kind.TURN_ENDED, HostAttention.Kind.ROUTINE_ENDED -> summary.attention == SessionAttention.UNREAD
        HostAttention.Kind.ERROR -> summary.attention == SessionAttention.ERROR
    }
    return when {
        applies -> NoticeStep.KEEP
        applied -> NoticeStep.WITHDRAW
        else -> NoticeStep.WAIT
    }
}
