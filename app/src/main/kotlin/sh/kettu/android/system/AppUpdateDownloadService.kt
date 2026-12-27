package cn.sparkon.tutti.system

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import java.util.Locale

/** Phase displayed by the ongoing foreground update download notification. */
internal enum class UpdateDownloadNotificationPhase {
    DOWNLOADING,
    VERIFYING,
}

/** Immutable snapshot rendered by [AppUpdateDownloadService] while an APK update is active. */
internal data class UpdateDownloadNotificationSnapshot(
    val version: String,
    val downloadedBytes: Long = 0L,
    val totalBytes: Long = 0L,
    val phase: UpdateDownloadNotificationPhase = UpdateDownloadNotificationPhase.DOWNLOADING,
) {
    val isIndeterminate: Boolean
        get() = phase == UpdateDownloadNotificationPhase.VERIFYING || totalBytes <= 0L

    val progressPercent: Int
        get() = if (totalBytes > 0L) {
            ((downloadedBytes.toDouble() / totalBytes.toDouble()) * 100.0).toInt().coerceIn(0, 100)
        } else {
            0
        }
}

/** Terminal notification posted when a background update download finishes or fails. */
internal sealed interface UpdateResultNotification {
    data class ReadyToInstall(val version: String) : UpdateResultNotification
    data class NeedsInstallPermission(val version: String) : UpdateResultNotification
    data class Failed(val version: String?, val message: String) : UpdateResultNotification
}

/** Pure JVM progress throttle preventing Android NotificationManager rate-limit drops. */
internal class UpdateNotificationProgressThrottle(
    private val minIntervalMs: Long = DEFAULT_MIN_INTERVAL_MS,
) {
    private var lastEmitMs: Long = Long.MIN_VALUE
    private var lastPercent: Int = -1
    private var lastBytes: Long = -1L
    private var lastPhase: UpdateDownloadNotificationPhase? = null

    fun reset() {
        lastEmitMs = Long.MIN_VALUE
        lastPercent = -1
        lastBytes = -1L
        lastPhase = null
    }

    fun shouldEmit(snapshot: UpdateDownloadNotificationSnapshot, nowMs: Long): Boolean {
        if (lastPhase != snapshot.phase) {
            record(snapshot, nowMs)
            return true
        }
        if (snapshot.phase == UpdateDownloadNotificationPhase.VERIFYING) {
            return false
        }
        val completed = snapshot.totalBytes > 0L && snapshot.downloadedBytes >= snapshot.totalBytes
        if (completed && lastPercent < 100) {
            record(snapshot, nowMs)
            return true
        }
        if (lastEmitMs != Long.MIN_VALUE && nowMs - lastEmitMs < minIntervalMs) {
            return false
        }
        val changed = if (snapshot.totalBytes > 0L) {
            snapshot.progressPercent != lastPercent
        } else {
            snapshot.downloadedBytes != lastBytes
        }
        if (!changed) return false
        record(snapshot, nowMs)
        return true
    }

    private fun record(snapshot: UpdateDownloadNotificationSnapshot, nowMs: Long) {
        lastEmitMs = nowMs
        lastPercent = if (snapshot.totalBytes > 0L) snapshot.progressPercent else -1
        lastBytes = snapshot.downloadedBytes
        lastPhase = snapshot.phase
    }

    companion object {
        const val DEFAULT_MIN_INTERVAL_MS: Long = 500L
    }
}

/** Localized copy rendered by the update download progress and result notifications. */
internal data class UpdateNotificationCopy(
    val title: String,
    val body: String,
    val actionLabel: String?,
)

