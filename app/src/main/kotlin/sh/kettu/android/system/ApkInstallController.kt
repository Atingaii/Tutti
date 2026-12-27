package cn.sparkon.tutti.system

import android.content.Context
import androidx.core.content.edit
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.hosts.shareOrOpenExportedFile
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * UI state for user-initiated installation of a downloaded remote `.apk` file.
 */
sealed class ApkInstallState {
    /** No active APK install dialog or pending permission flow. */
    data object Idle : ApkInstallState()

    /**
     * A downloaded APK is ready for the user to choose between installing via the Android system
     * package installer or sharing. Never auto-installs without explicit user confirmation.
     */
    data class ReadyAction(
        val apkFile: File,
        val displayName: String,
        val sizeBytes: Long,
        val mimeType: String,
    ) : ApkInstallState()

    /**
     * The user explicitly chose to install [apkFile], but Android has not yet granted
     * `REQUEST_INSTALL_PACKAGES` (`canRequestPackageInstalls() == false`). Holds the already
     * downloaded file so installation continues upon returning from Settings without re-downloading.
     */
    data class NeedsInstallPermission(
        val apkFile: File,
        val displayName: String,
        val sizeBytes: Long,
        val mimeType: String,
        val settingsLaunchError: String? = null,
    ) : ApkInstallState()

    /** Validation or system package installer invocation failed with an actionable error. */
    data class Failed(
        val displayName: String,
        val reason: ApkInstallFailureReason,
        val message: String,
        val apkFile: File? = null,
        val mimeType: String? = null,
    ) : ApkInstallState()
}

/**
 * Persisted record of an APK awaiting unknown-sources install permission grant in Android Settings.
 *
 * Android 11+ frequently restarts the app process when the user toggles "Allow from this source",
 * so persisting the validated local cache path (with a strict TTL and path re-validation on load)
 * lets the user resume installation upon returning without re-downloading the APK.
 */
@Serializable
internal data class PersistedPendingApkInstall(
    val filePath: String,
    val displayName: String,
    val mimeType: String = ApkInstaller.APK_MIME_TYPE,
    val createdAtMs: Long,
)

internal object PersistedPendingApkInstallCodec {
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    fun encode(record: PersistedPendingApkInstall): String =
        json.encodeToString(PersistedPendingApkInstall.serializer(), record)

    fun decode(raw: String?): PersistedPendingApkInstall? {
        if (raw.isNullOrBlank()) return null
        return runCatching {
            json.decodeFromString(PersistedPendingApkInstall.serializer(), raw)
        }.getOrNull()
    }
}

/** Lightweight persistence abstraction for [ApkInstallController] so JVM unit tests stay pure. */
internal interface PendingApkInstallStore {
    fun read(): PersistedPendingApkInstall?
    fun write(record: PersistedPendingApkInstall)
    fun clear()
}

internal class SharedPreferencesPendingApkInstallStore(context: Context) : PendingApkInstallStore {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    override fun read(): PersistedPendingApkInstall? =
        PersistedPendingApkInstallCodec.decode(prefs.getString(KEY_PENDING_APK, null))

    override fun write(record: PersistedPendingApkInstall) {
        prefs.edit { putString(KEY_PENDING_APK, PersistedPendingApkInstallCodec.encode(record)) }
    }

    override fun clear() {
        prefs.edit { remove(KEY_PENDING_APK) }
    }

    companion object {
        private const val PREFS_NAME = "kettu_apk_install_prefs"
        private const val KEY_PENDING_APK = "pending_apk_install"
    }
}

/**
 * Coordinates user-initiated installation of downloaded remote `.apk` files:
 * - Strictly validates canonical path boundaries (must stay inside app cache) and APK integrity.
 * - Checks Android unknown-sources install permission (`canRequestPackageInstalls`).
 * - Guides users to system Settings when permission is missing and automatically resumes
 *   launching the system package installer upon returning—even across Android 11+ process restarts—
 *   without re-downloading the APK.
 * - Preserves the ability to share the downloaded APK at any point.
 */
