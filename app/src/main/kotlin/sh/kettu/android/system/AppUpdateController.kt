package cn.sparkon.tutti.system

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.update.AndroidReleaseInfo
import sh.kettu.kit.update.AppUpdateHelper
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.coroutineContext

/**
 * In-app Android update state machine.
 */
sealed class AppUpdateState {
    /** Initial idle state. */
    data object Idle : AppUpdateState()

    /** Checking the official update feed for a newer release. */
    data class Checking(val manual: Boolean) : AppUpdateState()

    /** Confirmed that the installed version is already up to date. */
    data class UpToDate(val checkedAtMs: Long) : AppUpdateState()

    /** Found a newer Android release than the installed version. */
    data class Available(val release: AndroidReleaseInfo) : AppUpdateState()

    /** Streaming the update APK through the foreground download service. */
    data class Downloading(
        val release: AndroidReleaseInfo,
        val downloadedBytes: Long,
        val totalBytes: Long,
    ) : AppUpdateState() {
        val progress: Float
            get() = if (totalBytes > 0L) (downloadedBytes.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f) else 0f
    }

    /** Verifying the downloaded APK SHA-256 integrity digest. */
    data class Verifying(val release: AndroidReleaseInfo) : AppUpdateState()

    /** Waiting for the user to grant unknown-source install permission in Android Settings. */
    data class NeedsInstallPermission(
        val release: AndroidReleaseInfo,
        val apkFile: File,
    ) : AppUpdateState()

    /** Package downloaded and SHA-256 verified; ready to launch the system installer. */
    data class ReadyToInstall(
        val release: AndroidReleaseInfo,
        val apkFile: File,
    ) : AppUpdateState()

    /** Update check, download, verification, or installer launch failed. */
    data class Failed(
        val message: String,
        val release: AndroidReleaseInfo? = null,
    ) : AppUpdateState()
}

/** Key-value preference abstraction so [AppUpdateController] can be tested on the JVM. */
internal interface AppUpdatePrefs {
    fun getLong(key: String, defaultValue: Long): Long
    fun putLong(key: String, value: Long)
    fun getString(key: String, defaultValue: String?): String?
    fun putString(key: String, value: String)
    fun remove(key: String)
}

private class SharedPrefsUpdateStore(
    private val prefs: SharedPreferences,
) : AppUpdatePrefs {
    override fun getLong(key: String, defaultValue: Long): Long = prefs.getLong(key, defaultValue)
    override fun putLong(key: String, value: Long) {
        prefs.edit().putLong(key, value).apply()
    }

    override fun getString(key: String, defaultValue: String?): String? = prefs.getString(key, defaultValue)
    override fun putString(key: String, value: String) {
        prefs.edit().putString(key, value).apply()
    }

    override fun remove(key: String) {
        prefs.edit().remove(key).apply()
    }
}

/** Abstraction over [AppUpdateDownloadService] so controller lifecycle flows are JVM-testable. */
internal interface UpdateDownloadForegroundHost {
    fun setTimeoutListener(listener: ((generation: Long) -> Unit)?) {}
    fun startDownload(generation: Long, snapshot: UpdateDownloadNotificationSnapshot): Boolean
    fun updateProgress(generation: Long, snapshot: UpdateDownloadNotificationSnapshot)
    fun stopDownload(generation: Long? = null)
    fun showResultNotification(result: UpdateResultNotification)
    fun cancelResultNotification()
}

private object NoOpUpdateDownloadForegroundHost : UpdateDownloadForegroundHost {
    override fun startDownload(generation: Long, snapshot: UpdateDownloadNotificationSnapshot): Boolean = true
    override fun updateProgress(generation: Long, snapshot: UpdateDownloadNotificationSnapshot) = Unit
    override fun stopDownload(generation: Long?) = Unit
    override fun showResultNotification(result: UpdateResultNotification) = Unit
    override fun cancelResultNotification() = Unit
}

private class AndroidUpdateDownloadForegroundHost(
    private val appContext: Context,
) : UpdateDownloadForegroundHost {
    override fun setTimeoutListener(listener: ((generation: Long) -> Unit)?) {
        AppUpdateDownloadService.onForegroundTimeout = listener
    }

    override fun startDownload(
        generation: Long,
        snapshot: UpdateDownloadNotificationSnapshot,
    ): Boolean = AppUpdateDownloadService.startDownload(appContext, generation, snapshot)

    override fun updateProgress(
        generation: Long,
        snapshot: UpdateDownloadNotificationSnapshot,
    ) {
        AppUpdateDownloadService.updateProgress(appContext, generation, snapshot)
    }

    override fun stopDownload(generation: Long?) {
        AppUpdateDownloadService.stopDownload(appContext, generation)
    }

    override fun showResultNotification(result: UpdateResultNotification) {
        AppUpdateDownloadService.showResultNotification(appContext, result)
    }

    override fun cancelResultNotification() {
        AppUpdateDownloadService.cancelResultNotification(appContext)
    }
}

/** Persisted phase used to recover update state across process restarts or permission toggles. */
internal enum class PersistedUpdatePhase {
    DOWNLOADING,
    NEEDS_INSTALL_PERMISSION,
    READY_TO_INSTALL,
    FAILED,
}

/** Minimal persisted record storing the latest in-flight or ready update release metadata. */
internal data class PersistedUpdateRecord(
    val release: AndroidReleaseInfo,
    val phase: PersistedUpdatePhase,
    val errorMessage: String? = null,
)

/** Strict JSON codec for [PersistedUpdateRecord] with trusted URL and SHA-256 validation. */
internal object PersistedUpdateRecordCodec {
    private val strictJson = Json { ignoreUnknownKeys = true; isLenient = false }

    fun encode(record: PersistedUpdateRecord): String =
        buildJsonObject {
            put("phase", record.phase.name)
            put("version", record.release.version)
            put("tag", record.release.tag)
            put("publishedAtMs", record.release.publishedAtMs)
            put("url", record.release.url)
            put("sizeBytes", record.release.sizeBytes)
            record.release.sha256?.let { put("sha256", it) }
            record.release.notes?.let { put("notes", it) }
            record.errorMessage?.let { put("errorMessage", it) }
        }.toString()

