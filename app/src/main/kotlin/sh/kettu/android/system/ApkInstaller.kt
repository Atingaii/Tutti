package cn.sparkon.tutti.system

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import cn.sparkon.tutti.app.KettuStrings
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.util.Locale
import java.util.zip.ZipException
import java.util.zip.ZipFile

/** Failure categories for validating and launching an Android APK installer intent. */
enum class ApkInstallFailureReason {
    /** File does not exist, was evicted, or is not a readable regular file. */
    FILE_MISSING,

    /** Canonical file path escapes the permitted app-private cache directory boundary. */
    UNSAFE_PATH,

    /** File is empty, lacks APK identity, or is not a structurally valid APK archive. */
    INVALID_APK,

    /** FileProvider could not mint a content URI for the file. */
    URI_ERROR,

    /** No system package installer activity is available on this device. */
    INSTALLER_UNAVAILABLE,

    /** Android rejected launching the package installer (e.g. policy or SecurityException). */
    LAUNCH_REJECTED;

    /** Whether offering a system Share fallback makes sense for this failure reason. */
    val canOfferShareFallback: Boolean
        get() = this == INSTALLER_UNAVAILABLE || this == LAUNCH_REJECTED
}

/** Result of security and structural validation for a local APK file prior to installation. */
sealed class ApkValidationResult {
    data class Valid(
        val canonicalFile: File,
        val sizeBytes: Long,
    ) : ApkValidationResult()

    data class Invalid(
        val reason: ApkInstallFailureReason,
        val message: String,
    ) : ApkValidationResult()
}

/** Result of invoking the Android system package installer via FileProvider. */
sealed class ApkLaunchResult {
    data object Launched : ApkLaunchResult()

    data class Failure(
        val reason: ApkInstallFailureReason,
        val message: String,
        val cause: Throwable? = null,
    ) : ApkLaunchResult()
}

/**
 * Shared low-level Android APK detection, path-boundary validation, permission checks,
 * FileProvider URI minting, and system package installer launch primitives.
 *
 * Reused by both in-app self-updates ([AppUpdateController]) and user-initiated installs of
 * downloaded remote APK files ([ApkInstallController]).
 */
object ApkInstaller {
    const val APK_MIME_TYPE = "application/vnd.android.package-archive"

    private val ZIP_LOCAL_HEADER_MAGIC = byteArrayOf(0x50, 0x4B, 0x03, 0x04)
    private const val ANDROID_MANIFEST_ENTRY = "AndroidManifest.xml"

    /**
     * Returns true when [fileNameOrPath] has a non-empty basename ending in `.apk`
     * (case-insensitive). Rejects hidden dotfiles named bare `.apk` and directory paths ending
     * with a path separator.
     */
    fun isApkFileName(fileNameOrPath: String?): Boolean {
        val raw = fileNameOrPath?.trim().orEmpty()
        if (raw.isEmpty() || raw.endsWith('/') || raw.endsWith('\\')) return false
        val base = raw.substringAfterLast('/').substringAfterLast('\\')
        return base.length > 4 && base.endsWith(".apk", ignoreCase = true)
    }

    /** Returns true when [mimeType] (ignoring parameters) is Android's APK package MIME type. */
    fun isApkMimeType(mimeType: String?): Boolean {
        val normalized = mimeType
            ?.substringBefore(';')
            ?.trim()
            ?.lowercase(Locale.ROOT)
            ?: return false
        return normalized == APK_MIME_TYPE
    }

    /** Returns true when either [fileNameOrPath] or [mimeType] identifies an Android APK. */
    fun isApkFile(fileNameOrPath: String?, mimeType: String? = null): Boolean =
        isApkFileName(fileNameOrPath) || isApkMimeType(mimeType)

