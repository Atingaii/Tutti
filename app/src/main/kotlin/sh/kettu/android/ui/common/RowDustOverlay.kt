package cn.sparkon.tutti.ui.common

import android.content.Context
import android.graphics.Bitmap
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsContext
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.toArgb
import cn.sparkon.tutti.app.KettuStrings
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.LayoutAwareModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalGraphicsContext
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.runCatchingActive
import sh.kettu.kit.client.deleteTask
import sh.kettu.kit.model.DustPieceSource
import sh.kettu.kit.model.DustRGBA
import sh.kettu.kit.model.DustSimulation
import java.nio.IntBuffer
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Key namespace for rows participating in dust-dissolve deletion. */
object DustKey {
    fun session(hostId: String, sessionId: String): String = "session:$hostId/$sessionId"
    fun task(hostId: String, taskId: String): String = "task:$hostId/$taskId"
    fun botChat(hostId: String, botId: String, chatId: String): String = "bot_chat:$hostId/$botId/$chatId"
}

/** Ordering role for pieces belonging to one dissolving item (parent row first, expanded children next). */
enum class DustPart(val order: Int) {
    Primary(0),
    Children(1),
}

/** Visual phase of a row undergoing dust-dissolve deletion. */
enum class DustRowPhase {
    Preparing,
    Dissolving,
}

internal class DustAnchorEntry(
    val id: Long,
    var part: DustPart,
    var background: DustRGBA,
    var density: Float,
    var layer: GraphicsLayer? = null,
    var boundsProvider: (() -> Rect)? = null,
    var onPhaseChanged: ((DustRowPhase?) -> Unit)? = null,
) {
    fun currentBoundsInRoot(): Rect = boundsProvider?.invoke() ?: Rect.Zero
}

internal class ActiveDustBurst(
    val key: String,
    val simulation: DustSimulation,
    val originRootPxX: Int,
    val originRootPxY: Int,
    val destWidthPx: Int,
    val destHeightPx: Int,
    val bufferWidth: Int,
    val bufferHeight: Int,
    val pixels: IntArray,
    val bitmap: Bitmap,
    val imageBitmap: ImageBitmap = bitmap.asImageBitmap(),
    var startNanos: Long = -1L,
)

/**
 * Coordinates row anchor capture, Compose Canvas dust particle playback, haptic pulse,
 * Reduce Motion fallback, and 3-phase optimistic deletion with rollback on host failure.
 */
