package sh.kettu.kit.client

import kotlinx.serialization.Serializable
import sh.kettu.kit.core.KettuJson
import java.io.File
import java.io.IOException
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Identifies a specific version of a remote file for completed-download caching.
 *
 * A cached file is only reused without issuing `file.read` when [hostId], [remotePath],
 * [projectPath], [expectedSize], and a concrete remote version ([mtimeMs] or [version]) all match
 * and the local file passes integrity verification.
 */
data class RemoteFileVersion(
    val hostId: String,
    val remotePath: String,
    val projectPath: String? = null,
    val expectedSize: Long,
    val mtimeMs: Double? = null,
    val version: String? = null,
) {
    /** Canonical IEEE-754 bit pattern for a finite positive [mtimeMs], or null when unavailable. */
    val normalizedMtimeBits: Long?
        get() = mtimeMs?.takeIf { it.isFinite() && it > 0.0 }?.toBits()

    /** Trimmed non-blank version token (such as a content digest), or null when unavailable. */
    val normalizedVersion: String?
        get() = version?.trim()?.takeIf { it.isNotEmpty() }

    /** Whether enough version metadata is available to safely cache and reuse without RPC. */
    val isCacheable: Boolean
        get() = hostId.isNotBlank() &&
            remotePath.isNotBlank() &&
            expectedSize >= 0L &&
            (normalizedMtimeBits != null || normalizedVersion != null)

    /** Deterministic SHA-256 hex key covering host, path scope, size, and remote file version. */
    fun keyHash(): String = sha256LengthPrefixed(
        "host" to hostId,
        "project" to projectPath.orEmpty(),
        "path" to remotePath,
        "size" to expectedSize.toString(),
        "mtime" to (normalizedMtimeBits?.toString().orEmpty()),
        "version" to (normalizedVersion.orEmpty()),
    )

    /** Deterministic SHA-256 hex key covering host and path scope independent of file version. */
    fun logicalFileHash(): String = logicalFileHash(
        hostId = hostId,
        remotePath = remotePath,
        projectPath = projectPath,
    )

    companion object {
        fun logicalFileHash(
            hostId: String,
            remotePath: String,
            projectPath: String? = null,
        ): String = sha256LengthPrefixed(
            "host" to hostId,
            "project" to projectPath.orEmpty(),
            "path" to remotePath,
        )
    }
}

/** One verified completed download returned by [RemoteDownloadCache]. */
data class CachedRemoteDownload(
    val file: File,
    val fileName: String,
    val mimeType: String,
    val size: Long,
)

@Serializable
internal data class RemoteDownloadCacheRecord(
    val keyHash: String,
    val logicalFileHash: String,
    val hostId: String,
    val remotePath: String,
    val projectPath: String? = null,
    val expectedSize: Long,
    val mtimeBits: Long? = null,
    val contentVersion: String? = null,
    val fileName: String,
    val mimeType: String,
    val lastAccessedAtMs: Long,
)

@Serializable
internal data class RemoteDownloadCacheIndex(
    val version: Int = 1,
    val entries: List<RemoteDownloadCacheRecord> = emptyList(),
)

/**
 * Bounded, disk-backed LRU cache for completed remote file downloads under
 * `<cacheRoot>/kettu-dl-cache`.
 *
 * - Transfers stream into unique `.part` staging files and are committed via atomic rename only
 *   after verifying the complete byte count, so partial or failed downloads are never indexed.
 * - Lookups verify the cached file still exists, is readable, resolves within the cache directory,
 *   and matches [RemoteFileVersion.expectedSize]; missing or truncated files are purged.
 * - Commits supersede older cached versions of the same `(hostId, projectPath, remotePath)` and
 *   evict least-recently-used entries when [maxEntries] or [maxTotalBytes] is exceeded, without
 *   evicting the active entry currently being committed.
 */
