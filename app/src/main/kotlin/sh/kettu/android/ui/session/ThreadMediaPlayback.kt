package cn.sparkon.tutti.ui.session
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.FocusManagedVideoView
import cn.sparkon.tutti.system.MediaAudioFocusController
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AllowLandscapeEffect
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.sanitizeExportFileName
import cn.sparkon.tutti.ui.files.InlineMediaPlayer
import cn.sparkon.tutti.ui.hosts.shareOrOpenExportedFile
import sh.kettu.kit.client.blob
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.MediaKind
import java.io.File
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

private val AUDIO_SPEED_STEPS = listOf(1.0f, 1.25f, 1.5f, 2.0f, 0.75f)

// ============================================================================
// Inline Audio Player Card (`g4-thread/media-audio.html`)
// ============================================================================

@Composable
internal fun ThreadAudioPlayerCard(
    ref: ContentRef.Audio,
    sessionId: String,
    host: HostModel,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val connected = hostState.linkVisual == HostLinkVisual.Online

    val mediaCache = remember(context) { ThreadMediaCache.forContext(context) }
    val mediaKey = remember(mediaCache, host.id, sessionId, ref.blob, ref.data, ref.name, ref.mimeType) {
        ref.blob?.takeIf { it.isNotBlank() }
            ?.let { mediaCache.buildBlobKey("audio", host.id, sessionId, it) }
            ?: mediaCache.buildInlineKey("audio", ref.mimeType, ref.data, ref.name)
    }

    var localFile by remember(mediaKey) { mutableStateOf<File?>(null) }
    var loading by remember(mediaKey) { mutableStateOf(false) }
    var loadError by remember(mediaKey) { mutableStateOf<String?>(null) }
    var retryNonce by remember(mediaKey) { mutableIntStateOf(0) }

    var player by remember(mediaKey) { mutableStateOf<MediaPlayer?>(null) }
    var isPlaying by remember(mediaKey) { mutableStateOf(false) }
    var durationMs by remember(mediaKey) { mutableLongStateOf(0L) }
    var positionMs by remember(mediaKey) { mutableLongStateOf(0L) }
    var speedIndex by remember(mediaKey) { mutableIntStateOf(0) }
    var unsupportedPlayback by remember(mediaKey) { mutableStateOf(false) }

    DisposableEffect(mediaCache, localFile) {
        val held = localFile
        if (held != null) mediaCache.acquirePlayback(held)
        onDispose {
            if (held != null) mediaCache.releasePlayback(held)
        }
    }

    val speed = AUDIO_SPEED_STEPS[speedIndex % AUDIO_SPEED_STEPS.size]
    val displayTitle = ref.name?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Audio")

    val focusController = remember(mediaKey, context) {
        lateinit var controller: MediaAudioFocusController
        controller = MediaAudioFocusController(
            context = context,
            isVideo = false,
            supportsDucking = true,
            onPause = {
                runCatching {
                    val mp = player
                    if (mp != null && mp.isPlaying) {
                        mp.pause()
                    }
                }
                isPlaying = false
            },
            onResume = {
                val mp = player
                if (mp != null && !unsupportedPlayback) {
                    runCatching {
                        val currentSpeed = AUDIO_SPEED_STEPS[speedIndex % AUDIO_SPEED_STEPS.size]
                        applyPlaybackSpeed(mp, currentSpeed)
                        mp.setVolume(MediaAudioFocusController.FULL_VOLUME, MediaAudioFocusController.FULL_VOLUME)
                        mp.start()
                        isPlaying = true
                    }.onFailure {
                        unsupportedPlayback = true
                        isPlaying = false
                        controller.onPlaybackError()
                    }
                } else {
                    isPlaying = false
                    controller.onPlaybackError()
                }
            },
            onDuck = {
                runCatching {
                    player?.setVolume(MediaAudioFocusController.DUCK_VOLUME, MediaAudioFocusController.DUCK_VOLUME)
                }
            },
            onRestoreVolume = {
                runCatching {
                    player?.setVolume(MediaAudioFocusController.FULL_VOLUME, MediaAudioFocusController.FULL_VOLUME)
                }
            },
        )
        controller
    }

    // Load bytes to a local cache file when cached on disk, inline data exists, or host connects.
    LaunchedEffect(mediaKey, connected, retryNonce) {
        if (localFile != null && localFile!!.exists()) return@LaunchedEffect
        val existing = withContext(Dispatchers.IO) {
            mediaCache.resolveExisting(
                key = mediaKey,
                preferredName = ref.name,
                mimeType = ref.mimeType,
                fallbackExt = "m4a",
            )
        }
        if (existing != null) {
            val dur = probeMediaDurationMs(existing)
            localFile = existing
            if (dur > 0L) durationMs = dur
            loading = false
            return@LaunchedEffect
        }
        val inlineBytes = decodeBase64Payload(ref.data)
        if (inlineBytes == null && (ref.blob.isNullOrBlank() || !connected)) return@LaunchedEffect
        loading = true
        loadError = null
        runCatching {
            val bytes = inlineBytes ?: run {
                val hash = ref.blob!!
                val key = imageBlobCacheKey(host.id, sessionId, hash)
                sessionBlobCache.get(key) ?: host.client.blob(sessionId, hash).bytes.also {
                    sessionBlobCache.put(key, it)
                }
            }
            val file = writeThreadMediaCacheFile(
                context = context,
                key = mediaKey,
                preferredName = ref.name,
                mimeType = ref.mimeType,
                fallbackExt = "m4a",
                bytes = bytes,
            )
            val probedDuration = probeMediaDurationMs(file)
            file to probedDuration
        }.onSuccess { (file, dur) ->
            localFile = file
            if (dur > 0L) durationMs = dur
            loading = false
        }.onFailure { err ->
            loadError = err.message ?: KettuStrings.t("Couldn't load audio")
            loading = false
        }
    }

    // Poll position while playing.
    LaunchedEffect(isPlaying, player) {
        val mp = player ?: return@LaunchedEffect
        while (isActive && isPlaying) {
            runCatching {
                positionMs = mp.currentPosition.toLong().coerceAtLeast(0L)
                if (mp.duration > 0) durationMs = mp.duration.toLong()
                if (!mp.isPlaying) isPlaying = false
            }
            delay(120L)
        }
    }

    DisposableEffect(mediaKey) {
        onDispose {
            focusController.release()
            runCatching { player?.release() }
            player = null
            isPlaying = false
        }
    }

    fun togglePlay() {
        val file = localFile ?: return
        if (unsupportedPlayback) return
        val existing = player
        if (existing != null) {
            if (isPlaying) {
                runCatching { existing.pause() }
                isPlaying = false
                focusController.onUserPause()
            } else {
                if (!focusController.requestStart()) {
                    isPlaying = false
                    return
                }
                runCatching {
                    applyPlaybackSpeed(existing, speed)
                    existing.setVolume(MediaAudioFocusController.FULL_VOLUME, MediaAudioFocusController.FULL_VOLUME)
                    existing.start()
                    isPlaying = true
                }.onFailure {
                    unsupportedPlayback = true
                    isPlaying = false
                    focusController.onPlaybackError()
                }
            }
            return
        }
        if (!focusController.requestStart()) {
            isPlaying = false
            return
        }
        runCatching {
            val mp = MediaPlayer().apply {
                setAudioAttributes(focusController.audioAttributes)
                setDataSource(file.absolutePath)
                prepare()
                if (duration > 0) durationMs = duration.toLong()
                applyPlaybackSpeed(this, speed)
                setVolume(MediaAudioFocusController.FULL_VOLUME, MediaAudioFocusController.FULL_VOLUME)
                setOnCompletionListener {
                    isPlaying = false
                    positionMs = 0L
                    runCatching { seekTo(0) }
                    focusController.onPlaybackCompleted()
                }
                setOnErrorListener { _, _, _ ->
                    isPlaying = false
                    unsupportedPlayback = true
                    focusController.onPlaybackError()
                    true
                }
                start()
            }
            player = mp
            isPlaying = true
        }.onFailure {
            unsupportedPlayback = true
            isPlaying = false
            focusController.onPlaybackError()
        }
    }

    fun seekToFraction(fraction: Float) {
        val clamped = fraction.coerceIn(0f, 1f)
        val total = durationMs
        if (total <= 0L) return
        val target = (total * clamped).toLong()
        positionMs = target
        runCatching { player?.seekTo(target.toInt()) }
    }

    val shape = RoundedCornerShape(14.dp)
    val bars = remember(mediaKey) { deterministicWaveformBars(mediaKey, count = 28) }
    val progress = if (durationMs > 0L) (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f) else 0f

    Column(
        modifier = modifier
            .fillMaxWidth()
            .widthIn(max = 340.dp)
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, colors.line, shape)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // Play / pause / loading button
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(CircleShape)
                    .background(if (unsupportedPlayback) colors.subtle else colors.primaryBg)
                    .clickable(enabled = localFile != null && !unsupportedPlayback && !loading) { togglePlay() },
                contentAlignment = Alignment.Center,
            ) {
                when {
                    loading -> DotMatrix(size = 13.dp, color = colors.control, animated = true)
                    unsupportedPlayback -> KettuIconView(icon = KettuIcon.Music, size = 16.dp, tint = colors.ink3)
                    isPlaying -> KettuIconView(icon = KettuIcon.Pause, size = 16.dp, tint = colors.primaryInk)
                    else -> KettuIconView(icon = KettuIcon.Play, size = 16.dp, tint = colors.primaryInk)
                }
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = displayTitle,
                        style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (!unsupportedPlayback && localFile != null) {
                        Text(
                            text = formatSpeedLabel(speed),
                            style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.SemiBold).tabular,
                            color = colors.control,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(colors.primaryBg)
                                .clickable {
                                    speedIndex = (speedIndex + 1) % AUDIO_SPEED_STEPS.size
                                    val nextSpeed = AUDIO_SPEED_STEPS[speedIndex]
                                    player?.let { applyPlaybackSpeed(it, nextSpeed) }
                                }
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                    }
                    if (localFile != null) {
                        Box(
                            modifier = Modifier
                                .size(24.dp)
                                .clip(CircleShape)
                                .clickable {
                                    scope.launch { shareLocalMediaFile(context, localFile!!, ref.mimeType) }
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Share, size = 13.dp, tint = colors.ink3)
                        }
                    }
                }

                if (unsupportedPlayback) {
                    Text(
                        text = KettuStrings.t("Can't play this audio here."),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                } else if (loadError != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = loadError!!,
                            style = KettuType.tag,
                            color = colors.dangerStrong,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        Text(
                            text = KettuStrings.t("Retry"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.control,
                            modifier = Modifier.clickable { retryNonce++ },
                        )
                    }
                } else {
                    // Interactive waveform scrubber
                    WaveformScrubBar(
                        bars = bars,
                        progress = progress,
                        playedColor = colors.control,
                        remainingColor = colors.lineStrong,
                        onSeek = ::seekToFraction,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(20.dp),
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = formatMediaClock(positionMs),
                            style = KettuType.tag.copy(fontSize = 11.sp).tabular,
                            color = colors.ink3,
                        )
                        Text(
                            text = if (durationMs > 0L) formatMediaClock(durationMs) else "—:—",
                            style = KettuType.tag.copy(fontSize = 11.sp).tabular,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun WaveformScrubBar(
    bars: List<Float>,
    progress: Float,
    playedColor: Color,
    remainingColor: Color,
    onSeek: (Float) -> Unit,
    modifier: Modifier = Modifier,
) {
    Canvas(
        modifier = modifier
            .pointerInput(Unit) {
                detectTapGestures { offset ->
                    if (size.width > 0) onSeek(offset.x / size.width.toFloat())
                }
            }
            .pointerInput(Unit) {
                detectHorizontalDragGestures { change, _ ->
                    change.consume()
                    if (size.width > 0) onSeek(change.position.x / size.width.toFloat())
                }
            },
    ) {
        if (bars.isEmpty()) return@Canvas
        val gap = 2.5.dp.toPx()
        val barWidth = ((size.width - gap * (bars.size - 1)) / bars.size).coerceAtLeast(2f)
        val radius = CornerRadius(barWidth / 2f, barWidth / 2f)
        bars.forEachIndexed { idx, amp ->
            val frac = idx.toFloat() / bars.size.toFloat()
            val h = (size.height * amp).coerceAtLeast(3.dp.toPx())
            val x = idx * (barWidth + gap)
            val y = (size.height - h) / 2f
            drawRoundRect(
                color = if (frac <= progress) playedColor else remainingColor,
                topLeft = Offset(x, y),
                size = Size(barWidth, h),
                cornerRadius = radius,
            )
        }
    }
}

// ============================================================================
// Inline Video Poster + Fullscreen Landscape Player (`g4-thread/media-video.html`)
// ============================================================================

@Composable
internal fun ThreadVideoPlayerCard(
    ref: ContentRef.Video,
    sessionId: String,
    host: HostModel,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val hostState by host.state.collectAsState()
    val connected = hostState.linkVisual == HostLinkVisual.Online

    val mediaCache = remember(context) { ThreadMediaCache.forContext(context) }
    val mediaKey = remember(mediaCache, host.id, sessionId, ref.blob, ref.data, ref.name, ref.mimeType) {
        ref.blob?.takeIf { it.isNotBlank() }
            ?.let { mediaCache.buildBlobKey("video", host.id, sessionId, it) }
            ?: mediaCache.buildInlineKey("video", ref.mimeType, ref.data, ref.name)
    }

    var localFile by remember(mediaKey) { mutableStateOf<File?>(null) }
    var posterBitmap by remember(mediaKey) { mutableStateOf<Bitmap?>(null) }
    var durationMs by remember(mediaKey) { mutableLongStateOf(0L) }
    var loading by remember(mediaKey) { mutableStateOf(false) }
    var loadError by remember(mediaKey) { mutableStateOf<String?>(null) }
    var retryNonce by remember(mediaKey) { mutableIntStateOf(0) }
    var showFullscreen by remember(mediaKey) { mutableStateOf(false) }

    DisposableEffect(mediaCache, localFile) {
        val held = localFile
        if (held != null) mediaCache.acquirePlayback(held)
        onDispose {
            if (held != null) mediaCache.releasePlayback(held)
        }
    }

    val displayTitle = ref.name?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Video")

    LaunchedEffect(mediaKey, connected, retryNonce) {
        if (localFile != null && localFile!!.exists()) return@LaunchedEffect
        val existing = withContext(Dispatchers.IO) {
            mediaCache.resolveExisting(
                key = mediaKey,
                preferredName = ref.name,
                mimeType = ref.mimeType,
                fallbackExt = "mp4",
            )
        }
        if (existing != null) {
            val (frame, dur) = probeVideoPosterAndDuration(existing)
            localFile = existing
            posterBitmap = frame
            durationMs = dur
            loading = false
            return@LaunchedEffect
        }
        val inlineBytes = decodeBase64Payload(ref.data)
        if (inlineBytes == null && (ref.blob.isNullOrBlank() || !connected)) return@LaunchedEffect
        loading = true
        loadError = null
        runCatching {
            val bytes = inlineBytes ?: run {
                val hash = ref.blob!!
                val key = imageBlobCacheKey(host.id, sessionId, hash)
                sessionBlobCache.get(key) ?: host.client.blob(sessionId, hash).bytes.also {
                    sessionBlobCache.put(key, it)
                }
            }
            val file = writeThreadMediaCacheFile(
                context = context,
                key = mediaKey,
                preferredName = ref.name,
                mimeType = ref.mimeType,
                fallbackExt = "mp4",
                bytes = bytes,
            )
            val (frame, dur) = probeVideoPosterAndDuration(file)
            Triple(file, frame, dur)
        }.onSuccess { (file, frame, dur) ->
            localFile = file
            posterBitmap = frame
            durationMs = dur
            loading = false
        }.onFailure { err ->
            loadError = err.message ?: KettuStrings.t("Couldn't load video")
            loading = false
        }
    }

    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier = modifier
            .widthIn(max = 280.dp)
            .fillMaxWidth()
            .aspectRatio(16f / 10f)
            .clip(shape)
            .background(colors.codeBlock)
            .border(0.5.dp, colors.line, shape)
            .clickable(enabled = localFile != null) { showFullscreen = true },
        contentAlignment = Alignment.Center,
    ) {
        val poster = posterBitmap
        if (poster != null) {
            Image(
                bitmap = poster.asImageBitmap(),
                contentDescription = displayTitle,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.24f)),
            )
        }

        when {
            loading -> {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    DotMatrix(size = 16.dp, color = colors.fox, animated = true)
                    Text(KettuStrings.t("Loading video…"), style = KettuType.tag, color = colors.ink3)
                }
            }
            loadError != null -> {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.padding(12.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Video, size = 22.dp, tint = colors.ink3)
                    Text(
                        text = KettuStrings.t("This video can't be shown here."),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                    Text(
                        text = KettuStrings.t("Retry"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.control,
                        modifier = Modifier.clickable { retryNonce++ },
                    )
                }
            }
            else -> {
                Box(
                    modifier = Modifier
                        .size(46.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.62f))
                        .border(1.dp, Color.White.copy(alpha = 0.25f), CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Play, size = 20.dp, tint = Color.White)
                }
            }
        }

        // Bottom caption & duration badge
        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(Color.Black.copy(alpha = 0.48f))
                .padding(horizontal = 10.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.Video, size = 12.dp, tint = Color.White.copy(alpha = 0.85f))
            Text(
                text = displayTitle,
                style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (durationMs > 0L) {
                Text(
                    text = formatMediaClock(durationMs),
                    style = KettuType.tag.copy(fontSize = 11.sp).tabular,
                    color = Color.White.copy(alpha = 0.88f),
                )
            }
        }
    }

    val file = localFile
    if (showFullscreen && file != null) {
        FullscreenVideoDialog(
            file = file,
            title = displayTitle,
            mimeType = ref.mimeType,
            onDismiss = { showFullscreen = false },
        )
    }
}