@Stable
class DustCoordinator(
    private val scope: CoroutineScope,
) {
    private var nextAnchorId: Long = 1L
    private val anchors = LinkedHashMap<String, MutableList<DustAnchorEntry>>()
    private val inFlight = HashSet<String>()

    internal val phases = mutableStateMapOf<String, DustRowPhase>()
    internal val activeBursts = mutableStateListOf<ActiveDustBurst>()

    fun phaseFor(key: String): DustRowPhase? = phases[key]

    /** 更新指定行的消散阶段并仅精准通知该行对应的锚点节点，避免触发整页列表重组。 */
    private fun setPhase(key: String, phase: DustRowPhase?) {
        if (phase == null) {
            phases.remove(key)
        } else {
            phases[key] = phase
        }
        anchors[key]?.forEach { entry ->
            entry.onPhaseChanged?.invoke(phase)
        }
    }

    internal fun register(key: String, entry: DustAnchorEntry) {
        val list = anchors.getOrPut(key) { mutableListOf() }
        list.removeAll { it.id == entry.id }
        list.add(entry)
    }

    internal fun unregister(key: String, entryId: Long) {
        val list = anchors[key] ?: return
        list.removeAll { it.id == entryId }
        if (list.isEmpty()) anchors.remove(key)
    }

    internal fun allocateAnchorId(): Long = nextAnchorId++

    /** Deletes a session with dust-dissolve playback (or quiet immediate delete under Reduce Motion). */
    fun deleteSession(
        host: HostModel,
        sessionId: String,
        context: Context,
        onFinished: () -> Unit = {},
    ) {
        val key = DustKey.session(host.id, sessionId)
        if (!inFlight.add(key)) return

        scope.launch {
            try {
                performDelete(
                    key = key,
                    context = context,
                    hold = { host.holdDeleteSession(sessionId).first },
                    commit = { token -> host.commitDeleteSession(sessionId, token) },
                    deleteImmediate = { host.deleteSessionNow(sessionId) },
                    performRpc = { host.client.delete(sessionId) },
                    settle = { token, deleted -> host.settleDeleteSession(sessionId, token, deleted) },
                    onError = { err -> host.reportActionError(err.message) },
                )
            } finally {
                inFlight.remove(key)
                onFinished()
            }
        }
    }

    /** Deletes a workflow task with dust-dissolve playback (or quiet immediate delete under Reduce Motion). */
    fun deleteTask(
        host: HostModel,
        taskId: String,
        context: Context,
        onFinished: () -> Unit = {},
    ) {
        val key = DustKey.task(host.id, taskId)
        if (!inFlight.add(key)) return

        scope.launch {
            try {
                performDelete(
                    key = key,
                    context = context,
                    hold = { host.holdDeleteTask(taskId).first },
                    commit = { token -> host.commitDeleteTask(taskId, token) },
                    deleteImmediate = { host.deleteTaskNow(taskId) },
                    performRpc = { host.client.deleteTask(taskId) },
                    settle = { token, deleted -> host.settleDeleteTask(taskId, token, deleted) },
                    onError = { err -> host.reportActionError(err.message) },
                )
            } finally {
                inFlight.remove(key)
                onFinished()
            }
        }
    }

    /** Deletes a Bot chat row with dust-dissolve playback (or quiet immediate delete under Reduce Motion). */
    fun deleteBotChat(
        host: HostModel,
        botId: String,
        chatId: String,
        context: Context,
        onError: (String) -> Unit = {},
        onFinished: (Boolean) -> Unit = {},
    ) {
        val key = DustKey.botChat(host.id, botId, chatId)
        if (!inFlight.add(key)) return

        scope.launch {
            var succeeded = false
            try {
                performDelete(
                    key = key,
                    context = context,
                    hold = { 0.0 },
                    commit = {},
                    deleteImmediate = { 0.0 },
                    performRpc = {
                        host.deleteBotChat(botId, chatId).getOrThrow()
                        succeeded = true
                    },
                    settle = { _, _ -> },
                    onError = { err ->
                        val msg = err.message ?: KettuStrings.t("Failed to delete chat")
                        host.reportActionError(msg)
                        onError(msg)
                    },
                )
            } finally {
                inFlight.remove(key)
                onFinished(succeeded)
            }
        }
    }

    private suspend fun performDelete(
        key: String,
        context: Context,
        hold: () -> Double,
        commit: (Double) -> Unit,
        deleteImmediate: () -> Double,
        performRpc: suspend () -> Unit,
        settle: (Double, Boolean) -> Unit,
        onError: (Throwable) -> Unit,
    ) {
        if (isReduceMotionEnabled(context)) {
            val token = deleteImmediate()
            try {
                performRpc()
                settle(token, true)
            } catch (e: CancellationException) {
                throw e
            } catch (err: Throwable) {
                settle(token, false)
                onError(err)
            }
            return
        }

        setPhase(key, DustRowPhase.Preparing)
        // Let any confirmation dialog exit cleanly before capturing row pixels.
        delay(90L)

        var burst = captureBurst(key)
        if (burst == null) {
            // 若在首轮等待内目标节点尚未完成录制，再等待一帧 VSync 重试抓取
            withFrameNanos { }
            burst = captureBurst(key)
        }
        if (burst == null) {
            setPhase(key, null)
            val token = deleteImmediate()
            try {
                performRpc()
                settle(token, true)
            } catch (e: CancellationException) {
                throw e
            } catch (err: Throwable) {
                settle(token, false)
                onError(err)
            }
            return
        }

        // Hide original row and hold cache entry on the same frame the dust burst mounts.
        setPhase(key, DustRowPhase.Dissolving)
        val token = hold()
        activeBursts.add(burst)
        playDustHaptic(context)

        val rpcDeferred = scope.async {
            runCatchingActive { performRpc() }
        }

        val collapseDelayMs = burst.simulation.sweepPassedMs(burst.simulation.pieceCount - 1).roundToInt().toLong()
        val collapseJob = scope.launch {
            delay(max(0L, collapseDelayMs))
            commit(token)
            delay(260L)
            if (phases[key] == DustRowPhase.Dissolving) {
                setPhase(key, null)
            }
        }

        try {
            val rpcResult = rpcDeferred.await()
            if (rpcResult.isSuccess) {
                collapseJob.join()
                settle(token, true)
            } else {
                collapseJob.cancel()
                burst.simulation.stopAll()
                activeBursts.remove(burst)
                setPhase(key, null)
                settle(token, false)
                val err = rpcResult.exceptionOrNull()
                if (err is CancellationException) throw err
                err?.let(onError)
            }
        } catch (e: CancellationException) {
            collapseJob.cancel()
            rpcDeferred.cancel()
            burst.simulation.stopAll()
            activeBursts.remove(burst)
            setPhase(key, null)
            throw e
        }
    }

    private suspend fun captureBurst(key: String): ActiveDustBurst? {
        val measured = anchors[key]
            ?.mapNotNull { entry ->
                val bounds = entry.currentBoundsInRoot()
                if (bounds.width >= 2f && bounds.height >= 2f && entry.layer != null) {
                    entry to bounds
                } else {
                    null
                }
            }
            ?.sortedWith(compareBy<Pair<DustAnchorEntry, Rect>> { it.first.part.order }.thenBy { it.second.top })
            .orEmpty()
        if (measured.isEmpty()) return null

        val density = measured.first().first.density.coerceAtLeast(1f)
        // Cap raster scale at 2.0 px/dp to keep high-DPI Android devices blazing fast at 120Hz.
        val renderScale = min(density.toDouble(), 2.0)

        data class CapturedPiece(
            val boundsDp: Rect,
            val argb: IntArray,
            val pixelW: Int,
            val pixelH: Int,
            val background: DustRGBA,
        )

        val captured = mutableListOf<CapturedPiece>()
        var minLeftDp = Double.POSITIVE_INFINITY
        var minTopDp = Double.POSITIVE_INFINITY
        var maxRightDp = Double.NEGATIVE_INFINITY
        var maxBottomDp = Double.NEGATIVE_INFINITY

        for ((entry, boundsInRoot) in measured) {
            val layer = entry.layer ?: continue
            val bitmap = runCatching { layer.toImageBitmap() }.getOrNull() ?: continue
            val rawW = bitmap.width
            val rawH = bitmap.height
            if (rawW <= 1 || rawH <= 1) continue

            val boundsDp = Rect(
                left = boundsInRoot.left / density,
                top = boundsInRoot.top / density,
                right = boundsInRoot.right / density,
                bottom = boundsInRoot.bottom / density,
            )

            // Downsample huge 3x/4x bitmaps to <= renderScale before sampling.
            val targetW = max(1, (boundsDp.width * renderScale).roundToInt())
            val targetH = max(1, (boundsDp.height * renderScale).roundToInt())
            val argb: IntArray
            val sampleW: Int
            val sampleH: Int
            if (rawW > targetW * 1.25 || rawH > targetH * 1.25) {
                val rawPixels = IntArray(rawW * rawH)
                bitmap.readPixels(rawPixels)
                sampleW = targetW
                sampleH = targetH
                argb = IntArray(sampleW * sampleH)
                for (y in 0 until sampleH) {
                    val sy = (y * rawH) / sampleH
                    val srcRow = sy * rawW
                    val dstRow = y * sampleW
                    for (x in 0 until sampleW) {
                        val sx = (x * rawW) / sampleW
                        argb[dstRow + x] = rawPixels[srcRow + sx]
                    }
                }
            } else {
                sampleW = rawW
                sampleH = rawH
                argb = IntArray(rawW * rawH)
                bitmap.readPixels(argb)
            }

            captured.add(CapturedPiece(boundsDp, argb, sampleW, sampleH, entry.background))
            minLeftDp = min(minLeftDp, boundsDp.left.toDouble())
            minTopDp = min(minTopDp, boundsDp.top.toDouble())
            maxRightDp = max(maxRightDp, boundsDp.right.toDouble())
            maxBottomDp = max(maxBottomDp, boundsDp.bottom.toDouble())
        }

        if (captured.isEmpty()) return null

        val canvasLeftDp = max(0.0, floor(minLeftDp - DustSimulation.ROOM_LEFT))
        val canvasTopDp = max(0.0, floor(minTopDp - DustSimulation.ROOM_ABOVE))
        val canvasRightDp = ceil(maxRightDp + DustSimulation.ROOM_RIGHT)
        val canvasBottomDp = ceil(maxBottomDp + DustSimulation.ROOM_BELOW)
        val canvasWidthDp = max(2.0, canvasRightDp - canvasLeftDp)
        val canvasHeightDp = max(2.0, canvasBottomDp - canvasTopDp)

        val sources = captured.map { item ->
            DustPieceSource.fromArgbPixels(
                originX = item.boundsDp.left.toDouble() - canvasLeftDp,
                originY = item.boundsDp.top.toDouble() - canvasTopDp,
                widthDp = item.boundsDp.width.toDouble(),
                heightDp = item.boundsDp.height.toDouble(),
                pixelWidth = item.pixelW,
                pixelHeight = item.pixelH,
                argbPixels = item.argb,
                background = item.background,
            )
        }

        val sim = DustSimulation.create(pieces = sources, renderScale = renderScale) ?: return null
        val bufW = max(1, (canvasWidthDp * renderScale).roundToInt())
        val bufH = max(1, (canvasHeightDp * renderScale).roundToInt())
        val pixels = IntArray(bufW * bufH)
        val bmp = Bitmap.createBitmap(bufW, bufH, Bitmap.Config.ARGB_8888)
        sim.renderAndroidRgba(0.0, pixels, bufW, bufH)
        bmp.copyPixelsFromBuffer(IntBuffer.wrap(pixels))

        return ActiveDustBurst(
            key = key,
            simulation = sim,
            originRootPxX = (canvasLeftDp * density).roundToInt(),
            originRootPxY = (canvasTopDp * density).roundToInt(),
            destWidthPx = (canvasWidthDp * density).roundToInt(),
            destHeightPx = (canvasHeightDp * density).roundToInt(),
            bufferWidth = bufW,
            bufferHeight = bufH,
            pixels = pixels,
            bitmap = bmp,
        )
    }

    private fun isReduceMotionEnabled(context: Context): Boolean = runCatching {
        Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
    }.getOrDefault(false)

    private fun playDustHaptic(context: Context) {
        runCatching {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                context.getSystemService(VibratorManager::class.java)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            } ?: return
            if (!vibrator.hasVibrator()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(18L, 80))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(18L)
            }
        }
    }
}

