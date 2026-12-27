package sh.kettu.kit.account

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.coroutines.coroutineContext
import kotlinx.serialization.Serializable
import okhttp3.OkHttpClient
import okhttp3.Request
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.remote.CryptoPrimitives
import sh.kettu.kit.remote.executeCancellable
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlin.math.pow

/** Outcome of fetching or revalidating a remote account avatar image. */
sealed class AccountAvatarFetchResult {
    /** Remote server returned a valid image payload (HTTP 200). */
    data class Updated(
        val bytes: ByteArray,
        val etag: String? = null,
        val lastModified: String? = null,
    ) : AccountAvatarFetchResult() {
        override fun equals(other: Any?): Boolean =
            this === other || (
                other is Updated &&
                    bytes.contentEquals(other.bytes) &&
                    etag == other.etag &&
                    lastModified == other.lastModified
                )

        override fun hashCode(): Int {
            var result = bytes.contentHashCode()
            result = 31 * result + (etag?.hashCode() ?: 0)
            result = 31 * result + (lastModified?.hashCode() ?: 0)
            return result
        }
    }

    /** Remote server confirmed the cached image is still current (HTTP 304). */
    data class NotModified(
        val etag: String? = null,
        val lastModified: String? = null,
    ) : AccountAvatarFetchResult()

    /**
     * Fetch failed transiently (network/TLS error, timeout, 429/403/5xx/404, non-image body,
     * oversized body, or disallowed redirect). Never persisted as a negative disk cache.
     */
    data class Failed(
        val statusCode: Int? = null,
        val retryAfterMs: Long? = null,
    ) : AccountAvatarFetchResult()
}

/** Executes a single remote avatar fetch (with optional HTTP validators for revalidation). */
fun interface AccountAvatarFetcher {
    suspend fun fetch(
        url: String,
        etag: String?,
        lastModified: String?,
    ): AccountAvatarFetchResult
}

/**
 * Durable cache and single-flight fetcher for Kettu account avatars.
 *
 * Design invariants:
 * - Persists verified avatar bytes in durable app storage (`filesDir/account_avatars` on Android)
 *   rather than ephemeral HTTP/image cache directories so OS cleaners or expired third-party
 *   `Cache-Control` headers (e.g. Google `lh3.googleusercontent.com`) never drop a known avatar.
 * - Uses stale-while-revalidate: once cached, [load] immediately returns the durable image even
 *   after [revalidateAfterMs] has elapsed and triggers background conditional revalidation.
 * - Transient remote failures (offline, 429, 403, 5xx, 404, captive portal HTML, or corrupt
 *   responses) NEVER delete or overwrite a valid cached avatar and NEVER persist negative cache
 *   markers to disk; retry backoff is in-memory only and resets on [resetRetryState] or restart.
 * - Corrupted or empty disk files are automatically deleted so the next load recovers cleanly.
 */