    fun decode(raw: String?): PersistedUpdateRecord? {
        if (raw.isNullOrBlank()) return null
        val root = runCatching { strictJson.parseToJsonElement(raw) as? JsonObject }.getOrNull() ?: return null
        val phaseName = root.stringOrNull("phase") ?: return null
        val phase = runCatching { PersistedUpdatePhase.valueOf(phaseName) }.getOrNull() ?: return null
        val version = root.stringOrNull("version")?.trim()?.removePrefix("v")
            ?.takeIf { AppUpdateHelper.isValidVersion(it) } ?: return null
        val tag = root.stringOrNull("tag")?.trim()?.takeIf { it.isNotEmpty() } ?: "v$version"
        val url = root.stringOrNull("url")?.trim()
            ?.takeIf { AppUpdateHelper.isTrustedDownloadUrl(it) } ?: return null
        val publishedAtMs = root["publishedAtMs"]?.jsonPrimitive?.longOrNull?.coerceAtLeast(0L) ?: 0L
        val sizeBytes = root["sizeBytes"]?.jsonPrimitive?.longOrNull?.coerceAtLeast(0L) ?: 0L
        val sha256 = root.stringOrNull("sha256")?.trim()
            ?.takeIf { AppUpdateHelper.verifySha256(it, it) }
            ?.lowercase(Locale.ROOT) ?: return null
        val notes = root.stringOrNull("notes")?.trim()?.takeIf { it.isNotEmpty() }
        val errorMessage = root.stringOrNull("errorMessage")?.trim()?.takeIf { it.isNotEmpty() }
        return PersistedUpdateRecord(
            release = AndroidReleaseInfo(
                version = version,
                tag = tag,
                publishedAtMs = publishedAtMs,
                url = url,
                sizeBytes = sizeBytes,
                sha256 = sha256,
                notes = notes,
            ),
            phase = phase,
            errorMessage = errorMessage,
        )
    }

    private fun JsonObject.stringOrNull(key: String): String? {
        val prim = this[key]?.jsonPrimitive ?: return null
        if (!prim.isString) return null
        return prim.content
    }
}

private data class DownloadCancellationSnapshot(
    val generation: Long,
    val call: Call?,
    val job: Job?,
    val partFile: File?,
)

/**
 * In-app Android update controller:
 * - Throttled automatic (6h) and manual checks against `https://tutti.sparkon.cn/workspace/android/current.json`;
 * - Streaming APK download backed by [AppUpdateDownloadService] (`dataSync` foreground service)
 *   with throttled progress notifications, cancel/retry actions, and strict SHA-256 verification;
 * - Android 8.0+ unknown-source install permission flow and Android 10+ background-launch deferral
 *   with automatic resume and process-restart state recovery;
 * - Cleanup of stale cached APKs and cancelled `.apk.part` temporary files.
 */
