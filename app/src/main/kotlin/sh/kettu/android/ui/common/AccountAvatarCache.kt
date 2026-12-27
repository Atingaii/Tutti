package cn.sparkon.tutti.ui.common

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import coil.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import sh.kettu.kit.account.AccountAvatarStore
import sh.kettu.kit.remote.CryptoPrimitives
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

internal const val MAX_AVATAR_DECODE_SIDE_PX: Int = 512

/**
 * Computes a power-of-two [BitmapFactory.Options.inSampleSize] so decoded account avatars stay
 * bounded to [maxSidePx] per side without upscaling small profile images.
 */
internal fun calculateAvatarSampleSize(
    width: Int,
    height: Int,
    maxSidePx: Int = MAX_AVATAR_DECODE_SIDE_PX,
): Int {
    if (width <= 0 || height <= 0 || maxSidePx <= 0) return 1
    var sample = 1
    val largest = maxOf(width, height)
    while (largest / sample > maxSidePx) {
        sample *= 2
    }
    return sample
}

/**
 * Verifies that [bytes] represent a complete, decodable raster image bounded to [maxSidePx] per
 * side so truncated transfers or non-image payloads never overwrite a valid cached avatar.
 */
internal fun isDecodableAvatarImage(
    bytes: ByteArray,
    maxSidePx: Int = MAX_AVATAR_DECODE_SIDE_PX,
): Boolean = runCatching {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return@runCatching false
    val decodeOpts = BitmapFactory.Options().apply {
        inSampleSize = calculateAvatarSampleSize(bounds.outWidth, bounds.outHeight, maxSidePx)
    }
    val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts) ?: return@runCatching false
    decoded.recycle()
    true
}.getOrDefault(false)

/** Decodes raw avatar image bytes into a bounded [ImageBitmap], or returns null when unreadable. */
internal fun decodeAvatarBitmap(
    bytes: ByteArray,
    maxSidePx: Int = MAX_AVATAR_DECODE_SIDE_PX,
): ImageBitmap? = runCatching {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return@runCatching null
    val decodeOpts = BitmapFactory.Options().apply {
        inSampleSize = calculateAvatarSampleSize(bounds.outWidth, bounds.outHeight, maxSidePx)
    }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts)?.asImageBitmap()
}.getOrNull()

/**
 * Coordinates Compose-observable decoded account avatar bitmaps with a durable [AccountAvatarStore].
 * Separated from [AccountAvatarRegistry] so unit tests can exercise lifecycle transitions without
 * depending on Android's main looper or [BitmapFactory].
 */