val LocalDustCoordinator = compositionLocalOf<DustCoordinator?> { null }

@Composable
fun rememberDustCoordinator(): DustCoordinator {
    val scope = rememberCoroutineScope()
    return remember(scope) { DustCoordinator(scope) }
}

/**
 * 注册列表行（或展开的子块）作为尘埃消散删除的像素捕获锚点。
 * 使用轻量 [Modifier.Node] 实现：常态零离屏 [GraphicsLayer] 录制、零每帧 `boundsInRoot` 计算、
 * 零全局状态订阅；仅当该行进入 [DustRowPhase.Preparing] 时按需创建离屏层抓帧，
 * 进入 [DustRowPhase.Dissolving] 后立即释放离屏层并隐藏原行，由全屏粒子覆盖层无缝接管。
 */
fun Modifier.dustAnchor(
    key: String,
    part: DustPart = DustPart.Primary,
    background: Color,
): Modifier = this then DustAnchorElement(
    key = key,
    part = part,
    background = background,
)

private data class DustAnchorElement(
    val key: String,
    val part: DustPart,
    val background: Color,
) : ModifierNodeElement<DustAnchorNode>() {
    override fun create(): DustAnchorNode = DustAnchorNode(
        key = key,
        part = part,
        background = background,
    )

    override fun update(node: DustAnchorNode) {
        node.updateParams(key = key, part = part, background = background)
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "dustAnchor"
        properties["key"] = key
        properties["part"] = part
    }
}