@Composable
internal fun FullscreenVideoDialog(
    file: File,
    title: String,
    mimeType: String,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val mediaCache = remember(context) { ThreadMediaCache.forContext(context) }
    val scope = rememberCoroutineScope()
    val colors = Palette.colors

    DisposableEffect(mediaCache, file) {
        mediaCache.acquirePlayback(file)
        onDispose { mediaCache.releasePlayback(file) }
    }

    // Unlock landscape rotation while fullscreen video player is active.
    AllowLandscapeEffect(enabled = true)

    var videoViewRef by remember { mutableStateOf<FocusManagedVideoView?>(null) }
    var isPlaying by remember { mutableStateOf(false) }
    var durationMs by remember { mutableLongStateOf(0L) }
    var positionMs by remember { mutableLongStateOf(0L) }
    var statusNotice by remember { mutableStateOf<String?>(null) }

    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                videoViewRef?.onHostStopped()
                isPlaying = false
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    DisposableEffect(file) {
        onDispose {
            runCatching { videoViewRef?.stopPlayback() }
            videoViewRef?.releaseAudioFocus()
            videoViewRef = null
            isPlaying = false
        }
    }

    val saveLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument(mimeType.ifBlank { "video/mp4" }),
    ) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            runCatching {
                withContext(Dispatchers.IO) {
                    context.contentResolver.openOutputStream(uri)?.use { out ->
                        file.inputStream().use { input -> input.copyTo(out) }
                    } ?: error("Cannot write video")
                }
            }.onSuccess {
                statusNotice = KettuStrings.t("Saved")
            }.onFailure { err ->
                statusNotice = err.message ?: KettuStrings.t("Couldn't save file")
            }
        }
    }

    LaunchedEffect(isPlaying, videoViewRef) {
        while (isActive) {
            val vv = videoViewRef
            if (vv != null) {
                runCatching {
                    val dur = vv.duration.toLong()
                    if (dur > 0L) durationMs = dur
                    positionMs = vv.currentPosition.toLong().coerceAtLeast(0L)
                    isPlaying = vv.isPlaying
                }
            }
            delay(180L)
        }
    }

    LaunchedEffect(statusNotice) {
        if (statusNotice != null) {
            delay(2000L)
            statusNotice = null
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black),
        ) {
            AndroidView(
                factory = { ctx ->
                    FocusManagedVideoView(
                        context = ctx,
                        isVideo = true,
                        onPlaybackStateChanged = { playing -> isPlaying = playing },
                    ).apply {
                        setVideoPath(file.absolutePath)
                        setOnPreparedListener { mp ->
                            mp.isLooping = false
                            if (mp.duration > 0) durationMs = mp.duration.toLong()
                            start()
                        }
                        setOnCompletionListener {
                            isPlaying = false
                        }
                        videoViewRef = this
                    }
                },
                onRelease = { it.stopPlayback() },
                modifier = Modifier
                    .fillMaxSize()
                    .align(Alignment.Center),
            )

            // Top bar: Close, Title, Save, Share
            Row(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth()
                    .background(Color.Black.copy(alpha = 0.56f))
                    .topSafeInsetPadding()
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.14f))
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 16.dp, tint = Color.White)
                }
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.14f))
                        .clickable {
                            val suggestedName = sanitizeExportFileName(
                                rawName = title,
                                extension = file.extension.ifBlank { "mp4" },
                                defaultStem = "video",
                                lastSegmentOnly = true,
                            )
                            saveLauncher.launch(suggestedName)
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Download, size = 16.dp, tint = Color.White)
                }
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.14f))
                        .clickable {
                            scope.launch { shareLocalMediaFile(context, file, mimeType) }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Share, size = 16.dp, tint = Color.White)
                }
            }

            if (statusNotice != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .topSafeInsetPadding()
                        .padding(top = 64.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.78f))
                        .padding(horizontal = 14.dp, vertical = 6.dp),
                ) {
                    Text(text = statusNotice!!, style = KettuType.tag, color = Color.White)
                }
            }

            // Bottom transport controls
            val progress = if (durationMs > 0L) (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f) else 0f
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .background(Color.Black.copy(alpha = 0.56f))
                    .navigationBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.18f))
                            .clickable {
                                val vv = videoViewRef ?: return@clickable
                                if (vv.isPlaying) {
                                    vv.pause()
                                } else {
                                    vv.start()
                                }
                                isPlaying = vv.isPlaying
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            icon = if (isPlaying) KettuIcon.Pause else KettuIcon.Play,
                            size = 16.dp,
                            tint = Color.White,
                        )
                    }
                    Text(
                        text = formatMediaClock(positionMs),
                        style = KettuType.tag.tabular,
                        color = Color.White,
                    )
                    // Scrubber bar
                    Canvas(
                        modifier = Modifier
                            .weight(1f)
                            .height(24.dp)
                            .pointerInput(durationMs) {
                                detectTapGestures { offset ->
                                    if (size.width > 0 && durationMs > 0L) {
                                        val frac = (offset.x / size.width.toFloat()).coerceIn(0f, 1f)
                                        val target = (durationMs * frac).toInt()
                                        videoViewRef?.seekTo(target)
                                        positionMs = target.toLong()
                                    }
                                }
                            }
                            .pointerInput(durationMs) {
                                detectHorizontalDragGestures { change, _ ->
                                    change.consume()
                                    if (size.width > 0 && durationMs > 0L) {
                                        val frac = (change.position.x / size.width.toFloat()).coerceIn(0f, 1f)
                                        val target = (durationMs * frac).toInt()
                                        videoViewRef?.seekTo(target)
                                        positionMs = target.toLong()
                                    }
                                }
                            },
                    ) {
                        val trackH = 4.dp.toPx()
                        val y = (size.height - trackH) / 2f
                        val r = CornerRadius(trackH / 2f, trackH / 2f)
                        drawRoundRect(
                            color = Color.White.copy(alpha = 0.28f),
                            topLeft = Offset(0f, y),
                            size = Size(size.width, trackH),
                            cornerRadius = r,
                        )
                        drawRoundRect(
                            color = colors.control,
                            topLeft = Offset(0f, y),
                            size = Size(size.width * progress, trackH),
                            cornerRadius = r,
                        )
                        drawCircle(
                            color = Color.White,
                            radius = 6.dp.toPx(),
                            center = Offset(size.width * progress, size.height / 2f),
                        )
                    }
                    Text(
                        text = if (durationMs > 0L) formatMediaClock(durationMs) else "—:—",
                        style = KettuType.tag.tabular,
                        color = Color.White.copy(alpha = 0.8f),
                    )
                }
            }
        }
    }
}