class RemoteDownloadCache(
    cacheRoot: File,
    private val maxEntries: Int = DEFAULT_MAX_ENTRIES,
    private val maxTotalBytes: Long = DEFAULT_MAX_TOTAL_BYTES,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    init {
        require(maxEntries >= 1) { "maxEntries must be >= 1" }
        require(maxTotalBytes >= 0L) { "maxTotalBytes must be >= 0" }
    }

    val baseDir: File = File(cacheRoot, CACHE_SUBDIR)
    private val entriesDir: File = File(baseDir, ENTRIES_SUBDIR)
    private val stagingDir: File = File(baseDir, STAGING_SUBDIR)
    private val indexFile: File = File(baseDir, INDEX_FILENAME)
    private val lock: Any = locks.computeIfAbsent(canonicalLockKey(baseDir)) { Any() }

    /** Creates a unique `.part` staging file path for an in-progress download. */
    fun createStagingFile(): File {
        stagingDir.mkdirs()
        return File(stagingDir, "dl-${UUID.randomUUID()}.part")
    }

    /**
     * Looks up a completed cached copy matching [version].
     *
     * Returns null when metadata is not cacheable, no entry exists, or the local file was deleted,
     * unreadable, or truncated (purging any invalid index record).
     */
    fun lookup(version: RemoteFileVersion): CachedRemoteDownload? {
        if (!version.isCacheable) return null
        val keyHash = version.keyHash()
        synchronized(lock) {
            val records = loadIndexLocked().toMutableList()
            val idx = records.indexOfFirst { record ->
                record.keyHash == keyHash && record.matches(version)
            }
            if (idx < 0) return null

            val record = records[idx]
            val file = resolveEntryFileLocked(record.keyHash, record.fileName)
            val valid = file != null &&
                file.exists() &&
                file.isFile &&
                file.canRead() &&
                file.length() == version.expectedSize
            if (!valid) {
                records.removeAt(idx)
                deleteEntryDirLocked(record.keyHash)
                saveIndexLocked(records)
                return null
            }

            val now = nextTimestampLocked(records)
            records.removeAt(idx)
            records.add(record.copy(lastAccessedAtMs = now))
            saveIndexLocked(records)
            return CachedRemoteDownload(
                file = file!!,
                fileName = record.fileName,
                mimeType = record.mimeType,
                size = record.expectedSize,
            )
        }
    }

    /**
     * Atomically commits a completed, size-verified [stagingFile] into the cache and runs bounded
     * LRU eviction on older entries while keeping the newly committed entry intact.
     */
    fun commit(
        version: RemoteFileVersion,
        stagingFile: File,
        fileName: String,
        mimeType: String,
    ): CachedRemoteDownload {
        require(version.isCacheable) { "Cannot commit non-cacheable RemoteFileVersion" }
        if (!stagingFile.isFile || !stagingFile.canRead()) {
            throw IOException("Staging file is missing or unreadable: ${stagingFile.name}")
        }
        val actualLength = stagingFile.length()
        if (actualLength != version.expectedSize) {
            throw IOException(
                "Staging file length mismatch: expected ${version.expectedSize}, actual $actualLength",
            )
        }

        val safeName = sanitizeDownloadedFileName(fileName)
        val resolvedMime = mimeType.ifBlank { "application/octet-stream" }
        val keyHash = version.keyHash()
        val logicalHash = version.logicalFileHash()

        synchronized(lock) {
            entriesDir.mkdirs()
            val entryDir = File(entriesDir, keyHash)
            entryDir.mkdirs()
            val targetFile = File(entryDir, safeName)
            if (!isInsideDirectory(entriesDir, targetFile)) {
                throw IOException("Resolved cache path escapes cache directory")
            }

            // Remove any unrelated stale files inside the same version slot before committing.
            entryDir.listFiles()?.forEach { child ->
                if (child.name != safeName) child.deleteRecursively()
            }

            atomicMoveFile(stagingFile, targetFile)
            if (!targetFile.isFile || !targetFile.canRead() || targetFile.length() != version.expectedSize) {
                targetFile.delete()
                throw IOException("Committed cache file failed size verification")
            }

            val loaded = loadIndexLocked()
            val remaining = mutableListOf<RemoteDownloadCacheRecord>()
            val supersededKeyHashes = mutableListOf<String>()
            for (record in loaded) {
                when {
                    record.keyHash == keyHash -> Unit // Replaced below at MRU tail.
                    record.logicalFileHash == logicalHash -> {
                        supersededKeyHashes.add(record.keyHash)
                    }
                    else -> {
                        val existingFile = resolveEntryFileLocked(record.keyHash, record.fileName)
                        if (existingFile != null && existingFile.isFile && existingFile.length() == record.expectedSize) {
                            remaining.add(record)
                        } else {
                            deleteEntryDirLocked(record.keyHash)
                        }
                    }
                }
            }
            for (oldHash in supersededKeyHashes) {
                deleteEntryDirLocked(oldHash)
            }

            val now = nextTimestampLocked(remaining)
            val newRecord = RemoteDownloadCacheRecord(
                keyHash = keyHash,
                logicalFileHash = logicalHash,
                hostId = version.hostId,
                remotePath = version.remotePath,
                projectPath = version.projectPath,
                expectedSize = version.expectedSize,
                mtimeBits = version.normalizedMtimeBits,
                contentVersion = version.normalizedVersion,
                fileName = safeName,
                mimeType = resolvedMime,
                lastAccessedAtMs = now,
            )
            remaining.add(newRecord)

            evictLocked(remaining, protectedKeyHash = keyHash)
            saveIndexLocked(remaining)
            cleanupStaleStagingLocked(clock())

            return CachedRemoteDownload(
                file = targetFile,
                fileName = safeName,
                mimeType = resolvedMime,
                size = version.expectedSize,
            )
        }
    }

    /** Removes all cached versions for `(hostId, projectPath, remotePath)`. */
    fun evictLogicalFile(
        hostId: String,
        remotePath: String,
        projectPath: String? = null,
    ) {
        if (hostId.isBlank() || remotePath.isBlank()) return
        val logicalHash = RemoteFileVersion.logicalFileHash(
            hostId = hostId,
            remotePath = remotePath,
            projectPath = projectPath,
        )
        synchronized(lock) {
            val records = loadIndexLocked()
            val kept = mutableListOf<RemoteDownloadCacheRecord>()
            var changed = false
            for (record in records) {
                if (record.logicalFileHash == logicalHash) {
                    deleteEntryDirLocked(record.keyHash)
                    changed = true
                } else {
                    kept.add(record)
                }
            }
            if (changed) {
                saveIndexLocked(kept)
            }
        }
    }

    /** Snapshot of currently indexed cache records (ordered oldest-to-newest access). */
    internal fun snapshotEntries(): List<RemoteDownloadCacheRecord> = synchronized(lock) {
        loadIndexLocked()
    }

    private fun evictLocked(
        records: MutableList<RemoteDownloadCacheRecord>,
        protectedKeyHash: String,
    ) {
        while (records.size > maxEntries || totalBytes(records) > maxTotalBytes) {
            val victimIdx = findOldestEvictableIndex(records, protectedKeyHash)
            if (victimIdx < 0) break
            val evicted = records.removeAt(victimIdx)
            deleteEntryDirLocked(evicted.keyHash)
        }
    }

    private fun findOldestEvictableIndex(
        records: List<RemoteDownloadCacheRecord>,
        protectedKeyHash: String,
    ): Int {
        var bestIdx = -1
        var bestTs = Long.MAX_VALUE
        for (i in records.indices) {
            val record = records[i]
            if (record.keyHash == protectedKeyHash) continue
            if (bestIdx < 0 || record.lastAccessedAtMs < bestTs) {
                bestIdx = i
                bestTs = record.lastAccessedAtMs
            }
        }
        return bestIdx
    }

    private fun totalBytes(records: List<RemoteDownloadCacheRecord>): Long {
        var total = 0L
        for (record in records) {
            total += record.expectedSize.coerceAtLeast(0L)
        }
        return total
    }

    private fun nextTimestampLocked(records: List<RemoteDownloadCacheRecord>): Long {
        val now = clock()
        val maxExisting = records.maxOfOrNull { it.lastAccessedAtMs } ?: Long.MIN_VALUE
        return if (maxExisting == Long.MIN_VALUE) now else maxOf(now, maxExisting + 1L)
    }

    private fun loadIndexLocked(): List<RemoteDownloadCacheRecord> {
        if (!indexFile.isFile) return emptyList()
        return runCatching {
            val raw = indexFile.readText(Charsets.UTF_8)
            if (raw.isBlank()) return emptyList()
            KettuJson.decodeFromString(RemoteDownloadCacheIndex.serializer(), raw).entries
        }.getOrDefault(emptyList())
    }

    private fun saveIndexLocked(records: List<RemoteDownloadCacheRecord>) {
        baseDir.mkdirs()
        val payload = KettuJson.encodeToString(
            RemoteDownloadCacheIndex.serializer(),
            RemoteDownloadCacheIndex(entries = records),
        )
        val tmp = File(baseDir, "$INDEX_FILENAME.${UUID.randomUUID()}.tmp")
        try {
            tmp.writeText(payload, Charsets.UTF_8)
            atomicMoveFile(tmp, indexFile)
        } finally {
            if (tmp.exists()) tmp.delete()
        }
    }

    private fun resolveEntryFileLocked(keyHash: String, fileName: String): File? {
        if (keyHash.isBlank() || keyHash.contains('/') || keyHash.contains('\\') || keyHash == "." || keyHash == "..") {
            return null
        }
        val safeName = sanitizeDownloadedFileName(fileName)
        if (safeName != fileName) return null
        val file = File(File(entriesDir, keyHash), safeName)
        return file.takeIf { isInsideDirectory(entriesDir, it) }
    }

    private fun deleteEntryDirLocked(keyHash: String) {
        if (keyHash.isBlank() || keyHash.contains('/') || keyHash.contains('\\') || keyHash == "." || keyHash == "..") {
            return
        }
        val dir = File(entriesDir, keyHash)
        if (dir.exists() && isInsideDirectory(entriesDir, dir)) {
            dir.deleteRecursively()
        }
    }

    private fun cleanupStaleStagingLocked(nowMs: Long) {
        val files = stagingDir.listFiles() ?: return
        val cutoff = nowMs - STALE_STAGING_TTL_MS
        for (file in files) {
            if (file.isFile && file.name.endsWith(".part") && file.lastModified() in 1L..cutoff) {
                file.delete()
            }
        }
    }

    private fun RemoteDownloadCacheRecord.matches(version: RemoteFileVersion): Boolean =
        hostId == version.hostId &&
            remotePath == version.remotePath &&
            projectPath == version.projectPath &&
            expectedSize == version.expectedSize &&
            mtimeBits == version.normalizedMtimeBits &&
            contentVersion == version.normalizedVersion

    companion object {
        const val CACHE_SUBDIR = "kettu-dl-cache"
        private const val ENTRIES_SUBDIR = "entries"
        private const val STAGING_SUBDIR = "staging"
        private const val INDEX_FILENAME = "index.json"
        const val DEFAULT_MAX_ENTRIES = 64
        const val DEFAULT_MAX_TOTAL_BYTES = 256L * 1024L * 1024L
        private const val STALE_STAGING_TTL_MS = 60L * 60L * 1000L

        private val locks = ConcurrentHashMap<String, Any>()

        private fun canonicalLockKey(dir: File): String =
            runCatching { dir.canonicalPath }.getOrElse { dir.absolutePath }

        private fun isInsideDirectory(parent: File, child: File): Boolean = runCatching {
            val parentPath = parent.canonicalFile.toPath()
            val childPath = child.canonicalFile.toPath()
            childPath.startsWith(parentPath) && childPath != parentPath
        }.getOrDefault(false)
    }
}