class ApkInstallController internal constructor(
    private val scope: CoroutineScope,
    private val allowedRootsProvider: () -> List<File>,
    private val store: PendingApkInstallStore,
    private val canInstallPackages: () -> Boolean,
    private val openPermissionSettingsAction: () -> Result<Unit>,
    private val launchInstallerAction: (apkFile: File, displayName: String, mimeType: String) -> ApkLaunchResult,
    private val shareFileAction: (apkFile: File, mimeType: String) -> Result<Unit>,
    private val validateApkAction: (apkFile: File, allowedRoots: List<File>, mimeType: String?) -> ApkValidationResult =
        { file, roots, mime ->
            ApkInstaller.validateApkFile(
                file = file,
                allowedRoots = roots,
                mimeType = mime,
                requireApkArchive = true,
            )
        },
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val clockMs: () -> Long = System::currentTimeMillis,
) {
    constructor(
        context: Context,
        scope: CoroutineScope,
    ) : this(
        scope = scope,
        allowedRootsProvider = { listOf(context.applicationContext.cacheDir) },
        store = SharedPreferencesPendingApkInstallStore(context.applicationContext),
        canInstallPackages = { ApkInstaller.canRequestPackageInstalls(context.applicationContext) },
        openPermissionSettingsAction = { ApkInstaller.openInstallPermissionSettings(context.applicationContext) },
        launchInstallerAction = { apkFile, displayName, mimeType ->
            ApkInstaller.launchSystemInstaller(
                context = context.applicationContext,
                apkFile = apkFile,
                allowedRoots = listOf(context.applicationContext.cacheDir),
                displayName = displayName,
                mimeType = mimeType,
                requireApkArchive = true,
            )
        },
        shareFileAction = { apkFile, mimeType ->
            defaultShareApkFile(context.applicationContext, apkFile, mimeType)
        },
    )

    private val _state = MutableStateFlow<ApkInstallState>(ApkInstallState.Idle)
    val state: StateFlow<ApkInstallState> = _state.asStateFlow()

    private val operationSeq = AtomicLong(0L)
    private val resumeLaunchInFlight = AtomicBoolean(false)

    @Volatile
    private var pendingRestoredRecord: PersistedPendingApkInstall? = null

    init {
        loadRestorableRecord()
    }

    /**
     * Validates a newly downloaded [file] and presents the explicit Install / Share choice dialog
     * without auto-launching the installer.
     */
    fun presentDownloadedApk(
        file: File,
        displayName: String = file.name,
        mimeType: String = ApkInstaller.APK_MIME_TYPE,
    ) {
        val op = nextOperation()
        val resolvedName = displayName.ifBlank { file.name.ifBlank { "app.apk" } }
        val resolvedMime = normalizeApkMime(mimeType)
        scope.launch {
            val validation = withContext(ioDispatcher) {
                validateApkAction(file, allowedRootsProvider(), resolvedMime)
            }
            if (!isCurrentOperation(op)) return@launch
            when (validation) {
                is ApkValidationResult.Valid -> {
                    _state.value = ApkInstallState.ReadyAction(
                        apkFile = validation.canonicalFile,
                        displayName = resolvedName,
                        sizeBytes = validation.sizeBytes,
                        mimeType = resolvedMime,
                    )
                }
                is ApkValidationResult.Invalid -> {
                    clearPersistedState()
                    _state.value = ApkInstallState.Failed(
                        displayName = resolvedName,
                        reason = validation.reason,
                        message = validation.message,
                    )
                }
            }
        }
    }

    /**
     * Handles an explicit user request to install [file]: validates path boundaries and APK
     * integrity, checks unknown-sources permission, and either launches Android's system package
     * installer or guides the user to Settings.
     */
    fun requestInstall(
        file: File,
        displayName: String = file.name,
        mimeType: String = ApkInstaller.APK_MIME_TYPE,
    ) {
        val op = nextOperation()
        val resolvedName = displayName.ifBlank { file.name.ifBlank { "app.apk" } }
        val resolvedMime = normalizeApkMime(mimeType)
        scope.launch {
            val validation = withContext(ioDispatcher) {
                validateApkAction(file, allowedRootsProvider(), resolvedMime)
            }
            if (!isCurrentOperation(op)) return@launch
            when (validation) {
                is ApkValidationResult.Invalid -> {
                    clearPersistedState()
                    _state.value = ApkInstallState.Failed(
                        displayName = resolvedName,
                        reason = validation.reason,
                        message = validation.message,
                    )
                }
                is ApkValidationResult.Valid -> {
                    if (!canInstallPackages()) {
                        _state.value = ApkInstallState.NeedsInstallPermission(
                            apkFile = validation.canonicalFile,
                            displayName = resolvedName,
                            sizeBytes = validation.sizeBytes,
                            mimeType = resolvedMime,
                        )
                        return@launch
                    }
                    clearPersistedState()
                    dispatchSystemInstaller(
                        canonicalFile = validation.canonicalFile,
                        displayName = resolvedName,
                        mimeType = resolvedMime,
                    )
                }
            }
        }
    }

    /** Installs the APK currently presented in [ApkInstallState.ReadyAction]. */
    fun installCurrent() {
        val current = _state.value as? ApkInstallState.ReadyAction ?: return
        requestInstall(
            file = current.apkFile,
            displayName = current.displayName,
            mimeType = current.mimeType,
        )
    }

    /**
     * Opens Android's unknown-sources install permission Settings screen for the current pending
     * APK, persisting the validated file path so installation can resume even if Android restarts
     * the app process after granting permission.
     */
    fun openPermissionSettings() {
        val current = _state.value as? ApkInstallState.NeedsInstallPermission ?: return
        store.write(
            PersistedPendingApkInstall(
                filePath = current.apkFile.path,
                displayName = current.displayName,
                mimeType = current.mimeType,
                createdAtMs = clockMs(),
            ),
        )
        openPermissionSettingsAction()
            .onSuccess {
                val latest = _state.value
                if (latest is ApkInstallState.NeedsInstallPermission && latest.settingsLaunchError != null) {
                    _state.value = latest.copy(settingsLaunchError = null)
                }
            }
            .onFailure { err ->
                store.clear()
                val latest = _state.value
                if (latest is ApkInstallState.NeedsInstallPermission) {
                    _state.value = latest.copy(
                        settingsLaunchError = err.message
                            ?: KettuStrings.t("Unable to open install permission settings on this device."),
                    )
                }
            }
    }

    /** Shares the currently validated APK via Android's share sheet and closes the dialog. */
    fun shareCurrent() {
        val target = when (val current = _state.value) {
            is ApkInstallState.ReadyAction -> Triple(current.apkFile, current.displayName, current.mimeType)
            is ApkInstallState.NeedsInstallPermission -> Triple(current.apkFile, current.displayName, current.mimeType)
            is ApkInstallState.Failed -> current.apkFile?.let { file ->
                Triple(file, current.displayName, current.mimeType ?: ApkInstaller.APK_MIME_TYPE)
            }
            ApkInstallState.Idle -> null
        } ?: return

        nextOperation()
        clearPersistedState()
        _state.value = ApkInstallState.Idle
        shareFileAction(target.first, target.third).onFailure { err ->
            _state.value = ApkInstallState.Failed(
                displayName = target.second,
                reason = ApkInstallFailureReason.LAUNCH_REJECTED,
                message = err.message ?: KettuStrings.t("Unable to share file"),
            )
        }
    }

    /** Dismisses the active APK install dialog and clears any pending resume state. */
    fun dismiss() {
        nextOperation()
        clearPersistedState()
        _state.value = ApkInstallState.Idle
    }

    /**
     * Called when `MainActivity` resumes. If an APK install was waiting on unknown-sources
     * permission (either in memory or restored across an Android 11+ process restart) and
     * permission is now granted, re-validates the file and launches the system package installer
     * once without re-downloading.
     */
    fun onActivityResumed() {
        val current = _state.value
        if (current is ApkInstallState.NeedsInstallPermission) {
            if (!canInstallPackages()) return
            if (!resumeLaunchInFlight.compareAndSet(false, true)) return
            val op = nextOperation()
            clearPersistedState()
            scope.launch {
                try {
                    val validation = withContext(ioDispatcher) {
                        validateApkAction(current.apkFile, allowedRootsProvider(), current.mimeType)
                    }
                    if (!isCurrentOperation(op)) return@launch
                    when (validation) {
                        is ApkValidationResult.Valid -> {
                            dispatchSystemInstaller(
                                canonicalFile = validation.canonicalFile,
                                displayName = current.displayName,
                                mimeType = current.mimeType,
                            )
                        }
                        is ApkValidationResult.Invalid -> {
                            _state.value = ApkInstallState.Failed(
                                displayName = current.displayName,
                                reason = validation.reason,
                                message = validation.message,
                            )
                        }
                    }
                } finally {
                    resumeLaunchInFlight.set(false)
                }
            }
            return
        }

        if (current !is ApkInstallState.Idle) return
        val restored = pendingRestoredRecord ?: return
        if (!resumeLaunchInFlight.compareAndSet(false, true)) return
        pendingRestoredRecord = null
        val op = nextOperation()

        if (!isWithinPendingTtl(restored.createdAtMs, clockMs())) {
            store.clear()
            resumeLaunchInFlight.set(false)
            return
        }

        scope.launch {
            try {
                val file = File(restored.filePath)
                val resolvedMime = normalizeApkMime(restored.mimeType)
                val validation = withContext(ioDispatcher) {
                    validateApkAction(file, allowedRootsProvider(), resolvedMime)
                }
                if (!isCurrentOperation(op)) return@launch
                when (validation) {
                    is ApkValidationResult.Invalid -> {
                        // Silently discard stale, missing, or out-of-bounds persisted records on cold start.
                        store.clear()
                    }
                    is ApkValidationResult.Valid -> {
                        if (canInstallPackages()) {
                            store.clear()
                            dispatchSystemInstaller(
                                canonicalFile = validation.canonicalFile,
                                displayName = restored.displayName.ifBlank { validation.canonicalFile.name },
                                mimeType = resolvedMime,
                            )
                        } else {
                            _state.value = ApkInstallState.NeedsInstallPermission(
                                apkFile = validation.canonicalFile,
                                displayName = restored.displayName.ifBlank { validation.canonicalFile.name },
                                sizeBytes = validation.sizeBytes,
                                mimeType = resolvedMime,
                            )
                        }
                    }
                }
            } finally {
                resumeLaunchInFlight.set(false)
            }
        }
    }

    private fun loadRestorableRecord() {
        val record = store.read() ?: return
        if (isWithinPendingTtl(record.createdAtMs, clockMs())) {
            pendingRestoredRecord = record
        } else {
            store.clear()
        }
    }

    private fun dispatchSystemInstaller(
        canonicalFile: File,
        displayName: String,
        mimeType: String,
    ) {
        when (val launch = launchInstallerAction(canonicalFile, displayName, mimeType)) {
            ApkLaunchResult.Launched -> {
                _state.value = ApkInstallState.Idle
            }
            is ApkLaunchResult.Failure -> {
                _state.value = ApkInstallState.Failed(
                    displayName = displayName,
                    reason = launch.reason,
                    message = launch.message,
                    apkFile = canonicalFile.takeIf { launch.reason.canOfferShareFallback },
                    mimeType = mimeType.takeIf { launch.reason.canOfferShareFallback },
                )
            }
        }
    }

    private fun clearPersistedState() {
        pendingRestoredRecord = null
        store.clear()
    }

    private fun nextOperation(): Long = operationSeq.incrementAndGet()

    private fun isCurrentOperation(op: Long): Boolean = operationSeq.get() == op

    private fun normalizeApkMime(mimeType: String): String =
        mimeType.takeIf { ApkInstaller.isApkMimeType(it) } ?: ApkInstaller.APK_MIME_TYPE

    companion object {
        internal const val PENDING_INSTALL_TTL_MS = 15L * 60L * 1000L

        internal fun isWithinPendingTtl(createdAtMs: Long, nowMs: Long): Boolean {
            val ageMs = nowMs - createdAtMs
            return ageMs in 0L..PENDING_INSTALL_TTL_MS
        }

        private fun defaultShareApkFile(
            context: Context,
            apkFile: File,
            mimeType: String,
        ): Result<Unit> = runCatching {
            shareOrOpenExportedFile(
                context = context,
                file = apkFile,
                mimeType = mimeType,
                preferOpen = false,
            )
        }
    }
}
