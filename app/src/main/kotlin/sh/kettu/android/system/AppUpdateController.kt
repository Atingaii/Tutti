package cn.sparkon.tutti.system

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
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
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.coroutineContext

/**
 * Android 应用内在线更新状态机。
 */
sealed class AppUpdateState {
    /** 初始空闲态。 */
    data object Idle : AppUpdateState()

    /** 正在向官方下载服务检查新版本。 */
    data class Checking(val manual: Boolean) : AppUpdateState()

    /** 已确认当前即为最新版本。 */
    data class UpToDate(val checkedAtMs: Long) : AppUpdateState()

    /** 发现高于本机的新版本。 */
    data class Available(val release: AndroidReleaseInfo) : AppUpdateState()

    /** 正在流式下载新版本 APK。 */
    data class Downloading(
        val release: AndroidReleaseInfo,
        val downloadedBytes: Long,
        val totalBytes: Long,
    ) : AppUpdateState() {
        val progress: Float
            get() = if (totalBytes > 0L) (downloadedBytes.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f) else 0f
    }

    /** 正在比对安装包 SHA-256 完整性摘要。 */
    data class Verifying(val release: AndroidReleaseInfo) : AppUpdateState()

    /** 系统尚未授予“允许安装来自此来源的应用”权限，等待用户开启后自动继续。 */
    data class NeedsInstallPermission(
        val release: AndroidReleaseInfo,
        val apkFile: File,
    ) : AppUpdateState()

    /** 安装包已下载并通过 SHA-256 校验，随时可再次拉起系统安装器。 */
    data class ReadyToInstall(
        val release: AndroidReleaseInfo,
        val apkFile: File,
    ) : AppUpdateState()

    /** 检查或下载失败。 */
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
}

private data class DownloadCancellationSnapshot(
    val generation: Long,
    val call: Call?,
    val job: Job?,
    val partFile: File?,
)