    /**
     * Validates that [file] is safely contained within one of [allowedRoots] (after resolving
     * symlinks and `..` segments), exists as a readable non-empty regular file, matches APK
     * identity, and (when [requireApkArchive] is true) is a valid ZIP archive containing
     * `AndroidManifest.xml`.
     */
    fun validateApkFile(
        file: File,
        allowedRoots: List<File>,
        mimeType: String? = null,
        requireApkArchive: Boolean = true,
    ): ApkValidationResult {
        val canonicalRoots = allowedRoots.mapNotNull { root ->
            runCatching { root.canonicalFile.toPath() }.getOrNull()
        }
        if (canonicalRoots.isEmpty()) {
            return ApkValidationResult.Invalid(
                reason = ApkInstallFailureReason.UNSAFE_PATH,
                message = failureMessage(ApkInstallFailureReason.UNSAFE_PATH),
            )
        }

        val canonicalFile = runCatching { file.canonicalFile }.getOrElse {
            return ApkValidationResult.Invalid(
                reason = ApkInstallFailureReason.UNSAFE_PATH,
                message = failureMessage(ApkInstallFailureReason.UNSAFE_PATH),
            )
        }
        val canonicalPath = canonicalFile.toPath()
        val withinAllowedRoot = canonicalRoots.any { rootPath ->
            canonicalPath.startsWith(rootPath) && canonicalPath != rootPath
        }
        if (!withinAllowedRoot) {
            return ApkValidationResult.Invalid(
                reason = ApkInstallFailureReason.UNSAFE_PATH,
                message = failureMessage(ApkInstallFailureReason.UNSAFE_PATH),
            )
        }

        if (!canonicalFile.exists() || !canonicalFile.isFile || !canonicalFile.canRead()) {
            return ApkValidationResult.Invalid(
                reason = ApkInstallFailureReason.FILE_MISSING,
                message = failureMessage(ApkInstallFailureReason.FILE_MISSING),
            )
        }

        if (!isApkFile(canonicalFile.name, mimeType)) {
            return ApkValidationResult.Invalid(
                reason = ApkInstallFailureReason.INVALID_APK,
                message = failureMessage(ApkInstallFailureReason.INVALID_APK),
            )
        }

        val sizeBytes = canonicalFile.length()
        if (sizeBytes <= 0L) {
            return ApkValidationResult.Invalid(
                reason = ApkInstallFailureReason.INVALID_APK,
                message = failureMessage(ApkInstallFailureReason.INVALID_APK),
            )
        }

        if (requireApkArchive && !hasValidApkArchiveStructure(canonicalFile)) {
            return ApkValidationResult.Invalid(
                reason = ApkInstallFailureReason.INVALID_APK,
                message = failureMessage(ApkInstallFailureReason.INVALID_APK),
            )
        }

        return ApkValidationResult.Valid(
            canonicalFile = canonicalFile,
            sizeBytes = sizeBytes,
        )
    }

    /** Returns true when Android allows this app to request package installations. */
    fun canRequestPackageInstalls(context: Context): Boolean =
        context.packageManager.canRequestPackageInstalls()

    /** Builds the Android Settings intent to grant unknown-sources install permission to this app. */
    fun buildManageUnknownSourcesIntent(packageName: String): Intent =
        Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            "package:$packageName".toUri(),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    /** Opens Android Settings for allowing app installs from Kettu. */
    fun openInstallPermissionSettings(context: Context): Result<Unit> {
        return try {
            context.startActivity(buildManageUnknownSourcesIntent(context.packageName))
            Result.success(Unit)
        } catch (_: ActivityNotFoundException) {
            try {
                val fallback = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(fallback)
                Result.success(Unit)
            } catch (err: Throwable) {
                Result.failure(
                    IllegalStateException(
                        KettuStrings.t("Unable to open install permission settings on this device."),
                        err,
                    ),
                )
            }
        } catch (err: Throwable) {
            Result.failure(
                IllegalStateException(
                    err.message ?: KettuStrings.t("Unable to open install permission settings on this device."),
                    err,
                ),
            )
        }
    }