class AppUpdateController internal constructor(
    private val updatesDir: File,
    private val latestUrl: String,
    callFactoryProvider: () -> Call.Factory,
    mainDispatcher: CoroutineDispatcher,
    private val ioDispatcher: CoroutineDispatcher,
    private val prefs: AppUpdatePrefs,
    private val canInstallPackages: () -> Boolean,
    private val launchInstaller: (AndroidReleaseInfo, File) -> Result<Unit>,
    private val openPermissionSettingsAction: () -> Unit,
    private val userAgentProvider: () -> String,
    private val currentVersionProvider: () -> String,
    private val foregroundHost: UpdateDownloadForegroundHost = NoOpUpdateDownloadForegroundHost,
    private val isAppInForeground: () -> Boolean = { true },
    private val clockMs: () -> Long = { System.currentTimeMillis() },
    private val notificationThrottleIntervalMs: Long = UpdateNotificationProgressThrottle.DEFAULT_MIN_INTERVAL_MS,
    autoCleanupOnInit: Boolean = true,
    autoRestoreOnInit: Boolean = true,
) {
    constructor(
        context: Context,
        latestUrl: String = AppUpdateHelper.DEFAULT_LATEST_URL,
        isAppInForeground: () -> Boolean = { defaultIsAppInForeground() },
    ) : this(
        updatesDir = File(context.applicationContext.cacheDir, "updates"),
        latestUrl = latestUrl,
        callFactoryProvider = { defaultHttpClient() },
        mainDispatcher = Dispatchers.Main.immediate,
        ioDispatcher = Dispatchers.IO,
        prefs = SharedPrefsUpdateStore(
            context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE),
        ),
        canInstallPackages = { canRequestPackageInstalls(context.applicationContext) },
        launchInstaller = { _, apkFile -> startPackageInstaller(context.applicationContext, apkFile) },
        openPermissionSettingsAction = { startInstallPermissionSettings(context.applicationContext) },
        userAgentProvider = { defaultUserAgent() },
        currentVersionProvider = { BuildConfig.VERSION_NAME },
        foregroundHost = AndroidUpdateDownloadForegroundHost(context.applicationContext),
        isAppInForeground = isAppInForeground,
        autoCleanupOnInit = true,
        autoRestoreOnInit = true,
    )

    private val scope = CoroutineScope(SupervisorJob() + mainDispatcher)
    private val callFactory: Call.Factory by lazy(callFactoryProvider)

    private val _automaticChecks = MutableStateFlow(prefs.getLong(KEY_AUTOMATIC_CHECKS, 1L) != 0L)
    val automaticChecks: StateFlow<Boolean> = _automaticChecks.asStateFlow()

    fun setAutomaticChecks(enabled: Boolean) {
        prefs.putLong(KEY_AUTOMATIC_CHECKS, if (enabled) 1L else 0L)
        _automaticChecks.value = enabled
        if (enabled) checkForUpdates()
    }

    private val _state = MutableStateFlow<AppUpdateState>(AppUpdateState.Idle)
    val state: StateFlow<AppUpdateState> = _state.asStateFlow()

    /** Latest discovered newer release (kept even if skipped so About can still trigger it). */
    private val _availableRelease = MutableStateFlow<AndroidReleaseInfo?>(null)
    val availableRelease: StateFlow<AndroidReleaseInfo?> = _availableRelease.asStateFlow()

    /** Controls whether the global update dialog is visible. */
    private val _dialogVisible = MutableStateFlow(false)
    val dialogVisible: StateFlow<Boolean> = _dialogVisible.asStateFlow()

    // Synchronizes generation transitions with active Call, Job, temp file, and state mutations.
    private val downloadLock = Any()
    private val downloadGeneration = AtomicLong(0L)
    private val activeDownloadCall = AtomicReference<Call?>(null)
    private val activePartFile = AtomicReference<File?>(null)
    private val pendingInstallerLaunch = AtomicBoolean(false)
    private var activeJob: Job? = null
    private var activeCheckJob: Job? = null
    private var restoreInFlight: Boolean = false

    init {
        foregroundHost.setTimeoutListener { generation ->
            onForegroundServiceTimeout(generation)
        }
        if (autoRestoreOnInit) {
            restorePersistedState()
        }
        if (autoCleanupOnInit) {
            cleanupStaleApks()
        }
    }

    /** Clean up stale cached APKs and inactive `.part` temporary files. */
    fun cleanupStaleApks() {
        scope.launch(ioDispatcher) {
            runCatching {
                if (!updatesDir.exists()) return@runCatching
                val current = currentVersionProvider()
                val activePart = activePartFile.get()
                updatesDir.listFiles()?.forEach { file ->
                    if (file.name.endsWith(".part") && file != activePart) {
                        file.delete()
                    } else if (file.name.startsWith("Tutti-") && file.name.endsWith(".apk")) {
                        val ver = file.name.removePrefix("Tutti-").removeSuffix(".apk")
                        if (!AppUpdateHelper.isNewer(ver, current)) {
                            file.delete()
                        }
                    }
                }
            }
        }
    }

    /**
     * Check the official update endpoint for a newer Android release.
     * - When [manual] is false, respects the 6-hour throttle and skipped versions, and only shows
     *   the update dialog when the app is in the foreground.
     * - When [manual] is true, checks immediately and shows the dialog if an update exists.
     * - Preserves in-flight cold-start APK recovery ([restoreInFlight]) and already-verified
     *   [AppUpdateState.ReadyToInstall] / [AppUpdateState.NeedsInstallPermission] states unless
     *   a strictly newer release is confirmed on the update feed.
     */
    fun checkForUpdates(manual: Boolean = false) {
        if (!manual && !_automaticChecks.value) return
        var prevJob: Job? = null
        var checkJob: Job? = null
        synchronized(downloadLock) {
            if (restoreInFlight) {
                if (manual) _dialogVisible.value = true
                return
            }
            val currentState = _state.value
            // A deferred install opens the dialog on resume. Keep checking for a newer package
            // without replacing a verified one on a failed check or a matching version.
            if (!manual && _dialogVisible.value &&
                currentState !is AppUpdateState.ReadyToInstall &&
                currentState !is AppUpdateState.NeedsInstallPermission
            ) return
            if (currentState is AppUpdateState.Downloading || currentState is AppUpdateState.Verifying) {
                if (manual) _dialogVisible.value = true
                return
            }
            if (currentState is AppUpdateState.Checking || activeCheckJob?.isActive == true) {
                if (manual && currentState is AppUpdateState.Checking) {
                    _state.value = currentState.copy(manual = true)
                }
                if (manual && (
                        currentState is AppUpdateState.ReadyToInstall ||
                            currentState is AppUpdateState.NeedsInstallPermission
                        )
                ) {
                    _dialogVisible.value = true
                }
                return
            }

            val now = clockMs()
            if (!manual) {
                val lastCheck = prefs.getLong(KEY_LAST_CHECK_MS, 0L)
                if (now - lastCheck < AUTO_CHECK_INTERVAL_MS) return
            }

            val preservedReadyRelease = when (currentState) {
                is AppUpdateState.ReadyToInstall -> currentState.release
                is AppUpdateState.NeedsInstallPermission -> currentState.release
                else -> null
            }
            val checkGeneration = downloadGeneration.get()
            prevJob = activeJob
            activeJob = null
            if (preservedReadyRelease == null) {
                _state.value = AppUpdateState.Checking(manual = manual)
            }
            val job = scope.launch(start = CoroutineStart.LAZY) {
                try {
                    if (!isCurrentGeneration(checkGeneration) || !coroutineContext.isActive) return@launch
                    val result = withContext(ioDispatcher) { fetchLatestRelease() }
                    if (!isCurrentGeneration(checkGeneration) || !coroutineContext.isActive) return@launch
                    val requested = manual || (_state.value as? AppUpdateState.Checking)?.manual == true
                    if (!requested && !_automaticChecks.value) {
                        if (_state.value is AppUpdateState.Checking) updateStateIfCurrent(checkGeneration, currentState)
                        return@launch
                    }
                    result.onSuccess { remote ->
                        val checkedAt = clockMs()
                        prefs.putLong(KEY_LAST_CHECK_MS, checkedAt)
                        applyCheckSuccess(
                            generation = checkGeneration,
                            manual = requested,
                            remote = remote,
                            checkedAt = checkedAt,
                            preservedReadyRelease = preservedReadyRelease,
                        )
                    }.onFailure { err ->
                        if (err is CancellationException) return@onFailure
                        applyCheckFailure(
                            generation = checkGeneration,
                            manual = requested,
                            err = err,
                            preservedReadyRelease = preservedReadyRelease,
                        )
                    }
                } finally {
                    clearActiveJob(coroutineContext[Job])
                }
            }
            activeJob = job
            activeCheckJob = job
            checkJob = job
        }
        prevJob?.cancel()
        checkJob?.start()
    }

    private fun applyCheckSuccess(
        generation: Long,
        manual: Boolean,
        remote: AndroidReleaseInfo?,
        checkedAt: Long,
        preservedReadyRelease: AndroidReleaseInfo?,
    ) {
        val currentVersion = currentVersionProvider()
        var cancelSupersededNotification = false
        synchronized(downloadLock) {
            if (downloadGeneration.get() != generation) return
            val currentState = _state.value
            val currentReadyRelease = when (currentState) {
                is AppUpdateState.ReadyToInstall -> currentState.release
                is AppUpdateState.NeedsInstallPermission -> currentState.release
                else -> null
            }
            val activeReadyRelease = currentReadyRelease ?: preservedReadyRelease
            if (activeReadyRelease != null) {
                val hasNewerThanReady = remote != null &&
                    AppUpdateHelper.isNewer(remote.version, currentVersion) &&
                    AppUpdateHelper.isNewer(remote.version, activeReadyRelease.version)
                if (!hasNewerThanReady) {
                    if (manual) {
                        _dialogVisible.value = true
                    }
                    return
                }
                pendingInstallerLaunch.set(false)
                clearPersistedRecord()
                cancelSupersededNotification = true
                _availableRelease.value = remote
                _state.value = AppUpdateState.Available(remote)
                val skipped = prefs.getString(KEY_SKIPPED_VERSION, null)
                if (manual || (skipped != remote.version && isAppInForeground())) {
                    _dialogVisible.value = true
                }
            } else {
                if (remote != null && AppUpdateHelper.isNewer(remote.version, currentVersion)) {
                    _availableRelease.value = remote
                    _state.value = AppUpdateState.Available(remote)
                    val skipped = prefs.getString(KEY_SKIPPED_VERSION, null)
                    if (manual || (skipped != remote.version && isAppInForeground())) {
                        _dialogVisible.value = true
                    }
                } else {
                    clearPersistedRecord()
                    _availableRelease.value = null
                    _state.value = AppUpdateState.UpToDate(checkedAt)
                }
            }
        }
        if (cancelSupersededNotification) {
            foregroundHost.cancelResultNotification()
        }
    }

    private fun applyCheckFailure(
        generation: Long,
        manual: Boolean,
        err: Throwable,
        preservedReadyRelease: AndroidReleaseInfo?,
    ) {
        synchronized(downloadLock) {
            if (downloadGeneration.get() != generation) return
            val currentState = _state.value
            if (preservedReadyRelease != null ||
                currentState is AppUpdateState.ReadyToInstall ||
                currentState is AppUpdateState.NeedsInstallPermission
            ) {
                if (manual) {
                    _dialogVisible.value = true
                }
                return
            }
            if (manual) {
                _state.value = AppUpdateState.Failed(
                    message = err.message ?: defaultCheckFailureMessage(),
                    release = _availableRelease.value,
                )
            } else {
                // Silent background check failures should not disturb the user.
                _state.value = _availableRelease.value?.let { AppUpdateState.Available(it) }
                    ?: AppUpdateState.Idle
            }
        }
    }

    /** Open the update dialog (for example from the About screen or a notification tap). */
    fun openDialog() {
        foregroundHost.cancelResultNotification()
        val known = _availableRelease.value
        if (_state.value is AppUpdateState.Idle && known != null) {
            _state.value = AppUpdateState.Available(known)
        }
        _dialogVisible.value = true
    }

    /** Hide the update dialog while keeping any active download running in the foreground service. */
    fun dismissDialog() {
        _dialogVisible.value = false
    }

    /** Persist a skipped version so silent checks stop prompting for it. */
    fun skipVersion(version: String) {
        prefs.putString(KEY_SKIPPED_VERSION, version)
        _dialogVisible.value = false
    }

    /**
     * Handle a tap on the update progress or result notification. Opens the update dialog and,
     * when [autoLaunchInstaller] is true or an installer launch was deferred while backgrounded,
     * immediately launches the system package installer once the verified APK is ready.
     */
    fun onNotificationOpened(autoLaunchInstaller: Boolean = false) {
        openDialog()
        when (val current = _state.value) {
            is AppUpdateState.ReadyToInstall -> {
                if (autoLaunchInstaller || pendingInstallerLaunch.get()) {
                    pendingInstallerLaunch.set(false)
                    launchOrAskPermission(current.release, current.apkFile)
                }
            }
            is AppUpdateState.NeedsInstallPermission -> {
                if (canInstallPackages()) {
                    pendingInstallerLaunch.set(false)
                    launchInstallerIntent(current.release, current.apkFile)
                }
            }
            is AppUpdateState.Available -> {
                val restoring = synchronized(downloadLock) { restoreInFlight }
                if (autoLaunchInstaller && restoring) {
                    // Cold-start APK SHA-256 verification is still running; launch once it completes.
                    pendingInstallerLaunch.set(true)
                }
            }
            else -> Unit
        }
    }

    /** Retry a failed update download directly from the failure notification's Retry action. */
    fun retryDownloadFromNotification() {
        foregroundHost.cancelResultNotification()
        val current = _state.value
        if (current is AppUpdateState.Downloading || current is AppUpdateState.Verifying) return
        val release = when (current) {
            is AppUpdateState.Failed -> current.release ?: _availableRelease.value
            is AppUpdateState.Available -> current.release
            is AppUpdateState.Checking -> _availableRelease.value
            AppUpdateState.Idle -> _availableRelease.value
            else -> null
        } ?: return
        downloadAndInstall(release = release, showDialog = isAppInForeground())
    }

    /**
     * Cancel any in-flight APK download, abort its underlying OkHttp [Call], stop the foreground
     * download service, remove the partial `.apk.part` file, and restore the state to
     * [AppUpdateState.Available] or [AppUpdateState.Idle].
     */
    fun cancelDownload() {
        pendingInstallerLaunch.set(false)
        val snapshot = abortActiveDownload {
            val release = _availableRelease.value
                ?: (_state.value as? AppUpdateState.Downloading)?.release
                ?: (_state.value as? AppUpdateState.Verifying)?.release
            _state.value = if (release != null) AppUpdateState.Available(release) else AppUpdateState.Idle
        }
        clearPersistedRecord()
        snapshot.call?.cancel()
        snapshot.job?.cancel()
        deleteQuietly(snapshot.partFile)
        foregroundHost.stopDownload()
        foregroundHost.cancelResultNotification()
    }

    /** Stream-download the APK under a foreground service, verify SHA-256, and install. */
    fun downloadAndInstall(release: AndroidReleaseInfo) {
        downloadAndInstall(release = release, showDialog = true)
    }

    /** Tutti's Download action only stages the APK. Installing requires a second tap. */
    fun downloadUpdate(release: AndroidReleaseInfo) {
        downloadAndInstall(release, showDialog = true, installWhenReady = false)
    }

    private fun downloadAndInstall(release: AndroidReleaseInfo, showDialog: Boolean, installWhenReady: Boolean = true) {
        pendingInstallerLaunch.set(false)
        foregroundHost.cancelResultNotification()
        if (!AppUpdateHelper.isTrustedDownloadUrl(release.url)) {
            val snapshot = abortActiveDownload {
                _state.value = AppUpdateState.Failed(
                    message = if (KettuStrings.isChinese()) "更新包来源不受信任，已拒绝下载。" else "Untrusted update URL.",
                    release = release,
                )
            }
            snapshot.call?.cancel()
            snapshot.job?.cancel()
            deleteQuietly(snapshot.partFile)
            foregroundHost.stopDownload()
            return
        }
        if (release.sha256.isNullOrBlank()) {
            val snapshot = abortActiveDownload {
                _state.value = AppUpdateState.Failed(
                    message = KettuStrings.t("Missing SHA-256 checksum for this release. Try again later or download from tutti.sparkon.cn."),
                    release = release,
                )
            }
            snapshot.call?.cancel()
            snapshot.job?.cancel()
            deleteQuietly(snapshot.partFile)
            foregroundHost.stopDownload()
            return
        }

        val superseded = abortActiveDownload()
        val generation = superseded.generation
        superseded.call?.cancel()
        superseded.job?.cancel()
        deleteQuietly(superseded.partFile)

        _availableRelease.value = release
        if (showDialog) {
            _dialogVisible.value = true
        }

        val initialSnapshot = UpdateDownloadNotificationSnapshot(
            version = release.version,
            downloadedBytes = 0L,
            totalBytes = release.sizeBytes,
            phase = UpdateDownloadNotificationPhase.DOWNLOADING,
        )
        val notificationThrottle = UpdateNotificationProgressThrottle(notificationThrottleIntervalMs)
        notificationThrottle.shouldEmit(initialSnapshot, clockMs())
        persistRecord(PersistedUpdateRecord(release = release, phase = PersistedUpdatePhase.DOWNLOADING))
        updateStateIfCurrent(
            generation,
            AppUpdateState.Downloading(
                release = release,
                downloadedBytes = 0L,
                totalBytes = release.sizeBytes,
            ),
        )
        // Start the foreground service synchronously on the triggering tap or broadcast so
        // Android 12+ always honors the foreground/notification-action start exemption.
        foregroundHost.startDownload(generation, initialSnapshot)

        val newJob = scope.launch(start = CoroutineStart.LAZY) {
            try {
                if (!isCurrentGeneration(generation) || !coroutineContext.isActive) return@launch

                val targetApk = File(updatesDir, "Tutti-${release.version}.apk")
                // Reuse an already-downloaded APK if its SHA-256 still matches.
                val cachedOk = withContext(ioDispatcher) {
                    if (!isCurrentGeneration(generation) || !coroutineContext.isActive) return@withContext false
                    if (targetApk.isFile && targetApk.length() > 0L) {
                        val existingHash = computeFileSha256(targetApk, generation) ?: return@withContext false
                        AppUpdateHelper.verifySha256(existingHash, release.sha256)
                    } else {
                        false
                    }
                }
                if (!isCurrentGeneration(generation) || !coroutineContext.isActive) return@launch
                if (cachedOk) {
                    foregroundHost.stopDownload(generation)
                    completeVerifiedDownload(release, targetApk, generation, installWhenReady)
                    return@launch
                }

                val downloadResult = withContext(ioDispatcher) {
                    val partFile = File(updatesDir, "Tutti-${release.version}-$generation.apk.part")
                    var completed = false
                    var call: Call? = null
                    try {
                        ensureActiveDownload(generation)
                        updatesDir.mkdirs()
                        deleteQuietly(partFile)

                        val req = Request.Builder()
                            .url(release.url)
                            .header("User-Agent", userAgentProvider())
                            .get()
                            .build()

                        val newCall = callFactory.newCall(req)
                        call = newCall
                        if (!registerActiveDownload(generation, newCall, partFile)) {
                            newCall.cancel()
                            throw CancellationException("Download cancelled")
                        }

                        val apkFile = newCall.execute().use { resp ->
                            ensureActiveDownload(generation)
                            if (!resp.isSuccessful) {
                                throw IllegalStateException("HTTP ${resp.code}")
                            }
                            val finalUrl = resp.request.url.toString()
                            if (!AppUpdateHelper.isTrustedDownloadUrl(finalUrl)) {
                                throw SecurityException("Redirected to untrusted host")
                            }
                            val body = resp.body ?: throw IllegalStateException("Empty response")
                            val total = body.contentLength().takeIf { it > 0L } ?: release.sizeBytes
                            val digest = MessageDigest.getInstance("SHA-256")
                            var downloaded = 0L
                            var lastUiEmitMs = 0L
                            val buffer = ByteArray(16 * 1024)

                            body.byteStream().use { input ->
                                FileOutputStream(partFile).use { output ->
                                    while (true) {
                                        ensureActiveDownload(generation)
                                        val read = input.read(buffer)
                                        ensureActiveDownload(generation)
                                        if (read < 0) break
                                        output.write(buffer, 0, read)
                                        digest.update(buffer, 0, read)
                                        downloaded += read
                                        val now = clockMs()
                                        val effectiveTotal = if (total > 0L) maxOf(total, downloaded) else 0L
                                        if (now - lastUiEmitMs >= 120L || (total > 0L && downloaded >= total)) {
                                            lastUiEmitMs = now
                                            if (!updateStateIfCurrent(
                                                    generation,
                                                    AppUpdateState.Downloading(
                                                        release = release,
                                                        downloadedBytes = downloaded,
                                                        totalBytes = effectiveTotal,
                                                    ),
                                                )
                                            ) {
                                                throw CancellationException("Download cancelled")
                                            }
                                            val notifSnapshot = UpdateDownloadNotificationSnapshot(
                                                version = release.version,
                                                downloadedBytes = downloaded,
                                                totalBytes = effectiveTotal,
                                                phase = UpdateDownloadNotificationPhase.DOWNLOADING,
                                            )
                                            if (notificationThrottle.shouldEmit(notifSnapshot, now)) {
                                                foregroundHost.updateProgress(generation, notifSnapshot)
                                            }
                                        }
                                    }
                                    output.flush()
                                }
                            }

                            ensureActiveDownload(generation)
                            if (!updateStateIfCurrent(generation, AppUpdateState.Verifying(release))) {
                                throw CancellationException("Download cancelled")
                            }
                            val verifyingSnapshot = UpdateDownloadNotificationSnapshot(
                                version = release.version,
                                downloadedBytes = downloaded,
                                totalBytes = if (total > 0L) maxOf(total, downloaded) else downloaded,
                                phase = UpdateDownloadNotificationPhase.VERIFYING,
                            )
                            if (notificationThrottle.shouldEmit(verifyingSnapshot, clockMs())) {
                                foregroundHost.updateProgress(generation, verifyingSnapshot)
                            }

                            val actualHex = digest.digest().joinToString("") { "%02x".format(it) }
                            if (!AppUpdateHelper.verifySha256(actualHex, release.sha256)) {
                                deleteQuietly(partFile)
                                throw SecurityException(
                                    KettuStrings.t("Package SHA-256 verification failed. The download was discarded."),
                                )
                            }

                            ensureActiveDownload(generation)
                            if (targetApk.exists()) targetApk.delete()
                            if (!partFile.renameTo(targetApk)) {
                                partFile.copyTo(targetApk, overwrite = true)
                                deleteQuietly(partFile)
                            }
                            completed = true
                            targetApk
                        }
                        Result.success(apkFile)
                    } catch (err: CancellationException) {
                        Result.failure(err)
                    } catch (err: IOException) {
                        if (!isCurrentGeneration(generation) || !coroutineContext.isActive || call?.isCanceled() == true) {
                            Result.failure(CancellationException("Download cancelled", err))
                        } else {
                            Result.failure(err)
                        }
                    } catch (err: Throwable) {
                        if (!isCurrentGeneration(generation) || !coroutineContext.isActive) {
                            Result.failure(CancellationException("Download cancelled", err))
                        } else {
                            Result.failure(err)
                        }
                    } finally {
                        clearActiveDownload(call, partFile)
                        if (!completed || !isCurrentGeneration(generation)) {
                            deleteQuietly(partFile)
                        }
                    }
                }

                downloadResult.onSuccess { apkFile ->
                    if (!isCurrentGeneration(generation) || !coroutineContext.isActive) return@onSuccess
                    foregroundHost.stopDownload(generation)
                    completeVerifiedDownload(release, apkFile, generation, installWhenReady)
                }.onFailure { err ->
                    if (err is CancellationException || !isCurrentGeneration(generation) || !coroutineContext.isActive) {
                        return@onFailure
                    }
                    foregroundHost.stopDownload(generation)
                    val message = err.message ?: defaultDownloadFailureMessage()
                    persistRecord(
                        PersistedUpdateRecord(
                            release = release,
                            phase = PersistedUpdatePhase.FAILED,
                            errorMessage = message,
                        ),
                    )
                    if (updateStateIfCurrent(
                            generation,
                            AppUpdateState.Failed(
                                message = message,
                                release = release,
                            ),
                        ) && (!isAppInForeground() || !_dialogVisible.value)
                    ) {
                        foregroundHost.showResultNotification(
                            UpdateResultNotification.Failed(
                                version = release.version,
                                message = message,
                            ),
                        )
                    }
                }
            } finally {
                clearActiveJob(coroutineContext[Job])
                if (isCurrentGeneration(generation)) {
                    foregroundHost.stopDownload(generation)
                }
            }
        }

        val shouldStart = synchronized(downloadLock) {
            if (downloadGeneration.get() == generation) {
                activeJob = newJob
                true
            } else {
                false
            }
        }
        if (shouldStart) {
            newJob.start()
        } else {
            newJob.cancel()
        }
    }

    /** Open Android Settings so the user can allow installs from Tutti. */
    fun openInstallPermissionSettings() {
        openPermissionSettingsAction()
    }

    /**
     * Resume launching the package installer when returning to the app—either after granting
     * unknown-source install permission or after a background download completed.
     */
    fun onActivityResumed() {
        when (val current = _state.value) {
            is AppUpdateState.NeedsInstallPermission -> {
                if (canInstallPackages()) {
                    foregroundHost.cancelResultNotification()
                    persistRecord(PersistedUpdateRecord(current.release, PersistedUpdatePhase.READY_TO_INSTALL))
                    if (pendingInstallerLaunch.compareAndSet(true, false)) {
                        launchInstallerIntent(current.release, current.apkFile)
                    } else {
                        _state.value = AppUpdateState.ReadyToInstall(current.release, current.apkFile)
                    }
                }
            }
            is AppUpdateState.ReadyToInstall -> {
                if (pendingInstallerLaunch.compareAndSet(true, false)) {
                    foregroundHost.cancelResultNotification()
                    _dialogVisible.value = true
                    launchInstallerIntent(current.release, current.apkFile)
                }
            }
            else -> Unit
        }
    }

    /** Retry installing or downloading from the current state. */
    fun retryInstall() {
        when (val current = _state.value) {
            is AppUpdateState.ReadyToInstall -> launchOrAskPermission(current.release, current.apkFile)
            is AppUpdateState.NeedsInstallPermission -> launchOrAskPermission(current.release, current.apkFile)
            is AppUpdateState.Available -> downloadUpdate(current.release)
            is AppUpdateState.Failed -> current.release?.let { downloadUpdate(it) } ?: checkForUpdates(manual = true)
            else -> Unit
        }
    }

    /** Handles Android 15+ `dataSync` foreground service timeout by aborting cleanly to [AppUpdateState.Failed]. */
    internal fun onForegroundServiceTimeout(generation: Long) {
        val message = if (KettuStrings.isChinese()) {
            "后台下载超时，请重试。"
        } else {
            "Background download timed out. Please try again."
        }
        var timedOutRelease: AndroidReleaseInfo? = null
        val snapshot = synchronized(downloadLock) {
            if (downloadGeneration.get() != generation) return
            val release = when (val current = _state.value) {
                is AppUpdateState.Downloading -> current.release
                is AppUpdateState.Verifying -> current.release
                else -> return
            }
            timedOutRelease = release
            val nextGeneration = downloadGeneration.incrementAndGet()
            val call = activeDownloadCall.getAndSet(null)
            val job = activeJob
            activeJob = null
            activeCheckJob = null
            val partFile = activePartFile.getAndSet(null)
            _state.value = AppUpdateState.Failed(message = message, release = release)
            DownloadCancellationSnapshot(
                generation = nextGeneration,
                call = call,
                job = job,
                partFile = partFile,
            )
        }
        val release = timedOutRelease ?: return
        pendingInstallerLaunch.set(false)
        persistRecord(
            PersistedUpdateRecord(
                release = release,
                phase = PersistedUpdatePhase.FAILED,
                errorMessage = message,
            ),
        )
        snapshot.call?.cancel()
        snapshot.job?.cancel()
        deleteQuietly(snapshot.partFile)
        if (!isAppInForeground() || !_dialogVisible.value) {
            foregroundHost.showResultNotification(
                UpdateResultNotification.Failed(version = release.version, message = message),
            )
        }
    }

    private fun restorePersistedState() {
        val record = PersistedUpdateRecordCodec.decode(prefs.getString(KEY_PERSISTED_RECORD, null)) ?: return
        if (!AppUpdateHelper.isNewer(record.release.version, currentVersionProvider())) {
            clearPersistedRecord()
            return
        }
        _availableRelease.value = record.release
        _state.value = when {
            record.phase == PersistedUpdatePhase.FAILED && !record.errorMessage.isNullOrBlank() ->
                AppUpdateState.Failed(message = record.errorMessage, release = record.release)
            else ->
                AppUpdateState.Available(record.release)
        }
        if (record.phase == PersistedUpdatePhase.DOWNLOADING) {
            // The previous process ended before the download finished; clear the stale phase.
            clearPersistedRecord()
            return
        }
        if (record.phase == PersistedUpdatePhase.FAILED) {
            return
        }

        val restoreGeneration = downloadGeneration.get()
        synchronized(downloadLock) {
            restoreInFlight = true
        }
        scope.launch {
            try {
                val targetApk = File(updatesDir, "Tutti-${record.release.version}.apk")
                val verified = withContext(ioDispatcher) {
                    if (!isCurrentGeneration(restoreGeneration) || !coroutineContext.isActive) {
                        return@withContext false
                    }
                    if (targetApk.isFile && targetApk.length() > 0L) {
                        val existingHash = computeFileSha256(targetApk, restoreGeneration) ?: return@withContext false
                        AppUpdateHelper.verifySha256(existingHash, record.release.sha256)
                    } else {
                        false
                    }
                }
                if (!isCurrentGeneration(restoreGeneration) || !coroutineContext.isActive) return@launch
                val current = _state.value
                if (current !is AppUpdateState.Available && current !is AppUpdateState.Idle) {
                    return@launch
                }
                if (!verified) {
                    clearPersistedRecord()
                    return@launch
                }
                val wantsAutoLaunch = record.phase == PersistedUpdatePhase.NEEDS_INSTALL_PERMISSION ||
                    pendingInstallerLaunch.get()
                if (canInstallPackages() || !wantsAutoLaunch) {
                    persistRecord(PersistedUpdateRecord(record.release, PersistedUpdatePhase.READY_TO_INSTALL))
                    if (wantsAutoLaunch && isAppInForeground()) {
                        pendingInstallerLaunch.set(false)
                        foregroundHost.cancelResultNotification()
                        _dialogVisible.value = true
                        launchInstallerIntent(record.release, targetApk, restoreGeneration)
                    } else {
                        if (wantsAutoLaunch) {
                            pendingInstallerLaunch.set(true)
                        }
                        updateStateIfCurrent(
                            restoreGeneration,
                            AppUpdateState.ReadyToInstall(record.release, targetApk),
                        )
                    }
                } else {
                    pendingInstallerLaunch.set(true)
                    persistRecord(PersistedUpdateRecord(record.release, PersistedUpdatePhase.NEEDS_INSTALL_PERMISSION))
                    updateStateIfCurrent(
                        restoreGeneration,
                        AppUpdateState.NeedsInstallPermission(record.release, targetApk),
                    )
                }
            } finally {
                synchronized(downloadLock) {
                    restoreInFlight = false
                }
            }
        }
    }

    private fun completeVerifiedDownload(
        release: AndroidReleaseInfo,
        apkFile: File,
        generation: Long,
        installWhenReady: Boolean,
    ) {
        if (!isCurrentGeneration(generation)) return
        if (!installWhenReady) {
            persistRecord(PersistedUpdateRecord(release, PersistedUpdatePhase.READY_TO_INSTALL))
            if (updateStateIfCurrent(generation, AppUpdateState.ReadyToInstall(release, apkFile)) && !isAppInForeground()) {
                foregroundHost.showResultNotification(UpdateResultNotification.ReadyToInstall(release.version))
            }
            return
        }
        if (!canInstallPackages()) {
            pendingInstallerLaunch.set(true)
            persistRecord(PersistedUpdateRecord(release, PersistedUpdatePhase.NEEDS_INSTALL_PERMISSION))
            if (!updateStateIfCurrent(generation, AppUpdateState.NeedsInstallPermission(release, apkFile))) {
                return
            }
            if (isAppInForeground()) {
                _dialogVisible.value = true
            } else {
                foregroundHost.showResultNotification(
                    UpdateResultNotification.NeedsInstallPermission(release.version),
                )
            }
            return
        }

        persistRecord(PersistedUpdateRecord(release, PersistedUpdatePhase.READY_TO_INSTALL))
        if (isAppInForeground()) {
            pendingInstallerLaunch.set(false)
            launchInstallerIntent(release, apkFile, generation)
        } else {
            // Android 10+ blocks Activity launches from background; defer until resume or notification tap.
            pendingInstallerLaunch.set(true)
            if (updateStateIfCurrent(generation, AppUpdateState.ReadyToInstall(release, apkFile))) {
                foregroundHost.showResultNotification(
                    UpdateResultNotification.ReadyToInstall(release.version),
                )
            }
        }
    }

    private fun persistRecord(record: PersistedUpdateRecord) {
        runCatching {
            prefs.putString(KEY_PERSISTED_RECORD, PersistedUpdateRecordCodec.encode(record))
        }
    }

    private fun clearPersistedRecord() {
        runCatching {
            prefs.remove(KEY_PERSISTED_RECORD)
        }
    }

    private fun abortActiveDownload(onLockedStateUpdate: (() -> Unit)? = null): DownloadCancellationSnapshot =
        synchronized(downloadLock) {
            val nextGeneration = downloadGeneration.incrementAndGet()
            val call = activeDownloadCall.getAndSet(null)
            val job = activeJob
            activeJob = null
            activeCheckJob = null
            val partFile = activePartFile.getAndSet(null)
            onLockedStateUpdate?.invoke()
            DownloadCancellationSnapshot(
                generation = nextGeneration,
                call = call,
                job = job,
                partFile = partFile,
            )
        }

    private fun registerActiveDownload(generation: Long, call: Call, partFile: File): Boolean =
        synchronized(downloadLock) {
            if (downloadGeneration.get() != generation) {
                false
            } else {
                activeDownloadCall.set(call)
                activePartFile.set(partFile)
                true
            }
        }

    private fun clearActiveDownload(call: Call?, partFile: File) {
        synchronized(downloadLock) {
            if (call != null) {
                activeDownloadCall.compareAndSet(call, null)
            }
            activePartFile.compareAndSet(partFile, null)
        }
    }

    private fun clearActiveJob(job: Job?) {
        if (job == null) return
        synchronized(downloadLock) {
            if (activeJob === job) {
                activeJob = null
            }
            if (activeCheckJob === job) {
                activeCheckJob = null
            }
        }
    }

    private fun isCurrentGeneration(generation: Long): Boolean =
        downloadGeneration.get() == generation

    private fun updateStateIfCurrent(generation: Long, newState: AppUpdateState): Boolean =
        synchronized(downloadLock) {
            if (downloadGeneration.get() != generation) {
                false
            } else {
                _state.value = newState
                true
            }
        }

    private suspend fun ensureActiveDownload(generation: Long) {
        if (!coroutineContext.isActive || !isCurrentGeneration(generation)) {
            throw CancellationException("Download cancelled")
        }
    }

    private fun deleteQuietly(file: File?) {
        if (file == null) return
        runCatching {
            if (file.exists()) file.delete()
        }
    }

    private fun launchOrAskPermission(
        release: AndroidReleaseInfo,
        apkFile: File,
        generation: Long? = null,
    ) {
        if (generation != null && !isCurrentGeneration(generation)) return
        if (!canInstallPackages()) {
            persistRecord(PersistedUpdateRecord(release, PersistedUpdatePhase.READY_TO_INSTALL))
            val needsPermission = AppUpdateState.NeedsInstallPermission(release, apkFile)
            if (generation != null) {
                updateStateIfCurrent(generation, needsPermission)
            } else {
                _state.value = needsPermission
            }
            return
        }
        persistRecord(PersistedUpdateRecord(release, PersistedUpdatePhase.READY_TO_INSTALL))
        launchInstallerIntent(release, apkFile, generation)
    }

    private fun launchInstallerIntent(
        release: AndroidReleaseInfo,
        apkFile: File,
        generation: Long? = null,
    ) {
        if (generation != null && !isCurrentGeneration(generation)) return
        if (!apkFile.isFile) {
            clearPersistedRecord()
            val available = AppUpdateState.Available(release)
            if (generation != null) {
                updateStateIfCurrent(generation, available)
            } else {
                _state.value = available
            }
            return
        }
        foregroundHost.cancelResultNotification()
        val next = launchInstaller(release, apkFile).fold(
            onSuccess = { AppUpdateState.ReadyToInstall(release, apkFile) },
            onFailure = { err ->
                AppUpdateState.Failed(
                    message = err.message ?: if (KettuStrings.isChinese()) "无法打开安装程序" else "Could not open installer",
                    release = release,
                )
            },
        )
        if (generation == null) _state.value = next else updateStateIfCurrent(generation, next)
    }

    private fun fetchLatestRelease(): Result<AndroidReleaseInfo?> = runCatching {
        val req = Request.Builder()
            .url(latestUrl)
            .header("User-Agent", userAgentProvider())
            .header("Cache-Control", "no-cache")
            .get()
            .build()
        callFactory.newCall(req).execute().use { resp ->
            if (resp.code == 404) return@runCatching null
            if (!resp.isSuccessful) {
                throw IllegalStateException("HTTP ${resp.code}")
            }
            val text = resp.body?.string().orEmpty()
            AppUpdateHelper.parseLatestJson(text)
                ?: throw IllegalStateException(
                    if (KettuStrings.isChinese()) "更新信息格式无效。" else "Invalid update metadata.",
                )
        }
    }

    private suspend fun computeFileSha256(file: File, generation: Long): String? {
        val digest = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(16 * 1024)
        file.inputStream().use { input ->
            while (true) {
                if (!coroutineContext.isActive || !isCurrentGeneration(generation)) return null
                val read = input.read(buf)
                if (read < 0) break
                digest.update(buf, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun defaultCheckFailureMessage(): String =
        if (KettuStrings.isChinese()) "检查更新失败，请检查网络连接。" else "Couldn't check for updates. Check your connection."

    private fun defaultDownloadFailureMessage(): String =
        if (KettuStrings.isChinese()) "下载更新失败，请检查网络后重试。" else "Failed to download update."

    companion object {
        internal const val KEY_PERSISTED_RECORD = "persisted_update_record"

        private const val PREFS_NAME = "kettu_app_update_prefs"
        private const val KEY_AUTOMATIC_CHECKS = "automatic_checks"
        private const val KEY_LAST_CHECK_MS = "last_check_ms"
        private const val KEY_SKIPPED_VERSION = "skipped_version"
        private const val AUTO_CHECK_INTERVAL_MS = 6L * 60L * 60L * 1000L

        private fun defaultIsAppInForeground(): Boolean =
            runCatching {
                ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
            }.getOrDefault(false)

        private fun defaultHttpClient(): OkHttpClient =
            OkHttpClient.Builder()
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(60, TimeUnit.SECONDS)
                .writeTimeout(30, TimeUnit.SECONDS)
                .followRedirects(true)
                .followSslRedirects(true)
                .build()

        private fun defaultUserAgent(): String =
            AppUpdateHelper.buildUserAgent(
                version = BuildConfig.VERSION_NAME,
                abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a",
            )

        private fun canRequestPackageInstalls(context: Context): Boolean =
            ApkInstaller.canRequestPackageInstalls(context)

        private fun startInstallPermissionSettings(context: Context) {
            ApkInstaller.openInstallPermissionSettings(context)
        }

        private fun startPackageInstaller(context: Context, apkFile: File): Result<Unit> =
            when (
                val result = ApkInstaller.launchSystemInstaller(
                    context = context,
                    apkFile = apkFile,
                    allowedRoots = listOf(context.cacheDir),
                    displayName = apkFile.name,
                    mimeType = ApkInstaller.APK_MIME_TYPE,
                    requireApkArchive = false,
                )
            ) {
                ApkLaunchResult.Launched -> Result.success(Unit)
                is ApkLaunchResult.Failure -> Result.failure(
                    IllegalStateException(result.message, result.cause),
                )
            }
    }
}