/**
 * In-app Android update controller:
 * - Throttled automatic (6h) and manual checks against `https://tutti.sparkon.cn/workspace/android/latest.json`;
 * - Streaming APK download with progress updates and strict SHA-256 verification;
 * - Android 8.0+ unknown-source install permission flow with automatic resume;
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
    autoCleanupOnInit: Boolean = true,
) {
    constructor(
        context: Context,
        latestUrl: String = AppUpdateHelper.DEFAULT_LATEST_URL,
    ) : this(
        updatesDir = File(context.cacheDir, "updates"),
        latestUrl = latestUrl,
        callFactoryProvider = { defaultHttpClient() },
        mainDispatcher = Dispatchers.Main.immediate,
        ioDispatcher = Dispatchers.IO,
        prefs = SharedPrefsUpdateStore(context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)),
        canInstallPackages = { canRequestPackageInstalls(context) },
        launchInstaller = { _, apkFile -> startPackageInstaller(context, apkFile) },
        openPermissionSettingsAction = { startInstallPermissionSettings(context) },
        userAgentProvider = { defaultUserAgent() },
        currentVersionProvider = { BuildConfig.VERSION_NAME },
        autoCleanupOnInit = true,
    )

    private val scope = CoroutineScope(SupervisorJob() + mainDispatcher)
    private val callFactory: Call.Factory by lazy(callFactoryProvider)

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
    private var activeJob: Job? = null

    init {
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
     * - When [manual] is false, respects the 6-hour throttle and skipped versions.
     * - When [manual] is true, checks immediately and shows the dialog if an update exists.
     */
    fun checkForUpdates(manual: Boolean = false) {
        val currentState = _state.value
        if (currentState is AppUpdateState.Downloading || currentState is AppUpdateState.Verifying) {
            if (manual) _dialogVisible.value = true
            return
        }
        if (currentState is AppUpdateState.Checking) return

        val now = System.currentTimeMillis()
        if (!manual) {
            val lastCheck = prefs.getLong(KEY_LAST_CHECK_MS, 0L)
            if (now - lastCheck < AUTO_CHECK_INTERVAL_MS) return
        }

        val prevJob = synchronized(downloadLock) {
            val old = activeJob
            activeJob = null
            old
        }
        prevJob?.cancel()

        val checkJob = scope.launch(start = CoroutineStart.LAZY) {
            try {
                _state.value = AppUpdateState.Checking(manual = manual)
                val result = withContext(ioDispatcher) { fetchLatestRelease() }
                result.onSuccess { remote ->
                    prefs.putLong(KEY_LAST_CHECK_MS, System.currentTimeMillis())
                    if (remote != null && AppUpdateHelper.isNewer(remote.version, currentVersionProvider())) {
                        _availableRelease.value = remote
                        _state.value = AppUpdateState.Available(remote)
                        val skipped = prefs.getString(KEY_SKIPPED_VERSION, null)
                        if (manual || skipped != remote.version) {
                            _dialogVisible.value = true
                        }
                    } else {
                        _availableRelease.value = null
                        _state.value = AppUpdateState.UpToDate(System.currentTimeMillis())
                    }
                }.onFailure { err ->
                    if (err is CancellationException) return@onFailure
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
            } finally {
                clearActiveJob(coroutineContext[Job])
            }
        }
        synchronized(downloadLock) {
            activeJob = checkJob
        }
        checkJob.start()
    }

    /** Open the update dialog (for example from the About screen). */
    fun openDialog() {
        val known = _availableRelease.value
        if (_state.value is AppUpdateState.Idle && known != null) {
            _state.value = AppUpdateState.Available(known)
        }
        _dialogVisible.value = true
    }

    /** Hide the update dialog while keeping any active download running in the background. */
    fun dismissDialog() {
        _dialogVisible.value = false
    }

    /** Persist a skipped version so silent checks stop prompting for it. */
    fun skipVersion(version: String) {
        prefs.putString(KEY_SKIPPED_VERSION, version)
        _dialogVisible.value = false
    }

    /**
     * Cancel any in-flight APK download, abort its underlying OkHttp [Call], remove the partial
     * `.apk.part` file, and restore the state to [AppUpdateState.Available] or [AppUpdateState.Idle].
     */
    fun cancelDownload() {
        val snapshot = abortActiveDownload {
            val release = _availableRelease.value
                ?: (_state.value as? AppUpdateState.Downloading)?.release
                ?: (_state.value as? AppUpdateState.Verifying)?.release
            _state.value = if (release != null) AppUpdateState.Available(release) else AppUpdateState.Idle
        }
        snapshot.call?.cancel()
        snapshot.job?.cancel()
        deleteQuietly(snapshot.partFile)
    }

    /** Stream-download the APK, verify its SHA-256 digest, and launch the system installer. */
    fun downloadAndInstall(release: AndroidReleaseInfo) {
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
            return
        }

        val superseded = abortActiveDownload()
        val generation = superseded.generation
        superseded.call?.cancel()
        superseded.job?.cancel()
        deleteQuietly(superseded.partFile)

        _dialogVisible.value = true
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
                    launchOrAskPermission(release, targetApk, generation)
                    return@launch
                }

                if (!updateStateIfCurrent(
                        generation,
                        AppUpdateState.Downloading(
                            release = release,
                            downloadedBytes = 0L,
                            totalBytes = release.sizeBytes,
                        ),
                    )
                ) {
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
                                        val now = System.currentTimeMillis()
                                        if (now - lastUiEmitMs >= 120L || downloaded == total) {
                                            lastUiEmitMs = now
                                            if (!updateStateIfCurrent(
                                                    generation,
                                                    AppUpdateState.Downloading(
                                                        release = release,
                                                        downloadedBytes = downloaded,
                                                        totalBytes = maxOf(total, downloaded),
                                                    ),
                                                )
                                            ) {
                                                throw CancellationException("Download cancelled")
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
                    launchOrAskPermission(release, apkFile, generation)
                }.onFailure { err ->
                    if (err is CancellationException || !isCurrentGeneration(generation) || !coroutineContext.isActive) {
                        return@onFailure
                    }
                    updateStateIfCurrent(
                        generation,
                        AppUpdateState.Failed(
                            message = err.message ?: if (KettuStrings.isChinese()) "下载更新失败，请检查网络后重试。" else "Failed to download update.",
                            release = release,
                        ),
                    )
                }
            } finally {
                clearActiveJob(coroutineContext[Job])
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

    /** Open Android Settings so the user can allow installs from Kettu. */
    fun openInstallPermissionSettings() {
        openPermissionSettingsAction()
    }

    /** Resume launching the package installer after returning from Android Settings. */
    fun onActivityResumed() {
        val current = _state.value
        if (current is AppUpdateState.NeedsInstallPermission && canInstallPackages()) {
            launchInstallerIntent(current.release, current.apkFile)
        }
    }

    /** Retry installing or downloading from the current state. */
    fun retryInstall() {
        when (val current = _state.value) {
            is AppUpdateState.ReadyToInstall -> launchOrAskPermission(current.release, current.apkFile)
            is AppUpdateState.NeedsInstallPermission -> launchOrAskPermission(current.release, current.apkFile)
            is AppUpdateState.Available -> downloadAndInstall(current.release)
            is AppUpdateState.Failed -> current.release?.let { downloadAndInstall(it) } ?: checkForUpdates(manual = true)
            else -> Unit
        }
    }

    private fun abortActiveDownload(onLockedStateUpdate: (() -> Unit)? = null): DownloadCancellationSnapshot =
        synchronized(downloadLock) {
            val nextGeneration = downloadGeneration.incrementAndGet()
            val call = activeDownloadCall.getAndSet(null)
            val job = activeJob
            activeJob = null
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
            val needsPermission = AppUpdateState.NeedsInstallPermission(release, apkFile)
            if (generation != null) {
                updateStateIfCurrent(generation, needsPermission)
            } else {
                _state.value = needsPermission
            }
            return
        }
        launchInstallerIntent(release, apkFile, generation)
    }

    private fun launchInstallerIntent(
        release: AndroidReleaseInfo,
        apkFile: File,
        generation: Long? = null,
    ) {
        if (generation != null && !isCurrentGeneration(generation)) return
        if (!apkFile.isFile) {
            val available = AppUpdateState.Available(release)
            if (generation != null) {
                updateStateIfCurrent(generation, available)
            } else {
                _state.value = available
            }
            return
        }
        launchInstaller(release, apkFile)
            .onSuccess {
                val ready = AppUpdateState.ReadyToInstall(release, apkFile)
                if (generation != null) {
                    updateStateIfCurrent(generation, ready)
                } else {
                    _state.value = ready
                }
            }
            .onFailure { err ->
                val failed = AppUpdateState.Failed(
                    message = err.message ?: if (KettuStrings.isChinese()) "无法拉起系统安装器。" else "Unable to launch package installer.",
                    release = release,
                )
                if (generation != null) {
                    updateStateIfCurrent(generation, failed)
                } else {
                    _state.value = failed
                }
            }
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

    companion object {
        private const val PREFS_NAME = "kettu_app_update_prefs"
        private const val KEY_LAST_CHECK_MS = "last_check_ms"
        private const val KEY_SKIPPED_VERSION = "skipped_version"
        private const val AUTO_CHECK_INTERVAL_MS = 6L * 60L * 60L * 1000L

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
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.packageManager.canRequestPackageInstalls()
            } else {
                true
            }

        private fun startInstallPermissionSettings(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            runCatching { context.startActivity(intent) }
        }

        private fun startPackageInstaller(context: Context, apkFile: File): Result<Unit> {
            val uri = runCatching {
                FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", apkFile)
            }.getOrElse { err ->
                return Result.failure(
                    IllegalStateException(
                        err.message ?: if (KettuStrings.isChinese()) "无法准备安装包。" else "Unable to prepare installer.",
                        err,
                    ),
                )
            }
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            return runCatching {
                context.startActivity(intent)
            }
        }
    }
}
