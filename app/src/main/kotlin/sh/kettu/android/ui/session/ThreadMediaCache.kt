package cn.sparkon.tutti.ui.session

import android.content.Context
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/**
 * Process-wide registry of [ThreadMediaCacheStore] instances keyed by canonical directory path
 * so active-playback protection and cache locks are shared between playback cards and Storage
 * settings cleanup.
 */
internal object ThreadMediaCache {
    private val stores = ConcurrentHashMap<String, ThreadMediaCacheStore>()

    fun forContext(context: Context): ThreadMediaCacheStore =
        forCacheDir(context.applicationContext.cacheDir)

    fun forCacheDir(cacheDir: File): ThreadMediaCacheStore {
        val dir = File(cacheDir, ThreadMediaCacheStore.DIR_NAME)
        val key = runCatching { dir.canonicalPath }.getOrElse { dir.absolutePath }
        return stores.computeIfAbsent(key) { ThreadMediaCacheStore(dir) }
    }
}

/**
 * Bounded, TTL-pruned disk cache for thread audio/video playback under `cacheDir/thread-media/`.
 *
 * - Uses stable `hostId` (never object identity) hashed with SHA-256 into `tm2_<32-hex>.<ext>`
 *   filenames so cold starts reuse the same cached file without duplicating copies.
 * - Cleans up legacy pre-upgrade files that do not match the `tm2_` naming rule.
 * - Enforces both a 7-day TTL and a 128 MiB LRU total byte cap while skipping files actively
 *   held by an open/playing audio or video player.
 */