class AccountAvatarStore(
    private val folder: File?,
    private val maxBytes: Int = MAX_BYTES,
    private val revalidateAfterMs: Long = REVALIDATE_AFTER_MS,
    private val retryBaseMs: Long = RETRY_BASE_MS,
    private val retryMaxMs: Long = RETRY_MAX_MS,
    private val maxMemoryEntries: Int = MAX_MEMORY_ENTRIES,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
    private val validate: (ByteArray) -> Boolean = ::hasSupportedImageSignature,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
    private val fetch: AccountAvatarFetcher = okHttpFetcher(maxBytes = maxBytes, validate = validate),
) {
    @Serializable
    internal data class DiskMetadata(
        val url: String,
        val checkedAtMs: Long,
        val etag: String? = null,
        val lastModified: String? = null,
    )

    private data class CachedAvatar(
        val bytes: ByteArray,
        val checkedAtMs: Long,
        val etag: String?,
        val lastModified: String?,
    )

    private data class Failure(
        val atMs: Long,
        val nextRetryAtMs: Long,
        val count: Int,
    )

    private data class InFlightRequest(
        val requestId: Long,
        val evictionGen: Long,
        val epoch: Long,
        val deferred: Deferred<ByteArray?>,
    )

    // Lock hierarchy: diskMutex -> mutex (never acquire diskMutex while holding mutex).
    private val diskMutex = Mutex()
    private val mutex = Mutex()
    private val memoryLock = Any()

    private val cached = LinkedHashMap<String, CachedAvatar>(4, 0.75f, true)
    private val failed = HashMap<String, Failure>()
    private val inFlight = HashMap<String, InFlightRequest>()

    @Volatile
    private var activeUrl: String? = null
    private var activeUrlInitialized: Boolean = false
    private var evictionGeneration: Long = 0L
    private var fetchEpoch: Long = 0L
    private var nextRequestId: Long = 0L

    @Volatile
    private var updateListener: ((url: String, bytes: ByteArray) -> Unit)? = null

    /** Registers a callback invoked whenever a network fetch or revalidation yields updated bytes. */
    fun setUpdateListener(listener: ((url: String, bytes: ByteArray) -> Unit)?) {
        updateListener = listener
    }

    /** Returns an already-cached avatar synchronously from memory without I/O. */
    fun peekCached(rawUrl: String?): ByteArray? {
        val url = normalizeUrl(rawUrl) ?: return null
        return synchronized(memoryLock) { cached[url]?.bytes }
    }

    /** Returns the currently synced active avatar URL, or null when signed out / unset. */
    fun activeUrlOrNull(): String? = activeUrl

    /**
     * Synchronizes the store with the current signed-in account's `avatarUrl`.
     * When the URL changes (account switch, newly uploaded avatar, explicit removal, or sign-out),
     * cancels stale in-flight fetches and prunes obsolete memory and disk entries.
     */
    suspend fun syncActiveUrl(rawUrl: String?) {
        val normalized = normalizeUrl(rawUrl)
        val toCancel = mutex.withLock {
            if (activeUrlInitialized && activeUrl == normalized) {
                return
            }
            val switchedAway = (activeUrlInitialized && activeUrl != normalized) || normalized == null
            activeUrl = normalized
            activeUrlInitialized = true
            if (switchedAway) {
                evictionGeneration += 1L
            }
            val cancelled = ArrayList<Deferred<ByteArray?>>()
            val inFlightIter = inFlight.entries.iterator()
            while (inFlightIter.hasNext()) {
                val (key, req) = inFlightIter.next()
                if (key != normalized) {
                    cancelled.add(req.deferred)
                    inFlightIter.remove()
                }
            }
            synchronized(memoryLock) {
                if (normalized == null) {
                    cached.clear()
                } else {
                    cached.keys.retainAll(setOf(normalized))
                }
            }
            if (normalized == null) {
                failed.clear()
            } else {
                failed.keys.retainAll(setOf(normalized))
            }
            cancelled
        }
        toCancel.forEach { it.cancel() }
        pruneDiskToActive()
    }

    /**
     * Clears in-memory retry backoff, and when [cancelInFlight] is true also cancels any stalled
     * in-flight requests (e.g. after a network interface switch) so subsequent loads retry cleanly.
     */
    suspend fun resetRetryState(cancelInFlight: Boolean = true) {
        val toCancel = mutex.withLock {
            failed.clear()
            if (cancelInFlight) {
                fetchEpoch += 1L
                val pending = inFlight.values.map { it.deferred }
                inFlight.clear()
                pending
            } else {
                emptyList()
            }
        }
        toCancel.forEach { it.cancel() }
    }

    /** Clears all in-memory and on-disk avatar entries, failure backoff, and in-flight requests. */
    suspend fun clear() {
        val clearGen = mutex.withLock {
            evictionGeneration += 1L
            fetchEpoch += 1L
            activeUrl = null
            activeUrlInitialized = false
            val pending = inFlight.values.map { it.deferred }
            inFlight.clear()
            synchronized(memoryLock) { cached.clear() }
            failed.clear()
            pending to evictionGeneration
        }
        clearGen.first.forEach { it.cancel() }
        clearDiskIfStillAt(clearGen.second)
    }

    /**
     * Loads avatar bytes for [rawUrl].
     *
     * - Returns durable memory or disk cached bytes immediately when available, kicking off a
     *   non-blocking background revalidation if the entry is older than [revalidateAfterMs].
     * - When no valid cached copy exists, performs a single-flight network fetch subject to
     *   in-memory retry backoff.
     */
    suspend fun load(rawUrl: String): ByteArray? {
        val url = normalizeUrl(rawUrl) ?: return null
        val startEvictionGen = mutex.withLock {
            if (!isUrlAllowedLocked(url)) return null
            val mem = synchronized(memoryLock) { cached[url] }
            if (mem != null) {
                if (isStale(mem.checkedAtMs, nowMs())) {
                    startNetworkFetchLocked(url = url, existing = mem, ignoreBackoff = false)
                }
                return mem.bytes
            }
            evictionGeneration
        }

        val disk = readDiskEntry(url)
        if (disk != null) {
            mutex.withLock {
                if (evictionGeneration != startEvictionGen || !isUrlAllowedLocked(url)) return null
                val current = synchronized(memoryLock) { cached[url] }
                val effective = if (current != null && current.checkedAtMs >= disk.checkedAtMs) {
                    current
                } else {
                    rememberLocked(url, disk)
                    disk
                }
                if (isStale(effective.checkedAtMs, nowMs())) {
                    startNetworkFetchLocked(url = url, existing = effective, ignoreBackoff = false)
                }
                return effective.bytes
            }
        }

        val deferred = mutex.withLock {
            if (evictionGeneration != startEvictionGen || !isUrlAllowedLocked(url)) return null
            synchronized(memoryLock) { cached[url] }?.let { return it.bytes }
            startNetworkFetchLocked(url = url, existing = null, ignoreBackoff = false)
        } ?: return null

        return try {
            deferred.await()
        } catch (ce: CancellationException) {
            coroutineContext.ensureActive()
            peekCached(url)
        } catch (_: Throwable) {
            peekCached(url)
        }
    }

    /**
     * Forces a network revalidation for [rawUrl], bypassing retry backoff and [revalidateAfterMs].
     * Always preserves and returns an existing durable cached copy if the remote fetch fails.
     */
    suspend fun refresh(rawUrl: String): ByteArray? {
        val url = normalizeUrl(rawUrl) ?: return null
        val startEvictionGen = mutex.withLock {
            if (!isUrlAllowedLocked(url)) return null
            evictionGeneration
        }
        val existingFromMemory = synchronized(memoryLock) { cached[url] }
        val existingFromDisk = if (existingFromMemory == null) readDiskEntry(url) else null

        val deferred = mutex.withLock {
            if (evictionGeneration != startEvictionGen || !isUrlAllowedLocked(url)) return null
            if (existingFromDisk != null && synchronized(memoryLock) { cached[url] } == null) {
                rememberLocked(url, existingFromDisk)
            }
            failed.remove(url)
            val existing = synchronized(memoryLock) { cached[url] }
            startNetworkFetchLocked(url = url, existing = existing, ignoreBackoff = true)
        } ?: return peekCached(url)

        return try {
            deferred.await() ?: peekCached(url)
        } catch (ce: CancellationException) {
            coroutineContext.ensureActive()
            peekCached(url)
        } catch (_: Throwable) {
            peekCached(url)
        }
    }

    private fun isUrlAllowedLocked(url: String): Boolean =
        !activeUrlInitialized || activeUrl == url

    private fun isStale(checkedAtMs: Long, now: Long): Boolean {
        if (revalidateAfterMs <= 0L) return true
        return checkedAtMs <= 0L || now - checkedAtMs >= revalidateAfterMs
    }

    /** Must be called while holding [mutex]. */
    private fun startNetworkFetchLocked(
        url: String,
        existing: CachedAvatar?,
        ignoreBackoff: Boolean,
    ): Deferred<ByteArray?>? {
        if (!isUrlAllowedLocked(url)) return null
        inFlight[url]?.let { return it.deferred }
        val now = nowMs()
        if (!ignoreBackoff) {
            val prevFailure = failed[url]
            if (prevFailure != null && now < prevFailure.nextRetryAtMs) {
                return null
            }
        }
        val requestId = ++nextRequestId
        val reqEvictionGen = evictionGeneration
        val reqEpoch = fetchEpoch
        val etag = existing?.etag
        val lastModified = existing?.lastModified

        val task = scope.async(Dispatchers.IO) {
            try {
                val result = fetch.fetch(url = url, etag = etag, lastModified = lastModified)
                finishNetworkFetch(
                    url = url,
                    requestId = requestId,
                    reqEvictionGen = reqEvictionGen,
                    reqEpoch = reqEpoch,
                    result = result,
                )
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                finishNetworkFetch(
                    url = url,
                    requestId = requestId,
                    reqEvictionGen = reqEvictionGen,
                    reqEpoch = reqEpoch,
                    result = AccountAvatarFetchResult.Failed(),
                )
            } finally {
                withContext(NonCancellable) {
                    mutex.withLock {
                        if (inFlight[url]?.requestId == requestId) {
                            inFlight.remove(url)
                        }
                    }
                }
            }
        }
        inFlight[url] = InFlightRequest(
            requestId = requestId,
            evictionGen = reqEvictionGen,
            epoch = reqEpoch,
            deferred = task,
        )
        return task
    }

    private suspend fun finishNetworkFetch(
        url: String,
        requestId: Long,
        reqEvictionGen: Long,
        reqEpoch: Long,
        result: AccountAvatarFetchResult,
    ): ByteArray? {
        val validUpdated = (result as? AccountAvatarFetchResult.Updated)?.takeIf {
            it.bytes.isNotEmpty() && it.bytes.size <= maxBytes && validate(it.bytes)
        }

        var diskWriteImage: Pair<ByteArray, DiskMetadata>? = null
        var diskWriteMetaOnly: DiskMetadata? = null
        var notifyBytes: ByteArray? = null
        var returnBytes: ByteArray? = null

        mutex.withLock {
            if (
                inFlight[url]?.requestId != requestId ||
                evictionGeneration != reqEvictionGen ||
                fetchEpoch != reqEpoch ||
                !isUrlAllowedLocked(url)
            ) {
                return null
            }
            inFlight.remove(url)

            val doneAt = nowMs()
            val previous = synchronized(memoryLock) { cached[url] }

            when {
                validUpdated != null -> {
                    failed.remove(url)
                    val sameBytes = previous != null && previous.bytes.contentEquals(validUpdated.bytes)
                    val storedBytes = if (sameBytes) previous!!.bytes else validUpdated.bytes
                    val nextEntry = CachedAvatar(
                        bytes = storedBytes,
                        checkedAtMs = doneAt,
                        etag = validUpdated.etag,
                        lastModified = validUpdated.lastModified,
                    )
                    rememberLocked(url, nextEntry)
                    val meta = DiskMetadata(
                        url = url,
                        checkedAtMs = doneAt,
                        etag = validUpdated.etag,
                        lastModified = validUpdated.lastModified,
                    )
                    if (sameBytes) {
                        diskWriteMetaOnly = meta
                    } else {
                        diskWriteImage = storedBytes to meta
                        notifyBytes = storedBytes
                    }
                    returnBytes = storedBytes
                }

                result is AccountAvatarFetchResult.NotModified && previous != null -> {
                    failed.remove(url)
                    val refreshed = previous.copy(
                        checkedAtMs = doneAt,
                        etag = result.etag ?: previous.etag,
                        lastModified = result.lastModified ?: previous.lastModified,
                    )
                    rememberLocked(url, refreshed)
                    diskWriteMetaOnly = DiskMetadata(
                        url = url,
                        checkedAtMs = doneAt,
                        etag = refreshed.etag,
                        lastModified = refreshed.lastModified,
                    )
                    returnBytes = refreshed.bytes
                }

                else -> {
                    // Preserve any valid cached image; record in-memory retry backoff only.
                    val nextCount = (failed[url]?.count ?: 0) + 1
                    val expDelay = retryDelayMs(nextCount)
                    val serverDelay = (result as? AccountAvatarFetchResult.Failed)
                        ?.retryAfterMs
                        ?.coerceIn(0L, retryMaxMs)
                        ?: 0L
                    val delayMs = maxOf(expDelay, serverDelay)
                    failed[url] = Failure(
                        atMs = doneAt,
                        nextRetryAtMs = doneAt + delayMs,
                        count = nextCount,
                    )
                    returnBytes = previous?.bytes
                }
            }
        }

        diskWriteImage?.let { (bytes, meta) ->
            writeDiskIfCurrent(
                url = url,
                bytes = bytes,
                meta = meta,
                reqEvictionGen = reqEvictionGen,
                reqEpoch = reqEpoch,
            )
        }
        diskWriteMetaOnly?.let { meta ->
            writeDiskIfCurrent(
                url = url,
                bytes = null,
                meta = meta,
                reqEvictionGen = reqEvictionGen,
                reqEpoch = reqEpoch,
            )
        }
        notifyBytes?.let { bytes ->
            val stillValid = mutex.withLock {
                evictionGeneration == reqEvictionGen &&
                    fetchEpoch == reqEpoch &&
                    isUrlAllowedLocked(url)
            }
            if (stillValid) {
                runCatching { updateListener?.invoke(url, bytes) }
            }
        }
        return returnBytes
    }

    /** Must be called while holding [mutex]. */
    private fun rememberLocked(url: String, entry: CachedAvatar) {
        synchronized(memoryLock) {
            cached[url] = entry
            while (cached.size > maxMemoryEntries) {
                val oldest = cached.entries.firstOrNull()?.key ?: break
                cached.remove(oldest)
            }
        }
    }

    private fun retryDelayMs(failures: Int): Long {
        val exponent = (failures - 1).coerceAtLeast(0).toDouble()
        return min((retryBaseMs * 2.0.pow(exponent)).toLong(), retryMaxMs)
    }

    private suspend fun readDiskEntry(url: String): CachedAvatar? {
        val dir = folder ?: return null
        return withContext(Dispatchers.IO) {
            diskMutex.withLock {
                val key = storageKey(url)
                val imgFile = File(dir, "$key$IMAGE_EXT")
                val metaFile = File(dir, "$key$META_EXT")
                if (!imgFile.isFile) return@withLock null
                val size = imgFile.length()
                if (size <= 0L || size > maxBytes.toLong()) {
                    runCatching { imgFile.delete() }
                    runCatching { metaFile.delete() }
                    return@withLock null
                }
                val bytes = runCatching { imgFile.readBytes() }.getOrNull()
                if (bytes == null || bytes.isEmpty() || bytes.size > maxBytes || !validate(bytes)) {
                    // Self-heal corrupted or unreadable cache files so the next fetch recovers cleanly.
                    runCatching { imgFile.delete() }
                    runCatching { metaFile.delete() }
                    return@withLock null
                }
                val meta = if (metaFile.isFile) {
                    runCatching {
                        KettuJson.decodeFromString(DiskMetadata.serializer(), metaFile.readText(Charsets.UTF_8))
                    }.getOrNull()?.takeIf { it.url == url }
                } else {
                    null
                }
                CachedAvatar(
                    bytes = bytes,
                    checkedAtMs = meta?.checkedAtMs ?: imgFile.lastModified().coerceAtLeast(0L),
                    etag = meta?.etag,
                    lastModified = meta?.lastModified,
                )
            }
        }
    }

    private suspend fun writeDiskIfCurrent(
        url: String,
        bytes: ByteArray?,
        meta: DiskMetadata,
        reqEvictionGen: Long,
        reqEpoch: Long,
    ) {
        val dir = folder ?: return
        withContext(Dispatchers.IO) {
            diskMutex.withLock {
                val stillCurrent = mutex.withLock {
                    evictionGeneration == reqEvictionGen &&
                        fetchEpoch == reqEpoch &&
                        isUrlAllowedLocked(url)
                }
                if (!stillCurrent) return@withLock
                runCatching {
                    if (!dir.exists()) dir.mkdirs()
                    val key = storageKey(url)
                    if (bytes != null) {
                        val imgTarget = File(dir, "$key$IMAGE_EXT")
                        atomicWriteBytes(dir, imgTarget, bytes, meta.checkedAtMs)
                    }
                    val metaTarget = File(dir, "$key$META_EXT")
                    val metaBytes = KettuJson.encodeToString(DiskMetadata.serializer(), meta).toByteArray(Charsets.UTF_8)
                    atomicWriteBytes(dir, metaTarget, metaBytes, meta.checkedAtMs)
                }
            }
        }
    }

    private suspend fun pruneDiskToActive() {
        val dir = folder ?: return
        withContext(Dispatchers.IO) {
            diskMutex.withLock {
                val (initialized, currentKeep) = mutex.withLock { activeUrlInitialized to activeUrl }
                if (!initialized || !dir.isDirectory) return@withLock
                val keepKey = currentKeep?.let(::storageKey)
                val keepNames = if (keepKey != null) setOf("$keepKey$IMAGE_EXT", "$keepKey$META_EXT") else emptySet()
                dir.listFiles()?.forEach { file ->
                    if (file.name !in keepNames) {
                        runCatching { file.deleteRecursively() }
                    }
                }
            }
        }
    }

    private suspend fun clearDiskIfStillAt(clearGen: Long) {
        val dir = folder ?: return
        withContext(Dispatchers.IO) {
            diskMutex.withLock {
                val stillCurrent = mutex.withLock { evictionGeneration == clearGen && !activeUrlInitialized }
                if (!stillCurrent || !dir.isDirectory) return@withLock
                dir.listFiles()?.forEach { file ->
                    runCatching { file.deleteRecursively() }
                }
            }
        }
    }

    companion object {
        /** Maximum accepted avatar image payload (2 MiB). */
        const val MAX_BYTES: Int = 2 * 1024 * 1024

        /** Duration before a durable cached avatar triggers background revalidation (24 hours). */
        const val REVALIDATE_AFTER_MS: Long = 24L * 60L * 60L * 1000L

        /** Initial in-memory retry backoff after a transient fetch failure (30 seconds). */
        const val RETRY_BASE_MS: Long = 30_000L

        /** Maximum in-memory retry backoff for repeated transient failures (10 minutes). */
        const val RETRY_MAX_MS: Long = 10L * 60L * 1000L

        /** Maximum number of avatar payloads kept in memory at once. */
        const val MAX_MEMORY_ENTRIES: Int = 8

        /** Maximum number of safe HTTP redirects followed per fetch. */
        const val MAX_REDIRECTS: Int = 5

        private const val IMAGE_EXT = ".img"
        private const val META_EXT = ".meta.json"
        private const val TIMEOUT_CONNECT_SECONDS = 10L
        private const val TIMEOUT_READ_SECONDS = 15L
        private const val TIMEOUT_CALL_SECONDS = 20L

        private val REDIRECT_STATUSES = setOf(301, 302, 303, 307, 308)
        private val REJECTED_CONTENT_TYPES = setOf("image/svg+xml")

        @Volatile
        private var okHttpClientInitialized: Boolean = false

        private val okHttpClient: OkHttpClient by lazy {
            okHttpClientInitialized = true
            OkHttpClient.Builder()
                .followRedirects(false)
                .followSslRedirects(false)
                .connectTimeout(TIMEOUT_CONNECT_SECONDS, TimeUnit.SECONDS)
                .readTimeout(TIMEOUT_READ_SECONDS, TimeUnit.SECONDS)
                .callTimeout(TIMEOUT_CALL_SECONDS, TimeUnit.SECONDS)
                .build()
        }

        /** Evicts idle pooled connections after a network transition. */
        fun evictConnections() {
            if (okHttpClientInitialized) {
                okHttpClient.connectionPool.evictAll()
            }
        }

        /** Normalizes and validates an HTTP(S) avatar URL, rejecting empty, credentialed, or non-HTTP URIs. */
        fun normalizeUrl(raw: String?): String? {
            val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            val uri = try {
                URI(trimmed)
            } catch (_: Exception) {
                return null
            }
            val scheme = uri.scheme?.lowercase() ?: return null
            if (scheme != "https" && scheme != "http") return null
            if (uri.host.isNullOrEmpty()) return null
            if (uri.rawUserInfo != null) return null
            return uri.toString()
        }

        /** Stable lowercase hex filename stem derived from a normalized avatar URL. */
        internal fun storageKey(normalizedUrl: String): String {
            val digest = CryptoPrimitives.sha256(normalizedUrl.toByteArray(Charsets.UTF_8))
            val sb = StringBuilder(digest.size * 2)
            for (b in digest) {
                val v = b.toInt() and 0xff
                sb.append(HEX[v ushr 4])
                sb.append(HEX[v and 0x0f])
            }
            return sb.toString()
        }

        /** Validates common raster image magic headers (PNG, JPEG, WebP, GIF, BMP, AVIF/HEIF). */
        fun hasSupportedImageSignature(bytes: ByteArray): Boolean {
            if (bytes.size < 4) return false
            // PNG: 89 50 4E 47 0D 0A 1A 0A
            if (bytes.size >= 8 &&
                bytes[0] == 0x89.toByte() &&
                bytes[1] == 0x50.toByte() &&
                bytes[2] == 0x4E.toByte() &&
                bytes[3] == 0x47.toByte() &&
                bytes[4] == 0x0D.toByte() &&
                bytes[5] == 0x0A.toByte() &&
                bytes[6] == 0x1A.toByte() &&
                bytes[7] == 0x0A.toByte()
            ) {
                return true
            }
            // JPEG: FF D8 FF
            if (bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() && bytes[2] == 0xFF.toByte()) {
                return true
            }
            // GIF: GIF87a / GIF89a
            if (bytes.size >= 6 &&
                bytes[0] == 'G'.code.toByte() &&
                bytes[1] == 'I'.code.toByte() &&
                bytes[2] == 'F'.code.toByte() &&
                bytes[3] == '8'.code.toByte() &&
                (bytes[4] == '7'.code.toByte() || bytes[4] == '9'.code.toByte()) &&
                bytes[5] == 'a'.code.toByte()
            ) {
                return true
            }
            // WebP: RIFF....WEBP
            if (bytes.size >= 12 &&
                bytes[0] == 'R'.code.toByte() &&
                bytes[1] == 'I'.code.toByte() &&
                bytes[2] == 'F'.code.toByte() &&
                bytes[3] == 'F'.code.toByte() &&
                bytes[8] == 'W'.code.toByte() &&
                bytes[9] == 'E'.code.toByte() &&
                bytes[10] == 'B'.code.toByte() &&
                bytes[11] == 'P'.code.toByte()
            ) {
                return true
            }
            // BMP: BM
            if (bytes[0] == 'B'.code.toByte() && bytes[1] == 'M'.code.toByte()) {
                return true
            }
            // ISO BMFF (AVIF / HEIF / HEIC): ....ftyp(avif|avis|heic|heix|mif1|msf1)
            if (bytes.size >= 12 &&
                bytes[4] == 'f'.code.toByte() &&
                bytes[5] == 't'.code.toByte() &&
                bytes[6] == 'y'.code.toByte() &&
                bytes[7] == 'p'.code.toByte()
            ) {
                val brand = String(bytes, 8, 4, Charsets.US_ASCII)
                if (brand in ISO_IMAGE_BRANDS) return true
            }
            return false
        }

        /**
         * Resolves and validates an HTTP redirect target against [sourceUrl]:
         * - Disallows non-HTTP(S) schemes and embedded credentials;
         * - Disallows HTTPS -> HTTP downgrades;
         * - Disallows cross-origin plain HTTP redirects.
         */
        internal fun resolveSafeRedirect(sourceUrl: String, location: String): String? {
            val trimmed = location.trim()
            if (trimmed.isEmpty()) return null
            val source = try {
                URI(sourceUrl)
            } catch (_: Exception) {
                return null
            }
            val target = try {
                source.resolve(trimmed)
            } catch (_: Exception) {
                return null
            }
            val sourceScheme = source.scheme?.lowercase() ?: return null
            val targetScheme = target.scheme?.lowercase() ?: return null
            if (targetScheme != "https" && targetScheme != "http") return null
            if (target.host.isNullOrEmpty() || target.rawUserInfo != null) return null
            if (sourceScheme == "https" && targetScheme != "https") return null
            if (targetScheme == "http" &&
                (sourceScheme != "http" || !sameOrigin(source, target))
            ) {
                return null
            }
            return target.toString()
        }

        internal fun parseRetryAfterMs(headerValue: String?, nowMs: Long): Long? {
            val trimmed = headerValue?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            trimmed.toLongOrNull()?.let { seconds ->
                if (seconds >= 0L) return seconds.coerceAtMost(86_400L) * 1000L
            }
            return try {
                val targetMs = ZonedDateTime.parse(trimmed, DateTimeFormatter.RFC_1123_DATE_TIME)
                    .toInstant()
                    .toEpochMilli()
                (targetMs - nowMs).coerceAtLeast(0L)
            } catch (_: Exception) {
                null
            }
        }

        internal fun isAcceptableContentType(rawHeader: String?): Boolean {
            val mime = rawHeader?.substringBefore(';')?.trim()?.lowercase().orEmpty()
            if (mime.isEmpty() || mime == "application/octet-stream") {
                // Allow missing or generic binary type only if image byte validation succeeds later.
                return true
            }
            if (mime in REJECTED_CONTENT_TYPES) return false
            return mime.startsWith("image/")
        }

        /**
         * Builds an OkHttp-backed [AccountAvatarFetcher] with safe redirect checks, bounded
         * response reading, content-type filtering, image validation, and `Retry-After` parsing.
         */
        fun okHttpFetcher(
            client: OkHttpClient = okHttpClient,
            maxBytes: Int = MAX_BYTES,
            validate: (ByteArray) -> Boolean = ::hasSupportedImageSignature,
            nowMs: () -> Long = { System.currentTimeMillis() },
        ): AccountAvatarFetcher = AccountAvatarFetcher { initialUrl, etag, lastModified ->
            val startUrl = normalizeUrl(initialUrl)
                ?: return@AccountAvatarFetcher AccountAvatarFetchResult.Failed()
            var currentUrl = startUrl
            val visited = HashSet<String>(4).apply { add(currentUrl) }

            try {
                for (hop in 0..MAX_REDIRECTS) {
                    val reqBuilder = Request.Builder()
                        .url(currentUrl)
                        .header("Accept", "image/webp,image/png,image/jpeg,image/*;q=0.8")
                        .get()
                    if (hop == 0) {
                        etag?.takeIf { it.isNotBlank() }?.let { reqBuilder.header("If-None-Match", it) }
                        lastModified?.takeIf { it.isNotBlank() }?.let { reqBuilder.header("If-Modified-Since", it) }
                    }
                    val stepResult = client.executeCancellable(reqBuilder.build()) { resp ->
                        val status = resp.code
                        if (status in REDIRECT_STATUSES) {
                            val location = resp.header("Location")
                            return@executeCancellable StepOutcome.Redirect(location)
                        }
                        if (status == 304) {
                            return@executeCancellable StepOutcome.Done(
                                AccountAvatarFetchResult.NotModified(
                                    etag = resp.header("ETag") ?: etag,
                                    lastModified = resp.header("Last-Modified") ?: lastModified,
                                ),
                            )
                        }
                        if (status != 200) {
                            val retryAfter = parseRetryAfterMs(resp.header("Retry-After"), nowMs())
                            return@executeCancellable StepOutcome.Done(
                                AccountAvatarFetchResult.Failed(statusCode = status, retryAfterMs = retryAfter),
                            )
                        }
                        if (!isAcceptableContentType(resp.header("Content-Type"))) {
                            return@executeCancellable StepOutcome.Done(
                                AccountAvatarFetchResult.Failed(statusCode = 200),
                            )
                        }
                        val declaredLength = resp.body?.contentLength() ?: -1L
                        if (declaredLength > maxBytes.toLong()) {
                            return@executeCancellable StepOutcome.Done(
                                AccountAvatarFetchResult.Failed(statusCode = 200),
                            )
                        }
                        val bytes = resp.body?.byteStream()?.use { stream ->
                            readBoundedBytes(stream, maxBytes)
                        }
                        if (bytes == null || bytes.isEmpty() || !validate(bytes)) {
                            return@executeCancellable StepOutcome.Done(
                                AccountAvatarFetchResult.Failed(statusCode = 200),
                            )
                        }
                        StepOutcome.Done(
                            AccountAvatarFetchResult.Updated(
                                bytes = bytes,
                                etag = resp.header("ETag"),
                                lastModified = resp.header("Last-Modified"),
                            ),
                        )
                    }
                    when (stepResult) {
                        is StepOutcome.Done -> return@AccountAvatarFetcher stepResult.result
                        is StepOutcome.Redirect -> {
                            if (hop >= MAX_REDIRECTS) {
                                return@AccountAvatarFetcher AccountAvatarFetchResult.Failed()
                            }
                            val loc = stepResult.location
                                ?: return@AccountAvatarFetcher AccountAvatarFetchResult.Failed()
                            val next = resolveSafeRedirect(currentUrl, loc)
                                ?: return@AccountAvatarFetcher AccountAvatarFetchResult.Failed()
                            if (!visited.add(next)) {
                                return@AccountAvatarFetcher AccountAvatarFetchResult.Failed()
                            }
                            currentUrl = next
                        }
                    }
                }
                AccountAvatarFetchResult.Failed()
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                AccountAvatarFetchResult.Failed()
            }
        }

        private sealed class StepOutcome {
            data class Done(val result: AccountAvatarFetchResult) : StepOutcome()
            data class Redirect(val location: String?) : StepOutcome()
        }

        private fun sameOrigin(a: URI, b: URI): Boolean =
            a.scheme.equals(b.scheme, ignoreCase = true) &&
                a.host.equals(b.host, ignoreCase = true) &&
                effectivePort(a) == effectivePort(b)

        private fun effectivePort(uri: URI): Int = when {
            uri.port != -1 -> uri.port
            uri.scheme.equals("https", ignoreCase = true) -> 443
            uri.scheme.equals("http", ignoreCase = true) -> 80
            else -> -1
        }

        private fun readBoundedBytes(input: java.io.InputStream, maxBytes: Int): ByteArray? {
            val out = ByteArrayOutputStream(min(maxBytes, 16 * 1024))
            val buffer = ByteArray(8 * 1024)
            var total = 0
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                total += read
                if (total > maxBytes) return null
                out.write(buffer, 0, read)
            }
            return out.toByteArray()
        }

        private fun atomicWriteBytes(dir: File, target: File, bytes: ByteArray, modifiedAtMs: Long) {
            val tmp = File(dir, "${target.name}.tmp.${System.nanoTime()}")
            tmp.writeBytes(bytes)
            if (modifiedAtMs > 0L) tmp.setLastModified(modifiedAtMs)
            if (!tmp.renameTo(target)) {
                target.writeBytes(bytes)
                if (modifiedAtMs > 0L) target.setLastModified(modifiedAtMs)
                tmp.delete()
            }
        }

        private val HEX = "0123456789abcdef"
        private val ISO_IMAGE_BRANDS = setOf("avif", "avis", "heic", "heix", "mif1", "msf1")
    }
}