/** Formats localized titles, progress text, and action labels for update download notifications. */
internal object UpdateDownloadNotificationFormatter {
    fun formatProgress(
        snapshot: UpdateDownloadNotificationSnapshot,
        chinese: Boolean,
    ): UpdateNotificationCopy {
        val cleanVersion = snapshot.version.trim().removePrefix("v")
        val versionSuffix = if (cleanVersion.isNotEmpty()) " v$cleanVersion" else ""
        return when (snapshot.phase) {
            UpdateDownloadNotificationPhase.DOWNLOADING -> {
                val title = if (chinese) {
                    "正在下载 Kettu$versionSuffix"
                } else {
                    "Downloading Kettu$versionSuffix"
                }
                val body = when {
                    snapshot.totalBytes > 0L -> {
                        val downloaded = formatUpdateByteSize(snapshot.downloadedBytes.coerceAtLeast(0L))
                        val total = formatUpdateByteSize(snapshot.totalBytes)
                        "$downloaded / $total (${snapshot.progressPercent}%)"
                    }
                    snapshot.downloadedBytes > 0L -> {
                        val downloaded = formatUpdateByteSize(snapshot.downloadedBytes)
                        if (chinese) "已下载 $downloaded" else "Downloaded $downloaded"
                    }
                    else -> if (chinese) "正在连接更新服务器…" else "Connecting to update server…"
                }
                UpdateNotificationCopy(
                    title = title,
                    body = body,
                    actionLabel = if (chinese) "取消" else "Cancel",
                )
            }
            UpdateDownloadNotificationPhase.VERIFYING -> {
                UpdateNotificationCopy(
                    title = if (chinese) {
                        "正在校验 Kettu$versionSuffix"
                    } else {
                        "Verifying Kettu$versionSuffix"
                    },
                    body = if (chinese) {
                        "正在校验安装包 SHA-256 完整性…"
                    } else {
                        "Verifying package SHA-256 integrity…"
                    },
                    actionLabel = null,
                )
            }
        }
    }

    fun formatResult(
        result: UpdateResultNotification,
        chinese: Boolean,
    ): UpdateNotificationCopy = when (result) {
        is UpdateResultNotification.ReadyToInstall -> {
            val cleanVersion = result.version.trim().removePrefix("v")
            UpdateNotificationCopy(
                title = if (chinese) "Kettu v$cleanVersion 已下载完成" else "Kettu v$cleanVersion ready to install",
                body = if (chinese) "点击立即安装更新" else "Tap to install the update",
                actionLabel = if (chinese) "安装" else "Install",
            )
        }
        is UpdateResultNotification.NeedsInstallPermission -> {
            val cleanVersion = result.version.trim().removePrefix("v")
            UpdateNotificationCopy(
                title = if (chinese) "Kettu v$cleanVersion 已下载完成" else "Kettu v$cleanVersion ready to install",
                body = if (chinese) {
                    "请开启“允许安装来自 Kettu 的应用”权限以继续安装"
                } else {
                    "Allow installs from Kettu in Settings to continue"
                },
                actionLabel = if (chinese) "继续" else "Continue",
            )
        }
        is UpdateResultNotification.Failed -> {
            val cleanVersion = result.version?.trim()?.removePrefix("v")?.takeIf { it.isNotEmpty() }
            val title = if (cleanVersion != null) {
                if (chinese) "Kettu v$cleanVersion 下载失败" else "Kettu v$cleanVersion download failed"
            } else {
                if (chinese) "更新下载失败" else "Update download failed"
            }
            val body = result.message.trim().ifEmpty {
                if (chinese) "请检查网络连接后重试" else "Check your connection and try again"
            }
            UpdateNotificationCopy(
                title = title,
                body = body,
                actionLabel = if (cleanVersion != null) {
                    if (chinese) "重试" else "Retry"
                } else {
                    null
                },
            )
        }
    }
}

/** Formats a byte count as human-readable B / KB / MB text for notification progress. */
internal fun formatUpdateByteSize(bytes: Long): String {
    if (bytes < 0L) return ""
    if (bytes < 1024L) return "$bytes B"
    val mb = bytes / (1024.0 * 1024.0)
    return if (mb >= 1.0) {
        String.format(Locale.US, "%.1f MB", mb)
    } else {
        String.format(Locale.US, "%.0f KB", bytes / 1024.0)
    }
}

/** Lifecycle state of [AppUpdateDownloadService]. */
internal sealed interface UpdateDownloadServiceState {
    data object Idle : UpdateDownloadServiceState

    data class Starting(
        val generation: Long,
        val snapshot: UpdateDownloadNotificationSnapshot,
        val stopPending: Boolean = false,
    ) : UpdateDownloadServiceState

    data class Running(
        val generation: Long,
        val snapshot: UpdateDownloadNotificationSnapshot,
    ) : UpdateDownloadServiceState
}

