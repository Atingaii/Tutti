package cn.sparkon.tutti.ui.common

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.SiteIcon
import sh.kettu.kit.model.SiteIconStore
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger

/**
 * Shared Compose-observable runtime cache for site favicons backed by [SiteIconStore].
 *
 * Keeps up to [MAX_KEPT_BITMAPS] decoded [ImageBitmap]s in memory keyed by normalized site host
 * and gracefully falls back to a vector icon while loading or when a site has no favicon.
 */
object SiteIconRegistry {
    private const val MAX_KEPT_BITMAPS = 200

    @Volatile
    private var store: SiteIconStore? = null

    /** Compose-observable map from normalized site host to decoded favicon bitmap. */
    internal val icons = mutableStateMapOf<String, ImageBitmap>()

    private val lruOrder = Collections.synchronizedList(mutableListOf<String>())
    private val inFlight = Collections.synchronizedSet(mutableSetOf<String>())
    private val generation = AtomicInteger(0)

    /** Attaches the application-scoped [SiteIconStore] once during app initialization. */
    fun attach(siteIconStore: SiteIconStore) {
        store = siteIconStore
    }

    /** Returns a cached favicon bitmap for [url] if already decoded in memory. */
    fun peek(url: String?): ImageBitmap? {
        val site = url?.let { SiteIcon.site(it) } ?: return null
        return icons[site]
    }

    /**
     * Loads and decodes the favicon for [url] via the attached [SiteIconStore], trying the full
     * host first and falling back to its registrable domain. Safe to call repeatedly.
     */
    suspend fun load(url: String?) {
        val raw = url?.trim()?.takeIf { it.isNotEmpty() } ?: return
        val activeStore = store ?: return
        val site = SiteIcon.site(raw) ?: return
        if (icons.containsKey(site)) return
        if (!inFlight.add(site)) return

        val gen = generation.get()
        try {
            val bytes = activeStore.load(raw) ?: return
            if (generation.get() != gen) return
            val decoded = withContext(Dispatchers.Default) {
                runCatching {
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                }.getOrNull()
            } ?: return
            if (generation.get() != gen) return
            storeBitmap(site, decoded)
        } catch (ce: CancellationException) {
            throw ce
        } catch (_: Throwable) {
            // Fall back silently to the globe or default icon.
        } finally {
            inFlight.remove(site)
        }
    }

    /** Clears all decoded bitmaps in memory and clears the backing disk/memory [SiteIconStore]. */
    suspend fun clear() {
        generation.incrementAndGet()
        inFlight.clear()
        val keysToClear = synchronized(lruOrder) {
            val copy = lruOrder.toList()
            lruOrder.clear()
            copy
        }
        withContext(Dispatchers.Main.immediate) {
            keysToClear.forEach { icons.remove(it) }
            icons.clear()
        }
        store?.clear()
    }

    private suspend fun storeBitmap(site: String, bitmap: ImageBitmap) {
        val evicted = synchronized(lruOrder) {
            lruOrder.remove(site)
            lruOrder.add(site)
            val removed = mutableListOf<String>()
            while (lruOrder.size > MAX_KEPT_BITMAPS) {
                removed.add(lruOrder.removeAt(0))
            }
            removed
        }
        withContext(Dispatchers.Main.immediate) {
            icons[site] = bitmap
            evicted.forEach { icons.remove(it) }
        }
    }

    /** Extracts the first `http://` or `https://` URL embedded inside arbitrary tool input text. */
    fun extractFirstHttpUrl(text: String?): String? {
        if (text.isNullOrBlank()) return null
        val match = HTTP_URL_REGEX.find(text) ?: return null
        return match.value.trimEnd('"', '\'', ')', ']', '}', ',', ';', '.')
    }

    private val HTTP_URL_REGEX = Regex("""https?://[^\s"'<>)\]}]+""", RegexOption.IGNORE_CASE)
}

/**
 * Displays a site's cached favicon for [url] with rounded corners, automatically fetching via
 * [SiteIconRegistry] and gracefully falling back to [fallbackIcon] (default [KettuIcon.Globe]).
 */
@Composable
fun SiteIconBadge(
    url: String?,
    modifier: Modifier = Modifier,
    size: Dp = 16.dp,
    cornerRadius: Dp = 3.dp,
    fallbackIcon: KettuIcon = KettuIcon.Globe,
    fallbackTint: Color = Palette.colors.ink2,
    contentDescription: String? = null,
) {
    val site = remember(url) { url?.let { SiteIcon.site(it) } }
    val bitmap = site?.let { SiteIconRegistry.icons[it] }

    LaunchedEffect(url) {
        if (!url.isNullOrBlank()) {
            SiteIconRegistry.load(url)
        }
    }

    if (bitmap != null) {
        Image(
            bitmap = bitmap,
            contentDescription = contentDescription,
            contentScale = ContentScale.Crop,
            modifier = modifier
                .size(size)
                .clip(RoundedCornerShape(cornerRadius)),
        )
    } else {
        KettuIconView(
            icon = fallbackIcon,
            size = size,
            tint = fallbackTint,
            contentDescription = contentDescription,
            modifier = modifier,
        )
    }
}