internal class ThreadMediaCacheStore(
    private val dir: File,
    private val maxTotalBytes: Long = DEFAULT_MAX_TOTAL_BYTES,
    private val maxAgeMs: Long = DEFAULT_TTL_MS,
) {
    private val lock = Any()
    private val activePlaybackCounts = HashMap<String, Int>()

    fun buildBlobKey(kind: String, hostId: String, sessionId: String, blob: String): String =
        "v2|$kind|$hostId|$sessionId|$blob"

    fun buildInlineKey(kind: String, mimeType: String, inlineData: String?, name: String?): String {
        val dataHash = sha256HexPrefix((inlineData ?: "").toByteArray(Charsets.UTF_8), 32)
        return "v2|$kind-inline|$mimeType|$dataHash|${name.orEmpty()}"
    }

    /**
     * Returns an existing, non-expired cached file for [key] and refreshes its modification time
     * for LRU ordering, or null when missing/expired.
     */
    fun resolveExisting(
        key: String,
        preferredName: String?,
        mimeType: String,
        fallbackExt: String,
        nowMs: Long = System.currentTimeMillis(),
    ): File? = synchronized(lock) {
        val target = cacheFileFor(key, preferredName, mimeType, fallbackExt)
        if (!target.isFile || target.length() <= 0L) return@synchronized null
        if (nowMs - target.lastModified() > maxAgeMs) {
            if (!isProtectedLocked(target)) {
                runCatching { target.delete() }
            }
            return@synchronized null
        }
        runCatching { target.setLastModified(nowMs) }
        target
    }

    /**
     * Writes [bytes] atomically into the deterministic cache file for [key], then prunes legacy
     * orphans, expired files, and oldest non-playing entries past [maxTotalBytes].
     */
    fun write(
        key: String,
        preferredName: String?,
        mimeType: String,
        fallbackExt: String,
        bytes: ByteArray,
        nowMs: Long = System.currentTimeMillis(),
    ): File = synchronized(lock) {
        if (!dir.exists()) dir.mkdirs()
        val target = cacheFileFor(key, preferredName, mimeType, fallbackExt)
        if (!target.isFile || target.length() != bytes.size.toLong()) {
            val tmp = File(dir, "${target.name}.$TMP_SUFFIX")
            try {
                tmp.writeBytes(bytes)
                try {
                    Files.move(
                        tmp.toPath(),
                        target.toPath(),
                        StandardCopyOption.REPLACE_EXISTING,
                        StandardCopyOption.ATOMIC_MOVE,
                    )
                } catch (_: Throwable) {
                    try {
                        Files.move(tmp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
                    } catch (_: Throwable) {
                        if (!tmp.renameTo(target)) {
                            target.delete()
                            if (!tmp.renameTo(target)) {
                                throw java.io.IOException("Couldn't commit thread media cache file")
                            }
                        }
                    }
                }
            } catch (err: Throwable) {
                runCatching { tmp.delete() }
                throw err
            }
        }
        runCatching { target.setLastModified(nowMs) }
        pruneLocked(nowMs = nowMs, protectPath = canonicalKey(target))
        target
    }

    /** Marks [file] as actively used/playing so [prune] and [clear] will not delete it. */
    fun acquirePlayback(file: File) {
        val key = canonicalKey(file)
        synchronized(lock) {
            activePlaybackCounts[key] = (activePlaybackCounts[key] ?: 0) + 1
        }
    }

    /** Releases one active-playback lease for [file]. */
    fun releasePlayback(file: File) {
        val key = canonicalKey(file)
        synchronized(lock) {
            val next = (activePlaybackCounts[key] ?: 0) - 1
            if (next <= 0) {
                activePlaybackCounts.remove(key)
            } else {
                activePlaybackCounts[key] = next
            }
        }
    }

    /** Removes legacy pre-upgrade files, stale temps, expired entries, and LRU excess over [maxTotalBytes]. */
    fun prune(nowMs: Long = System.currentTimeMillis()) {
        synchronized(lock) {
            pruneLocked(nowMs = nowMs, protectPath = null)
        }
    }

    /** Deletes all non-playing cached media files (invoked by Settings > Storage clear). */
    fun clear() {
        synchronized(lock) {
            if (!dir.isDirectory) return
            for (file in dir.listFiles().orEmpty()) {
                if (!file.isFile) continue
                if (isProtectedLocked(file)) continue
                runCatching { file.delete() }
            }
        }
    }

    /** Total disk bytes currently held in `thread-media/`. */
    fun totalBytes(): Long = synchronized(lock) {
        if (!dir.isDirectory) return@synchronized 0L
        dir.listFiles().orEmpty().filter { it.isFile }.sumOf { it.length() }
    }

    private fun pruneLocked(nowMs: Long, protectPath: String?) {
        if (!dir.isDirectory) return
        val files = dir.listFiles().orEmpty()
        var total = 0L
        val evictable = ArrayList<Pair<File, Long>>()

        for (file in files) {
            if (!file.isFile) continue
            val name = file.name
            val protected = isProtectedLocked(file) || (protectPath != null && canonicalKey(file) == protectPath)
            if (name.endsWith(".$TMP_SUFFIX")) {
                if (!protected && nowMs - file.lastModified() > STALE_TMP_MILLIS) {
                    runCatching { file.delete() }
                }
                continue
            }
            if (!CACHE_FILE_REGEX.matches(name)) {
                if (!protected) {
                    runCatching { file.delete() }
                } else {
                    total += file.length()
                }
                continue
            }
            val ageMs = nowMs - file.lastModified()
            if (ageMs > maxAgeMs) {
                if (!protected) {
                    runCatching { file.delete() }
                } else {
                    total += file.length()
                }
                continue
            }
            val size = file.length()
            total += size
            if (!protected) {
                evictable.add(file to file.lastModified())
            }
        }

        if (total > maxTotalBytes && evictable.isNotEmpty()) {
            evictable.sortBy { it.second }
            for ((candidate, _) in evictable) {
                if (total <= maxTotalBytes) break
                val size = candidate.length()
                if (runCatching { candidate.delete() }.getOrDefault(false)) {
                    total -= size
                }
            }
        }
    }

    private fun isProtectedLocked(file: File): Boolean =
        (activePlaybackCounts[canonicalKey(file)] ?: 0) > 0

    private fun cacheFileFor(
        key: String,
        preferredName: String?,
        mimeType: String,
        fallbackExt: String,
    ): File {
        val ext = resolveExtension(preferredName, mimeType, fallbackExt)
        val digest = sha256HexPrefix(key.toByteArray(Charsets.UTF_8), 32)
        return File(dir, "$FILE_PREFIX$digest.$ext")
    }

    private fun resolveExtension(preferredName: String?, mimeType: String, fallbackExt: String): String {
        val fromName = preferredName
            ?.substringAfterLast('.', "")
            ?.lowercase(Locale.ROOT)
            ?.filter { it in 'a'..'z' || it in '0'..'9' }
            ?.takeIf { it.isNotEmpty() && it.length <= 8 }
        if (fromName != null) return fromName

        val fromMime = mimeType
            .substringAfter('/', "")
            .substringBefore(';')
            .lowercase(Locale.ROOT)
            .filter { it in 'a'..'z' || it in '0'..'9' }
            .takeIf { it.isNotEmpty() && it.length <= 8 }
        if (fromMime != null) return fromMime

        return fallbackExt
            .lowercase(Locale.ROOT)
            .filter { it in 'a'..'z' || it in '0'..'9' }
            .take(8)
            .ifEmpty { "bin" }
    }

    private fun canonicalKey(file: File): String =
        runCatching { file.canonicalPath }.getOrElse { file.absolutePath }

    companion object {
        const val DIR_NAME: String = "thread-media"
        const val DEFAULT_MAX_TOTAL_BYTES: Long = 128L * 1024L * 1024L
        const val DEFAULT_TTL_MS: Long = 7L * 24L * 60L * 60L * 1000L
        private const val FILE_PREFIX: String = "tm2_"
        private const val TMP_SUFFIX: String = "tmp"
        private const val STALE_TMP_MILLIS: Long = 60L * 60L * 1000L
        internal val CACHE_FILE_REGEX: Regex = Regex("""^tm2_[0-9a-f]{32}\.[a-z0-9]{1,8}$""")

        private fun sha256HexPrefix(bytes: ByteArray, hexChars: Int): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
            val sb = StringBuilder(hexChars)
            for (b in digest) {
                if (sb.length >= hexChars) break
                val v = b.toInt() and 0xFF
                sb.append(HEX_DIGITS[v ushr 4])
                if (sb.length < hexChars) sb.append(HEX_DIGITS[v and 0x0F])
            }
            return sb.toString()
        }

        private val HEX_DIGITS = "0123456789abcdef".toCharArray()
    }
}