/** Side effect computed by [UpdateDownloadServiceStateMachine] for external callers. */
internal sealed interface UpdateServiceDispatchAction {
    data object NoOp : UpdateServiceDispatchAction

    data class StartForegroundService(
        val generation: Long,
        val snapshot: UpdateDownloadNotificationSnapshot,
    ) : UpdateServiceDispatchAction

    data class UpdateNotification(
        val snapshot: UpdateDownloadNotificationSnapshot,
    ) : UpdateServiceDispatchAction

    data object StopService : UpdateServiceDispatchAction
}

/** Action computed when [AppUpdateDownloadService.onStartCommand] executes. */
internal sealed interface UpdateServiceCommandAction {
    data class PromoteAndRun(
        val generation: Long,
        val snapshot: UpdateDownloadNotificationSnapshot,
    ) : UpdateServiceCommandAction

    /**
     * When started via `startForegroundService()` and stopped before `onStartCommand()` ran,
     * Android requires calling `startForeground()` before stopping to avoid
     * `ForegroundServiceDidNotStartInTimeException`.
     */
    data class PromoteThenStop(
        val snapshot: UpdateDownloadNotificationSnapshot,
    ) : UpdateServiceCommandAction

    data class StopImmediately(
        val wasForeground: Boolean,
    ) : UpdateServiceCommandAction
}

/** Follow-up action computed after `ServiceCompat.startForeground()` returns. */
internal sealed interface UpdateServicePromoteAction {
    data class KeepRunning(
        val refreshSnapshot: UpdateDownloadNotificationSnapshot?,
    ) : UpdateServicePromoteAction

    data class StopSelf(
        val wasForeground: Boolean,
    ) : UpdateServicePromoteAction
}

/**
 * Pure JVM-testable state machine coordinating [AppUpdateDownloadService] start, progress updates,
 * cancellation during `Starting`, generation superseding, timeout, and destruction without races.
 */
internal class UpdateDownloadServiceStateMachine {
    var state: UpdateDownloadServiceState = UpdateDownloadServiceState.Idle
        private set

    fun start(
        generation: Long,
        snapshot: UpdateDownloadNotificationSnapshot,
    ): UpdateServiceDispatchAction = when (state) {
        UpdateDownloadServiceState.Idle -> {
            state = UpdateDownloadServiceState.Starting(
                generation = generation,
                snapshot = snapshot,
                stopPending = false,
            )
            UpdateServiceDispatchAction.StartForegroundService(
                generation = generation,
                snapshot = snapshot,
            )
        }
        is UpdateDownloadServiceState.Starting -> {
            state = UpdateDownloadServiceState.Starting(
                generation = generation,
                snapshot = snapshot,
                stopPending = false,
            )
            UpdateServiceDispatchAction.NoOp
        }
        is UpdateDownloadServiceState.Running -> {
            state = UpdateDownloadServiceState.Running(
                generation = generation,
                snapshot = snapshot,
            )
            UpdateServiceDispatchAction.UpdateNotification(snapshot)
        }
    }

    fun update(
        generation: Long,
        snapshot: UpdateDownloadNotificationSnapshot,
    ): UpdateServiceDispatchAction = when (val current = state) {
        is UpdateDownloadServiceState.Starting -> {
            if (current.generation == generation && !current.stopPending) {
                state = current.copy(snapshot = snapshot)
            }
            UpdateServiceDispatchAction.NoOp
        }
        is UpdateDownloadServiceState.Running -> {
            if (current.generation == generation) {
                state = current.copy(snapshot = snapshot)
                UpdateServiceDispatchAction.UpdateNotification(snapshot)
            } else {
                UpdateServiceDispatchAction.NoOp
            }
        }
        UpdateDownloadServiceState.Idle -> UpdateServiceDispatchAction.NoOp
    }