internal class AccountAvatarController(
    private val decode: (ByteArray) -> ImageBitmap? = { decodeAvatarBitmap(it) },
    private val mainDispatcher: CoroutineDispatcher = Dispatchers.Main.immediate,
    private val decodeDispatcher: CoroutineDispatcher = Dispatchers.Default,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
) {
    private data class BytesFingerprint(
        val size: Int,
        val sha256: ByteArray,
    ) {
        override fun equals(other: Any?): Boolean =
            this === other || (other is BytesFingerprint && size == other.size && sha256.contentEquals(other.sha256))

        override fun hashCode(): Int = 31 * size + sha256.contentHashCode()

        companion object {
            fun of(bytes: ByteArray): BytesFingerprint =
                BytesFingerprint(size = bytes.size, sha256 = CryptoPrimitives.sha256(bytes))
        }
    }

    @Volatile
    private var store: AccountAvatarStore? = null

    /** Compose-observable map from normalized avatar URL to decoded [ImageBitmap]. */
    val bitmaps = mutableStateMapOf<String, ImageBitmap>()

    private val syncMutex = Mutex()
    private val fingerprints = ConcurrentHashMap<String, BytesFingerprint>()
    private val generation = AtomicInteger(0)
    private var lastSyncedUrl: String? = null
    private var syncedInitialized: Boolean = false

    fun isAttached(): Boolean = store != null

    /** Attaches the application-scoped [AccountAvatarStore] and subscribes to background revalidation updates. */
    fun attach(avatarStore: AccountAvatarStore) {
        val previous = store
        if (previous === avatarStore) return
        previous?.setUpdateListener(null)
        store = avatarStore
        avatarStore.setUpdateListener { url, bytes ->
            val gen = generation.get()
            scope.launch {
                publishBytes(url = url, bytes = bytes, expectedGen = gen, expectedStore = avatarStore)
            }
        }
    }

    /**
     * Synchronizes active account avatar state with [rawUrl], pruning obsolete cached images when
     * the account switches, changes avatar, removes its avatar, or signs out, then loads [rawUrl].
     */
    suspend fun syncForUrl(rawUrl: String?) {
        val activeStore = store ?: return
        val normalized = AccountAvatarStore.normalizeUrl(rawUrl)
        withContext(NonCancellable) {
            syncMutex.withLock {
                val changed = !syncedInitialized || lastSyncedUrl != normalized
                val switchedAway = (syncedInitialized && lastSyncedUrl != normalized) || normalized == null
                if (switchedAway) {
                    generation.incrementAndGet()
                }
                lastSyncedUrl = normalized
                syncedInitialized = true
                if (changed) {
                    activeStore.syncActiveUrl(normalized)
                    pruneDecoded(keepUrl = normalized)
                }
            }
        }
        if (normalized != null) {
            load(normalized)
        }
    }

    /** Loads and decodes the avatar for [rawUrl] via the attached [AccountAvatarStore]. */
    suspend fun load(rawUrl: String?) {
        val activeStore = store ?: return
        val normalized = AccountAvatarStore.normalizeUrl(rawUrl) ?: return
        val gen = generation.get()
        try {
            val bytes = activeStore.load(normalized) ?: return
            publishBytes(url = normalized, bytes = bytes, expectedGen = gen, expectedStore = activeStore)
        } catch (ce: CancellationException) {
            throw ce
        } catch (_: Throwable) {
            // Leave any existing decoded avatar intact or fall back cleanly to the placeholder.
        }
    }

    /**
     * Retries or force-revalidates the avatar for [rawUrl], optionally resetting in-memory retry
     * backoff first (for foreground return, network recovery, or manual user refresh).
     */
    suspend fun refresh(
        rawUrl: String?,
        force: Boolean = false,
        resetRetry: Boolean = false,
        cancelInFlight: Boolean = false,
    ) {
        val activeStore = store ?: return
        val normalized = AccountAvatarStore.normalizeUrl(rawUrl) ?: return
        val gen = generation.get()
        try {
            if (resetRetry) {
                activeStore.resetRetryState(cancelInFlight = cancelInFlight)
            }
            val bytes = if (force) {
                activeStore.refresh(normalized)
            } else {
                activeStore.load(normalized)
            } ?: return
            publishBytes(url = normalized, bytes = bytes, expectedGen = gen, expectedStore = activeStore)
        } catch (ce: CancellationException) {
            throw ce
        } catch (_: Throwable) {
            // Never clear an already-displayed valid avatar on transient refresh errors.
        }
    }

    /** Clears all decoded bitmaps and resets the backing store. */
    suspend fun clear() {
        val activeStore = store
        withContext(NonCancellable) {
            syncMutex.withLock {
                generation.incrementAndGet()
                lastSyncedUrl = null
                syncedInitialized = false
                fingerprints.clear()
                withContext(mainDispatcher) {
                    bitmaps.clear()
                }
                activeStore?.clear()
            }
        }
    }

    private suspend fun pruneDecoded(keepUrl: String?) {
        if (keepUrl == null) {
            fingerprints.clear()
            withContext(mainDispatcher) {
                bitmaps.clear()
            }
            return
        }
        fingerprints.keys.retainAll(setOf(keepUrl))
        withContext(mainDispatcher) {
            val staleKeys = bitmaps.keys.filter { it != keepUrl }
            staleKeys.forEach { bitmaps.remove(it) }
        }
    }

    private suspend fun publishBytes(
        url: String,
        bytes: ByteArray,
        expectedGen: Int,
        expectedStore: AccountAvatarStore,
    ) {
        if (generation.get() != expectedGen || store !== expectedStore) return
        val active = expectedStore.activeUrlOrNull()
        if (active != null && active != url) return
        val latestBeforeDecode = expectedStore.peekCached(url)
        if (latestBeforeDecode != null && !latestBeforeDecode.contentEquals(bytes)) return
        val fp = BytesFingerprint.of(bytes)
        if (fingerprints[url] == fp && bitmaps.containsKey(url)) return
        val decoded = withContext(decodeDispatcher) { decode(bytes) } ?: return
        if (generation.get() != expectedGen || store !== expectedStore) return
        withContext(mainDispatcher) {
            if (generation.get() != expectedGen || store !== expectedStore) return@withContext
            val latestActive = expectedStore.activeUrlOrNull()
            if (latestActive != null && latestActive != url) return@withContext
            val latestAfterDecode = expectedStore.peekCached(url)
            if (latestAfterDecode != null && !latestAfterDecode.contentEquals(bytes)) return@withContext
            fingerprints[url] = fp
            bitmaps[url] = decoded
        }
    }
}

/** Process-wide Compose-observable registry for signed-in account avatars. */
object AccountAvatarRegistry {
    private val controller = AccountAvatarController()

    internal val bitmaps
        get() = controller.bitmaps

    fun isAttached(): Boolean = controller.isAttached()

    fun attach(avatarStore: AccountAvatarStore) = controller.attach(avatarStore)

    suspend fun syncForUrl(rawUrl: String?) = controller.syncForUrl(rawUrl)

    suspend fun load(rawUrl: String?) = controller.load(rawUrl)

    suspend fun refresh(
        rawUrl: String?,
        force: Boolean = false,
        resetRetry: Boolean = false,
        cancelInFlight: Boolean = false,
    ) = controller.refresh(
        rawUrl = rawUrl,
        force = force,
        resetRetry = resetRetry,
        cancelInFlight = cancelInFlight,
    )

    suspend fun clear() = controller.clear()
}

/**
 * Renders the account avatar photo from [AccountAvatarRegistry] (backed by durable local storage
 * and automatic failure recovery), falling back to Coil only in standalone previews where no
 * [AccountAvatarStore] has been attached.
 */
@Composable
internal fun AccountAvatarPhoto(
    avatarUrl: String?,
    contentDescription: String?,
    modifier: Modifier = Modifier,
) {
    val normalizedUrl = remember(avatarUrl) { AccountAvatarStore.normalizeUrl(avatarUrl) }
    if (normalizedUrl == null) return
    val bitmap = AccountAvatarRegistry.bitmaps[normalizedUrl]
    LaunchedEffect(normalizedUrl) {
        AccountAvatarRegistry.load(normalizedUrl)
    }
    if (bitmap != null) {
        Image(
            bitmap = bitmap,
            contentDescription = contentDescription,
            contentScale = ContentScale.Crop,
            modifier = modifier,
        )
    } else if (!AccountAvatarRegistry.isAttached()) {
        AsyncImage(
            model = normalizedUrl,
            contentDescription = contentDescription,
            contentScale = ContentScale.Crop,
            modifier = modifier,
        )
    }
}
