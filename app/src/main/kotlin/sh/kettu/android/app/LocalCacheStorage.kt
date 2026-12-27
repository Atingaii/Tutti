package cn.sparkon.tutti.app

import cn.sparkon.tutti.ui.files.FileEditorDraftStore
import cn.sparkon.tutti.ui.session.ThreadMediaCache
import sh.kettu.kit.client.RemoteDownloadCache
import sh.kettu.kit.model.DeviceCache
import java.io.File
import java.nio.file.Files

internal const val CACHE_BUCKET_SESSIONS = "sessions"
internal const val CACHE_BUCKET_MEDIA = "media"
internal const val CACHE_BUCKET_ARTIFACTS = "artifacts"
internal const val CACHE_BUCKET_FAVICONS = "favicons"
internal const val CACHE_BUCKET_DOWNLOADS = "downloads"
internal const val CACHE_BUCKET_TEMP = "temp"
internal const val CACHE_BUCKET_UPDATES = "updates"

/** Minimum age before transient export, share, report, and camera temp files can be removed. */
internal const val LOCAL_CACHE_TEMP_MIN_AGE_MS: Long = 60L * 60L * 1000L

private const val DOWNLOAD_PREFIX = "kettu-dl-"
private const val ZIP_EXPORT_PREFIX = "kettu-zip-"

private val TEMP_SUBDIRS = listOf(
    "exports",
    "bot_exports",
    "shared-exports",
    "shared-images",
    "shared-in",
    "reports",
    "camera-captures",
)

/**
 * Measures the byte size of one Storage screen bucket under [cacheDir].
 *
 * `theme_sounds` is intentionally excluded because Android SystemUI reads staged notification
 * sound URIs from it. Unknown system/WebView cache directories are likewise left untouched.
 */
internal fun measureLocalCacheBucketBytes(
    kind: String,
    cacheDir: File,
): Long = when (kind) {
    CACHE_BUCKET_SESSIONS -> safeDirectoryBytes(File(cacheDir, "kettu_device_cache"))
    CACHE_BUCKET_MEDIA -> ThreadMediaCache.forCacheDir(cacheDir).totalBytes()
    CACHE_BUCKET_ARTIFACTS -> safeDirectoryBytes(File(cacheDir, "artifacts"))
    CACHE_BUCKET_FAVICONS ->
        safeDirectoryBytes(File(cacheDir, "image_cache")) +
            safeDirectoryBytes(File(cacheDir, "favicons"))
    CACHE_BUCKET_DOWNLOADS -> downloadsRoots(cacheDir).sumOf(::safeDirectoryBytes)
    CACHE_BUCKET_TEMP -> tempRoots(cacheDir).sumOf(::safeDirectoryBytes)
    CACHE_BUCKET_UPDATES -> safeDirectoryBytes(File(cacheDir, "updates"))
    else -> 0L
}

/** Measures every bucket shown on the Storage screen so the displayed total equals the sum of rows. */
internal fun measureAllLocalStorageBytes(cacheDir: File): Map<String, Long> = linkedMapOf(
    CACHE_BUCKET_SESSIONS to measureLocalCacheBucketBytes(CACHE_BUCKET_SESSIONS, cacheDir),
    CACHE_BUCKET_MEDIA to measureLocalCacheBucketBytes(CACHE_BUCKET_MEDIA, cacheDir),
    CACHE_BUCKET_ARTIFACTS to measureLocalCacheBucketBytes(CACHE_BUCKET_ARTIFACTS, cacheDir),
    CACHE_BUCKET_FAVICONS to measureLocalCacheBucketBytes(CACHE_BUCKET_FAVICONS, cacheDir),
    CACHE_BUCKET_DOWNLOADS to measureLocalCacheBucketBytes(CACHE_BUCKET_DOWNLOADS, cacheDir),
    CACHE_BUCKET_TEMP to measureLocalCacheBucketBytes(CACHE_BUCKET_TEMP, cacheDir),
    CACHE_BUCKET_UPDATES to measureLocalCacheBucketBytes(CACHE_BUCKET_UPDATES, cacheDir),
)

/** Result of clearing one or all local cache buckets. */
data class LocalCacheClearResult(
    /** True when any clearable-bucket file was intentionally preserved (recent, active `.part`, or draft-referenced). */
    val keptInUseFiles: Boolean = false,
)

/** Returns the localized toast message matching [result]. */
internal fun clearCacheToastMessage(result: LocalCacheClearResult): String =
    if (result.keptInUseFiles) {
        KettuStrings.t("Cleared. Files used in the last hour or by a draft were kept.")
    } else {
        KettuStrings.t("Cleared")
    }

/**
 * Clears one local cache bucket or all clearable local caches while protecting in-use files:
 * - `updates` (in-progress or pending-install update APKs) and `theme_sounds` (active system
 *   notification sounds) are never deleted and do not count as kept clearable files.
 * - Active download `.part` staging files modified within [LOCAL_CACHE_TEMP_MIN_AGE_MS] are kept.
 * - Temporary files (`exports`, `bot_exports`, `shared-exports`, `shared-images`, `shared-in`,
 *   `reports`, `camera-captures`, `kettu-zip-*`) are deleted only when older than
 *   [LOCAL_CACHE_TEMP_MIN_AGE_MS] and not referenced by any draft or pending share in [protectedPaths].
 */