    fun stop(generation: Long? = null): UpdateServiceDispatchAction = when (val current = state) {
        UpdateDownloadServiceState.Idle -> UpdateServiceDispatchAction.NoOp
        is UpdateDownloadServiceState.Starting -> {
            if (generation != null && current.generation != generation) {
                UpdateServiceDispatchAction.NoOp
            } else {
                state = current.copy(stopPending = true)
                UpdateServiceDispatchAction.NoOp
            }
        }
        is UpdateDownloadServiceState.Running -> {
            if (generation != null && current.generation != generation) {
                UpdateServiceDispatchAction.NoOp
            } else {
                state = UpdateDownloadServiceState.Idle
                UpdateServiceDispatchAction.StopService
            }
        }
    }

    fun onStartDispatchFailed(generation: Long) {
        val current = state
        if (current is UpdateDownloadServiceState.Starting && current.generation == generation) {
            state = UpdateDownloadServiceState.Idle
        }
    }

    fun onServiceStartCommand(
        startedAsForeground: Boolean,
        fallbackSnapshot: UpdateDownloadNotificationSnapshot,
    ): UpdateServiceCommandAction = when (val current = state) {
        UpdateDownloadServiceState.Idle -> {
            if (startedAsForeground) {
                UpdateServiceCommandAction.PromoteThenStop(fallbackSnapshot)
            } else {
                UpdateServiceCommandAction.StopImmediately(wasForeground = false)
            }
        }
        is UpdateDownloadServiceState.Starting -> {
            if (current.stopPending) {
                state = UpdateDownloadServiceState.Idle
                if (startedAsForeground) {
                    UpdateServiceCommandAction.PromoteThenStop(current.snapshot)
                } else {
                    UpdateServiceCommandAction.StopImmediately(wasForeground = false)
                }
            } else {
                UpdateServiceCommandAction.PromoteAndRun(
                    generation = current.generation,
                    snapshot = current.snapshot,
                )
            }
        }
        is UpdateDownloadServiceState.Running -> {
            UpdateServiceCommandAction.PromoteAndRun(
                generation = current.generation,
                snapshot = current.snapshot,
            )
        }
    }

    fun onPromoteResult(
        succeeded: Boolean,
        promotedGeneration: Long,
        promotedSnapshot: UpdateDownloadNotificationSnapshot,
    ): UpdateServicePromoteAction {
        if (!succeeded) {
            state = UpdateDownloadServiceState.Idle
            return UpdateServicePromoteAction.StopSelf(wasForeground = false)
        }
        return when (val current = state) {
            is UpdateDownloadServiceState.Starting -> {
                if (current.stopPending) {
                    state = UpdateDownloadServiceState.Idle
                    UpdateServicePromoteAction.StopSelf(wasForeground = true)
                } else {
                    val latestGen = current.generation
                    val latestSnap = current.snapshot
                    state = UpdateDownloadServiceState.Running(
                        generation = latestGen,
                        snapshot = latestSnap,
                    )
                    val refresh = if (latestGen != promotedGeneration || latestSnap != promotedSnapshot) {
                        latestSnap
                    } else {
                        null
                    }
                    UpdateServicePromoteAction.KeepRunning(refreshSnapshot = refresh)
                }
            }
            is UpdateDownloadServiceState.Running -> {
                val refresh = if (current.generation != promotedGeneration || current.snapshot != promotedSnapshot) {
                    current.snapshot
                } else {
                    null
                }
                UpdateServicePromoteAction.KeepRunning(refreshSnapshot = refresh)
            }
            UpdateDownloadServiceState.Idle -> {
                UpdateServicePromoteAction.StopSelf(wasForeground = true)
            }
        }
    }

    fun onServiceTimeout(): Long? {
        val activeGen = when (val current = state) {
            is UpdateDownloadServiceState.Running -> current.generation
            is UpdateDownloadServiceState.Starting -> if (current.stopPending) null else current.generation
            UpdateDownloadServiceState.Idle -> null
        }
        state = UpdateDownloadServiceState.Idle
        return activeGen
    }

    fun onServiceDestroyed(): Long? {
        val activeGen = (state as? UpdateDownloadServiceState.Running)?.generation
        state = UpdateDownloadServiceState.Idle
        return activeGen
    }
}

/**
 * Foreground service (`foregroundServiceType="dataSync"`) keeping in-app APK update downloads
 * alive when Kettu moves to the background, with a silent ongoing progress notification, cancel
 * action, and Android 15+ timeout handling.
 */
class AppUpdateDownloadService : Service() {

