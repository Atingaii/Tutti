package cn.sparkon.tutti.ui.common

import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.DisableSelection
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import coil.request.ImageRequest
import coil.size.Scale
import kotlinx.coroutines.CancellationException
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.MediaReferences
import sh.kettu.kit.model.ReplyCard
import java.net.URI
import java.util.Locale

private const val GALLERY_TILE_GAP_DP = 12f
private const val GALLERY_MIN_STRIP_TILE_WIDTH_DP = 180f
private const val GALLERY_MAX_STRIP_TILE_WIDTH_DP = 240f
private const val GALLERY_MULTI_STAGE_HEIGHT_DP = 232f
private const val GALLERY_EXTERNAL_ONLY_STAGE_HEIGHT_DP = 96f
private const val GALLERY_SINGLE_MIN_HEIGHT_DP = 168f
private const val GALLERY_SINGLE_DEFAULT_HEIGHT_DP = 240f
private const val GALLERY_SINGLE_MAX_HEIGHT_DP = 308f
private const val GALLERY_SHORT_CAPTION_LIMIT = 28

/**
 * Session media adapter that lets [KettuMarkdown] render `ui gallery` reply cards natively with
 * host `media.read` loading, synchronous cache peeks across scrolls, and full-screen image viewer
 * handoff.
 */
class ReplyGalleryMedia(
    val cacheScopeKey: String,
    val isOnline: Boolean,
    val peekCached: (path: String) -> ByteArray?,
    val loadImage: suspend (path: String) -> ByteArray,
    val onOpenImage: (item: ReplyCard.GalleryItem, preloadedBytes: ByteArray?) -> Unit,
)

/** Returns true when a gallery `File` cell points to an external `http://` or `https://` URL. */
internal fun isExternalGalleryUrl(path: String): Boolean {
    val trimmed = path.trim()
    val lower = trimmed.lowercase(Locale.ROOT)
    return (lower.startsWith("http://") && trimmed.length > 7) ||
        (lower.startsWith("https://") && trimmed.length > 8)
}

/**
 * Returns true when a gallery tile's caption should render with medium/semibold emphasis:
 * always emphasized when trailing [detail] is present, or when a standalone caption is short
 * (<= 28 chars). Longer standalone captions stay normal weight for comfortable reading.
 */
internal fun shouldEmphasizeGalleryCaption(caption: String, detail: String): Boolean =
    detail.isNotEmpty() || caption.length <= GALLERY_SHORT_CAPTION_LIMIT

/**
 * Picks the column count for a gallery card's content width:
 * - `1` for a single item (full card width)
 * - `2` or `3` equal-width columns when tablet/landscape width fits 2–3 items comfortably
 * - `0` to use a horizontal scrolling strip on phones or with 4+ items
 */
internal fun computeGalleryGridColumns(itemCount: Int, maxWidthDp: Float): Int = when {
    itemCount <= 1 -> 1
    itemCount == 2 && maxWidthDp >= 452f -> 2
    itemCount == 3 && maxWidthDp >= 644f -> 3
    else -> 0
}

/** Computes a comfortable tile width in dp for the horizontal scrolling gallery strip. */
internal fun computeGalleryStripTileWidthDp(maxWidthDp: Float): Float {
    if (!maxWidthDp.isFinite() || maxWidthDp <= 0f) return 228f
    if (maxWidthDp < GALLERY_MIN_STRIP_TILE_WIDTH_DP) return maxWidthDp
    return (maxWidthDp * 0.78f).coerceIn(GALLERY_MIN_STRIP_TILE_WIDTH_DP, GALLERY_MAX_STRIP_TILE_WIDTH_DP)
}

/** Computes a bounded stage height in dp for a single-image gallery card without cropping. */
internal fun computeSingleGalleryStageHeightDp(availableWidthDp: Float, aspectRatio: Float?): Float {
    if (aspectRatio == null || !aspectRatio.isFinite() || aspectRatio <= 0f) {
        return GALLERY_SINGLE_DEFAULT_HEIGHT_DP
    }
    val innerWidth = (availableWidthDp - 12f).coerceAtLeast(120f)
    val naturalHeight = innerWidth / aspectRatio + 12f
    return naturalHeight.coerceIn(GALLERY_SINGLE_MIN_HEIGHT_DP, GALLERY_SINGLE_MAX_HEIGHT_DP)
}