// ============================================================================
// Media File & Metadata Helpers
// ============================================================================

private suspend fun writeThreadMediaCacheFile(
    context: Context,
    key: String,
    preferredName: String?,
    mimeType: String,
    fallbackExt: String,
    bytes: ByteArray,
): File = withContext(Dispatchers.IO) {
    ThreadMediaCache.forContext(context).write(
        key = key,
        preferredName = preferredName,
        mimeType = mimeType,
        fallbackExt = fallbackExt,
        bytes = bytes,
    )
}

private suspend fun probeMediaDurationMs(file: File): Long = withContext(Dispatchers.IO) {
    val retriever = MediaMetadataRetriever()
    try {
        retriever.setDataSource(file.absolutePath)
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
    } catch (_: Throwable) {
        0L
    } finally {
        runCatching { retriever.release() }
    }
}

private suspend fun probeVideoPosterAndDuration(file: File): Pair<Bitmap?, Long> = withContext(Dispatchers.IO) {
    val retriever = MediaMetadataRetriever()
    try {
        retriever.setDataSource(file.absolutePath)
        val dur = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
        val frame = retriever.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
        frame to dur
    } catch (_: Throwable) {
        null to 0L
    } finally {
        runCatching { retriever.release() }
    }
}

private fun applyPlaybackSpeed(player: MediaPlayer, speed: Float) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
        runCatching {
            val params: PlaybackParams = player.playbackParams
            params.speed = speed
            player.playbackParams = params
        }
    }
}