    companion object {
        const val CHANNEL_APP_UPDATE = "kettu_app_update"
        const val NOTIFICATION_ID = 90021
        const val RESULT_NOTIFICATION_ID = 90022

        const val ACTION_CANCEL_BROADCAST = "cn.sparkon.tutti.update.CANCEL_BROADCAST"
        const val ACTION_RETRY_BROADCAST = "cn.sparkon.tutti.update.RETRY_BROADCAST"
        const val EXTRA_OPEN_APP_UPDATE = "open_app_update"
        const val EXTRA_AUTO_INSTALL_UPDATE = "auto_install_update"

        private const val TAG = "AppUpdateDownloadSvc"
        private const val ACTION_START = "cn.sparkon.tutti.update.START"
        private const val EXTRA_STARTED_AS_FOREGROUND = "started_as_foreground"
        private const val EXTRA_VERSION = "version"
        private const val EXTRA_TOTAL_BYTES = "total_bytes"

        private const val REQ_CODE_OPEN_PROGRESS = 90021
        private const val REQ_CODE_CANCEL = 90022
        private const val REQ_CODE_OPEN_RESULT = 90023
        private const val REQ_CODE_RETRY = 90024

        /** Hook invoked if Android 15+ triggers [onTimeout] on the active `dataSync` service. */
        @Volatile
        var onForegroundTimeout: ((generation: Long) -> Unit)? = null

        private val lock = Any()
        private val stateMachine = UpdateDownloadServiceStateMachine()
        private var activeService: AppUpdateDownloadService? = null

        /** Creates or refreshes the low-importance notification channel for app updates (API 26+). */
        fun ensureChannel(context: Context) {
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            val isZh = KettuStrings.isChinese()
            val channel = NotificationChannel(
                CHANNEL_APP_UPDATE,
                if (isZh) "应用更新" else "App updates",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = if (isZh) {
                    "应用内更新包的下载进度与安装提醒"
                } else {
                    "In-app update download progress and install reminders"
                }
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
            nm.createNotificationChannel(channel)
        }

        /** Starts (or updates) the foreground update download service for [generation]. */
        internal fun startDownload(
            context: Context,
            generation: Long,
            snapshot: UpdateDownloadNotificationSnapshot,
        ): Boolean {
            cancelResultNotification(context)
            val action = synchronized(lock) {
                stateMachine.start(generation = generation, snapshot = snapshot)
            }
            return executeDispatchAction(context, action)
        }

        /** Updates the ongoing download progress or verification notification in place. */
        internal fun updateProgress(
            context: Context,
            generation: Long,
            snapshot: UpdateDownloadNotificationSnapshot,
        ) {
            val action = synchronized(lock) {
                stateMachine.update(generation = generation, snapshot = snapshot)
            }
            executeDispatchAction(context, action)
        }

        /** Safely stops the foreground update download service if it matches [generation]. */
        fun stopDownload(context: Context, generation: Long? = null) {
            val action = synchronized(lock) {
                val next = stateMachine.stop(generation)
                if (next is UpdateServiceDispatchAction.StopService) {
                    activeService = null
                }
                next
            }
            executeDispatchAction(context, action)
        }

        /** Posts a non-ongoing result notification (ready to install, permission needed, or failed). */
        @SuppressLint("MissingPermission")
        internal fun showResultNotification(
            context: Context,
            result: UpdateResultNotification,
        ) {
            if (!hasNotificationPermission(context)) return
            ensureChannel(context)
            val notification = buildResultNotification(context, result)
            runCatching {
                NotificationManagerCompat.from(context).notify(RESULT_NOTIFICATION_ID, notification)
            }.onFailure { err ->
                Log.w(TAG, "Failed to post app update result notification", err)
            }
        }

        /** Dismisses any posted terminal app update result notification. */
        fun cancelResultNotification(context: Context) {
            runCatching {
                NotificationManagerCompat.from(context).cancel(RESULT_NOTIFICATION_ID)
            }
        }

        private fun foregroundServiceType(): Int =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            } else {
                0
            }

        private fun executeDispatchAction(
            context: Context,
            action: UpdateServiceDispatchAction,
        ): Boolean = when (action) {
            UpdateServiceDispatchAction.NoOp -> true
            is UpdateServiceDispatchAction.StartForegroundService -> {
                val intent = Intent(context, AppUpdateDownloadService::class.java).apply {
                    this.action = ACTION_START
                    putExtra(EXTRA_STARTED_AS_FOREGROUND, true)
                    putExtra(EXTRA_VERSION, action.snapshot.version)
                    putExtra(EXTRA_TOTAL_BYTES, action.snapshot.totalBytes)
                }
                val started = try {
                    ContextCompat.startForegroundService(context, intent)
                    true
                } catch (err: Throwable) {
                    Log.w(TAG, "Failed to start app update foreground service", err)
                    false
                }
                if (!started) {
                    synchronized(lock) {
                        stateMachine.onStartDispatchFailed(action.generation)
                    }
                }
                started
            }
            is UpdateServiceDispatchAction.UpdateNotification -> {
                postProgressNotification(context, action.snapshot)
                true
            }
            UpdateServiceDispatchAction.StopService -> {
                runCatching {
                    context.stopService(Intent(context, AppUpdateDownloadService::class.java))
                }.onFailure { err ->
                    Log.w(TAG, "Failed to stop app update foreground service", err)
                }
                true
            }
        }

        private fun hasNotificationPermission(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
            return ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        }

        @SuppressLint("MissingPermission")
        private fun postProgressNotification(
            context: Context,
            snapshot: UpdateDownloadNotificationSnapshot,
        ) {
            if (!hasNotificationPermission(context)) return
            ensureChannel(context)
            val notification = buildProgressNotification(context, snapshot)
            runCatching {
                NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
            }.onFailure { err ->
                Log.w(TAG, "Failed to update app update progress notification", err)
            }
        }

        private fun openUpdatePendingIntent(
            context: Context,
            requestCode: Int,
            autoInstall: Boolean,
        ): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_OPEN_APP_UPDATE, true)
                putExtra(EXTRA_AUTO_INSTALL_UPDATE, autoInstall)
            }
            return openAppPendingIntent(context, requestCode, intent)
        }

        private fun buildProgressNotification(
            context: Context,
            snapshot: UpdateDownloadNotificationSnapshot,
        ): Notification {
            val copy = UpdateDownloadNotificationFormatter.formatProgress(
                snapshot = snapshot,
                chinese = KettuStrings.isChinese(),
            )
            val openPi = openUpdatePendingIntent(
                context = context,
                requestCode = REQ_CODE_OPEN_PROGRESS,
                autoInstall = false,
            )
            val builder = NotificationCompat.Builder(context, CHANNEL_APP_UPDATE)
                .setSmallIcon(R.drawable.ic_notification_icon)
                .setContentTitle(copy.title)
                .setContentText(copy.body)
                .setProgress(100, snapshot.progressPercent, snapshot.isIndeterminate)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .setContentIntent(openPi)

            if (copy.actionLabel != null) {
                val cancelIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                    action = ACTION_CANCEL_BROADCAST
                }
                val cancelPi = PendingIntent.getBroadcast(
                    context,
                    REQ_CODE_CANCEL,
                    cancelIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                builder.addAction(0, copy.actionLabel, cancelPi)
            }

            return builder.build()
        }

        private fun buildResultNotification(
            context: Context,
            result: UpdateResultNotification,
        ): Notification {
            val copy = UpdateDownloadNotificationFormatter.formatResult(
                result = result,
                chinese = KettuStrings.isChinese(),
            )
            val autoInstall = result is UpdateResultNotification.ReadyToInstall
            val openPi = openUpdatePendingIntent(
                context = context,
                requestCode = REQ_CODE_OPEN_RESULT,
                autoInstall = autoInstall,
            )
            val category = when (result) {
                is UpdateResultNotification.Failed -> NotificationCompat.CATEGORY_ERROR
                else -> NotificationCompat.CATEGORY_STATUS
            }
            val builder = NotificationCompat.Builder(context, CHANNEL_APP_UPDATE)
                .setSmallIcon(R.drawable.ic_notification_icon)
                .setContentTitle(copy.title)
                .setContentText(copy.body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(copy.body))
                .setOngoing(false)
                .setAutoCancel(true)
                .setOnlyAlertOnce(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(category)
                .setContentIntent(openPi)

            val actionLabel = copy.actionLabel
            if (actionLabel != null) {
                val actionPi = when (result) {
                    is UpdateResultNotification.Failed -> {
                        val retryIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                            action = ACTION_RETRY_BROADCAST
                        }
                        PendingIntent.getBroadcast(
                            context,
                            REQ_CODE_RETRY,
                            retryIntent,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                        )
                    }
                    else -> openPi
                }
                builder.addAction(0, actionLabel, actionPi)
            }

            return builder.build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val startedAsForeground = intent?.getBooleanExtra(EXTRA_STARTED_AS_FOREGROUND, false) ?: false
        val fallbackSnapshot = UpdateDownloadNotificationSnapshot(
            version = intent?.getStringExtra(EXTRA_VERSION).orEmpty(),
            downloadedBytes = 0L,
            totalBytes = intent?.getLongExtra(EXTRA_TOTAL_BYTES, 0L) ?: 0L,
            phase = UpdateDownloadNotificationPhase.DOWNLOADING,
        )

        val commandAction = synchronized(lock) {
            stateMachine.onServiceStartCommand(
                startedAsForeground = startedAsForeground,
                fallbackSnapshot = fallbackSnapshot,
            )
        }

        when (commandAction) {
            is UpdateServiceCommandAction.PromoteThenStop -> {
                // Always satisfy the startForegroundService() contract before stopping.
                ensureChannel(this)
                val notification = buildProgressNotification(this, commandAction.snapshot)
                val promoted = try {
                    ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, foregroundServiceType())
                    true
                } catch (err: Throwable) {
                    Log.w(TAG, "Failed to promote cancelled app update service before stop", err)
                    false
                }
                stopServiceCleanly(wasForeground = promoted, startId = startId)
                return START_NOT_STICKY
            }
            is UpdateServiceCommandAction.StopImmediately -> {
                stopServiceCleanly(wasForeground = commandAction.wasForeground, startId = startId)
                return START_NOT_STICKY
            }
            is UpdateServiceCommandAction.PromoteAndRun -> {
                ensureChannel(this)
                val notification = buildProgressNotification(this, commandAction.snapshot)
                val promoted = try {
                    ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, foregroundServiceType())
                    true
                } catch (err: Throwable) {
                    Log.w(TAG, "Failed to promote app update download service to foreground", err)
                    false
                }

                val postPromoteAction = synchronized(lock) {
                    val next = stateMachine.onPromoteResult(
                        succeeded = promoted,
                        promotedGeneration = commandAction.generation,
                        promotedSnapshot = commandAction.snapshot,
                    )
                    when (next) {
                        is UpdateServicePromoteAction.KeepRunning -> activeService = this
                        is UpdateServicePromoteAction.StopSelf -> {
                            if (activeService === this) {
                                activeService = null
                            }
                        }
                    }
                    next
                }

                when (postPromoteAction) {
                    is UpdateServicePromoteAction.KeepRunning -> {
                        postPromoteAction.refreshSnapshot?.let { latest ->
                            postProgressNotification(this, latest)
                        }
                    }
                    is UpdateServicePromoteAction.StopSelf -> {
                        stopServiceCleanly(wasForeground = postPromoteAction.wasForeground, startId = startId)
                    }
                }
                return START_NOT_STICKY
            }
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        val timedOutGeneration = synchronized(lock) {
            if (activeService === this) {
                activeService = null
            }
            stateMachine.onServiceTimeout()
        }
        runCatching {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        }
        stopSelf(startId)
        if (timedOutGeneration != null) {
            onForegroundTimeout?.invoke(timedOutGeneration)
        }
    }

    private fun stopServiceCleanly(wasForeground: Boolean, startId: Int) {
        synchronized(lock) {
            if (activeService === this) {
                activeService = null
            }
        }
        if (wasForeground) {
            runCatching {
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            }
        }
        stopSelf(startId)
    }

    override fun onDestroy() {
        synchronized(lock) {
            if (activeService === this) {
                activeService = null
                stateMachine.onServiceDestroyed()
            }
        }
        runCatching {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        }
        super.onDestroy()
    }
}