private class DustAnchorNode(
    private var key: String,
    private var part: DustPart,
    private var background: Color,
) : Modifier.Node(),
    CompositionLocalConsumerModifierNode,
    DrawModifierNode,
    LayoutAwareModifierNode {

    private var coordinator: DustCoordinator? = null
    /** 仅在懒创建离屏层时记录创建它所用的 GraphicsContext，供后续对称释放。 */
    private var layerGraphicsContext: GraphicsContext? = null
    private var entry: DustAnchorEntry? = null
    private var lastCoordinates: LayoutCoordinates? = null
    private var captureLayer: GraphicsLayer? = null
    private var currentPhase: DustRowPhase? = null

    override fun onAttach() {
        attachCoordinator()
    }

    override fun onDetach() {
        detachCoordinator()
        releaseLayer()
        lastCoordinates = null
        currentPhase = null
    }

    fun updateParams(key: String, part: DustPart, background: Color) {
        val keyChanged = this.key != key
        this.part = part
        this.background = background
        if (!isAttached) {
            this.key = key
            return
        }
        val activeCoord = currentValueOf(LocalDustCoordinator)
        if (activeCoord !== coordinator) {
            detachCoordinator()
            releaseLayer()
            this.key = key
            attachCoordinator()
            return
        }
        if (keyChanged) {
            val existing = entry
            if (existing != null) {
                coordinator?.unregister(this.key, existing.id)
            }
            this.key = key
            releaseLayer()
            if (existing != null && activeCoord != null) {
                existing.part = part
                existing.background = background.toDustRgba()
                existing.density = currentValueOf(LocalDensity).density
                activeCoord.register(key, existing)
                onDustPhaseChanged(activeCoord.phaseFor(key))
            }
        } else {
            entry?.let {
                it.part = part
                it.background = background.toDustRgba()
                it.density = currentValueOf(LocalDensity).density
            }
        }
    }

    override fun onPlaced(coordinates: LayoutCoordinates) {
        // 仅记录坐标引用，不在此处执行 boundsInRoot 矩阵换算，抓帧时再按需计算
        lastCoordinates = coordinates
    }

    override fun ContentDrawScope.draw() {
        when (currentPhase) {
            null -> {
                // 常态直通绘制，零离屏缓冲分配与拷贝
                drawContent()
            }
            DustRowPhase.Preparing -> {
                val layer = captureLayer ?: currentValueOf(LocalGraphicsContext).let { ctx ->
                    layerGraphicsContext = ctx
                    ctx.createGraphicsLayer().also {
                        captureLayer = it
                        entry?.layer = it
                    }
                }
                entry?.density = density
                layer.record { this@draw.drawContent() }
                drawLayer(layer)
            }
            DustRowPhase.Dissolving -> {
                // 保持行占位尺寸不变但跳过绘制，由粒子覆盖层承接视觉
            }
        }
    }

    private fun attachCoordinator() {
        val coord = currentValueOf(LocalDustCoordinator) ?: return
        coordinator = coord
        val anchorEntry = DustAnchorEntry(
            id = coord.allocateAnchorId(),
            part = part,
            background = background.toDustRgba(),
            density = currentValueOf(LocalDensity).density,
            boundsProvider = {
                lastCoordinates?.takeIf { it.isAttached }?.boundsInRoot() ?: Rect.Zero
            },
            onPhaseChanged = { phase -> onDustPhaseChanged(phase) },
        )
        entry = anchorEntry
        coord.register(key, anchorEntry)
        val initialPhase = coord.phaseFor(key)
        if (initialPhase != currentPhase) {
            onDustPhaseChanged(initialPhase)
        }
    }

    private fun detachCoordinator() {
        val existing = entry
        if (existing != null) {
            existing.onPhaseChanged = null
            existing.boundsProvider = null
            existing.layer = null
            coordinator?.unregister(key, existing.id)
        }
        entry = null
        coordinator = null
    }

    private fun onDustPhaseChanged(phase: DustRowPhase?) {
        if (phase != DustRowPhase.Preparing) {
            // 抓帧完成进入消散态或结束恢复常态后，立刻释放离屏 GraphicsLayer
            releaseLayer()
        }
        if (currentPhase != phase) {
            currentPhase = phase
            if (isAttached) {
                invalidateDraw()
            }
        }
    }

    private fun releaseLayer() {
        val layer = captureLayer ?: return
        captureLayer = null
        entry?.layer = null
        val ctx = layerGraphicsContext
        layerGraphicsContext = null
        if (ctx != null) {
            runCatching { ctx.releaseGraphicsLayer(layer) }
        }
    }
}