private suspend fun shareLocalMediaFile(context: Context, file: File, mimeType: String) {
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = mimeType.ifBlank { "*/*" }
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(intent, null))
}

internal fun formatMediaClock(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    val mins = totalSec / 60L
    val secs = totalSec % 60L
    return String.format(Locale.US, "%d:%02d", mins, secs)
}

private fun formatSpeedLabel(speed: Float): String {
    val rounded = (speed * 100f).roundToInt()
    return when {
        rounded % 100 == 0 -> "${rounded / 100}×"
        rounded % 10 == 0 -> String.format(Locale.US, "%.1f×", speed)
        else -> String.format(Locale.US, "%.2f×", speed)
    }
}

private fun deterministicWaveformBars(seed: String, count: Int): List<Float> {
    var hash = seed.hashCode().toLong() and 0xFFFFFFFFL
    return List(count) { i ->
        hash = (hash * 1664525L + 1013904223L + i * 31L) and 0xFFFFFFFFL
        val raw = (hash % 100L) / 100f
        0.24f + raw * 0.72f
    }
}

/** Modal player dialog for remote audio or video files opened from session links. */
@Composable
internal fun RemoteMediaPlayerDialog(
    file: File,
    kind: MediaKind,
    title: String,
    mimeType: String,
    onDismiss: () -> Unit,
) {
    if (kind == MediaKind.VIDEO) {
        FullscreenVideoDialog(
            file = file,
            title = title,
            mimeType = mimeType,
            onDismiss = onDismiss,
        )
        return
    }
    val colors = Palette.colors
    val context = LocalContext.current
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app)
                .topSafeInsetPadding()
                .navigationBarsPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.navTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Box(
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 15.dp, tint = colors.ink2)
                }
            }
            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                InlineMediaPlayer(
                    file = file,
                    isAudio = true,
                    title = title,
                    subtitle = mimeType.ifBlank { "audio" },
                    onSaveOrShare = {
                        shareOrOpenExportedFile(context, file, mimeType.ifBlank { "audio/*" }, preferOpen = false)
                    },
                )
            }
        }
    }
}