/** Sanitizes a remote filename for local cache storage while keeping the original basename intact. */
internal fun sanitizeDownloadedFileName(rawName: String): String {
    val cleaned = rawName
        .replace('/', '_')
        .replace('\\', '_')
        .replace('\u0000', '_')
        .trim()
    return when {
        cleaned.isEmpty() || cleaned == "." || cleaned == ".." -> "file"
        else -> cleaned
    }
}

/** Atomically replaces [target] with [source], falling back to non-atomic replace when needed. */
internal fun atomicMoveFile(source: File, target: File) {
    target.parentFile?.mkdirs()
    val srcPath = source.toPath()
    val dstPath = target.toPath()
    try {
        Files.move(srcPath, dstPath, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
    } catch (_: AtomicMoveNotSupportedException) {
        Files.move(srcPath, dstPath, StandardCopyOption.REPLACE_EXISTING)
    }
}

private fun sha256LengthPrefixed(vararg parts: Pair<String, String>): String {
    val digest = MessageDigest.getInstance("SHA-256")
    for ((tag, value) in parts) {
        val tagBytes = tag.toByteArray(Charsets.UTF_8)
        val valueBytes = value.toByteArray(Charsets.UTF_8)
        digest.update(tagBytes)
        digest.update(':'.code.toByte())
        digest.update(valueBytes.size.toString().toByteArray(Charsets.UTF_8))
        digest.update(':'.code.toByte())
        digest.update(valueBytes)
        digest.update('\n'.code.toByte())
    }
    return digest.digest().joinToString(separator = "") { b -> "%02x".format(b.toInt() and 0xff) }
}