/** Full-screen touch-passthrough overlay rendering active dust particle sweeps at display refresh rate. */
@Composable
fun RowDustHostOverlay(
    coordinator: DustCoordinator,
    modifier: Modifier = Modifier,
) {
    val hasBursts = coordinator.activeBursts.isNotEmpty()
    var frameTick by remember { mutableLongStateOf(0L) }

    LaunchedEffect(hasBursts) {
        while (coordinator.activeBursts.isNotEmpty()) {
            withFrameNanos { frameNanos ->
                val finished = mutableListOf<ActiveDustBurst>()
                for (burst in coordinator.activeBursts) {
                    if (burst.startNanos < 0L) burst.startNanos = frameNanos
                    val elapsedMs = (frameNanos - burst.startNanos) / 1_000_000.0
                    val alive = burst.simulation.renderAndroidRgba(
                        elapsedMs = elapsedMs,
                        pixels = burst.pixels,
                        width = burst.bufferWidth,
                        height = burst.bufferHeight,
                    )
                    if (alive) {
                        burst.bitmap.copyPixelsFromBuffer(IntBuffer.wrap(burst.pixels))
                    } else {
                        finished.add(burst)
                    }
                }
                if (finished.isNotEmpty()) {
                    coordinator.activeBursts.removeAll(finished)
                }
                frameTick = frameNanos
            }
        }
    }

    if (!hasBursts) return

    Canvas(modifier = modifier.fillMaxSize()) {
        // Read frameTick so Compose redraws every frame while particles drift.
        @Suppress("UNUSED_VARIABLE")
        val tick = frameTick
        for (burst in coordinator.activeBursts) {
            drawImage(
                image = burst.imageBitmap,
                dstOffset = IntOffset(burst.originRootPxX, burst.originRootPxY),
                dstSize = IntSize(burst.destWidthPx, burst.destHeightPx),
            )
        }
    }
}

private fun Color.toDustRgba(): DustRGBA {
    val argb = toArgb()
    return DustRGBA(
        r = (argb ushr 16) and 0xFF,
        g = (argb ushr 8) and 0xFF,
        b = argb and 0xFF,
        a = (argb ushr 24) and 0xFF,
    )
}