    /** Builds the standard `ACTION_VIEW` intent to hand a FileProvider APK URI to the system installer. */
    fun buildViewInstallIntent(uri: Uri, displayName: String? = null): Intent =
        Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, APK_MIME_TYPE)
            clipData = ClipData.newRawUri(displayName?.ifBlank { null } ?: "package.apk", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

    /** Builds the fallback `ACTION_INSTALL_PACKAGE` intent for older or custom Android ROMs. */
    @Suppress("DEPRECATION")
    fun buildLegacyInstallPackageIntent(uri: Uri, displayName: String? = null): Intent =
        Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
            setDataAndType(uri, APK_MIME_TYPE)
            clipData = ClipData.newRawUri(displayName?.ifBlank { null } ?: "package.apk", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

    /**
     * Validates [apkFile], mints a `FileProvider` content URI, and launches Android's system
     * package installer using `ACTION_VIEW` (falling back to `ACTION_INSTALL_PACKAGE` only when
     * `ACTION_VIEW` has no handler).
     */
    fun launchSystemInstaller(
        context: Context,
        apkFile: File,
        allowedRoots: List<File> = listOf(context.cacheDir),
        displayName: String? = apkFile.name,
        mimeType: String? = null,
        requireApkArchive: Boolean = true,
    ): ApkLaunchResult {
        val valid = when (
            val check = validateApkFile(
                file = apkFile,
                allowedRoots = allowedRoots,
                mimeType = mimeType,
                requireApkArchive = requireApkArchive,
            )
        ) {
            is ApkValidationResult.Valid -> check
            is ApkValidationResult.Invalid -> return ApkLaunchResult.Failure(check.reason, check.message)
        }

        val uri = runCatching {
            FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                valid.canonicalFile,
            )
        }.getOrElse { err ->
            return ApkLaunchResult.Failure(
                reason = ApkInstallFailureReason.URI_ERROR,
                message = failureMessage(ApkInstallFailureReason.URI_ERROR),
                cause = err,
            )
        }

        return try {
            context.startActivity(buildViewInstallIntent(uri, displayName))
            ApkLaunchResult.Launched
        } catch (_: ActivityNotFoundException) {
            try {
                context.startActivity(buildLegacyInstallPackageIntent(uri, displayName))
                ApkLaunchResult.Launched
            } catch (err: ActivityNotFoundException) {
                ApkLaunchResult.Failure(
                    reason = ApkInstallFailureReason.INSTALLER_UNAVAILABLE,
                    message = failureMessage(ApkInstallFailureReason.INSTALLER_UNAVAILABLE),
                    cause = err,
                )
            } catch (err: Throwable) {
                ApkLaunchResult.Failure(
                    reason = ApkInstallFailureReason.LAUNCH_REJECTED,
                    message = failureMessage(ApkInstallFailureReason.LAUNCH_REJECTED),
                    cause = err,
                )
            }
        } catch (err: SecurityException) {
            ApkLaunchResult.Failure(
                reason = ApkInstallFailureReason.LAUNCH_REJECTED,
                message = failureMessage(ApkInstallFailureReason.LAUNCH_REJECTED),
                cause = err,
            )
        } catch (err: Throwable) {
            ApkLaunchResult.Failure(
                reason = ApkInstallFailureReason.LAUNCH_REJECTED,
                message = err.message ?: failureMessage(ApkInstallFailureReason.LAUNCH_REJECTED),
                cause = err,
            )
        }
    }

    /** Returns a localized, user-facing error message for [reason]. */
    fun failureMessage(reason: ApkInstallFailureReason): String = when (reason) {
        ApkInstallFailureReason.FILE_MISSING ->
            KettuStrings.t("Downloaded APK is missing or was removed. Please download it again.")
        ApkInstallFailureReason.UNSAFE_PATH ->
            KettuStrings.t("Refused to install APK outside the app cache directory.")
        ApkInstallFailureReason.INVALID_APK ->
            KettuStrings.t("This file is not a valid Android APK package.")
        ApkInstallFailureReason.URI_ERROR ->
            KettuStrings.t("Unable to prepare APK for installation.")
        ApkInstallFailureReason.INSTALLER_UNAVAILABLE ->
            KettuStrings.t("No package installer is available on this device.")
        ApkInstallFailureReason.LAUNCH_REJECTED ->
            KettuStrings.t("System rejected launching the package installer.")
    }

    private fun hasValidApkArchiveStructure(file: File): Boolean {
        val header = ByteArray(ZIP_LOCAL_HEADER_MAGIC.size)
        val headerRead = try {
            FileInputStream(file).use { input -> input.read(header) }
        } catch (_: IOException) {
            return false
        } catch (_: SecurityException) {
            return false
        }
        if (headerRead != ZIP_LOCAL_HEADER_MAGIC.size || !header.contentEquals(ZIP_LOCAL_HEADER_MAGIC)) {
            return false
        }
        return try {
            ZipFile(file).use { zip ->
                val manifest = zip.getEntry(ANDROID_MANIFEST_ENTRY)
                manifest != null && !manifest.isDirectory
            }
        } catch (_: ZipException) {
            false
        } catch (_: IOException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}