/** Reads image width/height bounds from encoded bytes without allocating pixel buffers. */
internal fun decodeImageAspectRatio(bytes: ByteArray): Float? {
    if (bytes.isEmpty()) return null
    return runCatching {
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        val w = opts.outWidth
        val h = opts.outHeight
        if (w > 0 && h > 0) w.toFloat() / h.toFloat() else null
    }.getOrNull()
}

/** Builds a concise user-facing label for an external URL pill inside a gallery tile. */
internal fun formatExternalGalleryLabel(url: String): String {
    val trimmed = url.trim()
    val parsed = runCatching { URI(trimmed) }.getOrNull()
    val host = parsed?.host?.removePrefix("www.")?.takeIf { it.isNotBlank() }
    val segment = parsed?.path
        ?.trimEnd('/')
        ?.substringAfterLast('/')
        ?.takeIf { it.isNotBlank() }
    return when {
        host != null && segment != null -> "$host/$segment"
        host != null -> host
        else -> trimmed.removePrefix("https://").removePrefix("http://").ifBlank { trimmed }
    }
}

/**
 * Native framed `ui gallery` reply card: shows uncropped screenshots loaded via `media.read`,
 * horizontal strip on phones (or 2–3 equal columns on wide screens), and external link pills.
 */
@Composable
internal fun ReplyGalleryCard(
    block: MdBlock.ReplyGallery,
    media: ReplyGalleryMedia,
    onLinkClick: ((String) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val cardShape = RoundedCornerShape(14.dp)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(cardShape)
            .background(colors.card)
            .border(0.5.dp, colors.line, cardShape)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (!block.title.isNullOrBlank()) {
            Text(
                text = block.title,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
        }

        if (block.items.isEmpty()) {
            val stageShape = RoundedCornerShape(10.dp)
            DisableSelection {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(120.dp)
                        .clip(stageShape)
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, stageShape),
                    contentAlignment = Alignment.Center,
                ) {
                    DotMatrix(size = 16.dp, color = colors.fox, animated = true)
                }
            }
        } else {
            val allLinks = remember(block.items) {
                block.items.all { isExternalGalleryUrl(it.path) || !LocalFileLink.isLocalTarget(it.path) }
            }
            BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
                val contentWidthDp = maxWidth.value
                val columns = computeGalleryGridColumns(block.items.size, contentWidthDp)
                when (columns) {
                    1 -> {
                        ReplyGalleryTile(
                            item = block.items.first(),
                            media = media,
                            onLinkClick = onLinkClick,
                            tileWidthDp = contentWidthDp,
                            fixedStageHeightDp = if (allLinks) GALLERY_EXTERNAL_ONLY_STAGE_HEIGHT_DP else null,
                            singleItem = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    2, 3 -> {
                        val tileWidthDp = ((contentWidthDp - GALLERY_TILE_GAP_DP * (columns - 1)) / columns)
                            .coerceAtLeast(120f)
                        val stageHeightDp = if (allLinks) {
                            GALLERY_EXTERNAL_ONLY_STAGE_HEIGHT_DP
                        } else {
                            GALLERY_MULTI_STAGE_HEIGHT_DP
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(GALLERY_TILE_GAP_DP.dp),
                            verticalAlignment = Alignment.Top,
                        ) {
                            block.items.forEach { item ->
                                ReplyGalleryTile(
                                    item = item,
                                    media = media,
                                    onLinkClick = onLinkClick,
                                    tileWidthDp = tileWidthDp,
                                    fixedStageHeightDp = stageHeightDp,
                                    singleItem = false,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }
                    else -> {
                        val tileWidthDp = computeGalleryStripTileWidthDp(contentWidthDp)
                        val stageHeightDp = if (allLinks) {
                            GALLERY_EXTERNAL_ONLY_STAGE_HEIGHT_DP
                        } else {
                            GALLERY_MULTI_STAGE_HEIGHT_DP
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(GALLERY_TILE_GAP_DP.dp),
                            verticalAlignment = Alignment.Top,
                        ) {
                            block.items.forEach { item ->
                                ReplyGalleryTile(
                                    item = item,
                                    media = media,
                                    onLinkClick = onLinkClick,
                                    tileWidthDp = tileWidthDp,
                                    fixedStageHeightDp = stageHeightDp,
                                    singleItem = false,
                                    modifier = Modifier.width(tileWidthDp.dp),
                                )
                            }
                        }
                    }
                }
            }
        }

        if (!block.note.isNullOrBlank()) {
            Text(
                text = block.note,
                style = KettuType.facts.copy(fontSize = 12.sp, lineHeight = 17.sp),
                color = colors.ink3,
            )
        }
    }
}

@Composable
private fun ReplyGalleryTile(
    item: ReplyCard.GalleryItem,
    media: ReplyGalleryMedia,
    onLinkClick: ((String) -> Unit)?,
    tileWidthDp: Float,
    fixedStageHeightDp: Float?,
    singleItem: Boolean,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val isExternal = isExternalGalleryUrl(item.path) || !LocalFileLink.isLocalTarget(item.path)

    Column(
        modifier = modifier,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (isExternal) {
            ExternalGalleryLinkStage(
                url = item.path,
                stageHeightDp = fixedStageHeightDp ?: GALLERY_EXTERNAL_ONLY_STAGE_HEIGHT_DP,
                onLinkClick = onLinkClick,
            )
        } else {
            LocalGalleryImageStage(
                item = item,
                media = media,
                tileWidthDp = tileWidthDp,
                fixedStageHeightDp = fixedStageHeightDp,
            )
        }

        if (item.caption.isNotEmpty() || item.detail.isNotEmpty()) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                if (item.caption.isNotEmpty()) {
                    val emphasized = shouldEmphasizeGalleryCaption(item.caption, item.detail)
                    Text(
                        text = item.caption,
                        style = KettuType.facts.copy(
                            fontSize = 13.sp,
                            lineHeight = 18.5.sp,
                            fontWeight = if (emphasized) FontWeight.SemiBold else FontWeight.Normal,
                        ),
                        color = colors.ink,
                        maxLines = if (singleItem) Int.MAX_VALUE else 3,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (item.detail.isNotEmpty()) {
                    Text(
                        text = item.detail,
                        style = KettuType.facts.copy(fontSize = 12.sp, lineHeight = 16.5.sp),
                        color = colors.ink3,
                        maxLines = if (singleItem) Int.MAX_VALUE else 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

@Composable
private fun LocalGalleryImageStage(
    item: ReplyCard.GalleryItem,
    media: ReplyGalleryMedia,
    tileWidthDp: Float,
    fixedStageHeightDp: Float?,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val density = LocalDensity.current
    val latestMedia by rememberUpdatedState(media)
    val fileName = remember(item.path) { MediaReferences.displayName(item.path).ifBlank { item.path } }

    var bytes by remember(media.cacheScopeKey, item.path) {
        mutableStateOf(media.peekCached(item.path))
    }
    var loading by remember(media.cacheScopeKey, item.path) {
        mutableStateOf(bytes == null && media.isOnline)
    }
    var failed by remember(media.cacheScopeKey, item.path) {
        mutableStateOf(false)
    }
    var decodeFailed by remember(media.cacheScopeKey, item.path) {
        mutableStateOf(false)
    }
    var retryNonce by remember(media.cacheScopeKey, item.path) {
        mutableIntStateOf(0)
    }

    LaunchedEffect(media.cacheScopeKey, item.path, media.isOnline, retryNonce) {
        if (bytes != null && !decodeFailed) {
            loading = false
            failed = false
            return@LaunchedEffect
        }
        val cached = latestMedia.peekCached(item.path)
        if (cached != null && !decodeFailed) {
            bytes = cached
            loading = false
            failed = false
            return@LaunchedEffect
        }
        if (!media.isOnline) {
            loading = false
            return@LaunchedEffect
        }
        loading = true
        failed = false
        decodeFailed = false
        try {
            val fetched = latestMedia.loadImage(item.path)
            bytes = fetched
            failed = false
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            bytes = null
            failed = true
        } finally {
            loading = false
        }
    }

    val loadedBytes = bytes
    val aspectRatio = remember(loadedBytes, fixedStageHeightDp) {
        if (fixedStageHeightDp != null) null else loadedBytes?.let(::decodeImageAspectRatio)
    }
    val stageHeightDp = fixedStageHeightDp ?: computeSingleGalleryStageHeightDp(tileWidthDp, aspectRatio)
    val stageShape = RoundedCornerShape(10.dp)
    val showImage = loadedBytes != null && !decodeFailed
    val showError = failed || decodeFailed
    val actionLabel = item.caption.ifBlank { fileName }

    DisableSelection {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(stageHeightDp.dp)
                .clip(stageShape)
                .background(colors.subtle)
                .border(0.5.dp, colors.line, stageShape)
                .semantics {
                    role = Role.Button
                    contentDescription = actionLabel
                }
                .then(
                    when {
                        showImage -> Modifier.clickable { latestMedia.onOpenImage(item, loadedBytes) }
                        showError -> Modifier.clickable {
                            bytes = null
                            decodeFailed = false
                            failed = false
                            retryNonce++
                        }
                        else -> Modifier
                    },
                ),
            contentAlignment = Alignment.Center,
        ) {
            when {
                showImage -> {
                    val stageWidthPx = with(density) { tileWidthDp.dp.roundToPx().coerceAtLeast(1) }
                    val stageHeightPx = with(density) { stageHeightDp.dp.roundToPx().coerceAtLeast(1) }
                    val request = remember(
                        context,
                        loadedBytes,
                        media.cacheScopeKey,
                        item.path,
                        stageWidthPx,
                        stageHeightPx,
                    ) {
                        ImageRequest.Builder(context)
                            .data(loadedBytes)
                            .memoryCacheKey("gallery:${media.cacheScopeKey}:${item.path}:${stageWidthPx}x${stageHeightPx}")
                            .size(stageWidthPx, stageHeightPx)
                            .scale(Scale.FIT)
                            .crossfade(false)
                            .build()
                    }
                    AsyncImage(
                        model = request,
                        contentDescription = actionLabel,
                        contentScale = ContentScale.Fit,
                        onSuccess = { decodeFailed = false },
                        onError = { decodeFailed = true },
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(6.dp),
                    )
                }
                loading -> {
                    Column(
                        modifier = Modifier.padding(14.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        DotMatrix(size = 16.dp, color = colors.fox, animated = true)
                        Text(
                            text = fileName,
                            style = KettuType.tag.copy(fontSize = 11.sp),
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
                showError -> {
                    Column(
                        modifier = Modifier.padding(14.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        ImageOffIcon(
                            size = 22.dp,
                            tint = colors.ink3,
                            cutoutColor = colors.subtle,
                        )
                        Text(
                            text = fileName,
                            style = KettuType.tag.copy(fontSize = 11.5.sp),
                            color = colors.ink2,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                        Text(
                            text = KettuStrings.t("Try again"),
                            style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                            color = colors.primaryInk,
                        )
                    }
                }
                else -> {
                    Column(
                        modifier = Modifier.padding(14.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.WifiOff, size = 20.dp, tint = colors.ink3)
                        Text(
                            text = fileName,
                            style = KettuType.tag.copy(fontSize = 11.5.sp),
                            color = colors.ink2,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                        Text(
                            text = KettuStrings.t("Offline"),
                            style = KettuType.tag.copy(fontSize = 11.sp),
                            color = colors.ink3,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ExternalGalleryLinkStage(
    url: String,
    stageHeightDp: Float,
    onLinkClick: ((String) -> Unit)?,
) {
    val colors = Palette.colors
    val stageShape = RoundedCornerShape(10.dp)
    val pillShape = RoundedCornerShape(999.dp)
    val label = remember(url) { formatExternalGalleryLabel(url) }

    DisableSelection {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(stageHeightDp.dp)
                .clip(stageShape)
                .background(colors.subtle)
                .border(0.5.dp, colors.line, stageShape)
                .then(
                    if (onLinkClick != null) {
                        Modifier.clickable { onLinkClick(url) }
                    } else {
                        Modifier
                    },
                )
                .padding(horizontal = 12.dp, vertical = 10.dp),
            contentAlignment = Alignment.Center,
        ) {
            Row(
                modifier = Modifier
                    .clip(pillShape)
                    .background(colors.card)
                    .border(0.5.dp, colors.line, pillShape)
                    .padding(horizontal = 12.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.OpenLink,
                    size = 14.dp,
                    tint = colors.primaryInk,
                )
                Text(
                    text = label,
                    style = KettuType.pill.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
                    color = colors.primaryInk,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun ImageOffIcon(
    size: Dp,
    tint: Color,
    cutoutColor: Color,
    modifier: Modifier = Modifier,
) {
    Box(modifier = modifier.size(size), contentAlignment = Alignment.Center) {
        KettuIconView(icon = KettuIcon.Image, size = size, tint = tint)
        Canvas(modifier = Modifier.fillMaxSize()) {
            val pad = this.size.minDimension * 0.14f
            val start = Offset(pad, pad)
            val end = Offset(this.size.width - pad, this.size.height - pad)
            val strokePx = (this.size.minDimension * 0.08f).coerceAtLeast(1.5.dp.toPx())
            drawLine(
                color = cutoutColor,
                start = start,
                end = end,
                strokeWidth = strokePx * 2.2f,
                cap = StrokeCap.Round,
            )
            drawLine(
                color = tint,
                start = start,
                end = end,
                strokeWidth = strokePx,
                cap = StrokeCap.Round,
            )
        }
    }
}