internal fun clearLocalCaches(
    kind: String,
    cacheDir: File,
    deviceCache: DeviceCache,
    fileEditorDrafts: FileEditorDraftStore,
    onClearSiteIcons: () -> Unit = {},
    protectedPaths: Set<String> = emptySet(),
    nowMs: Long = System.currentTimeMillis(),
): LocalCacheClearResult {
    val protectedCanonical = protectedPaths.mapNotNullTo(HashSet()) { raw ->
        raw.takeIf { it.isNotBlank() }?.let { canonicalPathOf(File(it)) }
    }
    val keptInUseFiles = when (kind) {
        CACHE_BUCKET_SESSIONS -> {
            deviceCache.removeAll()
            false
        }
        CACHE_BUCKET_ARTIFACTS -> {
            File(cacheDir, "artifacts").deleteRecursively()
            false
        }
        CACHE_BUCKET_MEDIA -> {
            ThreadMediaCache.forCacheDir(cacheDir).clear()
            false
        }
        CACHE_BUCKET_FAVICONS -> {
            File(cacheDir, "image_cache").deleteRecursively()
            File(cacheDir, "favicons").deleteRecursively()
            onClearSiteIcons()
            false
        }
        CACHE_BUCKET_DOWNLOADS -> clearDownloadsCaches(cacheDir, protectedCanonical, nowMs)
        CACHE_BUCKET_TEMP -> clearTempCaches(cacheDir, protectedCanonical, nowMs)
        "all" -> {
            deviceCache.removeAll()
            File(cacheDir, "artifacts").deleteRecursively()
            ThreadMediaCache.forCacheDir(cacheDir).clear()
            File(cacheDir, "image_cache").deleteRecursively()
            File(cacheDir, "favicons").deleteRecursively()
            val keptDownloads = clearDownloadsCaches(cacheDir, protectedCanonical, nowMs)
            val keptTemp = clearTempCaches(cacheDir, protectedCanonical, nowMs)
            fileEditorDrafts.clearAll()
            onClearSiteIcons()
            keptDownloads || keptTemp
        }
        else -> false
    }
    return LocalCacheClearResult(keptInUseFiles = keptInUseFiles)
}

private fun downloadsRoots(cacheDir: File): List<File> {
    val roots = LinkedHashSet<File>()
    roots.add(File(cacheDir, "remote-media"))
    roots.add(File(cacheDir, "bot-space"))
    roots.add(File(cacheDir, RemoteDownloadCache.CACHE_SUBDIR))
    cacheDir.listFiles().orEmpty().forEach { child ->
        if (child.name.startsWith(DOWNLOAD_PREFIX)) {
            roots.add(child)
        }
    }
    return roots.toList()
}

private fun tempRoots(cacheDir: File): List<File> {
    val roots = LinkedHashSet<File>()
    for (name in TEMP_SUBDIRS) {
        roots.add(File(cacheDir, name))
    }
    cacheDir.listFiles().orEmpty().forEach { child ->
        if (child.name.startsWith(ZIP_EXPORT_PREFIX)) {
            roots.add(child)
        }
    }
    return roots.toList()
}

private fun clearDownloadsCaches(
    cacheDir: File,
    protectedCanonical: Set<String>,
    nowMs: Long,
): Boolean {
    var keptAny = false
    for (root in downloadsRoots(cacheDir)) {
        if (!deleteTreeWithFilter(
                dir = root,
                keepFile = { file ->
                    canonicalPathOf(file) in protectedCanonical ||
                        (file.name.endsWith(".part") && isWithinSafeAge(file, nowMs))
                },
            )
        ) {
            keptAny = true
        }
    }
    return keptAny
}

private fun clearTempCaches(
    cacheDir: File,
    protectedCanonical: Set<String>,
    nowMs: Long,
): Boolean {
    var keptAny = false
    for (root in tempRoots(cacheDir)) {
        if (!deleteTreeWithFilter(
                dir = root,
                keepFile = { file ->
                    canonicalPathOf(file) in protectedCanonical || isWithinSafeAge(file, nowMs)
                },
            )
        ) {
            keptAny = true
        }
    }
    return keptAny
}

private fun isWithinSafeAge(file: File, nowMs: Long): Boolean {
    val modified = file.lastModified()
    if (modified <= 0L) return true
    return (nowMs - modified) < LOCAL_CACHE_TEMP_MIN_AGE_MS
}

private fun deleteTreeWithFilter(
    dir: File,
    keepFile: (File) -> Boolean,
): Boolean {
    if (!dir.exists()) return true
    if (Files.isSymbolicLink(dir.toPath())) return false
    if (!dir.isDirectory) {
        if (keepFile(dir)) return false
        return dir.delete()
    }
    var allDeleted = true
    for (child in dir.listFiles().orEmpty()) {
        if (!deleteTreeWithFilter(child, keepFile)) {
            allDeleted = false
        }
    }
    if (allDeleted) {
        dir.delete()
    }
    return allDeleted
}

internal fun safeDirectoryBytes(dir: File): Long {
    if (!dir.exists() || Files.isSymbolicLink(dir.toPath())) return 0L
    if (dir.isFile) return dir.length().coerceAtLeast(0L)
    if (!dir.isDirectory) return 0L
    var total = 0L
    for (child in dir.listFiles().orEmpty()) {
        total += safeDirectoryBytes(child)
    }
    return total
}

private fun canonicalPathOf(file: File): String =
    runCatching { file.canonicalPath }.getOrElse { file.absolutePath }
