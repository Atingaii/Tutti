package cn.sparkon.tutti.ui.bots

import android.graphics.BitmapFactory
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.ui.common.ParsedProjectIconSvg
import cn.sparkon.tutti.ui.common.ProjectIconSvgParser
import cn.sparkon.tutti.ui.common.rasterizeProjectIconSvg
import sh.kettu.kit.model.BotAvatar
import java.util.Locale

/** Largest avatar image read; the host keeps a pack image within 128 KiB and an upload within a few hundred. */
private const val MAX_BYTES = BotAvatar.MAX_IMAGE_BYTES

/** Largest SVG drawn, the host's own limit for a pack image. */
internal const val BOT_AVATAR_SVG_MAX_BYTES = 128 * 1024

/** Side an avatar is decoded to; the largest one on screen is about 100 dp. */
private const val IMAGE_SIDE_PX = 384

private const val MAX_DECODED = 48

/** When the image of an avatar has to be asked for: a changed file, invalidation, or new connection. */
internal data class BotAvatarLoadKey(
    val botId: String,
    val file: String,
    val onlineEpoch: Long?,
    val version: Int = 0,
)

internal fun botAvatarLoadKey(
    botId: String,
    avatar: BotAvatar,
    onlineEpoch: Long?,
    version: Int = 0,
): BotAvatarLoadKey? =
    avatar.imageFile?.let { BotAvatarLoadKey(botId, it, onlineEpoch, version) }

/** The image of an uploaded or pack avatar, decoded from disk on the first frame when kept. */
@Composable
internal fun rememberBotAvatarImage(host: HostModel, botId: String, avatar: BotAvatar): ImageBitmap? {
    val file = avatar.imageFile ?: return null
    // Keep this Bot's last picture until its replacement arrives.
    var image by remember(host, botId) {
        mutableStateOf(host.cachedBotAvatarDataUrl(botId, file)?.let(BotAvatarImages::decode))
    }
    LaunchedEffect(host, botId, file) {
        val connections = host.state.map { it.onlineEpoch }.distinctUntilChanged()
        val versions = host.botAvatarVersions.map { it[botId] ?: 0 }.distinctUntilChanged()
        combine(connections, versions) { epoch, version ->
            botAvatarLoadKey(botId, avatar, epoch, version)
        }.collectLatest { key ->
            if (key == null) return@collectLatest
            val dataUrl = host.loadBotAvatarDataUrl(key.botId, key.file)
                ?: host.cachedBotAvatarDataUrl(key.botId, key.file)
            val decoded = dataUrl?.let { url ->
                BotAvatarImages.peek(url) ?: withContext(Dispatchers.Default) { BotAvatarImages.decode(url) }
            }
            if (decoded != null || key.onlineEpoch != null) image = decoded
        }
    }
    return image
}

/** Decoded avatars, so a list that scrolls does not decode the same image again. */
private object BotAvatarImages {
    private val images = object : LinkedHashMap<String, ImageBitmap>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: Map.Entry<String, ImageBitmap>): Boolean = size > MAX_DECODED
    }

    fun peek(dataUrl: String): ImageBitmap? = synchronized(images) { images[dataUrl] }

    fun decode(dataUrl: String): ImageBitmap? = peek(dataUrl)
        ?: when (val source = botAvatarSource(dataUrl)) {
            is BotAvatarSource.Svg -> rasterizeProjectIconSvg(source.document, IMAGE_SIDE_PX)
            is BotAvatarSource.Raster -> decodeRaster(source.bytes)
            null -> null
        }?.also { synchronized(images) { images[dataUrl] = it } }

    private fun decodeRaster(bytes: ByteArray): ImageBitmap? = runCatching {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sample = 1
        while (minOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= IMAGE_SIDE_PX) sample *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.asImageBitmap()
    }.getOrNull()
}

internal sealed interface BotAvatarSource {
    class Raster(val bytes: ByteArray) : BotAvatarSource

    class Svg(val document: ParsedProjectIconSvg) : BotAvatarSource
}

/**
 * Reads an avatar `data:` URL. An SVG comes from a pack and is not trusted: it goes through the
 * allowlist parser of the project icons, which refuses scripts, embedded pages and entities, and
 * drops references that leave the file. Only shapes are drawn, so nothing runs and nothing is fetched.
 */
internal fun botAvatarSource(dataUrl: String): BotAvatarSource? {
    val bytes = BotAvatar.decodeDataUrlBytes(dataUrl, MAX_BYTES) ?: return null
    val comma = dataUrl.indexOf(',')
    val header = dataUrl.substring(0, comma).lowercase(Locale.ROOT)
    if (!header.startsWith("data:image/svg+xml")) return BotAvatarSource.Raster(bytes)
    return ProjectIconSvgParser.parse(bytes, BOT_AVATAR_SVG_MAX_BYTES)?.let { BotAvatarSource.Svg(it) }
}
